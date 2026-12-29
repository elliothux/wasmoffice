import { randomUUID } from "node:crypto";
import {
  closeSync,
  existsSync,
  fsyncSync,
  mkdirSync,
  openSync,
  readFileSync,
  renameSync,
  rmSync,
  writeSync,
} from "node:fs";
import { dirname, join, resolve } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { CollaborationError, computeSha256Hex } from "./protocol.js";
import { createSqliteAdminMethods } from "./storage-sqlite-admin.js";
import {
  asBigInt,
  asNullableNumber,
  asNullableString,
  asNumber,
  asString,
  SQLITE_SCHEMA_SQL,
  toBigIntString,
  VALID_SYNC_MODES,
} from "./storage-sqlite-schema.js";
import type {
  SqliteStorageAdapter,
  SqliteStorageOptions,
  SqliteSynchronousMode,
  SqlRow,
} from "./storage-sqlite-schema.js";
import {
  assertValidDigest,
  createMemorySource,
  readAllSource,
  throwIfAborted,
  verifySourceDigest,
} from "./storage-types.js";
import type {
  AppendUpdatesInput,
  AssetResult,
  DocumentRecord,
  ImmutableSource,
  LoadAssetInput,
  LoadDocumentInput,
  LoadUpdatesInput,
  LoadUpdatesResult,
  LookupReceiptInput,
  PutAssetInput,
  SaveDocumentInput,
  SavedDocumentResult,
  SaveSnapshotInput,
  SavedSnapshotResult,
  SnapshotRecord,
  StorageScope,
  StoredUpdateEntry,
  UpdateReceipt,
} from "./storage-types.js";

export type {
  SqliteSynchronousMode,
  SqliteStorageOptions,
  SqliteStorageAdapter,
};

export function createSqliteStorage(
  options: SqliteStorageOptions,
): SqliteStorageAdapter {
  const synchronous = options.synchronous ?? "FULL";
  if (!VALID_SYNC_MODES.has(synchronous)) {
    throw new CollaborationError(
      "unsupported",
      `Invalid SQLite synchronous mode: ${synchronous}`,
    );
  }
  const dbPath = resolve(options.path);
  const objectsDir = resolve(options.objectsDir);
  const tmpDir = join(objectsDir, ".tmp");
  const now = options.now ?? (() => Date.now());
  const busyTimeoutMs = options.busyTimeoutMs ?? 5_000;

  mkdirSync(dirname(dbPath), { recursive: true });
  mkdirSync(tmpDir, { recursive: true });

  const db = new DatabaseSync(dbPath, {
    timeout: busyTimeoutMs,
    enableForeignKeyConstraints: true,
    readBigInts: true,
  });
  // Node 24.0.0 ignores readBigInts in DatabaseSyncOptions; enforce per statement.
  const rawPrepare = db.prepare.bind(db);
  db.prepare = (sql: string) => {
    const stmt = rawPrepare(sql);
    stmt.setReadBigInts(true);
    return stmt;
  };
  db.exec(`PRAGMA journal_mode = WAL;`);
  db.exec(`PRAGMA synchronous = ${synchronous};`);
  db.exec(`PRAGMA busy_timeout = ${busyTimeoutMs};`);
  db.exec(SQLITE_SCHEMA_SQL);

  let closed = false;

  const ensureOpen = (): void => {
    if (closed) {
      throw new CollaborationError(
        "storage-unavailable",
        "SQLite storage is closed",
        {
          retryable: false,
        },
      );
    }
  };

  const objectKeyForDigest = (digest: string): string => {
    assertValidDigest(digest);
    return `${digest.slice(0, 2)}/${digest}`;
  };

  const safeObjectPath = (objectKey: string): string => {
    if (objectKey.includes("..") || objectKey.startsWith("/")) {
      throw new CollaborationError(
        "unsupported",
        `Invalid object key: ${objectKey}`,
      );
    }
    const resolved = resolve(objectsDir, objectKey);
    if (!resolved.startsWith(`${objectsDir}/`)) {
      throw new CollaborationError(
        "unsupported",
        "Object path escapes objectsDir",
      );
    }
    return resolved;
  };

  const writeImmutableObject = (
    bytes: Uint8Array,
    expectedDigest?: string,
  ): { key: string; digest: string } => {
    const digest = computeSha256Hex(bytes);
    if (expectedDigest !== undefined && digest !== expectedDigest) {
      throw new CollaborationError(
        "conflict",
        `Object digest mismatch: expected ${expectedDigest}, got ${digest}`,
        { retryable: false },
      );
    }
    const key = objectKeyForDigest(digest);
    const finalPath = safeObjectPath(key);
    if (existsSync(finalPath)) {
      const existing = readFileSync(finalPath);
      if (computeSha256Hex(existing) !== digest) {
        throw new CollaborationError(
          "storage-unavailable",
          `Corrupt existing object file for digest ${digest}`,
          { retryable: false },
        );
      }
      return { key, digest };
    }

    mkdirSync(dirname(finalPath), { recursive: true });
    const tmpPath = join(tmpDir, `${digest}-${randomUUID()}.tmp`);
    const fd = openSync(tmpPath, "wx", 0o600);
    try {
      let written = 0;
      while (written < bytes.byteLength) {
        written += writeSync(fd, bytes, written, bytes.byteLength - written);
      }
      fsyncSync(fd);
    } finally {
      closeSync(fd);
    }
    try {
      renameSync(tmpPath, finalPath);
    } catch (err) {
      rmSync(tmpPath, { force: true });
      throw err;
    }
    return { key, digest };
  };

  const readImmutableObject = (
    key: string,
    expectedDigest: string,
  ): Uint8Array => {
    const finalPath = safeObjectPath(key);
    if (!existsSync(finalPath)) {
      throw new CollaborationError(
        "storage-unavailable",
        `Missing immutable object file for digest ${expectedDigest}`,
        { retryable: false },
      );
    }
    const buf = readFileSync(finalPath);
    const bytes = new Uint8Array(buf.buffer, buf.byteOffset, buf.byteLength);
    verifySourceDigest(bytes, expectedDigest, key);
    return bytes.slice();
  };

  const createFileRangeSource = (
    key: string,
    digest: string,
    size: number,
  ): ImmutableSource => {
    const verified = readImmutableObject(key, digest);
    if (verified.byteLength !== size) {
      throw new CollaborationError(
        "storage-unavailable",
        `Object size mismatch for ${digest}: expected ${size}, got ${verified.byteLength}`,
        { retryable: false },
      );
    }
    return createMemorySource(verified, digest);
  };

  const withTransaction = <T>(fn: () => T): T => {
    ensureOpen();
    db.exec("BEGIN IMMEDIATE;");
    try {
      const result = fn();
      db.exec("COMMIT;");
      return result;
    } catch (err) {
      try {
        db.exec("ROLLBACK;");
      } catch {
        // Ignore rollback failure when connection is already aborted.
      }
      throw err;
    }
  };

  const readRoomRow = (
    tenantId: string,
    documentId: string,
  ): SqlRow | undefined =>
    db
      .prepare(`SELECT * FROM rooms WHERE tenant_id = ? AND document_id = ?`)
      .get(tenantId, documentId) as SqlRow | undefined;

  const assertWritableFence = (
    tenantId: string,
    documentId: string,
    generation: bigint,
    fence: bigint,
  ): SqlRow => {
    const row = readRoomRow(tenantId, documentId);
    if (!row) {
      throw new CollaborationError("conflict", "Room does not exist");
    }
    const roomGen = asBigInt(row.generation, "generation");
    if (roomGen !== generation) {
      throw new CollaborationError(
        "wrong-generation",
        `Expected generation ${roomGen.toString(10)}, got ${generation.toString(10)}`,
      );
    }
    const expires = asNullableNumber(row.lease_expires_at);
    if (expires !== null && expires <= now()) {
      throw new CollaborationError("conflict", "Room write lease expired", {
        retryable: true,
        recovery: "acquire-lease",
      });
    }
    const roomFence = asBigInt(row.fence, "fence");
    if (roomFence !== fence || fence <= 0n) {
      throw new CollaborationError(
        "conflict",
        `Stale fence token: current=${roomFence.toString(10)}, provided=${fence.toString(10)}`,
      );
    }
    return row;
  };

  const admin = createSqliteAdminMethods({
    db,
    dbPath,
    now,
    ensureOpen,
    withTransaction,
    readRoomRow,
    assertWritableFence,
    safeObjectPath,
  });

  return {
    ...admin,

    async seedDocument(input): Promise<DocumentRecord> {
      const generation = input.generation ?? 1n;
      const savedSeq = input.savedSeq ?? 0n;
      const bytes = input.bytes.slice();
      const { key, digest } = writeImmutableObject(bytes);
      const ts = now();

      withTransaction(() => {
        db.prepare(
          `INSERT OR REPLACE INTO documents
           (tenant_id, document_id, version, generation, saved_seq, digest, size, object_key, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        ).run(
          input.tenantId,
          input.documentId,
          input.version,
          toBigIntString(generation),
          toBigIntString(savedSeq),
          digest,
          bytes.byteLength,
          key,
          ts,
        );
        const existingRoom = readRoomRow(input.tenantId, input.documentId);
        if (!existingRoom) {
          db.prepare(
            `INSERT INTO rooms
             (tenant_id, document_id, generation, head_seq, saved_seq, current_version,
              current_snapshot_id, compacted_through, fence, lease_owner, lease_expires_at,
              format, model_version, source_digest, updated_at)
             VALUES (?, ?, ?, '0', ?, ?, NULL, '0', '0', NULL, NULL, ?, ?, ?, ?)`,
          ).run(
            input.tenantId,
            input.documentId,
            toBigIntString(generation),
            toBigIntString(savedSeq),
            input.version,
            input.format ?? null,
            input.modelVersion ?? null,
            digest,
            ts,
          );
        } else {
          db.prepare(
            `UPDATE rooms
             SET generation = ?, saved_seq = ?, current_version = ?, source_digest = ?,
                 format = COALESCE(?, format), model_version = COALESCE(?, model_version), updated_at = ?
             WHERE tenant_id = ? AND document_id = ?`,
          ).run(
            toBigIntString(generation),
            toBigIntString(savedSeq),
            input.version,
            digest,
            input.format ?? null,
            input.modelVersion ?? null,
            ts,
            input.tenantId,
            input.documentId,
          );
        }
        db.prepare(
          `INSERT OR IGNORE INTO versions
           (tenant_id, document_id, version_id, generation, saved_seq, digest, summary, parent_version_id, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, NULL, ?)`,
        ).run(
          input.tenantId,
          input.documentId,
          input.version,
          toBigIntString(generation),
          toBigIntString(savedSeq),
          digest,
          "seed",
          ts,
        );
      });

      return {
        version: input.version,
        generation,
        savedSeq,
        source: createMemorySource(bytes, digest),
      };
    },

    async loadDocument(input: LoadDocumentInput): Promise<DocumentRecord> {
      throwIfAborted(input.signal);
      ensureOpen();
      const room = readRoomRow(input.tenantId, input.documentId);
      if (!room) {
        throw new CollaborationError(
          "conflict",
          `Document not found: ${input.documentId}`,
        );
      }
      const targetVersion =
        input.version ?? asString(room.current_version, "current_version");
      const doc = db
        .prepare(
          `SELECT * FROM documents WHERE tenant_id = ? AND document_id = ? AND version = ?`,
        )
        .get(input.tenantId, input.documentId, targetVersion) as
        SqlRow | undefined;
      if (!doc) {
        throw new CollaborationError(
          "conflict",
          `Document version not found: ${targetVersion}`,
        );
      }
      return {
        version: asString(doc.version, "version"),
        generation: asBigInt(doc.generation, "generation"),
        savedSeq: asBigInt(doc.saved_seq, "saved_seq"),
        source: createFileRangeSource(
          asString(doc.object_key, "object_key"),
          asString(doc.digest, "digest"),
          asNumber(doc.size, "size"),
        ),
      };
    },

    async saveDocument(input: SaveDocumentInput): Promise<SavedDocumentResult> {
      throwIfAborted(input.signal);
      const bytes = await readAllSource(input.source);
      verifySourceDigest(bytes, input.source.digest, "document");
      const { key, digest } = writeImmutableObject(bytes, input.source.digest);
      const newVersion = `v-${input.savedSeq.toString(10)}-${input.requestId}`;
      const ts = now();

      return withTransaction(() => {
        const room = assertWritableFence(
          input.tenantId,
          input.documentId,
          input.generation,
          input.fence,
        );
        const currentVersion = asString(
          room.current_version,
          "current_version",
        );
        if (currentVersion !== input.expectedVersion) {
          throw new CollaborationError(
            "conflict",
            `Document version conflict: expected ${input.expectedVersion}, current ${currentVersion}`,
            { recovery: "reload-document" },
          );
        }
        const currentSavedSeq = asBigInt(room.saved_seq, "saved_seq");
        if (input.savedSeq < currentSavedSeq) {
          throw new CollaborationError(
            "conflict",
            `Cannot regress savedSeq from ${currentSavedSeq.toString(10)} to ${input.savedSeq.toString(10)}`,
          );
        }
        const existing = db
          .prepare(
            `SELECT * FROM documents WHERE tenant_id = ? AND document_id = ? AND version = ?`,
          )
          .get(input.tenantId, input.documentId, newVersion) as
          SqlRow | undefined;
        if (existing) {
          const existingDigest = asString(existing.digest, "digest");
          if (existingDigest !== digest) {
            throw new CollaborationError(
              "conflict",
              "Version exists with different digest",
            );
          }
          return {
            version: newVersion,
            savedSeq: asBigInt(existing.saved_seq, "saved_seq"),
            digest: existingDigest,
          };
        }
        db.prepare(
          `INSERT INTO documents
           (tenant_id, document_id, version, generation, saved_seq, digest, size, object_key, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        ).run(
          input.tenantId,
          input.documentId,
          newVersion,
          toBigIntString(input.generation),
          toBigIntString(input.savedSeq),
          digest,
          bytes.byteLength,
          key,
          ts,
        );
        db.prepare(
          `UPDATE rooms SET current_version = ?, saved_seq = ?, source_digest = ?, updated_at = ?
           WHERE tenant_id = ? AND document_id = ?`,
        ).run(
          newVersion,
          toBigIntString(input.savedSeq),
          digest,
          ts,
          input.tenantId,
          input.documentId,
        );
        db.prepare(
          `INSERT INTO versions
           (tenant_id, document_id, version_id, generation, saved_seq, digest, summary, parent_version_id, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        ).run(
          input.tenantId,
          input.documentId,
          newVersion,
          toBigIntString(input.generation),
          toBigIntString(input.savedSeq),
          digest,
          input.summary ?? null,
          currentVersion || null,
          ts,
        );
        return { version: newVersion, savedSeq: input.savedSeq, digest };
      });
    },

    async loadSnapshot(input: StorageScope): Promise<SnapshotRecord | null> {
      throwIfAborted(input.signal);
      ensureOpen();
      const room = readRoomRow(input.tenantId, input.documentId);
      if (
        !room ||
        asBigInt(room.generation, "generation") !== input.generation
      ) {
        return null;
      }
      const snapshotId = asNullableString(room.current_snapshot_id);
      if (snapshotId === null) {
        return null;
      }
      const snap = db
        .prepare(
          `SELECT * FROM snapshots WHERE tenant_id = ? AND document_id = ? AND generation = ? AND snapshot_id = ?`,
        )
        .get(
          input.tenantId,
          input.documentId,
          toBigIntString(input.generation),
          snapshotId,
        ) as SqlRow | undefined;
      if (!snap) {
        throw new CollaborationError(
          "storage-unavailable",
          `Current snapshot pointer ${snapshotId} is missing`,
          { retryable: false },
        );
      }
      return {
        snapshotId,
        source: createFileRangeSource(
          asString(snap.object_key, "object_key"),
          asString(snap.digest, "digest"),
          asNumber(snap.size, "size"),
        ),
        throughSeq: asBigInt(snap.through_seq, "through_seq"),
        baseVersion: asString(snap.base_version, "base_version"),
        previousSnapshotId: asNullableString(snap.previous_snapshot_id),
      };
    },

    async saveSnapshot(input: SaveSnapshotInput): Promise<SavedSnapshotResult> {
      throwIfAborted(input.signal);
      const bytes = await readAllSource(input.source);
      verifySourceDigest(bytes, input.source.digest, "snapshot");
      const { key, digest } = writeImmutableObject(bytes, input.source.digest);
      const snapshotId = `snap-${input.throughSeq.toString(10)}-${randomUUID()}`;
      const ts = now();

      return withTransaction(() => {
        const room = assertWritableFence(
          input.tenantId,
          input.documentId,
          input.generation,
          input.fence,
        );
        const currentSnapshotId = asNullableString(room.current_snapshot_id);
        if (currentSnapshotId !== input.expectedSnapshotId) {
          throw new CollaborationError(
            "conflict",
            `Snapshot conflict: expected ${String(input.expectedSnapshotId)}, current ${String(currentSnapshotId)}`,
            { recovery: "reload-snapshot" },
          );
        }
        const currentCompacted = asBigInt(
          room.compacted_through,
          "compacted_through",
        );
        const nextCompacted =
          input.throughSeq > currentCompacted
            ? input.throughSeq
            : currentCompacted;
        db.prepare(
          `INSERT INTO snapshots
           (tenant_id, document_id, generation, snapshot_id, base_version, through_seq,
            digest, size, object_key, previous_snapshot_id, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        ).run(
          input.tenantId,
          input.documentId,
          toBigIntString(input.generation),
          snapshotId,
          input.baseVersion,
          toBigIntString(input.throughSeq),
          digest,
          bytes.byteLength,
          key,
          currentSnapshotId,
          ts,
        );
        db.prepare(
          `UPDATE rooms SET current_snapshot_id = ?, compacted_through = ?, updated_at = ?
           WHERE tenant_id = ? AND document_id = ?`,
        ).run(
          snapshotId,
          toBigIntString(nextCompacted),
          ts,
          input.tenantId,
          input.documentId,
        );
        return {
          snapshotId,
          throughSeq: input.throughSeq,
          baseVersion: input.baseVersion,
          digest,
        };
      });
    },

    async appendUpdates(
      input: AppendUpdatesInput,
    ): Promise<readonly UpdateReceipt[]> {
      throwIfAborted(input.signal);
      if (input.transactions.length === 0) return [];
      const staged = input.transactions.map((tx) => ({
        tx,
        key: writeImmutableObject(tx.payload).key,
      }));
      const genStr = toBigIntString(input.generation);
      const ts = now();

      return withTransaction(() => {
        const room = assertWritableFence(
          input.tenantId,
          input.documentId,
          input.generation,
          input.fence,
        );
        const lookupStmt = db.prepare(
          `SELECT tx_id, digest, server_seq, actor_id FROM receipts
           WHERE tenant_id = ? AND document_id = ? AND generation = ? AND tx_id = ?`,
        );
        let existingCount = 0;
        const existingReceipts: UpdateReceipt[] = [];
        for (const item of staged) {
          const found = lookupStmt.get(
            input.tenantId,
            input.documentId,
            genStr,
            item.tx.txId,
          ) as SqlRow | undefined;
          if (found) {
            const foundDigest = asString(found.digest, "digest");
            if (foundDigest !== item.tx.digest) {
              throw new CollaborationError(
                "conflict",
                `Transaction ${item.tx.txId} already committed with a different digest`,
                { txId: item.tx.txId, retryable: false },
              );
            }
            existingCount += 1;
            existingReceipts.push({
              txId: asString(found.tx_id, "tx_id"),
              digest: foundDigest,
              serverSeq: asBigInt(found.server_seq, "server_seq"),
              actorId: asString(found.actor_id, "actor_id"),
            });
          }
        }
        if (existingCount === staged.length) return existingReceipts;
        if (existingCount > 0) {
          throw new CollaborationError(
            "conflict",
            "Batch mixes committed and new transactions; query receipts and retry remainder",
            { retryable: true, recovery: "lookup-receipts" },
          );
        }
        const headSeq = asBigInt(room.head_seq, "head_seq");
        if (headSeq !== input.expectedHead) {
          throw new CollaborationError(
            "conflict",
            `Head sequence mismatch: expected ${input.expectedHead.toString(10)}, current ${headSeq.toString(10)}`,
            { retryable: true, recovery: "reload-updates" },
          );
        }

        const seen = new Set<string>();
        const insertUpdate = db.prepare(
          `INSERT INTO updates
           (tenant_id, document_id, generation, server_seq, tx_id, actor_id, replica_id,
            digest, size, object_key, asset_digests_json, metadata_json, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        );
        const insertReceipt = db.prepare(
          `INSERT INTO receipts
           (tenant_id, document_id, generation, tx_id, digest, server_seq, actor_id, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
        );
        const checkAsset = db.prepare(
          `SELECT digest FROM assets WHERE tenant_id = ? AND digest = ?`,
        );
        const insertAssetRef = db.prepare(
          `INSERT OR IGNORE INTO asset_refs (tenant_id, document_id, generation, digest, created_at)
           VALUES (?, ?, ?, ?, ?)`,
        );

        let nextSeq = headSeq;
        const out: UpdateReceipt[] = [];
        for (const item of staged) {
          if (seen.has(item.tx.txId)) {
            throw new CollaborationError(
              "conflict",
              `Duplicate txId inside batch: ${item.tx.txId}`,
            );
          }
          seen.add(item.tx.txId);
          const assetDigests = item.tx.assetDigests ?? [];
          for (const assetDigest of assetDigests) {
            assertValidDigest(assetDigest);
            if (!checkAsset.get(input.tenantId, assetDigest)) {
              throw new CollaborationError(
                "missing-dependency",
                `Referenced asset ${assetDigest} does not exist`,
                { txId: item.tx.txId },
              );
            }
            insertAssetRef.run(
              input.tenantId,
              input.documentId,
              genStr,
              assetDigest,
              ts,
            );
          }
          nextSeq += 1n;
          insertUpdate.run(
            input.tenantId,
            input.documentId,
            genStr,
            nextSeq,
            item.tx.txId,
            item.tx.actorId,
            item.tx.replicaId,
            item.tx.digest,
            item.tx.payload.byteLength,
            item.key,
            JSON.stringify(assetDigests),
            item.tx.metadata !== undefined
              ? JSON.stringify(item.tx.metadata)
              : null,
            ts,
          );
          insertReceipt.run(
            input.tenantId,
            input.documentId,
            genStr,
            item.tx.txId,
            item.tx.digest,
            toBigIntString(nextSeq),
            item.tx.actorId,
            ts,
          );
          out.push({
            txId: item.tx.txId,
            digest: item.tx.digest,
            serverSeq: nextSeq,
            actorId: item.tx.actorId,
          });
        }
        db.prepare(
          `UPDATE rooms SET head_seq = ?, updated_at = ? WHERE tenant_id = ? AND document_id = ?`,
        ).run(toBigIntString(nextSeq), ts, input.tenantId, input.documentId);
        return out;
      });
    },

    async loadUpdates(input: LoadUpdatesInput): Promise<LoadUpdatesResult> {
      throwIfAborted(input.signal);
      ensureOpen();
      if (input.limit <= 0) {
        throw new CollaborationError(
          "unsupported",
          "loadUpdates limit must be positive",
        );
      }
      const room = readRoomRow(input.tenantId, input.documentId);
      if (
        !room ||
        asBigInt(room.generation, "generation") !== input.generation
      ) {
        return { entries: [], head: 0n, compactedThrough: 0n };
      }
      const head = asBigInt(room.head_seq, "head_seq");
      const compactedThrough = asBigInt(
        room.compacted_through,
        "compacted_through",
      );
      const genStr = toBigIntString(input.generation);
      const minRow = db
        .prepare(
          `SELECT MIN(server_seq) AS min_seq FROM updates
           WHERE tenant_id = ? AND document_id = ? AND generation = ?`,
        )
        .get(input.tenantId, input.documentId, genStr) as SqlRow | undefined;
      const minSeq =
        minRow?.min_seq === null || minRow?.min_seq === undefined
          ? null
          : asBigInt(minRow.min_seq, "min_seq");
      if (
        input.after < compactedThrough &&
        minSeq !== null &&
        input.after + 1n < minSeq
      ) {
        throw new CollaborationError(
          "missing-dependency",
          `Requested updates after ${input.after.toString(10)} were compacted through ${compactedThrough.toString(10)}`,
          { recovery: "load-snapshot" },
        );
      }
      const rows = db
        .prepare(
          `SELECT * FROM updates
           WHERE tenant_id = ? AND document_id = ? AND generation = ?
             AND server_seq > ? AND server_seq <= ?
           ORDER BY server_seq ASC
           LIMIT ?`,
        )
        .all(
          input.tenantId,
          input.documentId,
          genStr,
          input.after,
          input.through,
          input.limit,
        );

      const entries: StoredUpdateEntry[] = [];
      let expectedSeq = input.after + 1n;
      for (const row of rows) {
        const seq = asBigInt(row.server_seq, "server_seq");
        if (seq !== expectedSeq) {
          throw new CollaborationError(
            "storage-unavailable",
            `Update log gap detected: expected seq ${expectedSeq.toString(10)}, found ${seq.toString(10)}`,
            { retryable: false, recovery: "restore-snapshot" },
          );
        }
        expectedSeq += 1n;
        const objectKey = asString(row.object_key, "object_key");
        const keyDigest = objectKey.slice(objectKey.lastIndexOf("/") + 1);
        const payload = readImmutableObject(objectKey, keyDigest);
        const rawAssets = JSON.parse(
          asString(row.asset_digests_json, "asset_digests_json"),
        ) as string[];
        const rawMeta = asNullableString(row.metadata_json);
        const metadata =
          rawMeta !== null
            ? (JSON.parse(rawMeta) as Record<string, unknown>)
            : undefined;
        entries.push({
          serverSeq: seq,
          txId: asString(row.tx_id, "tx_id"),
          actorId: asString(row.actor_id, "actor_id"),
          replicaId: asString(row.replica_id, "replica_id"),
          digest: asString(row.digest, "digest"),
          payload,
          assetDigests: rawAssets,
          ...(metadata !== undefined ? { metadata } : {}),
        });
      }
      if (
        entries.length === 0 &&
        input.after < head &&
        input.through > input.after &&
        minSeq === null
      ) {
        throw new CollaborationError(
          "storage-unavailable",
          `Update log corrupted: head is ${head.toString(10)} but no rows exist`,
          { retryable: false },
        );
      }
      return { entries, head, compactedThrough };
    },

    async lookupReceipt(
      input: LookupReceiptInput,
    ): Promise<UpdateReceipt | null> {
      throwIfAborted(input.signal);
      ensureOpen();
      const row = db
        .prepare(
          `SELECT tx_id, digest, server_seq, actor_id FROM receipts
           WHERE tenant_id = ? AND document_id = ? AND generation = ? AND tx_id = ?`,
        )
        .get(
          input.tenantId,
          input.documentId,
          toBigIntString(input.generation),
          input.txId,
        ) as SqlRow | undefined;
      if (!row) return null;
      return {
        txId: asString(row.tx_id, "tx_id"),
        digest: asString(row.digest, "digest"),
        serverSeq: asBigInt(row.server_seq, "server_seq"),
        actorId: asString(row.actor_id, "actor_id"),
      };
    },

    async putAsset(input: PutAssetInput): Promise<AssetResult> {
      throwIfAborted(input.signal);
      assertValidDigest(input.digest);
      const bytes = await readAllSource(input.source);
      const { key, digest } = writeImmutableObject(bytes, input.digest);
      const ts = now();
      withTransaction(() => {
        db.prepare(
          `INSERT OR IGNORE INTO assets (tenant_id, digest, size, object_key, created_at)
           VALUES (?, ?, ?, ?, ?)`,
        ).run(input.tenantId, digest, bytes.byteLength, key, ts);
        db.prepare(
          `INSERT OR IGNORE INTO asset_refs (tenant_id, document_id, generation, digest, created_at)
           VALUES (?, ?, ?, ?, ?)`,
        ).run(
          input.tenantId,
          input.documentId,
          toBigIntString(input.generation),
          digest,
          ts,
        );
      });
      return { digest, length: bytes.byteLength };
    },

    async loadAsset(input: LoadAssetInput): Promise<ImmutableSource> {
      throwIfAborted(input.signal);
      ensureOpen();
      assertValidDigest(input.digest);
      if (
        input.authorizedDigests &&
        !input.authorizedDigests.has(input.digest)
      ) {
        throw new CollaborationError(
          "forbidden",
          `Asset ${input.digest} is not authorized`,
        );
      }
      const ref = db
        .prepare(
          `SELECT a.object_key, a.size, a.digest
           FROM assets a
           INNER JOIN asset_refs r ON a.tenant_id = r.tenant_id AND a.digest = r.digest
           WHERE r.tenant_id = ? AND r.document_id = ? AND r.generation = ? AND r.digest = ?`,
        )
        .get(
          input.tenantId,
          input.documentId,
          toBigIntString(input.generation),
          input.digest,
        ) as SqlRow | undefined;
      if (!ref) {
        throw new CollaborationError(
          "forbidden",
          `Asset ${input.digest} is not referenced in this generation`,
        );
      }
      return createFileRangeSource(
        asString(ref.object_key, "object_key"),
        asString(ref.digest, "digest"),
        asNumber(ref.size, "size"),
      );
    },

    async close(): Promise<void> {
      if (!closed) {
        closed = true;
        db.close();
      }
    },
  };
}

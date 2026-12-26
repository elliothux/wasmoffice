import { randomUUID } from "node:crypto";
import { CollaborationError, computeSha256Hex } from "./protocol.js";
import { createPostgresAdminMethods } from "./storage-postgres-admin.js";
import {
  pgToBigInt,
  pgToJsonValue,
  pgToNullableString,
  pgToString,
  POSTGRES_SCHEMA_SQL,
} from "./storage-postgres-schema.js";
import type {
  HighWatermarkHint,
  PgClient,
  PgPool,
  PgQueryResult,
  PostgresS3StorageAdapter,
  PostgresS3StorageOptions,
  PubSubClient,
  S3ObjectStore,
  S3PutIfAbsentInput,
  S3PutIfAbsentResult,
} from "./storage-postgres-schema.js";
import {
  assertValidDigest,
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

export { POSTGRES_SCHEMA_SQL };
export type {
  PgQueryResult,
  PgClient,
  PgPool,
  S3PutIfAbsentInput,
  S3PutIfAbsentResult,
  S3ObjectStore,
  PubSubClient,
  HighWatermarkHint,
  PostgresS3StorageOptions,
  PostgresS3StorageAdapter,
};

export function createPostgresS3Storage(
  options: PostgresS3StorageOptions,
): PostgresS3StorageAdapter {
  const keyPrefix = options.keyPrefix ?? "wasmoffice-collab";
  const channelPrefix = options.channelPrefix ?? "wasmoffice:hwm";

  const objectKey = (
    tenantId: string,
    kind: string,
    digest: string,
  ): string => {
    assertValidDigest(digest);
    return `${keyPrefix}/${encodeURIComponent(tenantId)}/${kind}/${digest.slice(0, 2)}/${digest}`;
  };

  const hwmChannel = (tenantId: string, documentId: string): string =>
    `${channelPrefix}:${tenantId}:${documentId}`;

  const withTx = async <T>(
    fn: (client: PgClient) => Promise<T>,
  ): Promise<T> => {
    const client = await options.sql.connect();
    try {
      await client.query("BEGIN");
      const result = await fn(client);
      await client.query("COMMIT");
      return result;
    } catch (err) {
      try {
        await client.query("ROLLBACK");
      } catch {
        // Ignore rollback failure on broken socket.
      }
      throw err;
    } finally {
      client.release();
    }
  };

  const putVerifiedObject = async (
    key: string,
    bytes: Uint8Array,
    expectedDigest: string,
    contentType = "application/octet-stream",
  ): Promise<void> => {
    const actual = computeSha256Hex(bytes);
    if (actual !== expectedDigest) {
      throw new CollaborationError(
        "conflict",
        `Object digest mismatch: expected ${expectedDigest}, got ${actual}`,
        { retryable: false },
      );
    }
    const put = await options.objects.putObjectIfAbsent({
      key,
      body: bytes,
      digest: expectedDigest,
      contentType,
    });
    if (!put.created) {
      const existing = await options.objects.getObject({ key });
      if (!existing) {
        throw new CollaborationError(
          "storage-unavailable",
          `Conditional object write conflicted but object is unreadable: ${key}`,
          { retryable: true },
        );
      }
      verifySourceDigest(existing.body, expectedDigest, key);
      return;
    }
    const head = await options.objects.headObject({ key });
    if (!head || head.size !== bytes.byteLength) {
      throw new CollaborationError(
        "storage-unavailable",
        `Uploaded object readability check failed for ${key}`,
        { retryable: true },
      );
    }
  };

  const makeS3Source = async (
    key: string,
    expectedDigest: string,
    expectedSize: number,
  ): Promise<ImmutableSource> => {
    const head = await options.objects.headObject({ key });
    if (!head || head.size !== expectedSize) {
      throw new CollaborationError(
        "storage-unavailable",
        `Object missing or size mismatch for ${key}`,
        { retryable: false },
      );
    }
    return {
      size: expectedSize,
      digest: expectedDigest,
      async read(start: number, end: number): Promise<Uint8Array> {
        if (
          !Number.isInteger(start) ||
          !Number.isInteger(end) ||
          start < 0 ||
          end < start ||
          end > expectedSize
        ) {
          throw new CollaborationError(
            "limit-exceeded",
            `Invalid range [${start}, ${end})`,
          );
        }
        const chunk = await options.objects.getObjectRange({ key, start, end });
        if (!chunk) {
          throw new CollaborationError(
            "storage-unavailable",
            `Missing object range for ${key}`,
          );
        }
        if (start === 0 && end === expectedSize) {
          verifySourceDigest(chunk, expectedDigest, key);
        }
        return chunk;
      },
    };
  };

  const lockRoomAndCheckFence = async (
    client: PgClient,
    tenantId: string,
    documentId: string,
    generation: bigint,
    fence: bigint,
  ): Promise<Record<string, unknown>> => {
    const res = await client.query(
      `SELECT *, (lease_expires_at IS NOT NULL AND lease_expires_at <= NOW()) AS lease_expired
       FROM collab_rooms
       WHERE tenant_id = $1 AND document_id = $2
       FOR UPDATE`,
      [tenantId, documentId],
    );
    const row = res.rows[0];
    if (!row) {
      throw new CollaborationError("conflict", "Room does not exist");
    }
    const roomGen = pgToBigInt(row.generation, "generation");
    if (roomGen !== generation) {
      throw new CollaborationError(
        "wrong-generation",
        `Expected generation ${roomGen.toString(10)}, got ${generation.toString(10)}`,
      );
    }
    if (row.lease_expired === true) {
      throw new CollaborationError("conflict", "Room write lease expired", {
        retryable: true,
        recovery: "acquire-lease",
      });
    }
    const roomFence = pgToBigInt(row.fence, "fence");
    if (roomFence !== fence || fence <= 0n) {
      throw new CollaborationError(
        "conflict",
        `Stale fence token: current=${roomFence.toString(10)}, provided=${fence.toString(10)}`,
      );
    }
    return row;
  };

  const publishHint = async (hint: HighWatermarkHint): Promise<void> => {
    if (!options.pubsub) return;
    try {
      await options.pubsub.publish(
        hwmChannel(hint.tenantId, hint.documentId),
        JSON.stringify({
          tenantId: hint.tenantId,
          documentId: hint.documentId,
          generation: hint.generation.toString(10),
          headSeq: hint.headSeq.toString(10),
        }),
      );
    } catch {
      // Pub/Sub is a non-authoritative hint; dropped notifications recover via durable polling.
    }
  };

  const admin = createPostgresAdminMethods({
    sql: options.sql,
    withTx,
    lockRoomAndCheckFence,
  });

  return {
    ...admin,

    async loadDocument(input: LoadDocumentInput): Promise<DocumentRecord> {
      throwIfAborted(input.signal);
      const client = await options.sql.connect();
      try {
        const roomRes = await client.query(
          `SELECT current_version FROM collab_rooms WHERE tenant_id = $1 AND document_id = $2`,
          [input.tenantId, input.documentId],
        );
        const room = roomRes.rows[0];
        if (!room)
          throw new CollaborationError(
            "conflict",
            `Document not found: ${input.documentId}`,
          );
        const version =
          input.version ?? pgToString(room.current_version, "current_version");
        const docRes = await client.query(
          `SELECT * FROM collab_documents WHERE tenant_id = $1 AND document_id = $2 AND version = $3`,
          [input.tenantId, input.documentId, version],
        );
        const doc = docRes.rows[0];
        if (!doc)
          throw new CollaborationError(
            "conflict",
            `Document version not found: ${version}`,
          );
        return {
          version,
          generation: pgToBigInt(doc.generation, "generation"),
          savedSeq: pgToBigInt(doc.saved_seq, "saved_seq"),
          source: await makeS3Source(
            pgToString(doc.object_key, "object_key"),
            pgToString(doc.digest, "digest"),
            Number(pgToBigInt(doc.size, "size")),
          ),
        };
      } finally {
        client.release();
      }
    },

    async saveDocument(input: SaveDocumentInput): Promise<SavedDocumentResult> {
      throwIfAborted(input.signal);
      const bytes = await readAllSource(input.source);
      const digest = input.source.digest;
      const key = objectKey(input.tenantId, "documents", digest);
      await putVerifiedObject(key, bytes, digest);
      const newVersion = `v-${input.savedSeq.toString(10)}-${input.requestId}`;

      return withTx(async (client) => {
        const room = await lockRoomAndCheckFence(
          client,
          input.tenantId,
          input.documentId,
          input.generation,
          input.fence,
        );
        const currentVersion = pgToString(
          room.current_version,
          "current_version",
        );
        if (currentVersion !== input.expectedVersion) {
          throw new CollaborationError(
            "conflict",
            `Document version conflict: expected ${input.expectedVersion}, current ${currentVersion}`,
          );
        }
        if (input.savedSeq < pgToBigInt(room.saved_seq, "saved_seq")) {
          throw new CollaborationError("conflict", "Cannot regress savedSeq");
        }
        await client.query(
          `INSERT INTO collab_documents
           (tenant_id, document_id, version, generation, saved_seq, digest, size, object_key)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
          [
            input.tenantId,
            input.documentId,
            newVersion,
            input.generation.toString(10),
            input.savedSeq.toString(10),
            digest,
            bytes.byteLength,
            key,
          ],
        );
        await client.query(
          `UPDATE collab_rooms
           SET current_version = $1, saved_seq = $2, source_digest = $3, updated_at = NOW()
           WHERE tenant_id = $4 AND document_id = $5`,
          [
            newVersion,
            input.savedSeq.toString(10),
            digest,
            input.tenantId,
            input.documentId,
          ],
        );
        await client.query(
          `INSERT INTO collab_versions
           (tenant_id, document_id, version_id, generation, saved_seq, digest, summary, parent_version_id)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
          [
            input.tenantId,
            input.documentId,
            newVersion,
            input.generation.toString(10),
            input.savedSeq.toString(10),
            digest,
            input.summary ?? null,
            currentVersion || null,
          ],
        );
        return { version: newVersion, savedSeq: input.savedSeq, digest };
      });
    },

    async loadSnapshot(input: StorageScope): Promise<SnapshotRecord | null> {
      throwIfAborted(input.signal);
      const client = await options.sql.connect();
      try {
        const roomRes = await client.query(
          `SELECT generation, current_snapshot_id FROM collab_rooms
           WHERE tenant_id = $1 AND document_id = $2`,
          [input.tenantId, input.documentId],
        );
        const room = roomRes.rows[0];
        if (
          !room ||
          pgToBigInt(room.generation, "generation") !== input.generation
        )
          return null;
        const snapshotId = pgToNullableString(room.current_snapshot_id);
        if (snapshotId === null) return null;
        const snapRes = await client.query(
          `SELECT * FROM collab_snapshots
           WHERE tenant_id = $1 AND document_id = $2 AND generation = $3 AND snapshot_id = $4`,
          [
            input.tenantId,
            input.documentId,
            input.generation.toString(10),
            snapshotId,
          ],
        );
        const snap = snapRes.rows[0];
        if (!snap)
          throw new CollaborationError(
            "storage-unavailable",
            `Missing snapshot ${snapshotId}`,
          );
        return {
          snapshotId,
          source: await makeS3Source(
            pgToString(snap.object_key, "object_key"),
            pgToString(snap.digest, "digest"),
            Number(pgToBigInt(snap.size, "size")),
          ),
          throughSeq: pgToBigInt(snap.through_seq, "through_seq"),
          baseVersion: pgToString(snap.base_version, "base_version"),
          previousSnapshotId: pgToNullableString(snap.previous_snapshot_id),
        };
      } finally {
        client.release();
      }
    },

    async saveSnapshot(input: SaveSnapshotInput): Promise<SavedSnapshotResult> {
      throwIfAborted(input.signal);
      const bytes = await readAllSource(input.source);
      const digest = input.source.digest;
      const key = objectKey(input.tenantId, "snapshots", digest);
      await putVerifiedObject(key, bytes, digest);
      const snapshotId = `snap-${input.throughSeq.toString(10)}-${randomUUID()}`;

      return withTx(async (client) => {
        const room = await lockRoomAndCheckFence(
          client,
          input.tenantId,
          input.documentId,
          input.generation,
          input.fence,
        );
        const currentSnapshotId = pgToNullableString(room.current_snapshot_id);
        if (currentSnapshotId !== input.expectedSnapshotId) {
          throw new CollaborationError(
            "conflict",
            `Snapshot conflict: expected ${String(input.expectedSnapshotId)}, current ${String(currentSnapshotId)}`,
          );
        }
        const currentCompacted = pgToBigInt(
          room.compacted_through,
          "compacted_through",
        );
        const nextCompacted =
          input.throughSeq > currentCompacted
            ? input.throughSeq
            : currentCompacted;
        await client.query(
          `INSERT INTO collab_snapshots
           (tenant_id, document_id, generation, snapshot_id, base_version, through_seq,
            digest, size, object_key, previous_snapshot_id)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)`,
          [
            input.tenantId,
            input.documentId,
            input.generation.toString(10),
            snapshotId,
            input.baseVersion,
            input.throughSeq.toString(10),
            digest,
            bytes.byteLength,
            key,
            currentSnapshotId,
          ],
        );
        await client.query(
          `UPDATE collab_rooms
           SET current_snapshot_id = $1, compacted_through = $2, updated_at = NOW()
           WHERE tenant_id = $3 AND document_id = $4`,
          [
            snapshotId,
            nextCompacted.toString(10),
            input.tenantId,
            input.documentId,
          ],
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

      // Stage objects in S3 BEFORE PG transaction so failed uploads never consume serverSeq.
      const staged: Array<{
        tx: AppendUpdatesInput["transactions"][number];
        key: string;
        size: number;
      }> = [];
      for (const tx of input.transactions) {
        const payloadDigest = computeSha256Hex(tx.payload);
        const key = objectKey(input.tenantId, "updates", payloadDigest);
        await putVerifiedObject(key, tx.payload, payloadDigest);
        staged.push({ tx, key, size: tx.payload.byteLength });
      }

      const receipts = await withTx(async (client) => {
        const room = await lockRoomAndCheckFence(
          client,
          input.tenantId,
          input.documentId,
          input.generation,
          input.fence,
        );
        const genStr = input.generation.toString(10);
        let existingCount = 0;
        const existingReceipts: UpdateReceipt[] = [];
        for (const item of staged) {
          const foundRes = await client.query(
            `SELECT tx_id, digest, server_seq, actor_id FROM collab_receipts
             WHERE tenant_id = $1 AND document_id = $2 AND generation = $3 AND tx_id = $4`,
            [input.tenantId, input.documentId, genStr, item.tx.txId],
          );
          const found = foundRes.rows[0];
          if (found) {
            const foundDigest = pgToString(found.digest, "digest");
            if (foundDigest !== item.tx.digest) {
              throw new CollaborationError(
                "conflict",
                `Transaction ${item.tx.txId} already committed with a different digest`,
                { txId: item.tx.txId, retryable: false },
              );
            }
            existingCount += 1;
            existingReceipts.push({
              txId: pgToString(found.tx_id, "tx_id"),
              digest: foundDigest,
              serverSeq: pgToBigInt(found.server_seq, "server_seq"),
              actorId: pgToString(found.actor_id, "actor_id"),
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
        const headSeq = pgToBigInt(room.head_seq, "head_seq");
        if (headSeq !== input.expectedHead) {
          throw new CollaborationError(
            "conflict",
            `Head sequence mismatch: expected ${input.expectedHead.toString(10)}, current ${headSeq.toString(10)}`,
            { retryable: true, recovery: "reload-updates" },
          );
        }

        let nextSeq = headSeq;
        const out: UpdateReceipt[] = [];
        const seen = new Set<string>();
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
            const assetRes = await client.query(
              `SELECT digest FROM collab_assets WHERE tenant_id = $1 AND digest = $2`,
              [input.tenantId, assetDigest],
            );
            if (!assetRes.rows[0]) {
              throw new CollaborationError(
                "missing-dependency",
                `Referenced asset ${assetDigest} does not exist`,
                { txId: item.tx.txId },
              );
            }
            await client.query(
              `INSERT INTO collab_asset_refs (tenant_id, document_id, generation, digest)
               VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING`,
              [input.tenantId, input.documentId, genStr, assetDigest],
            );
          }
          nextSeq += 1n;
          await client.query(
            `INSERT INTO collab_updates
             (tenant_id, document_id, generation, server_seq, tx_id, actor_id, replica_id,
              digest, size, object_key, asset_digests, metadata)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11::jsonb, $12::jsonb)`,
            [
              input.tenantId,
              input.documentId,
              genStr,
              nextSeq.toString(10),
              item.tx.txId,
              item.tx.actorId,
              item.tx.replicaId,
              item.tx.digest,
              item.size,
              item.key,
              JSON.stringify(assetDigests),
              item.tx.metadata !== undefined
                ? JSON.stringify(item.tx.metadata)
                : null,
            ],
          );
          await client.query(
            `INSERT INTO collab_receipts
             (tenant_id, document_id, generation, tx_id, digest, server_seq, actor_id)
             VALUES ($1, $2, $3, $4, $5, $6, $7)`,
            [
              input.tenantId,
              input.documentId,
              genStr,
              item.tx.txId,
              item.tx.digest,
              nextSeq.toString(10),
              item.tx.actorId,
            ],
          );
          out.push({
            txId: item.tx.txId,
            digest: item.tx.digest,
            serverSeq: nextSeq,
            actorId: item.tx.actorId,
          });
        }
        await client.query(
          `UPDATE collab_rooms SET head_seq = $1, updated_at = NOW()
           WHERE tenant_id = $2 AND document_id = $3`,
          [nextSeq.toString(10), input.tenantId, input.documentId],
        );
        return out;
      });

      const lastReceipt = receipts[receipts.length - 1];
      if (lastReceipt) {
        await publishHint({
          tenantId: input.tenantId,
          documentId: input.documentId,
          generation: input.generation,
          headSeq: lastReceipt.serverSeq,
        });
      }
      return receipts;
    },

    async loadUpdates(input: LoadUpdatesInput): Promise<LoadUpdatesResult> {
      throwIfAborted(input.signal);
      if (input.limit <= 0) {
        throw new CollaborationError(
          "unsupported",
          "loadUpdates limit must be positive",
        );
      }
      const client = await options.sql.connect();
      try {
        const roomRes = await client.query(
          `SELECT generation, head_seq, compacted_through FROM collab_rooms
           WHERE tenant_id = $1 AND document_id = $2`,
          [input.tenantId, input.documentId],
        );
        const room = roomRes.rows[0];
        if (
          !room ||
          pgToBigInt(room.generation, "generation") !== input.generation
        ) {
          return { entries: [], head: 0n, compactedThrough: 0n };
        }
        const head = pgToBigInt(room.head_seq, "head_seq");
        const compactedThrough = pgToBigInt(
          room.compacted_through,
          "compacted_through",
        );
        const rowsRes = await client.query(
          `SELECT * FROM collab_updates
           WHERE tenant_id = $1 AND document_id = $2 AND generation = $3
             AND server_seq > $4 AND server_seq <= $5
           ORDER BY server_seq ASC
           LIMIT $6`,
          [
            input.tenantId,
            input.documentId,
            input.generation.toString(10),
            input.after.toString(10),
            input.through.toString(10),
            input.limit,
          ],
        );
        if (rowsRes.rows.length === 0 && input.after < compactedThrough) {
          throw new CollaborationError(
            "missing-dependency",
            `Requested updates after ${input.after.toString(10)} were compacted through ${compactedThrough.toString(10)}`,
            { recovery: "load-snapshot" },
          );
        }
        const entries: StoredUpdateEntry[] = [];
        let expectedSeq = input.after + 1n;
        for (const row of rowsRes.rows) {
          const seq = pgToBigInt(row.server_seq, "server_seq");
          if (seq !== expectedSeq) {
            throw new CollaborationError(
              "storage-unavailable",
              `Update log gap detected: expected ${expectedSeq.toString(10)}, got ${seq.toString(10)}`,
            );
          }
          expectedSeq += 1n;
          const key = pgToString(row.object_key, "object_key");
          const obj = await options.objects.getObject({ key });
          if (!obj)
            throw new CollaborationError(
              "storage-unavailable",
              `Missing update object ${key}`,
            );
          verifySourceDigest(
            obj.body,
            key.slice(key.lastIndexOf("/") + 1),
            key,
          );
          const rawAssetDigests = pgToJsonValue(row.asset_digests);
          const assetDigests = Array.isArray(rawAssetDigests)
            ? rawAssetDigests.filter((d): d is string => typeof d === "string")
            : [];
          const rawMetadata =
            row.metadata !== null && row.metadata !== undefined
              ? pgToJsonValue(row.metadata)
              : null;
          const metadata =
            rawMetadata !== null &&
            typeof rawMetadata === "object" &&
            !Array.isArray(rawMetadata)
              ? (rawMetadata as Record<string, unknown>)
              : undefined;
          entries.push({
            serverSeq: seq,
            txId: pgToString(row.tx_id, "tx_id"),
            actorId: pgToString(row.actor_id, "actor_id"),
            replicaId: pgToString(row.replica_id, "replica_id"),
            digest: pgToString(row.digest, "digest"),
            payload: obj.body.slice(),
            assetDigests,
            ...(metadata !== undefined ? { metadata } : {}),
          });
        }
        return { entries, head, compactedThrough };
      } finally {
        client.release();
      }
    },

    async lookupReceipt(
      input: LookupReceiptInput,
    ): Promise<UpdateReceipt | null> {
      throwIfAborted(input.signal);
      const client = await options.sql.connect();
      try {
        const res = await client.query(
          `SELECT tx_id, digest, server_seq, actor_id FROM collab_receipts
           WHERE tenant_id = $1 AND document_id = $2 AND generation = $3 AND tx_id = $4`,
          [
            input.tenantId,
            input.documentId,
            input.generation.toString(10),
            input.txId,
          ],
        );
        const row = res.rows[0];
        if (!row) return null;
        return {
          txId: pgToString(row.tx_id, "tx_id"),
          digest: pgToString(row.digest, "digest"),
          serverSeq: pgToBigInt(row.server_seq, "server_seq"),
          actorId: pgToString(row.actor_id, "actor_id"),
        };
      } finally {
        client.release();
      }
    },

    async putAsset(input: PutAssetInput): Promise<AssetResult> {
      throwIfAborted(input.signal);
      assertValidDigest(input.digest);
      const bytes = await readAllSource(input.source);
      const key = objectKey(input.tenantId, "assets", input.digest);
      await putVerifiedObject(key, bytes, input.digest);
      await withTx(async (client) => {
        await client.query(
          `INSERT INTO collab_assets (tenant_id, digest, size, object_key)
           VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING`,
          [input.tenantId, input.digest, bytes.byteLength, key],
        );
        await client.query(
          `INSERT INTO collab_asset_refs (tenant_id, document_id, generation, digest)
           VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING`,
          [
            input.tenantId,
            input.documentId,
            input.generation.toString(10),
            input.digest,
          ],
        );
      });
      return { digest: input.digest, length: bytes.byteLength };
    },

    async loadAsset(input: LoadAssetInput): Promise<ImmutableSource> {
      throwIfAborted(input.signal);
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
      const client = await options.sql.connect();
      try {
        const res = await client.query(
          `SELECT a.object_key, a.size, a.digest
           FROM collab_assets a
           INNER JOIN collab_asset_refs r ON a.tenant_id = r.tenant_id AND a.digest = r.digest
           WHERE r.tenant_id = $1 AND r.document_id = $2 AND r.generation = $3 AND r.digest = $4`,
          [
            input.tenantId,
            input.documentId,
            input.generation.toString(10),
            input.digest,
          ],
        );
        const row = res.rows[0];
        if (!row) {
          throw new CollaborationError(
            "forbidden",
            `Asset ${input.digest} is not referenced in this generation`,
          );
        }
        return makeS3Source(
          pgToString(row.object_key, "object_key"),
          pgToString(row.digest, "digest"),
          Number(pgToBigInt(row.size, "size")),
        );
      } finally {
        client.release();
      }
    },

    async subscribeHighWatermark(scope, onHint): Promise<() => Promise<void>> {
      if (!options.pubsub) return async () => {};
      return options.pubsub.subscribe(
        hwmChannel(scope.tenantId, scope.documentId),
        (message) => {
          try {
            const parsed = JSON.parse(message) as {
              tenantId: string;
              documentId: string;
              generation: string;
              headSeq: string;
            };
            onHint({
              tenantId: parsed.tenantId,
              documentId: parsed.documentId,
              generation: BigInt(parsed.generation),
              headSeq: BigInt(parsed.headSeq),
            });
          } catch {
            // Ignore malformed pub/sub hint; durable log remains authoritative.
          }
        },
      );
    },

    async pollHighWatermark(scope: StorageScope): Promise<bigint> {
      throwIfAborted(scope.signal);
      const client = await options.sql.connect();
      try {
        const res = await client.query(
          `SELECT head_seq FROM collab_rooms
           WHERE tenant_id = $1 AND document_id = $2 AND generation = $3`,
          [scope.tenantId, scope.documentId, scope.generation.toString(10)],
        );
        const row = res.rows[0];
        return row ? pgToBigInt(row.head_seq, "head_seq") : 0n;
      } finally {
        client.release();
      }
    },
  };
}

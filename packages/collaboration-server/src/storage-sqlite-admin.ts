import { existsSync, readFileSync, statSync } from "node:fs";
import type { DatabaseSync } from "node:sqlite";
import { CollaborationError, computeSha256Hex } from "./protocol.js";
import {
  asBigInt,
  asNullableNumber,
  asNullableString,
  asNumber,
  asString,
  toBigIntString,
} from "./storage-sqlite-schema.js";
import type { SqlRow } from "./storage-sqlite-schema.js";
import { throwIfAborted } from "./storage-types.js";
import type {
  AcquireLeaseInput,
  BackupManifest,
  BackupManifestEntry,
  GetRoomMetaInput,
  LeaseRecord,
  ListVersionsInput,
  ListVersionsResult,
  RecordVersionInput,
  ReleaseLeaseInput,
  RenewLeaseInput,
  RoomMetaRecord,
  SetGenerationInput,
  SetGenerationResult,
  StorageScope,
  VersionRecord,
} from "./storage-types.js";

export interface SqliteAdminContext {
  readonly db: DatabaseSync;
  readonly dbPath: string;
  readonly now: () => number;
  readonly ensureOpen: () => void;
  readonly withTransaction: <T>(fn: () => T) => T;
  readonly readRoomRow: (
    tenantId: string,
    documentId: string,
  ) => SqlRow | undefined;
  readonly assertWritableFence: (
    tenantId: string,
    documentId: string,
    generation: bigint,
    fence: bigint,
  ) => SqlRow;
  readonly safeObjectPath: (objectKey: string) => string;
}

export function createSqliteAdminMethods(ctx: SqliteAdminContext) {
  const {
    db,
    dbPath,
    now,
    ensureOpen,
    withTransaction,
    readRoomRow,
    assertWritableFence,
    safeObjectPath,
  } = ctx;

  return {
    async acquireLease(input: AcquireLeaseInput): Promise<LeaseRecord> {
      throwIfAborted(input.signal);
      const currentMs = now();
      return withTransaction(() => {
        const room = readRoomRow(input.tenantId, input.documentId);
        if (!room) {
          const expiresAt = currentMs + input.ttlMs;
          db.prepare(
            `INSERT INTO rooms
             (tenant_id, document_id, generation, head_seq, saved_seq, current_version,
              current_snapshot_id, compacted_through, fence, lease_owner, lease_expires_at,
              format, model_version, source_digest, updated_at)
             VALUES (?, ?, '1', '0', '0', '', NULL, '0', '1', ?, ?, NULL, NULL, NULL, ?)`,
          ).run(
            input.tenantId,
            input.documentId,
            input.ownerId,
            expiresAt,
            currentMs,
          );
          return {
            ownerId: input.ownerId,
            fence: 1n,
            expiresAtMs: expiresAt,
            generation: 1n,
          };
        }

        const owner = asNullableString(room.lease_owner);
        const expires = asNullableNumber(room.lease_expires_at);
        if (
          owner !== null &&
          owner !== input.ownerId &&
          expires !== null &&
          expires > currentMs
        ) {
          throw new CollaborationError(
            "conflict",
            `Room lease held by another owner until ${expires}`,
            { retryable: true },
          );
        }
        let fence = asBigInt(room.fence, "fence");
        if (owner !== input.ownerId || (expires ?? 0) <= currentMs) {
          fence += 1n;
        }
        const expiresAt = currentMs + input.ttlMs;
        db.prepare(
          `UPDATE rooms SET fence = ?, lease_owner = ?, lease_expires_at = ?, updated_at = ?
           WHERE tenant_id = ? AND document_id = ?`,
        ).run(
          toBigIntString(fence),
          input.ownerId,
          expiresAt,
          currentMs,
          input.tenantId,
          input.documentId,
        );
        return {
          ownerId: input.ownerId,
          fence,
          expiresAtMs: expiresAt,
          generation: asBigInt(room.generation, "generation"),
        };
      });
    },

    async renewLease(input: RenewLeaseInput): Promise<LeaseRecord> {
      throwIfAborted(input.signal);
      const currentMs = now();
      return withTransaction(() => {
        const room = readRoomRow(input.tenantId, input.documentId);
        if (
          !room ||
          asNullableString(room.lease_owner) !== input.ownerId ||
          asBigInt(room.fence, "fence") !== input.fence
        ) {
          throw new CollaborationError(
            "conflict",
            "Cannot renew unowned or fenced lease",
          );
        }
        const expires = asNullableNumber(room.lease_expires_at);
        if (expires !== null && expires <= currentMs) {
          throw new CollaborationError("conflict", "Lease already expired", {
            retryable: true,
          });
        }
        const nextExpires = currentMs + input.ttlMs;
        db.prepare(
          `UPDATE rooms SET lease_expires_at = ?, updated_at = ?
           WHERE tenant_id = ? AND document_id = ?`,
        ).run(nextExpires, currentMs, input.tenantId, input.documentId);
        return {
          ownerId: input.ownerId,
          fence: input.fence,
          expiresAtMs: nextExpires,
          generation: asBigInt(room.generation, "generation"),
        };
      });
    },

    async releaseLease(input: ReleaseLeaseInput): Promise<void> {
      throwIfAborted(input.signal);
      withTransaction(() => {
        db.prepare(
          `UPDATE rooms SET lease_owner = NULL, lease_expires_at = NULL, updated_at = ?
           WHERE tenant_id = ? AND document_id = ? AND lease_owner = ? AND fence = ?`,
        ).run(
          now(),
          input.tenantId,
          input.documentId,
          input.ownerId,
          toBigIntString(input.fence),
        );
      });
    },

    async listVersions(input: ListVersionsInput): Promise<ListVersionsResult> {
      throwIfAborted(input.signal);
      ensureOpen();
      const limit = Math.max(1, Math.min(input.limit ?? 50, 200));
      const offset =
        input.cursor !== undefined ? Number.parseInt(input.cursor, 10) : 0;
      const safeOffset = Number.isInteger(offset) && offset >= 0 ? offset : 0;
      const rows = db
        .prepare(
          `SELECT * FROM versions
           WHERE tenant_id = ? AND document_id = ?
           ORDER BY created_at DESC, rowid DESC
           LIMIT ? OFFSET ?`,
        )
        .all(input.tenantId, input.documentId, limit + 1, safeOffset);

      const hasMore = rows.length > limit;
      const page = hasMore ? rows.slice(0, limit) : rows;
      const result: VersionRecord[] = page.map((row) => {
        const summary = asNullableString(row.summary);
        const parentVersionId = asNullableString(row.parent_version_id);
        return {
          versionId: asString(row.version_id, "version_id"),
          generation: asBigInt(row.generation, "generation"),
          savedSeq: asBigInt(row.saved_seq, "saved_seq"),
          digest: asString(row.digest, "digest"),
          createdAtMs: asNumber(row.created_at, "created_at"),
          ...(summary !== null ? { summary } : {}),
          parentVersionId,
        };
      });
      return {
        versions: result,
        nextCursor: hasMore ? String(safeOffset + limit) : null,
      };
    },

    async recordVersion(input: RecordVersionInput): Promise<void> {
      throwIfAborted(input.signal);
      withTransaction(() => {
        const room = readRoomRow(input.tenantId, input.documentId);
        if (!room || asBigInt(room.fence, "fence") !== input.fence) {
          throw new CollaborationError(
            "conflict",
            "Stale fence token recording version",
          );
        }
        db.prepare(
          `INSERT OR IGNORE INTO versions
           (tenant_id, document_id, version_id, generation, saved_seq, digest, summary, parent_version_id, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        ).run(
          input.tenantId,
          input.documentId,
          input.version.versionId,
          toBigIntString(input.version.generation),
          toBigIntString(input.version.savedSeq),
          input.version.digest,
          input.version.summary ?? null,
          input.version.parentVersionId ?? null,
          input.version.createdAtMs,
        );
      });
    },

    async getRoomMeta(input: GetRoomMetaInput): Promise<RoomMetaRecord | null> {
      throwIfAborted(input.signal);
      ensureOpen();
      const row = readRoomRow(input.tenantId, input.documentId);
      if (!row) {
        return null;
      }
      const format = asNullableString(row.format);
      const modelVersion = asNullableString(row.model_version);
      const sourceDigest = asNullableString(row.source_digest);
      return {
        tenantId: asString(row.tenant_id, "tenant_id"),
        documentId: asString(row.document_id, "document_id"),
        generation: asBigInt(row.generation, "generation"),
        headSeq: asBigInt(row.head_seq, "head_seq"),
        savedSeq: asBigInt(row.saved_seq, "saved_seq"),
        currentVersion: asString(row.current_version, "current_version"),
        currentSnapshotId: asNullableString(row.current_snapshot_id),
        compactedThrough: asBigInt(row.compacted_through, "compacted_through"),
        fence: asBigInt(row.fence, "fence"),
        leaseOwner: asNullableString(row.lease_owner),
        leaseExpiresAtMs: asNullableNumber(row.lease_expires_at),
        ...(format !== null ? { format } : {}),
        ...(modelVersion !== null ? { modelVersion } : {}),
        ...(sourceDigest !== null ? { sourceDigest } : {}),
      };
    },

    async setGeneration(
      input: SetGenerationInput,
    ): Promise<SetGenerationResult> {
      throwIfAborted(input.signal);
      return withTransaction(() => {
        const prev = db
          .prepare(
            `SELECT result_json FROM restore_requests
             WHERE tenant_id = ? AND document_id = ? AND request_id = ?`,
          )
          .get(input.tenantId, input.documentId, input.requestId) as
          SqlRow | undefined;
        if (prev) {
          const parsed = JSON.parse(
            asString(prev.result_json, "result_json"),
          ) as {
            generation: string;
            versionId: string;
            headSeq: string;
          };
          return {
            generation: BigInt(parsed.generation),
            versionId: parsed.versionId,
            headSeq: BigInt(parsed.headSeq),
            alreadyApplied: true,
          };
        }

        assertWritableFence(
          input.tenantId,
          input.documentId,
          input.expectedGeneration,
          input.fence,
        );
        if (input.newGeneration <= input.expectedGeneration) {
          throw new CollaborationError(
            "conflict",
            "New generation must be strictly greater than expected generation",
          );
        }

        const ts = now();
        db.prepare(
          `UPDATE rooms
           SET generation = ?, current_version = ?, source_digest = ?,
               head_seq = '0', saved_seq = '0', compacted_through = '0',
               current_snapshot_id = NULL, updated_at = ?
           WHERE tenant_id = ? AND document_id = ?`,
        ).run(
          toBigIntString(input.newGeneration),
          input.versionId,
          input.sourceDigest,
          ts,
          input.tenantId,
          input.documentId,
        );

        const resultJson = JSON.stringify({
          generation: toBigIntString(input.newGeneration),
          versionId: input.versionId,
          headSeq: "0",
        });
        db.prepare(
          `INSERT INTO restore_requests (tenant_id, document_id, request_id, result_json, created_at)
           VALUES (?, ?, ?, ?, ?)`,
        ).run(
          input.tenantId,
          input.documentId,
          input.requestId,
          resultJson,
          ts,
        );

        return {
          generation: input.newGeneration,
          versionId: input.versionId,
          headSeq: 0n,
          alreadyApplied: false,
        };
      });
    },

    async exportBackupManifest(): Promise<BackupManifest> {
      ensureOpen();
      const entries: BackupManifestEntry[] = [];
      const addRows = (
        sql: string,
        kind: BackupManifestEntry["kind"],
      ): void => {
        const rows = db.prepare(sql).all();
        for (const row of rows) {
          entries.push({
            key: asString(row.object_key, "object_key"),
            digest: asString(row.digest, "digest"),
            size: asNumber(row.size, "size"),
            kind,
          });
        }
      };
      addRows(
        `SELECT DISTINCT object_key, digest, size FROM documents`,
        "document",
      );
      addRows(
        `SELECT DISTINCT object_key, digest, size FROM snapshots`,
        "snapshot",
      );
      addRows(
        `SELECT DISTINCT object_key, digest, size FROM updates`,
        "update",
      );
      addRows(`SELECT DISTINCT object_key, digest, size FROM assets`, "asset");

      const dbDigest = existsSync(dbPath)
        ? computeSha256Hex(readFileSync(dbPath))
        : undefined;
      return {
        createdAtMs: now(),
        ...(dbDigest !== undefined ? { databaseDigest: dbDigest } : {}),
        entries,
      };
    },

    async verifyIntegrity(
      scope?: StorageScope,
    ): Promise<{ ok: boolean; errors: readonly string[] }> {
      ensureOpen();
      const errors: string[] = [];
      const checkFile = (
        objectKey: string,
        expectedDigest: string,
        expectedSize: number,
      ): void => {
        const p = safeObjectPath(objectKey);
        if (!existsSync(p)) {
          errors.push(`Missing object file: ${objectKey}`);
          return;
        }
        const st = statSync(p);
        if (st.size !== expectedSize) {
          errors.push(
            `Size mismatch for ${objectKey}: expected ${expectedSize}, got ${st.size}`,
          );
          return;
        }
        const actual = computeSha256Hex(readFileSync(p));
        if (actual !== expectedDigest) {
          errors.push(`Digest mismatch for ${objectKey}`);
        }
      };

      const checkRows = (
        sql: string,
        params: readonly (string | bigint)[],
      ): void => {
        const rows = db.prepare(sql).all(...params);
        for (const row of rows) {
          checkFile(
            asString(row.object_key, "object_key"),
            asString(row.digest, "digest"),
            asNumber(row.size, "size"),
          );
        }
      };

      if (scope) {
        const genStr = toBigIntString(scope.generation);
        checkRows(
          `SELECT object_key, digest, size FROM snapshots WHERE tenant_id = ? AND document_id = ? AND generation = ?`,
          [scope.tenantId, scope.documentId, genStr],
        );
        const updateRows = db
          .prepare(
            `SELECT server_seq, object_key, size FROM updates
             WHERE tenant_id = ? AND document_id = ? AND generation = ?
             ORDER BY server_seq ASC`,
          )
          .all(scope.tenantId, scope.documentId, genStr);
        let prevSeq: bigint | null = null;
        for (const row of updateRows) {
          const seq = asBigInt(row.server_seq, "server_seq");
          if (prevSeq !== null && seq !== prevSeq + 1n) {
            errors.push(
              `Sequence gap between ${prevSeq.toString(10)} and ${seq.toString(10)}`,
            );
          }
          prevSeq = seq;
          const objectKey = asString(row.object_key, "object_key");
          const keyDigest = objectKey.slice(objectKey.lastIndexOf("/") + 1);
          checkFile(objectKey, keyDigest, asNumber(row.size, "size"));
        }
      } else {
        checkRows(
          `SELECT DISTINCT object_key, digest, size FROM documents`,
          [],
        );
        checkRows(
          `SELECT DISTINCT object_key, digest, size FROM snapshots`,
          [],
        );
        checkRows(`SELECT DISTINCT object_key, digest, size FROM assets`, []);
      }

      return { ok: errors.length === 0, errors };
    },
  };
}

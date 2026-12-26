import { CollaborationError } from "./protocol.js";
import {
  pgToBigInt,
  pgToJsonValue,
  pgToNullableString,
  pgToString,
  pgToTimestampMs,
} from "./storage-postgres-schema.js";
import type { PgClient, PgPool } from "./storage-postgres-schema.js";
import { throwIfAborted } from "./storage-types.js";
import type {
  AcquireLeaseInput,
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
  VersionRecord,
} from "./storage-types.js";

export interface PgAdminContext {
  readonly sql: PgPool;
  readonly withTx: <T>(fn: (client: PgClient) => Promise<T>) => Promise<T>;
  readonly lockRoomAndCheckFence: (
    client: PgClient,
    tenantId: string,
    documentId: string,
    generation: bigint,
    fence: bigint,
  ) => Promise<Record<string, unknown>>;
}

export function createPostgresAdminMethods(ctx: PgAdminContext) {
  const { sql, withTx, lockRoomAndCheckFence } = ctx;

  return {
    async acquireLease(input: AcquireLeaseInput): Promise<LeaseRecord> {
      throwIfAborted(input.signal);
      return withTx(async (client) => {
        const res = await client.query(
          `SELECT *, (lease_expires_at IS NOT NULL AND lease_expires_at > NOW()) AS lease_active
           FROM collab_rooms
           WHERE tenant_id = $1 AND document_id = $2
           FOR UPDATE`,
          [input.tenantId, input.documentId],
        );
        const row = res.rows[0];
        if (!row) {
          const inserted = await client.query(
            `INSERT INTO collab_rooms
             (tenant_id, document_id, generation, head_seq, saved_seq, current_version,
              compacted_through, fence, lease_owner, lease_expires_at)
             VALUES ($1, $2, 1, 0, 0, '', 0, 1, $3, NOW() + ($4 || ' milliseconds')::interval)
             RETURNING fence, generation, lease_expires_at`,
            [
              input.tenantId,
              input.documentId,
              input.ownerId,
              String(input.ttlMs),
            ],
          );
          const created = inserted.rows[0];
          return {
            ownerId: input.ownerId,
            fence: pgToBigInt(created?.fence ?? 1, "fence"),
            generation: pgToBigInt(created?.generation ?? 1, "generation"),
            expiresAtMs: pgToTimestampMs(
              created?.lease_expires_at ?? Date.now() + input.ttlMs,
            ),
          };
        }
        const owner = pgToNullableString(row.lease_owner);
        if (
          owner !== null &&
          owner !== input.ownerId &&
          row.lease_active === true
        ) {
          throw new CollaborationError(
            "conflict",
            "Room lease held by another owner",
            {
              retryable: true,
            },
          );
        }
        const currentFence = pgToBigInt(row.fence, "fence");
        const nextFence =
          owner !== input.ownerId || row.lease_active !== true
            ? currentFence + 1n
            : currentFence;
        const updated = await client.query(
          `UPDATE collab_rooms
           SET fence = $1, lease_owner = $2,
               lease_expires_at = NOW() + ($3 || ' milliseconds')::interval,
               updated_at = NOW()
           WHERE tenant_id = $4 AND document_id = $5
           RETURNING fence, generation, lease_expires_at`,
          [
            nextFence.toString(10),
            input.ownerId,
            String(input.ttlMs),
            input.tenantId,
            input.documentId,
          ],
        );
        const u = updated.rows[0];
        return {
          ownerId: input.ownerId,
          fence: pgToBigInt(u?.fence ?? nextFence, "fence"),
          generation: pgToBigInt(u?.generation ?? row.generation, "generation"),
          expiresAtMs: pgToTimestampMs(
            u?.lease_expires_at ?? Date.now() + input.ttlMs,
          ),
        };
      });
    },

    async renewLease(input: RenewLeaseInput): Promise<LeaseRecord> {
      throwIfAborted(input.signal);
      return withTx(async (client) => {
        const res = await client.query(
          `UPDATE collab_rooms
           SET lease_expires_at = NOW() + ($1 || ' milliseconds')::interval, updated_at = NOW()
           WHERE tenant_id = $2 AND document_id = $3 AND lease_owner = $4 AND fence = $5
             AND (lease_expires_at IS NULL OR lease_expires_at > NOW())
           RETURNING fence, generation, lease_expires_at`,
          [
            String(input.ttlMs),
            input.tenantId,
            input.documentId,
            input.ownerId,
            input.fence.toString(10),
          ],
        );
        const row = res.rows[0];
        if (!row) {
          throw new CollaborationError(
            "conflict",
            "Cannot renew expired, unowned, or fenced lease",
          );
        }
        return {
          ownerId: input.ownerId,
          fence: pgToBigInt(row.fence, "fence"),
          generation: pgToBigInt(row.generation, "generation"),
          expiresAtMs: pgToTimestampMs(row.lease_expires_at),
        };
      });
    },

    async releaseLease(input: ReleaseLeaseInput): Promise<void> {
      throwIfAborted(input.signal);
      await withTx(async (client) => {
        await client.query(
          `UPDATE collab_rooms
           SET lease_owner = NULL, lease_expires_at = NULL, updated_at = NOW()
           WHERE tenant_id = $1 AND document_id = $2 AND lease_owner = $3 AND fence = $4`,
          [
            input.tenantId,
            input.documentId,
            input.ownerId,
            input.fence.toString(10),
          ],
        );
      });
    },

    async listVersions(input: ListVersionsInput): Promise<ListVersionsResult> {
      throwIfAborted(input.signal);
      const limit = Math.max(1, Math.min(input.limit ?? 50, 200));
      const offset =
        input.cursor !== undefined ? Number.parseInt(input.cursor, 10) : 0;
      const safeOffset = Number.isInteger(offset) && offset >= 0 ? offset : 0;
      const client = await sql.connect();
      try {
        const res = await client.query(
          `SELECT * FROM collab_versions
           WHERE tenant_id = $1 AND document_id = $2
           ORDER BY created_at DESC, version_id DESC
           LIMIT $3 OFFSET $4`,
          [input.tenantId, input.documentId, limit + 1, safeOffset],
        );
        const hasMore = res.rows.length > limit;
        const page = hasMore ? res.rows.slice(0, limit) : res.rows;
        const versions: VersionRecord[] = page.map((row) => {
          const summary = pgToNullableString(row.summary);
          return {
            versionId: pgToString(row.version_id, "version_id"),
            generation: pgToBigInt(row.generation, "generation"),
            savedSeq: pgToBigInt(row.saved_seq, "saved_seq"),
            digest: pgToString(row.digest, "digest"),
            createdAtMs: pgToTimestampMs(row.created_at),
            ...(summary !== null ? { summary } : {}),
            parentVersionId: pgToNullableString(row.parent_version_id),
          };
        });
        return {
          versions,
          nextCursor: hasMore ? String(safeOffset + limit) : null,
        };
      } finally {
        client.release();
      }
    },

    async recordVersion(input: RecordVersionInput): Promise<void> {
      throwIfAborted(input.signal);
      await withTx(async (client) => {
        const roomRes = await client.query(
          `SELECT fence FROM collab_rooms WHERE tenant_id = $1 AND document_id = $2 FOR UPDATE`,
          [input.tenantId, input.documentId],
        );
        const room = roomRes.rows[0];
        if (!room || pgToBigInt(room.fence, "fence") !== input.fence) {
          throw new CollaborationError(
            "conflict",
            "Stale fence token recording version",
          );
        }
        await client.query(
          `INSERT INTO collab_versions
           (tenant_id, document_id, version_id, generation, saved_seq, digest, summary, parent_version_id)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8) ON CONFLICT DO NOTHING`,
          [
            input.tenantId,
            input.documentId,
            input.version.versionId,
            input.version.generation.toString(10),
            input.version.savedSeq.toString(10),
            input.version.digest,
            input.version.summary ?? null,
            input.version.parentVersionId ?? null,
          ],
        );
      });
    },

    async getRoomMeta(input: GetRoomMetaInput): Promise<RoomMetaRecord | null> {
      throwIfAborted(input.signal);
      const client = await sql.connect();
      try {
        const res = await client.query(
          `SELECT * FROM collab_rooms WHERE tenant_id = $1 AND document_id = $2`,
          [input.tenantId, input.documentId],
        );
        const row = res.rows[0];
        if (!row) return null;
        const format = pgToNullableString(row.format);
        const modelVersion = pgToNullableString(row.model_version);
        const sourceDigest = pgToNullableString(row.source_digest);
        return {
          tenantId: pgToString(row.tenant_id, "tenant_id"),
          documentId: pgToString(row.document_id, "document_id"),
          generation: pgToBigInt(row.generation, "generation"),
          headSeq: pgToBigInt(row.head_seq, "head_seq"),
          savedSeq: pgToBigInt(row.saved_seq, "saved_seq"),
          currentVersion: pgToString(row.current_version, "current_version"),
          currentSnapshotId: pgToNullableString(row.current_snapshot_id),
          compactedThrough: pgToBigInt(
            row.compacted_through,
            "compacted_through",
          ),
          fence: pgToBigInt(row.fence, "fence"),
          leaseOwner: pgToNullableString(row.lease_owner),
          leaseExpiresAtMs:
            row.lease_expires_at === null || row.lease_expires_at === undefined
              ? null
              : pgToTimestampMs(row.lease_expires_at),
          ...(format !== null ? { format } : {}),
          ...(modelVersion !== null ? { modelVersion } : {}),
          ...(sourceDigest !== null ? { sourceDigest } : {}),
        };
      } finally {
        client.release();
      }
    },

    async setGeneration(
      input: SetGenerationInput,
    ): Promise<SetGenerationResult> {
      throwIfAborted(input.signal);
      return withTx(async (client) => {
        const prevRes = await client.query(
          `SELECT result_json FROM collab_restore_requests
           WHERE tenant_id = $1 AND document_id = $2 AND request_id = $3`,
          [input.tenantId, input.documentId, input.requestId],
        );
        const prev = prevRes.rows[0];
        const prevJson = prev ? pgToJsonValue(prev.result_json) : null;
        if (typeof prevJson === "object" && prevJson !== null) {
          const parsed = prevJson as {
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

        await lockRoomAndCheckFence(
          client,
          input.tenantId,
          input.documentId,
          input.expectedGeneration,
          input.fence,
        );
        if (input.newGeneration <= input.expectedGeneration) {
          throw new CollaborationError(
            "conflict",
            "New generation must exceed expected generation",
          );
        }
        await client.query(
          `UPDATE collab_rooms
           SET generation = $1, current_version = $2, source_digest = $3,
               head_seq = 0, saved_seq = 0, compacted_through = 0,
               current_snapshot_id = NULL, updated_at = NOW()
           WHERE tenant_id = $4 AND document_id = $5`,
          [
            input.newGeneration.toString(10),
            input.versionId,
            input.sourceDigest,
            input.tenantId,
            input.documentId,
          ],
        );
        await client.query(
          `INSERT INTO collab_restore_requests (tenant_id, document_id, request_id, result_json)
           VALUES ($1, $2, $3, $4::jsonb)`,
          [
            input.tenantId,
            input.documentId,
            input.requestId,
            JSON.stringify({
              generation: input.newGeneration.toString(10),
              versionId: input.versionId,
              headSeq: "0",
            }),
          ],
        );
        return {
          generation: input.newGeneration,
          versionId: input.versionId,
          headSeq: 0n,
          alreadyApplied: false,
        };
      });
    },
  };
}

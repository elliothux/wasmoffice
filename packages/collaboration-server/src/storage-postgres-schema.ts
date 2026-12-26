import { CollaborationError } from "./protocol.js";
import type { StorageAdapter, StorageScope } from "./storage-types.js";

export interface PgQueryResult<Row> {
  readonly rows: readonly Row[];
  readonly rowCount: number;
}

export interface PgClient {
  query(
    sql: string,
    params?: readonly unknown[],
  ): Promise<PgQueryResult<Record<string, unknown>>>;
  release(): void;
}

export interface PgPool {
  connect(): Promise<PgClient>;
}

export interface S3PutIfAbsentInput {
  readonly key: string;
  readonly body: Uint8Array;
  readonly digest: string;
  readonly contentType?: string | undefined;
}

export interface S3PutIfAbsentResult {
  readonly created: boolean;
  readonly etag?: string | undefined;
}

export interface S3ObjectStore {
  /** Conditional write enforcing S3 If-None-Match: "*" semantics. */
  putObjectIfAbsent(input: S3PutIfAbsentInput): Promise<S3PutIfAbsentResult>;
  getObject(input: { readonly key: string }): Promise<{
    readonly body: Uint8Array;
    readonly digest?: string | undefined;
  } | null>;
  getObjectRange(input: {
    readonly key: string;
    readonly start: number;
    readonly end: number;
  }): Promise<Uint8Array | null>;
  headObject(input: { readonly key: string }): Promise<{
    readonly size: number;
    readonly digest?: string | undefined;
  } | null>;
}

export interface PubSubClient {
  publish(channel: string, message: string): Promise<void>;
  subscribe(
    channel: string,
    onMessage: (message: string) => void,
  ): Promise<() => Promise<void>>;
}

export interface HighWatermarkHint {
  readonly tenantId: string;
  readonly documentId: string;
  readonly generation: bigint;
  readonly headSeq: bigint;
}

export interface PostgresS3StorageOptions {
  readonly sql: PgPool;
  readonly objects: S3ObjectStore;
  readonly pubsub?: PubSubClient | undefined;
  readonly keyPrefix?: string | undefined;
  readonly channelPrefix?: string | undefined;
}

export interface PostgresS3StorageAdapter extends StorageAdapter {
  subscribeHighWatermark(
    scope: Pick<StorageScope, "tenantId" | "documentId">,
    onHint: (hint: HighWatermarkHint) => void,
  ): Promise<() => Promise<void>>;
  pollHighWatermark(scope: StorageScope): Promise<bigint>;
}

export const POSTGRES_SCHEMA_SQL = `
CREATE TABLE IF NOT EXISTS collab_rooms (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  generation NUMERIC(20,0) NOT NULL DEFAULT 1,
  head_seq NUMERIC(20,0) NOT NULL DEFAULT 0,
  saved_seq NUMERIC(20,0) NOT NULL DEFAULT 0,
  current_version TEXT NOT NULL DEFAULT '',
  current_snapshot_id TEXT,
  compacted_through NUMERIC(20,0) NOT NULL DEFAULT 0,
  fence NUMERIC(20,0) NOT NULL DEFAULT 0,
  lease_owner TEXT,
  lease_expires_at TIMESTAMPTZ,
  format TEXT,
  model_version TEXT,
  source_digest TEXT,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (tenant_id, document_id)
);

CREATE TABLE IF NOT EXISTS collab_documents (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  version TEXT NOT NULL,
  generation NUMERIC(20,0) NOT NULL,
  saved_seq NUMERIC(20,0) NOT NULL,
  digest TEXT NOT NULL,
  size BIGINT NOT NULL,
  object_key TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (tenant_id, document_id, version)
);

CREATE TABLE IF NOT EXISTS collab_snapshots (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  generation NUMERIC(20,0) NOT NULL,
  snapshot_id TEXT NOT NULL,
  base_version TEXT NOT NULL,
  through_seq NUMERIC(20,0) NOT NULL,
  digest TEXT NOT NULL,
  size BIGINT NOT NULL,
  object_key TEXT NOT NULL,
  previous_snapshot_id TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (tenant_id, document_id, generation, snapshot_id)
);

CREATE TABLE IF NOT EXISTS collab_updates (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  generation NUMERIC(20,0) NOT NULL,
  server_seq NUMERIC(20,0) NOT NULL,
  tx_id TEXT NOT NULL,
  actor_id TEXT NOT NULL,
  replica_id TEXT NOT NULL,
  digest TEXT NOT NULL,
  size BIGINT NOT NULL,
  object_key TEXT NOT NULL,
  asset_digests JSONB NOT NULL DEFAULT '[]'::jsonb,
  metadata JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (tenant_id, document_id, generation, server_seq),
  UNIQUE (tenant_id, document_id, generation, tx_id)
);

CREATE TABLE IF NOT EXISTS collab_receipts (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  generation NUMERIC(20,0) NOT NULL,
  tx_id TEXT NOT NULL,
  digest TEXT NOT NULL,
  server_seq NUMERIC(20,0) NOT NULL,
  actor_id TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (tenant_id, document_id, generation, tx_id)
);

CREATE TABLE IF NOT EXISTS collab_assets (
  tenant_id TEXT NOT NULL,
  digest TEXT NOT NULL,
  size BIGINT NOT NULL,
  object_key TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (tenant_id, digest)
);

CREATE TABLE IF NOT EXISTS collab_asset_refs (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  generation NUMERIC(20,0) NOT NULL,
  digest TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (tenant_id, document_id, generation, digest)
);

CREATE TABLE IF NOT EXISTS collab_versions (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  version_id TEXT NOT NULL,
  generation NUMERIC(20,0) NOT NULL,
  saved_seq NUMERIC(20,0) NOT NULL,
  digest TEXT NOT NULL,
  summary TEXT,
  parent_version_id TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (tenant_id, document_id, version_id)
);

CREATE TABLE IF NOT EXISTS collab_restore_requests (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  request_id TEXT NOT NULL,
  result_json JSONB NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (tenant_id, document_id, request_id)
);
`;

export function pgToBigInt(value: unknown, field: string): bigint {
  if (typeof value === "bigint") return value;
  if (typeof value === "number" && Number.isSafeInteger(value))
    return BigInt(value);
  if (typeof value === "string" && /^-?[0-9]+$/.test(value))
    return BigInt(value);
  throw new CollaborationError(
    "storage-unavailable",
    `Invalid integer for ${field}`,
  );
}

export function pgToString(value: unknown, field: string): string {
  if (typeof value === "string") return value;
  throw new CollaborationError(
    "storage-unavailable",
    `Invalid string for ${field}`,
  );
}

export function pgToNullableString(value: unknown): string | null {
  if (value === null || value === undefined) return null;
  if (typeof value === "string") return value;
  throw new CollaborationError(
    "storage-unavailable",
    "Invalid nullable string",
  );
}

export function pgToTimestampMs(value: unknown): number {
  if (value instanceof Date) return value.getTime();
  if (typeof value === "number") return value;
  if (typeof value === "string") {
    const parsed = Date.parse(value);
    if (Number.isFinite(parsed)) return parsed;
  }
  throw new CollaborationError(
    "storage-unavailable",
    "Invalid timestamp value",
  );
}

export function pgToJsonValue(value: unknown): unknown {
  if (typeof value === "string") {
    try {
      return JSON.parse(value);
    } catch {
      throw new CollaborationError(
        "storage-unavailable",
        "Invalid JSONB string returned from PostgreSQL",
      );
    }
  }
  return value;
}

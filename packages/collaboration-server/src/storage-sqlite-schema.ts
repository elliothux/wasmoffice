import type { SQLOutputValue } from "node:sqlite";
import { CollaborationError } from "./protocol.js";
import type {
  BackupManifest,
  DocumentRecord,
  StorageAdapter,
  StorageScope,
} from "./storage-types.js";

export type SqliteSynchronousMode = "FULL" | "NORMAL" | "EXTRA" | "OFF";

export interface SqliteStorageOptions {
  readonly path: string;
  readonly objectsDir: string;
  readonly synchronous?: SqliteSynchronousMode | undefined;
  readonly busyTimeoutMs?: number | undefined;
  readonly now?: (() => number) | undefined;
}

export interface SqliteStorageAdapter extends StorageAdapter {
  seedDocument(input: {
    tenantId: string;
    documentId: string;
    generation?: bigint;
    version: string;
    bytes: Uint8Array;
    savedSeq?: bigint;
    format?: string;
    modelVersion?: string;
  }): Promise<DocumentRecord>;
  exportBackupManifest(): Promise<BackupManifest>;
  verifyIntegrity(
    scope?: StorageScope,
  ): Promise<{ ok: boolean; errors: readonly string[] }>;
  close(): Promise<void>;
}

export type SqlRow = Record<string, SQLOutputValue>;

export function asString(
  value: SQLOutputValue | undefined,
  field: string,
): string {
  if (typeof value === "string") {
    return value;
  }
  throw new CollaborationError(
    "storage-unavailable",
    `Expected string for column ${field}`,
  );
}

export function asNullableString(
  value: SQLOutputValue | undefined,
): string | null {
  if (value === null || value === undefined) {
    return null;
  }
  if (typeof value === "string") {
    return value;
  }
  throw new CollaborationError(
    "storage-unavailable",
    "Expected nullable string column",
  );
}

export function asBigInt(
  value: SQLOutputValue | undefined,
  field: string,
): bigint {
  if (typeof value === "bigint") {
    return value;
  }
  if (typeof value === "number" && Number.isSafeInteger(value)) {
    return BigInt(value);
  }
  if (typeof value === "string" && /^-?[0-9]+$/.test(value)) {
    return BigInt(value);
  }
  throw new CollaborationError(
    "storage-unavailable",
    `Expected integer for column ${field}`,
  );
}

export function asNumber(
  value: SQLOutputValue | undefined,
  field: string,
): number {
  if (typeof value === "bigint") {
    return Number(value);
  }
  if (typeof value === "number" && Number.isFinite(value)) {
    return value;
  }
  if (typeof value === "string" && /^-?[0-9]+$/.test(value)) {
    return Number(value);
  }
  throw new CollaborationError(
    "storage-unavailable",
    `Expected number for column ${field}`,
  );
}

export function asNullableNumber(
  value: SQLOutputValue | undefined,
): number | null {
  if (value === null || value === undefined) {
    return null;
  }
  return asNumber(value, "nullable-number");
}

export function toBigIntString(value: bigint): string {
  return value.toString(10);
}

export const VALID_SYNC_MODES = new Set<SqliteSynchronousMode>([
  "FULL",
  "NORMAL",
  "EXTRA",
  "OFF",
]);

export const SQLITE_SCHEMA_SQL = `
CREATE TABLE IF NOT EXISTS rooms (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  generation TEXT NOT NULL,
  head_seq TEXT NOT NULL,
  saved_seq TEXT NOT NULL,
  current_version TEXT NOT NULL,
  current_snapshot_id TEXT,
  compacted_through TEXT NOT NULL,
  fence TEXT NOT NULL,
  lease_owner TEXT,
  lease_expires_at INTEGER,
  format TEXT,
  model_version TEXT,
  source_digest TEXT,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (tenant_id, document_id)
);

CREATE TABLE IF NOT EXISTS documents (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  version TEXT NOT NULL,
  generation TEXT NOT NULL,
  saved_seq TEXT NOT NULL,
  digest TEXT NOT NULL,
  size INTEGER NOT NULL,
  object_key TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (tenant_id, document_id, version)
);

CREATE TABLE IF NOT EXISTS snapshots (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  generation TEXT NOT NULL,
  snapshot_id TEXT NOT NULL,
  base_version TEXT NOT NULL,
  through_seq TEXT NOT NULL,
  digest TEXT NOT NULL,
  size INTEGER NOT NULL,
  object_key TEXT NOT NULL,
  previous_snapshot_id TEXT,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (tenant_id, document_id, generation, snapshot_id)
);

CREATE TABLE IF NOT EXISTS updates (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  generation TEXT NOT NULL,
  server_seq INTEGER NOT NULL,
  tx_id TEXT NOT NULL,
  actor_id TEXT NOT NULL,
  replica_id TEXT NOT NULL,
  digest TEXT NOT NULL,
  size INTEGER NOT NULL,
  object_key TEXT NOT NULL,
  asset_digests_json TEXT NOT NULL,
  metadata_json TEXT,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (tenant_id, document_id, generation, server_seq),
  UNIQUE (tenant_id, document_id, generation, tx_id)
);

CREATE TABLE IF NOT EXISTS receipts (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  generation TEXT NOT NULL,
  tx_id TEXT NOT NULL,
  digest TEXT NOT NULL,
  server_seq TEXT NOT NULL,
  actor_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (tenant_id, document_id, generation, tx_id)
);

CREATE TABLE IF NOT EXISTS assets (
  tenant_id TEXT NOT NULL,
  digest TEXT NOT NULL,
  size INTEGER NOT NULL,
  object_key TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (tenant_id, digest)
);

CREATE TABLE IF NOT EXISTS asset_refs (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  generation TEXT NOT NULL,
  digest TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (tenant_id, document_id, generation, digest)
);

CREATE TABLE IF NOT EXISTS versions (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  version_id TEXT NOT NULL,
  generation TEXT NOT NULL,
  saved_seq TEXT NOT NULL,
  digest TEXT NOT NULL,
  summary TEXT,
  parent_version_id TEXT,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (tenant_id, document_id, version_id)
);

CREATE TABLE IF NOT EXISTS restore_requests (
  tenant_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  request_id TEXT NOT NULL,
  result_json TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (tenant_id, document_id, request_id)
);
`;

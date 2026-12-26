import { CollaborationError, computeSha256Hex } from "./protocol.js";

export interface ImmutableSource {
  readonly size: number;
  readonly digest: string;
  read(start: number, end: number): Promise<Uint8Array>;
}

export function createMemorySource(
  bytes: Uint8Array,
  digest?: string,
): ImmutableSource {
  const copy = bytes.slice();
  const computedDigest = digest ?? computeSha256Hex(copy);
  return {
    size: copy.byteLength,
    digest: computedDigest,
    async read(start: number, end: number): Promise<Uint8Array> {
      if (
        !Number.isInteger(start) ||
        !Number.isInteger(end) ||
        start < 0 ||
        end < start ||
        end > copy.byteLength
      ) {
        throw new CollaborationError(
          "limit-exceeded",
          `Invalid source range [${start}, ${end}) for size ${copy.byteLength}`,
        );
      }
      return copy.slice(start, end);
    },
  };
}

export async function readAllSource(
  source: ImmutableSource,
  maxBytes?: number,
): Promise<Uint8Array> {
  if (maxBytes !== undefined && source.size > maxBytes) {
    throw new CollaborationError(
      "limit-exceeded",
      `Source size ${source.size} exceeds maxBytes ${maxBytes}`,
    );
  }
  const bytes = await source.read(0, source.size);
  if (bytes.byteLength !== source.size) {
    throw new CollaborationError(
      "storage-unavailable",
      `Source read length mismatch: expected ${source.size}, got ${bytes.byteLength}`,
    );
  }
  return bytes;
}

export function verifySourceDigest(
  bytes: Uint8Array,
  expectedDigest: string,
  label: string,
): void {
  const actual = computeSha256Hex(bytes);
  if (actual !== expectedDigest) {
    throw new CollaborationError(
      "storage-unavailable",
      `Digest mismatch for ${label}: expected ${expectedDigest}, got ${actual}`,
      { retryable: false },
    );
  }
}

export interface StorageScope {
  readonly tenantId: string;
  readonly documentId: string;
  readonly generation: bigint;
  readonly signal?: AbortSignal | undefined;
}

export interface LoadDocumentInput extends StorageScope {
  readonly version?: string | undefined;
}

export interface DocumentRecord {
  readonly version: string;
  readonly generation: bigint;
  readonly savedSeq: bigint;
  readonly source: ImmutableSource;
}

export interface SaveDocumentInput extends StorageScope {
  readonly source: ImmutableSource;
  readonly expectedVersion: string;
  readonly savedSeq: bigint;
  readonly requestId: string;
  readonly fence: bigint;
  readonly summary?: string | undefined;
}

export interface SavedDocumentResult {
  readonly version: string;
  readonly savedSeq: bigint;
  readonly digest: string;
}

export interface SnapshotRecord {
  readonly snapshotId: string;
  readonly source: ImmutableSource;
  readonly throughSeq: bigint;
  readonly baseVersion: string;
  readonly previousSnapshotId: string | null;
}

export interface SaveSnapshotInput extends StorageScope {
  readonly source: ImmutableSource;
  readonly baseVersion: string;
  readonly throughSeq: bigint;
  readonly expectedSnapshotId: string | null;
  readonly fence: bigint;
}

export interface SavedSnapshotResult {
  readonly snapshotId: string;
  readonly throughSeq: bigint;
  readonly baseVersion: string;
  readonly digest: string;
}

export interface UpdateTransactionInput {
  readonly txId: string;
  readonly actorId: string;
  readonly replicaId: string;
  readonly digest: string;
  readonly payload: Uint8Array;
  readonly assetDigests?: readonly string[] | undefined;
  readonly metadata?: Readonly<Record<string, unknown>> | undefined;
}

export interface AppendUpdatesInput extends StorageScope {
  readonly expectedHead: bigint;
  readonly transactions: readonly UpdateTransactionInput[];
  readonly fence: bigint;
}

export interface UpdateReceipt {
  readonly txId: string;
  readonly digest: string;
  readonly serverSeq: bigint;
  readonly actorId?: string | undefined;
}

export interface LoadUpdatesInput extends StorageScope {
  readonly after: bigint;
  readonly through: bigint;
  readonly limit: number;
}

export interface StoredUpdateEntry {
  readonly serverSeq: bigint;
  readonly txId: string;
  readonly actorId: string;
  readonly replicaId: string;
  readonly digest: string;
  readonly payload: Uint8Array;
  readonly assetDigests: readonly string[];
  readonly metadata?: Readonly<Record<string, unknown>> | undefined;
}

export interface LoadUpdatesResult {
  readonly entries: readonly StoredUpdateEntry[];
  readonly head: bigint;
  readonly compactedThrough: bigint;
}

export interface PutAssetInput extends StorageScope {
  readonly source: ImmutableSource;
  readonly digest: string;
}

export interface AssetResult {
  readonly digest: string;
  readonly length: number;
}

export interface LoadAssetInput extends StorageScope {
  readonly digest: string;
  readonly authorizedDigests?: ReadonlySet<string> | undefined;
}

export interface LookupReceiptInput extends StorageScope {
  readonly txId: string;
}

export interface AcquireLeaseInput {
  readonly tenantId: string;
  readonly documentId: string;
  readonly ownerId: string;
  readonly ttlMs: number;
  readonly signal?: AbortSignal | undefined;
}

export interface RenewLeaseInput {
  readonly tenantId: string;
  readonly documentId: string;
  readonly ownerId: string;
  readonly fence: bigint;
  readonly ttlMs: number;
  readonly signal?: AbortSignal | undefined;
}

export interface ReleaseLeaseInput {
  readonly tenantId: string;
  readonly documentId: string;
  readonly ownerId: string;
  readonly fence: bigint;
  readonly signal?: AbortSignal | undefined;
}

export interface LeaseRecord {
  readonly ownerId: string;
  readonly fence: bigint;
  readonly expiresAtMs: number;
  readonly generation: bigint;
}

export interface VersionRecord {
  readonly versionId: string;
  readonly generation: bigint;
  readonly savedSeq: bigint;
  readonly digest: string;
  readonly createdAtMs: number;
  readonly summary?: string | undefined;
  readonly parentVersionId?: string | null | undefined;
}

export interface ListVersionsInput {
  readonly tenantId: string;
  readonly documentId: string;
  readonly cursor?: string | undefined;
  readonly limit?: number | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface ListVersionsResult {
  readonly versions: readonly VersionRecord[];
  readonly nextCursor: string | null;
}

export interface RecordVersionInput {
  readonly tenantId: string;
  readonly documentId: string;
  readonly version: VersionRecord;
  readonly fence: bigint;
  readonly signal?: AbortSignal | undefined;
}

export interface RoomMetaRecord {
  readonly tenantId: string;
  readonly documentId: string;
  readonly generation: bigint;
  readonly headSeq: bigint;
  readonly savedSeq: bigint;
  readonly currentVersion: string;
  readonly currentSnapshotId: string | null;
  readonly compactedThrough: bigint;
  readonly fence: bigint;
  readonly leaseOwner: string | null;
  readonly leaseExpiresAtMs: number | null;
  readonly format?: string | undefined;
  readonly modelVersion?: string | undefined;
  readonly sourceDigest?: string | undefined;
}

export interface GetRoomMetaInput {
  readonly tenantId: string;
  readonly documentId: string;
  readonly signal?: AbortSignal | undefined;
}

export interface SetGenerationInput {
  readonly tenantId: string;
  readonly documentId: string;
  readonly expectedGeneration: bigint;
  readonly newGeneration: bigint;
  readonly versionId: string;
  readonly sourceDigest: string;
  readonly fence: bigint;
  readonly requestId: string;
  readonly signal?: AbortSignal | undefined;
}

export interface SetGenerationResult {
  readonly generation: bigint;
  readonly versionId: string;
  readonly headSeq: bigint;
  readonly alreadyApplied: boolean;
}

export interface BackupManifestEntry {
  readonly key: string;
  readonly digest: string;
  readonly size: number;
  readonly kind: "document" | "snapshot" | "update" | "asset";
}

export interface BackupManifest {
  readonly createdAtMs: number;
  readonly databaseDigest?: string | undefined;
  readonly entries: readonly BackupManifestEntry[];
}

export interface StorageAdapter {
  loadDocument(input: LoadDocumentInput): Promise<DocumentRecord>;
  saveDocument(input: SaveDocumentInput): Promise<SavedDocumentResult>;
  loadSnapshot(input: StorageScope): Promise<SnapshotRecord | null>;
  saveSnapshot(input: SaveSnapshotInput): Promise<SavedSnapshotResult>;
  appendUpdates(input: AppendUpdatesInput): Promise<readonly UpdateReceipt[]>;
  loadUpdates(input: LoadUpdatesInput): Promise<LoadUpdatesResult>;
  lookupReceipt(input: LookupReceiptInput): Promise<UpdateReceipt | null>;
  putAsset(input: PutAssetInput): Promise<AssetResult>;
  loadAsset(input: LoadAssetInput): Promise<ImmutableSource>;
  acquireLease(input: AcquireLeaseInput): Promise<LeaseRecord>;
  renewLease(input: RenewLeaseInput): Promise<LeaseRecord>;
  releaseLease(input: ReleaseLeaseInput): Promise<void>;
  listVersions(input: ListVersionsInput): Promise<ListVersionsResult>;
  recordVersion(input: RecordVersionInput): Promise<void>;
  getRoomMeta(input: GetRoomMetaInput): Promise<RoomMetaRecord | null>;
  setGeneration(input: SetGenerationInput): Promise<SetGenerationResult>;
  close?(): Promise<void>;
}

export type FaultHookPoint =
  | "beforeAppend"
  | "afterAppend"
  | "beforeAck"
  | "afterAck"
  | "afterAssetUpload"
  | "beforeSnapshotSwap"
  | "afterSnapshotSwap"
  | "leaseExpired";

export interface FaultHookContext {
  readonly point: FaultHookPoint;
  readonly tenantId: string;
  readonly documentId: string;
  readonly generation: bigint;
  readonly detail?: Readonly<Record<string, unknown>> | undefined;
}

export type FaultHook = (context: FaultHookContext) => void | Promise<void>;

export type FaultHookMap = Partial<Record<FaultHookPoint, FaultHook>>;

export function throwIfAborted(signal: AbortSignal | undefined): void {
  if (signal?.aborted) {
    throw new CollaborationError("storage-unavailable", "Operation aborted", {
      retryable: true,
      cause: signal.reason,
    });
  }
}

export function roomKey(tenantId: string, documentId: string): string {
  return `${tenantId}\0${documentId}`;
}

export function genKey(
  tenantId: string,
  documentId: string,
  generation: bigint,
): string {
  return `${tenantId}\0${documentId}\0${generation.toString(10)}`;
}

const sha256Pattern = /^[0-9a-f]{64}$/;

export function assertValidDigest(digest: string): void {
  if (!sha256Pattern.test(digest)) {
    throw new CollaborationError(
      "unsupported",
      `Invalid SHA-256 digest: ${digest}`,
    );
  }
}

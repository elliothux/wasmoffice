import type { CompactionThresholds, TombstoneGcProof } from "./compaction.js";
import type { SanitizedLogger } from "./management.js";
import type {
  DocumentRecord,
  ImmutableSource,
  SnapshotRecord,
  StorageAdapter,
  StorageScope,
} from "./storage-types.js";
import type { WebSocketConnection } from "./ws-server.js";

export type AuthorizeAction =
  "read" | "comment" | "edit" | "manage" | "save" | "export";

export interface AuthPrincipal {
  readonly actorId: string;
  readonly tenantId: string;
  readonly displayName?: string | undefined;
  readonly isAgent?: boolean | undefined;
}

export interface AuthenticateInput {
  readonly token: string;
  readonly tenantId?: string | undefined;
  readonly documentId?: string | undefined;
  readonly origin?: string | undefined;
}

export interface AuthorizeInput {
  readonly principal: AuthPrincipal;
  readonly tenantId: string;
  readonly documentId: string;
  readonly action: AuthorizeAction;
  readonly format?: string | undefined;
}

export interface AuthorizeDecision {
  readonly allowed: boolean;
  readonly readOnly?: boolean | undefined;
  readonly capabilities?: readonly string[] | undefined;
  readonly reason?: string | undefined;
}

export interface SeedCandidateInput {
  readonly scope: StorageScope;
  readonly document: DocumentRecord;
  readonly signal?: AbortSignal | undefined;
}

export interface ValidateUpdateInput {
  readonly scope: StorageScope;
  readonly principal: AuthPrincipal;
  readonly replicaId: string;
  readonly txId: string;
  readonly payload: Uint8Array;
  readonly metadata: Readonly<Record<string, unknown>>;
  readonly currentHeadSeq: bigint;
  readonly signal?: AbortSignal | undefined;
}

export interface ValidateUpdateResult {
  readonly accepted: boolean;
  readonly reason?: string | undefined;
  readonly code?:
    | "wrong-generation"
    | "missing-dependency"
    | "forbidden"
    | "limit-exceeded"
    | "conflict"
    | "storage-unavailable"
    | "unsupported"
    | undefined;
  readonly recovery?: string | undefined;
}

export interface ExportSaveInput {
  readonly scope: StorageScope;
  readonly baseDocument: DocumentRecord;
  readonly snapshot: SnapshotRecord | null;
  readonly throughSeq: bigint;
  readonly signal?: AbortSignal | undefined;
}

export interface BuildSnapshotInput {
  readonly scope: StorageScope;
  readonly previousSnapshot: SnapshotRecord | null;
  readonly throughSeq: bigint;
  readonly baseVersion: string;
}

export interface SaveRoomResult {
  readonly version: string;
  readonly savedSeq: bigint;
  readonly digest: string;
  readonly unsavedAfterSave: boolean;
}

export interface IncompleteSaveReport {
  readonly tenantId: string;
  readonly documentId: string;
  readonly generation: bigint;
  readonly targetSeq: bigint;
  readonly reason: string;
}

export interface RoomPeer {
  readonly connection: WebSocketConnection;
  readonly peerId: string;
  readonly replicaId: string;
  readonly principal: AuthPrincipal;
  readonly tenantId: string;
  readonly documentId: string;
  readonly generation: bigint;
  readonly token: string;
  readonly readOnly: boolean;
  readonly capabilities: readonly string[];
  quarantined: boolean;
}

export interface RoomManagerOptions {
  readonly mode: "authoritative" | "relay";
  readonly allowRelaySave?: boolean | undefined;
  readonly relaySingleWriterActorId?: string | undefined;
  readonly storage: StorageAdapter;
  readonly authorize: (
    input: AuthorizeInput,
  ) => AuthorizeDecision | Promise<AuthorizeDecision>;
  readonly logger: SanitizedLogger;
  readonly ownerId?: string | undefined;
  readonly leaseTtlMs?: number | undefined;
  readonly maxPeersPerRoom?: number | undefined;
  readonly maxFrameBytes?: number | undefined;
  readonly modelVersion?: string | undefined;
  readonly compaction?: Partial<CompactionThresholds> | undefined;
  readonly createSeed?:
    | ((input: SeedCandidateInput) => Promise<Uint8Array | ImmutableSource>)
    | undefined;
  readonly validateUpdate?:
    ((input: ValidateUpdateInput) => Promise<ValidateUpdateResult>) | undefined;
  readonly exportSave?:
    | ((input: ExportSaveInput) => Promise<Uint8Array | ImmutableSource>)
    | undefined;
  readonly buildSnapshot?:
    | ((input: BuildSnapshotInput) => Promise<Uint8Array | ImmutableSource>)
    | undefined;
  readonly verifySnapshot?:
    | ((input: {
        readonly scope: StorageScope;
        readonly snapshotSource: ImmutableSource;
        readonly throughSeq: bigint;
        readonly baseVersion: string;
      }) => Promise<void>)
    | undefined;
  readonly getTombstoneProof?:
    | ((scope: StorageScope) => Promise<TombstoneGcProof | undefined>)
    | undefined;
  readonly onMetricsEvent?:
    | ((
        event:
          | "tx-accepted"
          | "tx-rejected"
          | "tx-deduped"
          | "save-completed"
          | "save-failed"
          | "compaction-completed"
          | "auth-failure"
          | "slow-consumer",
      ) => void)
    | undefined;
}

import type { AbortSignalLike } from "./runtime.js";

export type CollaborationFormat = "docx" | "xlsx" | "pptx" | "pdf";

export type CollaborationCapability =
  "read" | "comment" | "edit" | "manage" | "save" | "export";

export type CollaborationErrorCode =
  | "wrong-generation"
  | "missing-dependency"
  | "forbidden"
  | "limit-exceeded"
  | "conflict"
  | "storage-unavailable"
  | "unsupported";

export type ConnectionState =
  | "idle"
  | "connecting"
  | "syncing"
  | "connected"
  | "reconnecting"
  | "offline"
  | "revoked"
  | "error"
  | "disposed";

export interface CollaborationBudget {
  readonly maxFrameBytes: number;
  readonly maxBatchSteps: number;
  readonly maxPendingBatches: number;
  readonly maxPendingBytes: number;
  readonly gapWaitMs: number;
  readonly maxPresenceBytes: number;
  readonly maxPresencePeers: number;
  readonly presenceCoalesceMs: number;
  readonly presenceHeartbeatMs: number;
  readonly presenceExpiryMs: number;
}

export const DEFAULT_COLLABORATION_BUDGET: CollaborationBudget = Object.freeze({
  maxFrameBytes: 1_048_576,
  maxBatchSteps: 256,
  maxPendingBatches: 128,
  maxPendingBytes: 8 * 1024 * 1024,
  gapWaitMs: 10_000,
  maxPresenceBytes: 4_096,
  maxPresencePeers: 100,
  presenceCoalesceMs: 80,
  presenceHeartbeatMs: 20_000,
  presenceExpiryMs: 45_000,
});

export interface CollaborationErrorSnapshot {
  readonly code: CollaborationErrorCode;
  readonly message: string;
  readonly retryable: boolean;
  readonly txId?: string | undefined;
}

export interface StickyAnchor {
  readonly itemId: string;
  readonly offset: number;
  readonly assoc: "before" | "after";
}

export interface DocxRelativeSelection {
  readonly format: "docx";
  readonly storyId: string;
  readonly anchor: StickyAnchor;
  readonly focus: StickyAnchor;
}

export interface XlsxRelativeSelection {
  readonly format: "xlsx";
  readonly sheetId: string;
  readonly rowIds?: readonly string[] | undefined;
  readonly colIds?: readonly string[] | undefined;
  readonly activeRowId?: string | undefined;
  readonly activeColId?: string | undefined;
  readonly anchor?: StickyAnchor | undefined;
  readonly focus?: StickyAnchor | undefined;
  readonly direction?: "forward" | "backward" | undefined;
}

export interface PptxRelativeSelection {
  readonly format: "pptx";
  readonly slideId: string;
  readonly objectIds?: readonly string[] | undefined;
  readonly anchor?: StickyAnchor | undefined;
  readonly x?: number | undefined;
  readonly y?: number | undefined;
}

export interface PdfRelativeSelection {
  readonly format: "pdf";
  readonly pageId: string;
  readonly objectIds?: readonly string[] | undefined;
  readonly rect?: readonly [number, number, number, number] | undefined;
  readonly x?: number | undefined;
  readonly y?: number | undefined;
}

export type RelativeSelection =
  | DocxRelativeSelection
  | XlsxRelativeSelection
  | PptxRelativeSelection
  | PdfRelativeSelection;

export type PresenceActivity =
  "viewing" | "editing" | "commenting" | "reviewing" | "agent-working";

export interface PresenceState {
  readonly selection: RelativeSelection | null;
  readonly activity: PresenceActivity;
  readonly toolCategory?: string | undefined;
  readonly displayName?: string | undefined;
  readonly color?: string | undefined;
  readonly isAgent?: boolean | undefined;
}

export interface PeerInfo {
  readonly replicaId: string;
  readonly sessionId: string;
  readonly actorId: string;
  readonly displayName: string;
  readonly color: string;
  readonly isAgent: boolean;
  readonly toolCategory?: string | undefined;
  readonly activity: PresenceActivity;
  readonly selection: RelativeSelection | null;
  readonly seq: bigint;
  readonly updatedAtMs: number;
}

export interface PresenceChange {
  readonly peers: readonly PeerInfo[];
  readonly overflowPeerCount: number;
  readonly joined: readonly string[];
  readonly left: readonly string[];
}

export interface TransactionAttachment {
  readonly digest: string;
  readonly length: number;
  readonly mimeType?: string | undefined;
}

export interface CausalDependency {
  readonly replicaId: string;
  readonly counter: bigint;
}

export interface LocalTransactionInput {
  readonly payload: Uint8Array;
  readonly stepCount: number;
  readonly targets?: readonly string[] | undefined;
  readonly baseServerSeq?: bigint | undefined;
  readonly dependsOn?: readonly CausalDependency[] | undefined;
  readonly attachments?: readonly TransactionAttachment[] | undefined;
  readonly kind?: "edit" | "comment" | "undo" | "redo" | "reapply" | undefined;
  readonly txId?: string | undefined;
}

export interface PendingTransaction {
  readonly txId: string;
  readonly replicaId: string;
  readonly counter: bigint;
  readonly generation: string;
  readonly digest: string;
  readonly payload: Uint8Array;
  readonly byteLength: number;
  readonly stepCount: number;
  readonly targets: readonly string[];
  readonly baseServerSeq: bigint;
  readonly dependsOn: readonly CausalDependency[];
  readonly attachments: readonly TransactionAttachment[];
  readonly kind: "edit" | "comment" | "undo" | "redo" | "reapply";
  readonly journalSeq: bigint;
  readonly createdAtMs: number;
  readonly sent: boolean;
}

export interface AckReceipt {
  readonly documentId: string;
  readonly generation: string;
  readonly txId: string;
  readonly digest: string;
  readonly serverSeq: bigint;
  readonly acceptedAtMs?: number | undefined;
}

export interface CommitSummary {
  readonly documentId: string;
  readonly generation: string;
  readonly txId: string;
  readonly actorId: string;
  readonly replicaId: string;
  readonly serverSeq: bigint;
  readonly digest: string;
  readonly payload: Uint8Array;
  readonly targets: readonly string[];
  readonly attachments: readonly TransactionAttachment[];
  readonly kind: "edit" | "comment" | "undo" | "redo" | "reapply";
}

export type ConflictKind =
  | "cell-value"
  | "review-decision"
  | "move-conflict"
  | "rejected-branch"
  | "undo-conflict";

export interface ConflictCandidate {
  readonly id: string;
  readonly actorId: string;
  readonly displayName?: string | undefined;
  readonly label: string;
  readonly summary?: string | undefined;
}

export interface ConflictItem {
  readonly id: string;
  readonly branchId: string;
  readonly kind: ConflictKind;
  readonly txId?: string | undefined;
  readonly targets: readonly string[];
  readonly message: string;
  readonly code?: CollaborationErrorCode | undefined;
  readonly previewId?: string | undefined;
  readonly candidates: readonly ConflictCandidate[];
  readonly createdAtMs: number;
}

export interface BranchItem {
  readonly branchId: string;
  readonly replicaId: string;
  readonly txIds: readonly string[];
  readonly reason: string;
  readonly code: CollaborationErrorCode;
  readonly previewId?: string | undefined;
  readonly createdAtMs: number;
  readonly quarantined: boolean;
}

export type ConflictResolutionAction =
  "keep-remote" | "discard-local" | "keep-branch" | "reapply";

export interface ResolveConflictOptions {
  readonly branchId: string;
  readonly action: ConflictResolutionAction;
  readonly candidateIds?: readonly string[] | undefined;
  readonly previewId?: string | undefined;
  readonly signal?: AbortSignalLike | undefined;
}

export interface ConflictResolutionResult {
  readonly branchId: string;
  readonly action: ConflictResolutionAction;
  readonly resolved: boolean;
  readonly submittedTxId?: string | undefined;
}

export interface FlushReceipt {
  readonly documentId: string;
  readonly generation: string;
  readonly serverSeq: bigint;
  readonly flushedTxIds: readonly string[];
}

export interface SaveOptions {
  readonly through?: bigint | undefined;
  readonly signal?: AbortSignalLike | undefined;
}

export interface SaveReceipt {
  readonly documentId: string;
  readonly generation: string;
  readonly savedSeq: bigint;
  readonly fileVersion: string;
  readonly digest: string;
  readonly savedAtMs?: number | undefined;
}

export interface UndoRedoOptions {
  readonly transactionId?: string | undefined;
  readonly signal?: AbortSignalLike | undefined;
}

export interface ExportLocalCopyResult {
  readonly documentId: string;
  readonly generation: string;
  readonly format: CollaborationFormat | null;
  readonly bytes: Uint8Array;
  readonly digest: string;
  readonly localRevision: bigint;
  readonly serverSeq: bigint;
}

export interface CollaborationSnapshot {
  readonly connectionState: ConnectionState;
  readonly documentId: string;
  readonly tenantId: string | null;
  readonly generation: string | null;
  readonly format: CollaborationFormat | null;
  readonly version: string | null;
  readonly capabilities: readonly CollaborationCapability[];
  readonly readOnly: boolean;
  readonly pendingCount: number;
  readonly pendingBytes: number;
  readonly localRevision: bigint;
  readonly journalSeq: bigint;
  readonly serverSeq: bigint;
  readonly savedSeq: bigint;
  readonly fileVersion: string | null;
  readonly peers: readonly PeerInfo[];
  readonly overflowPeerCount: number;
  readonly conflicts: readonly ConflictItem[];
  readonly branches: readonly BranchItem[];
  readonly followingReplicaId: string | null;
  readonly error: CollaborationErrorSnapshot | null;
  readonly sharePresence: boolean;
}

export interface CollaborationBaseEvent {
  readonly documentId: string;
  readonly generation: string | null;
}

export interface StatusEvent extends CollaborationBaseEvent {
  readonly connectionState: ConnectionState;
  readonly snapshot: CollaborationSnapshot;
}

export interface PresenceEvent extends CollaborationBaseEvent {
  readonly peers: readonly PeerInfo[];
  readonly overflowPeerCount: number;
  readonly joined: readonly string[];
  readonly left: readonly string[];
}

export interface ConflictEvent extends CollaborationBaseEvent {
  readonly conflict: ConflictItem;
  readonly branch?: BranchItem | undefined;
}

export interface ErrorEvent extends CollaborationBaseEvent {
  readonly error: CollaborationErrorSnapshot;
}

export interface SaveEvent extends CollaborationBaseEvent {
  readonly receipt: SaveReceipt;
}

export interface RemoteCommitEvent extends CollaborationBaseEvent {
  readonly commit: CommitSummary;
}

export interface CollaborationEventMap {
  readonly status: StatusEvent;
  readonly presence: PresenceEvent;
  readonly conflict: ConflictEvent;
  readonly error: ErrorEvent;
  readonly save: SaveEvent;
  readonly remoteCommit: RemoteCommitEvent;
}

export type CollaborationEventName = keyof CollaborationEventMap;

export interface EditorBindingHandle {
  readonly id?: string | undefined;
  readonly readOnly?: boolean | undefined;
  applyRemoteCommit(commit: CommitSummary): void | Promise<void>;
  setReadOnly?(readOnly: boolean): void;
  exportLocalCopy?(options?: {
    signal?: AbortSignalLike | undefined;
  }): Promise<Uint8Array>;
  buildUndoTransaction?(
    transactionId?: string,
  ): Promise<LocalTransactionInput | null>;
  buildRedoTransaction?(
    transactionId?: string,
  ): Promise<LocalTransactionInput | null>;
  buildReapplyTransaction?(
    branchId: string,
    previewId: string | undefined,
    candidateIds: readonly string[] | undefined,
  ): Promise<LocalTransactionInput | null>;
  onDetach?(): void;
}

export type CollaborationProviderEvent =
  | { readonly type: "open" }
  | { readonly type: "message"; readonly frame: Uint8Array }
  | { readonly type: "drain" }
  | {
      readonly type: "close";
      readonly code?: number | undefined;
      readonly reason?: string | undefined;
      readonly authFailed?: boolean | undefined;
    }
  | { readonly type: "error"; readonly error: Error };

export type CollaborationProviderEventHandler = (
  event: CollaborationProviderEvent,
) => void;

export interface ProviderConnectOptions {
  readonly documentId: string;
  readonly token: string;
  readonly replicaId: string;
  readonly signal?: AbortSignalLike | undefined;
}

export interface CollaborationProvider {
  connect(options: ProviderConnectOptions): Promise<void>;
  send(frame: Uint8Array): boolean;
  onEvent(handler: CollaborationProviderEventHandler): () => void;
  close(reason?: string): Promise<void>;
}

export type TransportConfig =
  | { readonly url: string; readonly provider?: never }
  | { readonly provider: CollaborationProvider; readonly url?: never };

export interface JournalPendingEntry {
  readonly txId: string;
  readonly replicaId: string;
  readonly counter: bigint;
  readonly generation: string;
  readonly digest: string;
  readonly payload: Uint8Array;
  readonly targets: readonly string[];
  readonly baseServerSeq: bigint;
  readonly dependsOn: readonly CausalDependency[];
  readonly attachments: readonly TransactionAttachment[];
  readonly kind: "edit" | "comment" | "undo" | "redo" | "reapply";
  readonly stepCount: number;
  readonly createdAtMs: number;
}

export interface JournalReceiptEntry {
  readonly txId: string;
  readonly generation: string;
  readonly digest: string;
  readonly serverSeq: bigint;
  readonly receivedAtMs: number;
}

export interface JournalQuarantineEntry {
  readonly txId: string;
  readonly generation: string;
  readonly branchId: string;
  readonly reason: string;
  readonly code: CollaborationErrorCode;
}

export interface JournalCounterState {
  readonly lastCounter: bigint;
  readonly verified: boolean;
}

export interface CollaborationJournalHook {
  recordPending(entry: JournalPendingEntry): Promise<bigint>;
  recordReceipt(receipt: JournalReceiptEntry): Promise<void>;
  quarantine(entry: JournalQuarantineEntry): Promise<void>;
  loadPending?(): Promise<
    readonly (JournalPendingEntry & { readonly journalSeq: bigint })[]
  >;
  getCounterState?(replicaId: string): Promise<JournalCounterState | null>;
}

export interface BackoffOptions {
  readonly baseMs?: number | undefined;
  readonly maxMs?: number | undefined;
  readonly jitterRatio?: number | undefined;
  readonly maxAttempts?: number | undefined;
}

export type CollaborationOptions = TransportConfig & {
  readonly documentId: string;
  readonly getToken: () => string | Promise<string>;
  readonly replicaId?: string | undefined;
  readonly actorId?: string | undefined;
  readonly displayName?: string | undefined;
  readonly color?: string | undefined;
  readonly isAgent?: boolean | undefined;
  readonly format?: CollaborationFormat | undefined;
  readonly version?: string | undefined;
  readonly sharePresence?: boolean | undefined;
  readonly budget?: Partial<CollaborationBudget> | undefined;
  readonly backoff?: BackoffOptions | undefined;
  readonly journal?: CollaborationJournalHook | undefined;
  readonly protocols?: readonly string[] | undefined;
  readonly wsHighWaterMarkBytes?: number | undefined;
  readonly wsLowWaterMarkBytes?: number | undefined;
  readonly autoReconnect?: boolean | undefined;
  readonly flushTimeoutMs?: number | undefined;
  readonly saveTimeoutMs?: number | undefined;
  readonly exportLocalCopy?: (options?: {
    readonly signal?: AbortSignalLike | undefined;
  }) => Promise<Uint8Array>;
  readonly random?: (() => number) | undefined;
};

export interface CollaborationRoom {
  connect(options?: {
    readonly signal?: AbortSignalLike | undefined;
  }): Promise<void>;
  getSnapshot(): CollaborationSnapshot;
  on<E extends CollaborationEventName>(
    event: E,
    listener: (payload: CollaborationEventMap[E]) => void,
  ): () => void;
  submitLocalTransaction(
    input: LocalTransactionInput,
  ): Promise<PendingTransaction>;
  applyRemoteFrame(frame: Uint8Array): Promise<void>;
  flush(options?: {
    readonly signal?: AbortSignalLike | undefined;
  }): Promise<FlushReceipt>;
  save(options?: SaveOptions): Promise<SaveReceipt>;
  exportLocalCopy(options?: {
    readonly signal?: AbortSignalLike | undefined;
  }): Promise<ExportLocalCopyResult>;
  resolveConflict(
    options: ResolveConflictOptions,
  ): Promise<ConflictResolutionResult>;
  undo(options?: UndoRedoOptions): Promise<PendingTransaction | null>;
  redo(options?: UndoRedoOptions): Promise<PendingTransaction | null>;
  setPresence(presence: PresenceState | null): void;
  setSharePresence(share: boolean): void;
  follow(replicaId: string): void;
  stopFollowing(): void;
  bindEditor(handle: EditorBindingHandle): void;
  unbindEditor(handle: EditorBindingHandle): void;
  disconnect(): Promise<void>;
  dispose(): Promise<void>;
}

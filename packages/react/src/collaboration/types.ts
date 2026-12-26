import type {
  CollaborationFollowStopReason,
  CollaborationLabelCluster,
  CollaborationOffscreenIndicator,
  CollaborationOverlayFrame,
  CollaborationOverlayPeer,
  CollaborationViewport,
} from "@wasmoffice/web-core/collaboration-overlay";

export type {
  CollaborationFollowStopReason,
  CollaborationLabelCluster,
  CollaborationOffscreenIndicator,
  CollaborationOverlayFrame,
  CollaborationOverlayPeer,
  CollaborationViewport,
};

/** Narrow structural connection state matching `CollaborationRoom`. */
export type CollaborationConnectionState =
  | "disconnected"
  | "connecting"
  | "connected"
  | "reconnecting"
  | "offline"
  | "revoked"
  | "error";

/** Narrow structural event names emitted by a collaboration room handle. */
export type CollaborationRoomEvent =
  "status" | "presence" | "conflict" | "error" | "save" | "remoteCommit";

/** Safe peer metadata rendered in presence UI. Never includes prompts/clipboard/IME text. */
export interface CollaborationPeerInfo {
  readonly replicaId: string;
  readonly displayName: string;
  readonly color: string;
  readonly isAgent?: boolean | undefined;
  readonly toolCategory?: string | undefined;
  readonly activity?: string | undefined;
  readonly online?: boolean | undefined;
  readonly readOnly?: boolean | undefined;
  readonly pageKey?: string | undefined;
  readonly tabLabel?: string | undefined;
}

/** Structured error descriptor surfaced by the room snapshot. */
export interface CollaborationErrorInfo {
  readonly code: string;
  readonly message: string;
  readonly retryable?: boolean | undefined;
  readonly txId?: string | undefined;
}

/** Candidate choice inside an MV-Register, DOCX review, or PPTX move conflict. */
export interface CollaborationConflictCandidate {
  readonly candidateId: string;
  readonly authorName: string;
  readonly authorId?: string | undefined;
  readonly label: string;
  readonly value: string;
  readonly timestamp?: string | undefined;
}

/** Kind of collaborative conflict or rejected branch requiring user action. */
export type CollaborationConflictKind =
  "cell-mv-register" | "docx-review" | "pptx-move" | "rejected-branch";

/** Conflict item displayed in `CollaborationConflictPanel`. */
export interface CollaborationConflictItem {
  readonly branchId: string;
  readonly kind: CollaborationConflictKind;
  readonly targetLabel: string;
  readonly originalValue?: string | undefined;
  readonly candidates: readonly CollaborationConflictCandidate[];
  readonly previewId?: string | undefined;
  readonly previewExpiresAt?: string | undefined;
  readonly stale?: boolean | undefined;
  readonly reason?: string | undefined;
  readonly code?: string | undefined;
  readonly diffSummary?: string | undefined;
  readonly authorName?: string | undefined;
  readonly txId?: string | undefined;
}

/** Rejected or detached branch descriptor matching `CollaborationRoom` snapshot. */
export interface CollaborationBranchItem {
  readonly branchId: string;
  readonly targetLabel?: string | undefined;
  readonly reason: string;
  readonly code?: string | undefined;
  readonly authorName?: string | undefined;
  readonly originalValue?: string | undefined;
  readonly draftSummary?: string | undefined;
  readonly diffSummary?: string | undefined;
  readonly txId?: string | undefined;
  readonly previewId?: string | undefined;
  readonly previewExpiresAt?: string | undefined;
  readonly stale?: boolean | undefined;
}

/** Resolution action payload forwarded to `room.resolveConflict`. */
export type CollaborationConflictAction =
  | { readonly branchId: string; readonly action: "keep-draft" }
  | {
      readonly branchId: string;
      readonly action: "discard";
      readonly confirmed: true;
    }
  | {
      readonly branchId: string;
      readonly action: "reapply";
      readonly previewId: string;
      readonly candidateIds?: readonly string[] | undefined;
    };

/** Immutable snapshot matching `CollaborationRoom.getSnapshot()` structurally. */
export interface CollaborationSnapshot {
  readonly connectionState: CollaborationConnectionState;
  readonly documentId: string;
  readonly tenantId: string;
  readonly generation: bigint | number;
  readonly format?: "docx" | "xlsx" | "pptx" | "pdf" | undefined;
  readonly version?: string | undefined;
  readonly capabilities?: readonly string[] | undefined;
  readonly readOnly: boolean;
  readonly pendingCount: number;
  readonly pendingBytes: number;
  readonly localRevision: number;
  readonly journalSeq: bigint | number;
  readonly serverSeq: bigint | number;
  readonly savedSeq: bigint | number;
  readonly fileVersion?: string | undefined;
  readonly peers: readonly CollaborationPeerInfo[];
  readonly overflowPeerCount: number;
  readonly conflicts: readonly CollaborationConflictItem[];
  readonly branches: readonly CollaborationBranchItem[];
  readonly followingReplicaId: string | null;
  readonly error: CollaborationErrorInfo | null;
  readonly sharePresence: boolean;
  readonly localUnsavedCount?: number | undefined;
  readonly journaledLocalCount?: number | undefined;
}

/** Minimal structural room consumer interface for React hooks and UI components. */
export interface CollaborationRoomLike {
  getSnapshot(): CollaborationSnapshot;
  on(event: CollaborationRoomEvent, listener: () => void): () => void;
  follow?(replicaId: string): void;
  stopFollowing?(): void;
  setSharePresence?(enabled: boolean): void;
  exportLocalCopy?(options?: {
    readonly signal?: AbortSignal;
  }): Promise<unknown>;
  resolveConflict?(
    input: CollaborationConflictAction & { readonly signal?: AbortSignal },
  ): Promise<unknown>;
}

/** Compare sequence numbers (bigint or safe number) without precision loss. */
export function compareCollabSeq(
  a: bigint | number,
  b: bigint | number,
): number {
  const ba = typeof a === "bigint" ? a : BigInt(Math.max(0, Math.trunc(a)));
  const bb = typeof b === "bigint" ? b : BigInt(Math.max(0, Math.trunc(b)));
  return ba < bb ? -1 : ba > bb ? 1 : 0;
}

/** Format a sequence number (`bigint | number`) as a canonical decimal string. */
export function formatCollabSeq(value: bigint | number): string {
  return typeof value === "bigint"
    ? value.toString(10)
    : String(Math.max(0, Math.trunc(value)));
}

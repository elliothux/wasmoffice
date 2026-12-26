import { createHash } from "node:crypto";
import { DocumentError, type EngineHandle } from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import type { Docx } from "./docx.js";
import type { NodeCallOptions, RandomAccessReader } from "./io.js";
import type { Pdf } from "./pdf.js";
import type { Pptx } from "./pptx.js";
import type { Xlsx } from "./xlsx.js";

export const COLLABORATION_BATCH_SCHEMA = "wasmoffice-collab-batch/v1" as const;
export const COLLABORATION_SNAPSHOT_SCHEMA =
  "wasmoffice-collab-snapshot/v1" as const;

export const DEFAULT_MAX_UPDATE_BYTES = 1_048_576;
export const DEFAULT_MAX_BATCH_STEPS = 256;
export const WOCB_MAGIC = [0x57, 0x4f, 0x43, 0x42] as const;
export const A1_PATTERN = /^\$?[A-Z]{1,3}\$?[1-9][0-9]{0,6}$/;
export const PPTX_KINDS = new Set([
  "slide",
  "group",
  "shape",
  "connector",
  "textbox",
  "tablecell",
  "image",
]);
export const encoder = new TextEncoder();
export const decoder = new TextDecoder("utf-8", { fatal: true });

export type CollaborationCapability =
  "read" | "comment" | "edit" | "manage" | "save" | "export";
export type CollaborationSource =
  Uint8Array | RandomAccessReader | Docx | Xlsx | Pptx | Pdf;

export type CollaborationBatchOp =
  | {
      readonly op: "xlsxSetCell";
      readonly sheetId?: string | undefined;
      readonly sheet?: string | undefined;
      readonly cell: string;
      readonly value: string | number | boolean | null;
    }
  | {
      readonly op: "xlsxSetFormula";
      readonly sheetId?: string | undefined;
      readonly sheet?: string | undefined;
      readonly cell: string;
      readonly formula: string;
    }
  | {
      readonly op: "xlsxAddSheet";
      readonly sheetId: string;
      readonly name: string;
      readonly initialRows?: number | undefined;
      readonly initialCols?: number | undefined;
    }
  | {
      readonly op: "xlsxRenameSheet";
      readonly sheetId: string;
      readonly name: string;
    }
  | {
      readonly op: "xlsxInsertRows";
      readonly sheetId: string;
      readonly index: number;
      readonly count: number;
    }
  | {
      readonly op: "xlsxDeleteRows";
      readonly sheetId: string;
      readonly index: number;
      readonly count: number;
    }
  | {
      readonly op: "docxInsertText";
      readonly storyId?: string | undefined;
      readonly utf16Offset: number;
      readonly text: string;
    }
  | {
      readonly op: "docxDeleteText";
      readonly storyId?: string | undefined;
      readonly utf16Offset: number;
      readonly length: number;
    }
  | {
      readonly op: "docxReplaceText";
      readonly search: string;
      readonly replacement: string;
    }
  | {
      readonly op: "docxCreateComment";
      readonly threadId: string;
      readonly storyId?: string | undefined;
      readonly startUtf16: number;
      readonly endUtf16: number;
      readonly body: string;
    }
  | {
      readonly op: "docxReplyComment";
      readonly threadId: string;
      readonly replyId: string;
      readonly text: string;
    }
  | {
      readonly op: "pptxCreateNode";
      readonly nodeId: string;
      readonly kind:
        | "slide"
        | "group"
        | "shape"
        | "connector"
        | "textbox"
        | "tablecell"
        | "image";
      readonly parentId?: string | undefined;
      readonly beforeId?: string | undefined;
      readonly fill?: string | undefined;
    }
  | {
      readonly op: "pptxMoveNode";
      readonly nodeId: string;
      readonly parentId: string;
      readonly beforeId?: string | undefined;
    }
  | { readonly op: "pptxDeleteNode"; readonly nodeId: string }
  | {
      readonly op: "pdfAddHighlight";
      readonly pageId: string;
      readonly rect?: readonly [number, number, number, number] | undefined;
      readonly text?: string | undefined;
    }
  | {
      readonly op: "pdfSetFormField";
      readonly fieldId: string;
      readonly value: string;
    };

export interface CollaborationBatchPayload {
  readonly schema: typeof COLLABORATION_BATCH_SCHEMA;
  readonly format: OfficeFormat;
  readonly generation: string;
  readonly txId: string;
  readonly ops: readonly CollaborationBatchOp[];
}

export interface CreateCollaborationSeedOptions extends NodeCallOptions {
  readonly generation: string;
  readonly format?: OfficeFormat | undefined;
  readonly maxBytes?: number | undefined;
}

export interface CollaborationSeed {
  readonly generation: string;
  readonly format: OfficeFormat;
  readonly digest: string;
  readonly size: number;
  readonly stateVector: Uint8Array;
  readonly seedUpdate: Uint8Array;
  readonly snapshotBytes: Uint8Array;
}

export interface CollaborationGrant {
  readonly actorId?: string | undefined;
  readonly replicaId?: string | undefined;
  readonly generation?: string | undefined;
  readonly capabilities: readonly CollaborationCapability[];
  readonly readOnly?: boolean | undefined;
}

export interface CollaborationPrepareOptions extends NodeCallOptions {
  readonly grant: CollaborationGrant;
  readonly maxUpdateBytes?: number | undefined;
  readonly maxBatchSteps?: number | undefined;
  readonly serverSeqHint?: bigint | undefined;
}

export interface CollaborationCandidate {
  readonly id: string;
  readonly txId: string;
  readonly digest: string;
  readonly serverSeqHint?: bigint | undefined;
  readonly delta: Uint8Array;
  readonly summary: {
    readonly format: OfficeFormat;
    readonly generation: string;
    readonly opCount: number;
    readonly targets: readonly string[];
    readonly stateDigest: string;
  };
}

export interface CollaborationCommitAck {
  readonly txId: string;
  readonly digest: string;
  readonly serverSeq: bigint;
}

export interface CollaborationApplyRemoteResult extends CollaborationCommitAck {
  readonly applied: boolean;
}

export interface CollaborationExportFileOptions extends NodeCallOptions {
  readonly through?: bigint | undefined;
}

export interface CollaborationExportSnapshotResult {
  readonly bytes: Uint8Array;
  readonly throughSeq: bigint;
  readonly digest: string;
}

export interface OpenCollaborationReplicaOptions extends NodeCallOptions {
  readonly seed: CollaborationSeed;
  readonly replicaId: string;
  readonly actorId?: string | undefined;
  readonly capabilities?: readonly CollaborationCapability[] | undefined;
  readonly maxBytes?: number | undefined;
  readonly maxUpdateBytes?: number | undefined;
  readonly maxBatchSteps?: number | undefined;
}

export interface NodeCollaborationReplica {
  readonly format: OfficeFormat;
  readonly generation: string;
  readonly replicaId: string;
  readonly isClosed: boolean;
  prepare(
    update: Uint8Array,
    options: CollaborationPrepareOptions,
  ): Promise<CollaborationCandidate>;
  confirm(
    candidateId: string,
    ack: CollaborationCommitAck,
  ): Promise<CollaborationCommitAck>;
  discard(candidateId: string): Promise<void>;
  applyRemote(
    envelope: Uint8Array,
    options?: NodeCallOptions,
  ): Promise<CollaborationApplyRemoteResult>;
  exportFile(options?: CollaborationExportFileOptions): Promise<Uint8Array>;
  exportSnapshot(
    options?: NodeCallOptions,
  ): Promise<CollaborationExportSnapshotResult>;
  close(): Promise<void>;
}

/** Structural room contract matching `@wasmoffice/collaboration`'s `CollaborationRoom`. */
export interface CollaborativeRoomSnapshotLike {
  readonly connectionState: string;
  readonly documentId: string;
  readonly generation: string | null;
  readonly format: OfficeFormat | null;
  readonly capabilities: readonly CollaborationCapability[];
  readonly readOnly: boolean;
  readonly localRevision: bigint;
  readonly serverSeq: bigint;
  readonly savedSeq: bigint;
  readonly fileVersion: string | null;
}

export interface CollaborativeLocalTransactionInputLike {
  readonly payload: Uint8Array;
  readonly stepCount: number;
  readonly targets?: readonly string[] | undefined;
  readonly baseServerSeq?: bigint | undefined;
  readonly kind?: "edit" | "comment" | "undo" | "redo" | "reapply" | undefined;
  readonly txId?: string | undefined;
}

export interface CollaborativePendingTxLike {
  readonly txId: string;
  readonly digest: string;
  readonly generation: string;
  readonly byteLength: number;
  readonly stepCount: number;
}

export interface CollaborativeFlushReceiptLike {
  readonly documentId: string;
  readonly generation: string;
  readonly serverSeq: bigint;
  readonly flushedTxIds: readonly string[];
}

export interface CollaborativeSaveReceiptLike {
  readonly documentId: string;
  readonly generation: string;
  readonly savedSeq: bigint;
  readonly fileVersion: string;
  readonly digest: string;
}

export interface CollaborativeExportLocalCopyLike {
  readonly documentId: string;
  readonly generation: string;
  readonly format: OfficeFormat | null;
  readonly bytes: Uint8Array;
  readonly digest: string;
  readonly localRevision: bigint;
  readonly serverSeq: bigint;
}

export interface CollaborativeRoomLike {
  getSnapshot(): CollaborativeRoomSnapshotLike;
  submitLocalTransaction(
    input: CollaborativeLocalTransactionInputLike,
  ): Promise<CollaborativePendingTxLike>;
  flush(options?: {
    readonly signal?: AbortSignal | undefined;
  }): Promise<CollaborativeFlushReceiptLike>;
  save(options?: {
    readonly through?: bigint | undefined;
    readonly signal?: AbortSignal | undefined;
  }): Promise<CollaborativeSaveReceiptLike>;
  exportLocalCopy(options?: {
    readonly signal?: AbortSignal | undefined;
  }): Promise<CollaborativeExportLocalCopyLike>;
  undo(options?: {
    readonly transactionId?: string | undefined;
    readonly signal?: AbortSignal | undefined;
  }): Promise<CollaborativePendingTxLike | null>;
  redo(options?: {
    readonly transactionId?: string | undefined;
    readonly signal?: AbortSignal | undefined;
  }): Promise<CollaborativePendingTxLike | null>;
}

export interface OpenCollaborativeDocumentOptions extends NodeCallOptions {
  readonly allowedCapabilities?: readonly CollaborationCapability[] | undefined;
}

/** Restricted headless/Agent document session backed by a collaboration room. */
export interface CollaborativeDocumentSession {
  readonly mode: "collaborative";
  readonly documentId: string;
  readonly format: OfficeFormat | null;
  readonly revision: number;
  readonly capabilities: readonly CollaborationCapability[];
  readonly readOnly: boolean;
  readonly isClosed: boolean;
  getSnapshot(): CollaborativeRoomSnapshotLike;
  submitTransaction(
    input: CollaborativeLocalTransactionInputLike,
    options?: NodeCallOptions,
  ): Promise<CollaborativePendingTxLike>;
  submitOps(
    ops: readonly CollaborationBatchOp[],
    options?: NodeCallOptions & {
      readonly txId?: string | undefined;
      readonly targets?: readonly string[] | undefined;
    },
  ): Promise<CollaborativePendingTxLike>;
  setCell(
    sheet: string,
    cell: string,
    value: string | number | boolean | null,
    options?: NodeCallOptions & { readonly txId?: string | undefined },
  ): Promise<CollaborativePendingTxLike>;
  setFormula(
    sheet: string,
    cell: string,
    formula: string,
    options?: NodeCallOptions & { readonly txId?: string | undefined },
  ): Promise<CollaborativePendingTxLike>;
  flush(options?: NodeCallOptions): Promise<CollaborativeFlushReceiptLike>;
  save(path?: string | URL, options?: NodeCallOptions): Promise<never>;
  saveRoom(
    options?: NodeCallOptions & { readonly through?: bigint | undefined },
  ): Promise<CollaborativeSaveReceiptLike>;
  saveBytes(options?: NodeCallOptions): Promise<Uint8Array>;
  exportLocalCopy(
    options?: NodeCallOptions,
  ): Promise<CollaborativeExportLocalCopyLike>;
  undo(
    options?: NodeCallOptions & { readonly transactionId?: string | undefined },
  ): Promise<CollaborativePendingTxLike | null>;
  redo(
    options?: NodeCallOptions & { readonly transactionId?: string | undefined },
  ): Promise<CollaborativePendingTxLike | null>;
  close(): Promise<void>;
}

export interface CollabWasmSessionLike {
  readonly closed: boolean;
  call(
    req: Readonly<Record<string, unknown>>,
    inputs?: readonly Uint8Array[],
    signal?: AbortSignal,
  ): {
    readonly value: unknown;
    readonly outputs: readonly Uint8Array<ArrayBuffer>[];
  };
  close(): void;
}
export interface CollabWasmRuntime {
  readonly engine: EngineHandle;
  readonly SessionCtor: new (engine: EngineHandle) => CollabWasmSessionLike;
}
export interface SheetRef {
  readonly id: string;
  readonly name: string;
}
export interface CommittedRecord extends CollaborationCommitAck {
  readonly payload: Uint8Array;
  readonly ops: readonly CollaborationBatchOp[];
}
export interface PendingRecord {
  readonly candidate: CollaborationCandidate;
  readonly ops: readonly CollaborationBatchOp[];
  readonly payload: Uint8Array;
  readonly session: CollabWasmSessionLike;
}

export const sha256Hex = (b: Uint8Array): string =>
  createHash("sha256").update(b).digest("hex");
export const isRecord = (v: unknown): v is Record<string, unknown> =>
  typeof v === "object" && v !== null && !Array.isArray(v);
export const isFormat = (v: unknown): v is OfficeFormat =>
  v === "docx" || v === "xlsx" || v === "pptx" || v === "pdf";
export const isWocb = (b: Uint8Array): boolean =>
  b.byteLength >= 4 &&
  b[0] === WOCB_MAGIC[0] &&
  b[1] === WOCB_MAGIC[1] &&
  b[2] === WOCB_MAGIC[2] &&
  b[3] === WOCB_MAGIC[3];
export const err = (
  code: string,
  message: string,
  stage: "input" | "open" | "save" | "engine" = "input",
): DocumentError => new DocumentError(code, message, "", -1, stage);
export const signalOpt = (signal?: AbortSignal): NodeCallOptions | undefined =>
  signal !== undefined ? { signal } : undefined;

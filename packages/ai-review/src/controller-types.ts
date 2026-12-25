import type {
  TransactionFormat,
  TransactionPreview,
} from "@wasmoffice/web-core/transaction";
import type { AiPolicy } from "./policy.js";
import type { EgressSummary } from "./redaction.js";
import type { AiTransport } from "./transport.js";

export type AiReceiptStatus =
  | "idle"
  | "suggested"
  | "modified"
  | "saved"
  | "discarded"
  | "aborted"
  | "failed";

export interface AiReceipt {
  readonly status: AiReceiptStatus;
  readonly summary: string;
  readonly detail?: string | undefined;
  readonly candidateId?: string | undefined;
  readonly committedRevision?: number | undefined;
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
  readonly savedRevision?: number | undefined;
}

export interface AiFindingView {
  readonly id: string;
  readonly code: string;
  readonly severity: string;
  readonly classification: string;
  readonly objectId: string;
  readonly location: unknown;
  readonly unit: string;
  readonly reason: string;
  readonly evidence: unknown;
  readonly hiddenTainted: boolean;
  readonly taintedSources: readonly string[];
  readonly suggestedBatch: readonly Readonly<Record<string, unknown>>[] | null;
}

export interface AiAuditReportView {
  readonly revision: number;
  readonly unit: string;
  readonly findings: readonly AiFindingView[];
  readonly truncated: boolean;
  readonly scannedObjects: number;
}

export interface AiDiffItemView {
  readonly id: string;
  readonly kind: string;
  readonly location: string;
  readonly summary: string;
  readonly before?: string | undefined;
  readonly after?: string | undefined;
}

export interface AiCommandPreviewView {
  readonly operation: string;
  readonly detail: string;
}

export interface AiDiffSummary {
  readonly diffId: string;
  readonly total: number;
  readonly truncated: boolean;
  readonly unrefinedCount: number;
  readonly leftRevision: number;
  readonly rightRevision: number;
  readonly items: readonly AiDiffItemView[];
}

export interface AiConfirmationTuple {
  readonly documentId: string;
  readonly revision: number;
  readonly selectionGeneration: number;
  readonly candidateId: string;
}

export interface AiProposalPreview {
  readonly summary: string;
  readonly rationale?: string | undefined;
  readonly model?: string | undefined;
  readonly preview: TransactionPreview;
  readonly diff: AiDiffSummary | null;
  readonly diffError: string | null;
  readonly commandPreview: readonly AiCommandPreviewView[];
  readonly commandPreviewTruncated: boolean;
  readonly uncoveredOperations: readonly string[];
  readonly tuple: AiConfirmationTuple;
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
}

export interface AiReviewState {
  readonly busy: boolean;
  readonly streamText: string;
  readonly outline: unknown;
  readonly scopeItems: readonly Record<string, unknown>[];
  readonly audit: AiAuditReportView | null;
  readonly egressSummary: EgressSummary | null;
  readonly pending: AiProposalPreview | null;
  readonly receipt: AiReceipt;
  readonly canUndoApproved: boolean;
  readonly hasTransport: boolean;
  readonly egressEnabled: boolean;
  readonly error: string | null;
}

export interface AiReviewControllerOptions {
  readonly policy?: AiPolicy | undefined;
  readonly transport?: AiTransport | undefined;
  readonly defaultTrackingAuthor?: string | undefined;
  readonly defaultTrackingDate?: (() => string) | undefined;
  readonly profile?: Readonly<Record<string, string>> | undefined;
}

export const OUTLINE_OPS: Readonly<Record<TransactionFormat, string>> = {
  docx: "outlineDocx",
  xlsx: "outlineXlsx",
  pptx: "outlinePptx",
  pdf: "outlinePdf",
};

export const SCOPE_OPS: Readonly<Record<TransactionFormat, string>> = {
  docx: "readDocxScope",
  xlsx: "readXlsxScope",
  pptx: "readPptxScope",
  pdf: "readPdfScope",
};

export const AUDIT_OPS: Readonly<Record<TransactionFormat, string>> = {
  docx: "auditDocx",
  xlsx: "auditXlsx",
  pptx: "auditPptx",
  pdf: "auditPdf",
};

export const COMPARE_OPS: Readonly<
  Record<
    Exclude<TransactionFormat, "pdf">,
    { compare: string; page: string; close: string }
  >
> = {
  docx: {
    compare: "compareDocx",
    page: "getDocxDiffPage",
    close: "closeDocxDiff",
  },
  xlsx: {
    compare: "compareXlsx",
    page: "getXlsxDiffPage",
    close: "closeXlsxDiff",
  },
  pptx: {
    compare: "comparePptx",
    page: "getPptxDiffPage",
    close: "closePptxDiff",
  },
};

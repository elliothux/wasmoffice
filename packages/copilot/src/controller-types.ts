import type { MemoryEntry, ToolReceipt } from "@wasmoffice/agent-core";
import type { DocumentLocation } from "@wasmoffice/wasm/inspect";
import type { PluginFormat } from "@wasmoffice/web-core/plugins";
import type { TransactionPreview } from "@wasmoffice/web-core/transaction";
import type { InlineSuggestionState } from "./commands.js";
import type { CopilotSettingsSnapshot } from "./settings.js";

export type CopilotStatus =
  | "idle"
  | "streaming"
  | "waiting_approval"
  | "offline"
  | "failed"
  | "cancelled"
  | "applied"
  | "saved"
  | "undone";

export type CopilotToolState = "pending" | "running" | "done" | "error";

export interface CopilotToolActivity {
  readonly id: string;
  readonly name: string;
  readonly summary: string;
  readonly state: CopilotToolState;
  readonly error?: string | undefined;
}

export interface CopilotCitation {
  readonly id: string;
  readonly label: string;
  readonly location: DocumentLocation;
  readonly revision: number;
  readonly contentRevision?: string | undefined;
  readonly snippet?: string | undefined;
}

export type CopilotDeckStageId =
  "style" | "outline" | "pages" | "audit" | "build";

export type CopilotDeckStageStatus = "pending" | "running" | "done" | "failed";

export interface CopilotDeckStep {
  readonly id: CopilotDeckStageId;
  readonly label: string;
  readonly status: CopilotDeckStageStatus;
  readonly detail?: string | undefined;
}

export interface CopilotDeckThumbnail {
  readonly pageNumber: number;
  readonly title: string;
  readonly archetype?: string | undefined;
  readonly status: "pending" | "ready" | "warning" | "failed";
  readonly previewDataUrl?: string | undefined;
}

export interface CopilotDeckProgress {
  readonly topic: string;
  readonly deckId?: string | undefined;
  readonly steps: readonly CopilotDeckStep[];
  readonly thumbnails: readonly CopilotDeckThumbnail[];
  readonly activePage?: number | undefined;
}

export interface CopilotMessage {
  readonly id: string;
  readonly role: "user" | "assistant";
  readonly text: string;
  readonly streaming?: boolean | undefined;
  readonly error?: string | undefined;
  readonly scopeQuote?: string | undefined;
  readonly tools: readonly CopilotToolActivity[];
  readonly deckProgress?: CopilotDeckProgress | undefined;
  readonly citations: readonly CopilotCitation[];
  readonly receipt?: ToolReceipt | undefined;
  readonly replayed?: boolean | undefined;
  readonly model?: string | undefined;
  readonly timestamp: number;
}

export interface CopilotCandidateDiffEntry {
  readonly operation: string;
  readonly target?: string | undefined;
  readonly before?: string | undefined;
  readonly after?: string | undefined;
  readonly detail: string;
}

export interface CopilotCandidate {
  readonly id: string;
  readonly label: string;
  readonly diffSummary: string;
  readonly diffEntries: readonly CopilotCandidateDiffEntry[];
  readonly diffTruncated: boolean;
  readonly diffSource: "engine-diff" | "command-preview" | "none";
  readonly format: PluginFormat;
  readonly mode: "tracked-revision" | "candidate-diff";
  readonly trackingAuthor?: string | undefined;
  readonly preview: TransactionPreview;
  readonly status: "pending" | "approved" | "rejected";
  readonly revision: number;
  readonly contentRevision?: number | undefined;
}

export interface CopilotTranscriptEntry {
  readonly id?: string | undefined;
  readonly role: "user" | "assistant";
  readonly text: string;
  readonly scopeQuote?: string | undefined;
  readonly tools?: readonly CopilotToolActivity[] | undefined;
  readonly deckProgress?: CopilotDeckProgress | undefined;
  readonly citations?: readonly CopilotCitation[] | undefined;
  readonly receipt?: ToolReceipt | undefined;
  readonly model?: string | undefined;
  readonly timestamp?: number | undefined;
}

export type CopilotCitationJumpResult =
  | { readonly ok: true }
  | {
      readonly ok: false;
      readonly code: "STALE_CITATION" | "UNAVAILABLE";
      readonly message: string;
    };

export interface CopilotState {
  readonly documentId: string;
  readonly format: PluginFormat;
  readonly revision: number;
  readonly contentRevision?: string | undefined;
  readonly selection: string;
  readonly messages: readonly CopilotMessage[];
  readonly pendingCandidate: CopilotCandidate | null;
  readonly inlineSuggestion: InlineSuggestionState;
  readonly settings: CopilotSettingsSnapshot;
  readonly memory: readonly MemoryEntry[];
  readonly status: CopilotStatus;
  readonly busy: boolean;
  readonly error: string | null;
  readonly warning: string | null;
  readonly lastReceipt: ToolReceipt | null;
  readonly receipts: readonly ToolReceipt[];
  readonly canUndo: boolean;
  readonly activeModel: string;
  readonly modelSwitchNotice: string | null;
}

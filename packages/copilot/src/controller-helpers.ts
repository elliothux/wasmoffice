import {
  AgentError,
  checkCitation,
  wrapUntrustedDocumentContent,
  type AgentMessage,
  type MemoryEntry,
  type ToolReceipt,
} from "@wasmoffice/agent-core";
import { DocumentError } from "@wasmoffice/wasm";
import type {
  PluginFormat,
  WebPluginContext,
} from "@wasmoffice/web-core/plugins";
import type {
  TransactionBuilder,
  TransactionResult,
} from "@wasmoffice/web-core/transaction";
import type {
  CopilotCandidate,
  CopilotCitation,
  CopilotCitationJumpResult,
  CopilotMessage,
  CopilotTranscriptEntry,
} from "./controller-types.js";

export function asPluginFormat(raw: string): PluginFormat {
  if (raw === "docx" || raw === "xlsx" || raw === "pptx" || raw === "pdf") {
    return raw;
  }
  return "docx";
}

export function isOfflineError(error: unknown): boolean {
  if (error instanceof AgentError && error.code === "OFFLINE") return true;
  if (typeof navigator !== "undefined" && navigator.onLine === false) {
    return true;
  }
  if (
    error instanceof TypeError &&
    /fetch|network|offline/i.test(error.message)
  ) {
    return true;
  }
  return false;
}

export function isAbortError(error: unknown, signal?: AbortSignal): boolean {
  if (signal?.aborted) return true;
  if (error instanceof AgentError && error.code === "CANCELLED") return true;
  return error instanceof Error && error.name === "AbortError";
}

export function buildAgentMessages(params: {
  readonly format: PluginFormat;
  readonly prompt: string;
  readonly scopeQuote?: string | undefined;
  readonly activeSkills?: readonly string[] | undefined;
  readonly memories: readonly MemoryEntry[];
  readonly history: readonly CopilotMessage[];
}): readonly AgentMessage[] {
  const systemParts = [
    `You are WasmOffice Copilot assisting with a ${params.format.toUpperCase()} document.`,
    "Never claim changes were edited or saved without a committed tool receipt.",
  ];
  if (params.activeSkills && params.activeSkills.length > 0) {
    systemParts.push(`Active skills: ${params.activeSkills.join(", ")}.`);
  }
  if (params.memories.length > 0) {
    systemParts.push(
      `Session memory:\n${params.memories.map((m) => `- ${m.key}: ${m.value}`).join("\n")}`,
    );
  }
  const messages: AgentMessage[] = [
    { role: "system", content: systemParts.join("\n") },
  ];
  for (const msg of params.history.slice(-8)) {
    if (msg.text.trim().length === 0) continue;
    messages.push({ role: msg.role, content: msg.text });
  }
  const userContent = params.scopeQuote
    ? `${params.prompt}\n\n${wrapUntrustedDocumentContent("selection", params.scopeQuote)}`
    : params.prompt;
  messages.push({ role: "user", content: userContent });
  return messages;
}

export function attachReceiptToLastAssistant(
  messages: readonly CopilotMessage[],
  receipt: ToolReceipt,
): readonly CopilotMessage[] {
  const next = [...messages];
  for (let i = next.length - 1; i >= 0; i -= 1) {
    const msg = next[i];
    if (msg && msg.role === "assistant") {
      next[i] = { ...msg, receipt };
      return next;
    }
  }
  return next;
}

export function restoreTranscriptEntries(
  entries: readonly CopilotTranscriptEntry[],
  seenReceiptIds: Set<string>,
  existingReceipts: readonly ToolReceipt[],
  existingLastReceipt: ToolReceipt | null,
  makeId: (role: "user" | "assistant") => string,
): {
  readonly messages: readonly CopilotMessage[];
  readonly receipts: readonly ToolReceipt[];
  readonly lastReceipt: ToolReceipt | null;
} {
  const messages: CopilotMessage[] = [];
  const receipts: ToolReceipt[] = [...existingReceipts];
  let lastReceipt = existingLastReceipt;

  for (const entry of entries) {
    const id = entry.id ?? makeId(entry.role);
    const validReceipt =
      entry.receipt?.committed === true ? entry.receipt : undefined;
    if (validReceipt && !seenReceiptIds.has(validReceipt.receiptId)) {
      seenReceiptIds.add(validReceipt.receiptId);
      receipts.push(validReceipt);
      lastReceipt = validReceipt;
    }
    messages.push({
      id,
      role: entry.role,
      text: entry.text,
      streaming: false,
      replayed: true,
      scopeQuote: entry.scopeQuote,
      tools: entry.tools ? [...entry.tools] : [],
      deckProgress: entry.deckProgress,
      citations: entry.citations ? [...entry.citations] : [],
      receipt: validReceipt,
      model: entry.model,
      timestamp: entry.timestamp ?? Date.now(),
    });
  }

  return { messages, receipts, lastReceipt };
}

export interface CandidatePreviewParams {
  readonly ctx: WebPluginContext;
  readonly format: PluginFormat;
  readonly candidateId: string;
  readonly label: string;
  readonly diffSummary: string;
  readonly build: (tx: TransactionBuilder) => void;
  readonly defaultAuthor: string;
  readonly trackingAuthor?: string | undefined;
}

export async function createCandidatePreview(
  params: CandidatePreviewParams,
): Promise<CopilotCandidate> {
  if (!params.ctx.previewTransaction) {
    throw new DocumentError(
      "unavailable",
      "Host does not provide previewTransaction",
      "",
      -1,
    );
  }
  if (params.ctx.isReplaying()) {
    throw new DocumentError(
      "replay-blocked",
      "Cannot stage candidate edits during recovery replay",
      "",
      -1,
    );
  }
  const mode = params.format === "docx" ? "tracked-revision" : "candidate-diff";
  const author =
    mode === "tracked-revision"
      ? (params.trackingAuthor ?? params.defaultAuthor)
      : undefined;
  const preview = await params.ctx.previewTransaction(
    params.label,
    params.build,
    author !== undefined ? { trackingAuthor: author } : undefined,
  );
  return {
    id: params.candidateId,
    label: params.label,
    diffSummary: params.diffSummary,
    format: params.format,
    mode,
    trackingAuthor: author,
    preview,
    status: "pending",
    revision: params.ctx.getRevision(),
    contentRevision: preview.contentRevision,
  };
}

export function buildCommittedReceipt(
  candidate: CopilotCandidate,
  result: TransactionResult,
  undoable: boolean,
): ToolReceipt {
  return {
    receiptId: `rcpt_${result.revision}_${candidate.id}`,
    committed: true,
    revision: result.revision,
    contentRevision: result.contentRevision,
    summary: candidate.label,
    appliedSteps: result.appliedSteps,
    undoable,
    timestamp: new Date().toISOString(),
  };
}

export async function verifyAndJumpToCitation(
  ctx: WebPluginContext,
  citation: CopilotCitation,
  currentContentRevision?: string | undefined,
): Promise<CopilotCitationJumpResult> {
  const currentRevision = ctx.getRevision();
  const check = checkCitation(
    citation.location,
    currentRevision,
    currentContentRevision,
  );
  const revMismatch =
    citation.revision !== currentRevision ||
    (citation.contentRevision !== undefined &&
      currentContentRevision !== undefined &&
      citation.contentRevision !== currentContentRevision);

  if (!check.valid || revMismatch) {
    const message = !check.valid
      ? check.error.message
      : `Citation revision ${citation.revision} does not match current revision ${currentRevision}.`;
    return { ok: false, code: "STALE_CITATION", message };
  }
  if (!ctx.reveal) {
    return {
      ok: false,
      code: "UNAVAILABLE",
      message: "Host does not support reveal navigation.",
    };
  }
  const revealResult = await ctx.reveal(citation.location);
  if (revealResult.status === "stale") {
    return {
      ok: false,
      code: "STALE_CITATION",
      message: revealResult.reason ?? "Citation target is stale.",
    };
  }
  if (revealResult.status !== "revealed") {
    return {
      ok: false,
      code: "UNAVAILABLE",
      message:
        revealResult.reason ??
        `Unable to reveal citation (${revealResult.status}).`,
    };
  }
  return { ok: true };
}

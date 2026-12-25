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
  CopilotCandidateDiffEntry,
  CopilotCitation,
  CopilotCitationJumpResult,
  CopilotMessage,
  CopilotState,
  CopilotToolActivity,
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

const MAX_DIFF_PREVIEW_ITEMS = 20;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function asCompactText(value: unknown): string | undefined {
  if (typeof value === "string") {
    return value.length > 120 ? `${value.slice(0, 120)}…` : value;
  }
  if (typeof value === "number" || typeof value === "boolean") {
    return String(value);
  }
  return undefined;
}

function formatDiffValue(value: unknown): string | undefined {
  const direct = asCompactText(value);
  if (direct !== undefined) return direct;
  if (value === undefined) return undefined;
  if (value === null) return "";
  if (isRecord(value) && typeof value.kind === "string") {
    if (value.kind === "blank") return "";
    const inner = asCompactText(value.value);
    if (inner !== undefined) return inner;
    if (value.value === null || value.value === undefined) return "";
  }
  try {
    const raw = JSON.stringify(value);
    return raw !== undefined
      ? raw.length > 120
        ? `${raw.slice(0, 120)}…`
        : raw
      : undefined;
  } catch {
    return undefined;
  }
}

function formatSheetCellTarget(
  sheet: string | undefined,
  address: string | undefined,
): string | undefined {
  if (sheet && address) return `${sheet}!${address}`;
  return address ?? sheet;
}

function extractCommandTarget(
  cmd: Record<string, unknown>,
): string | undefined {
  const sheet =
    typeof cmd.sheetId === "string" && cmd.sheetId.length > 0
      ? cmd.sheetId
      : typeof cmd.sheet === "string" && cmd.sheet.length > 0
        ? cmd.sheet
        : undefined;
  if (typeof cmd.address === "string" && cmd.address.length > 0) {
    return formatSheetCellTarget(sheet, cmd.address);
  }
  if (typeof cmd.cell === "string" && cmd.cell.length > 0) {
    return formatSheetCellTarget(sheet, cmd.cell);
  }
  if (typeof cmd.range === "string" && cmd.range.length > 0) {
    return formatSheetCellTarget(sheet, cmd.range);
  }
  if (typeof cmd.part === "string" && cmd.part.length > 0) return cmd.part;
  if (typeof cmd.first === "number") {
    const span =
      typeof cmd.last === "number" && cmd.last !== cmd.first
        ? `${cmd.first}-${cmd.last}`
        : `${cmd.first}`;
    return formatSheetCellTarget(sheet, span);
  }
  if (sheet) return sheet;
  if (typeof cmd.slideIndex === "number") return `slide ${cmd.slideIndex + 1}`;
  if (typeof cmd.page === "number") return `page ${cmd.page + 1}`;
  if (isRecord(cmd.selection) && isRecord(cmd.selection.anchor)) {
    const anchor = cmd.selection.anchor;
    if (typeof anchor.paragraph === "string") {
      return typeof anchor.offset === "number"
        ? `${anchor.paragraph}:${anchor.offset}`
        : anchor.paragraph;
    }
  }
  return undefined;
}

const VALUE_ONLY_XLSX_CELL_OPS = new Set(["setXlsxCell", "clearXlsxCells"]);

function isFormulaCommand(cmd: Readonly<Record<string, unknown>>): boolean {
  if (typeof cmd.formula === "string" && cmd.formula.length > 0) return true;
  if (typeof cmd.value === "string" && cmd.value.startsWith("=")) {
    return cmd.literal !== true;
  }
  return false;
}

function commandRequiresPreview(
  cmd: Readonly<Record<string, unknown>>,
): boolean {
  if (
    cmd.formula !== undefined ||
    cmd.style !== undefined ||
    cmd.format !== undefined ||
    cmd.patch !== undefined ||
    cmd.numberFormat !== undefined
  ) {
    return true;
  }
  const op =
    typeof cmd.op === "string"
      ? cmd.op
      : typeof cmd.operation === "string"
        ? cmd.operation
        : "";
  if (!VALUE_ONLY_XLSX_CELL_OPS.has(op)) return true;
  if (op === "setXlsxCell") {
    return isFormulaCommand(cmd);
  }
  if (op === "clearXlsxCells") {
    const mode = typeof cmd.mode === "string" ? cmd.mode : "contents";
    return mode !== "contents";
  }
  return false;
}

function buildCommandDiffEntries(
  commands: readonly Readonly<Record<string, unknown>>[],
): CopilotCandidateDiffEntry[] {
  const entries: CopilotCandidateDiffEntry[] = [];
  for (const cmd of commands) {
    const operation =
      typeof cmd.op === "string"
        ? cmd.op
        : typeof cmd.operation === "string"
          ? cmd.operation
          : "command";
    const target = extractCommandTarget(cmd);
    const before = formatDiffValue(
      cmd.find ??
        cmd.search ??
        cmd.oldText ??
        cmd.previousValue ??
        cmd.oldValue,
    );
    const after = formatDiffValue(
      cmd.replace ??
        cmd.replacement ??
        cmd.text ??
        cmd.formula ??
        cmd.value ??
        cmd.newValue ??
        cmd.format ??
        (typeof cmd.width === "number" ? `width=${cmd.width}` : undefined) ??
        (typeof cmd.height === "number" ? `height=${cmd.height}` : undefined) ??
        cmd.patch,
    );
    const detail =
      before !== undefined && after !== undefined
        ? `${operation}: "${before}" → "${after}"`
        : after !== undefined
          ? target
            ? `${operation} (${target}): "${after}"`
            : `${operation}: "${after}"`
          : target
            ? `${operation} (${target})`
            : operation;
    entries.push({
      operation,
      ...(target !== undefined ? { target } : {}),
      ...(before !== undefined ? { before } : {}),
      ...(after !== undefined ? { after } : {}),
      detail,
    });
  }
  return entries;
}

function entryFromXlsxSummaryCell(
  item: unknown,
): CopilotCandidateDiffEntry | undefined {
  if (!isRecord(item)) return undefined;
  const sheetId =
    typeof item.sheetId === "string" && item.sheetId.length > 0
      ? item.sheetId
      : typeof item.sheet === "string" && item.sheet.length > 0
        ? item.sheet
        : undefined;
  const address =
    typeof item.address === "string" && item.address.length > 0
      ? item.address
      : typeof item.cell === "string" && item.cell.length > 0
        ? item.cell
        : undefined;
  const target = formatSheetCellTarget(sheetId, address);
  if (!target) return undefined;
  const beforeVal = formatDiffValue(item.before ?? item.oldValue);
  const afterVal = formatDiffValue(item.after ?? item.newValue);
  const beforeFormula =
    typeof item.beforeFormula === "string" && item.beforeFormula.length > 0
      ? asCompactText(item.beforeFormula)
      : undefined;
  const afterFormula =
    typeof item.afterFormula === "string" && item.afterFormula.length > 0
      ? asCompactText(item.afterFormula)
      : undefined;
  const formulaRemoved =
    beforeFormula !== undefined && afterFormula === undefined;
  const formulaChanged = formulaRemoved || afterFormula !== undefined;
  const before = formulaChanged ? (beforeFormula ?? beforeVal) : beforeVal;
  const after = formulaRemoved
    ? afterVal !== undefined && afterVal.length > 0
      ? `${afterVal} (constant; formula removed)`
      : "(formula removed)"
    : (afterFormula ?? afterVal);
  const operation =
    typeof item.operation === "string"
      ? item.operation
      : formulaChanged
        ? "formula"
        : typeof item.kind === "string"
          ? item.kind
          : "cell";
  const valueNote =
    !formulaRemoved &&
    afterFormula !== undefined &&
    (beforeVal !== undefined || afterVal !== undefined) &&
    beforeVal !== afterVal
      ? ` (value: "${beforeVal ?? ""}" → "${afterVal ?? ""}")`
      : "";
  const detail =
    before !== undefined || after !== undefined
      ? `${target}: "${before ?? ""}" → "${after ?? ""}"${formulaRemoved ? " (formula removed)" : valueNote}`
      : `${operation} (${target})`;
  return {
    operation,
    target,
    ...(before !== undefined ? { before } : {}),
    ...(after !== undefined ? { after } : {}),
    detail,
  };
}

function entryFromSummaryItem(
  item: unknown,
): CopilotCandidateDiffEntry | undefined {
  if (!isRecord(item)) return undefined;
  const operation =
    typeof item.operation === "string"
      ? item.operation
      : typeof item.kind === "string"
        ? item.kind
        : typeof item.type === "string"
          ? item.type
          : "change";
  const target =
    asCompactText(item.target) ??
    asCompactText(item.location) ??
    asCompactText(item.path) ??
    formatSheetCellTarget(
      asCompactText(item.sheetId) ?? asCompactText(item.sheet),
      asCompactText(item.address) ?? asCompactText(item.cell),
    ) ??
    asCompactText(item.part);
  const before = formatDiffValue(item.before ?? item.oldValue ?? item.oldText);
  const after = formatDiffValue(item.after ?? item.newValue ?? item.newText);
  const detail =
    asCompactText(item.summary ?? item.message ?? item.description) ??
    (before !== undefined || after !== undefined
      ? `${operation}: "${before ?? ""}" → "${after ?? ""}"`
      : target
        ? `${operation} (${target})`
        : operation);
  return {
    operation,
    ...(target !== undefined ? { target } : {}),
    ...(before !== undefined ? { before } : {}),
    ...(after !== undefined ? { after } : {}),
    detail,
  };
}

function deriveCandidateDiffEntries(preview: {
  readonly summary: unknown;
  readonly commands: readonly Readonly<Record<string, unknown>>[];
}): {
  readonly diffEntries: readonly CopilotCandidateDiffEntry[];
  readonly diffTruncated: boolean;
  readonly diffSource: "engine-diff" | "command-preview" | "none";
} {
  const summaryTruncated =
    isRecord(preview.summary) && preview.summary.truncated === true;

  if (isRecord(preview.summary)) {
    const rawCells = Array.isArray(preview.summary.cells)
      ? preview.summary.cells
      : undefined;
    if (rawCells && rawCells.length > 0) {
      const parsed: CopilotCandidateDiffEntry[] = [];
      for (const raw of rawCells) {
        const entry = entryFromXlsxSummaryCell(raw);
        if (entry) parsed.push(entry);
      }
      if (parsed.length > 0) {
        const countTruncated =
          typeof preview.summary.changedCells === "number" &&
          preview.summary.changedCells > rawCells.length;
        const supplementalEntries = buildCommandDiffEntries(
          preview.commands.filter(commandRequiresPreview),
        );
        if (supplementalEntries.length > 0) {
          const totalCount = parsed.length + supplementalEntries.length;
          const maxCells = Math.max(
            0,
            MAX_DIFF_PREVIEW_ITEMS - supplementalEntries.length,
          );
          const combined =
            totalCount > MAX_DIFF_PREVIEW_ITEMS
              ? [...parsed.slice(0, maxCells), ...supplementalEntries]
              : [...parsed, ...supplementalEntries];
          return {
            diffEntries: combined.slice(0, MAX_DIFF_PREVIEW_ITEMS),
            diffTruncated:
              summaryTruncated ||
              countTruncated ||
              totalCount > MAX_DIFF_PREVIEW_ITEMS,
            diffSource: "command-preview",
          };
        }
        return {
          diffEntries: parsed.slice(0, MAX_DIFF_PREVIEW_ITEMS),
          diffTruncated:
            summaryTruncated ||
            countTruncated ||
            parsed.length > MAX_DIFF_PREVIEW_ITEMS,
          diffSource: "engine-diff",
        };
      }
    }

    const rawList = Array.isArray(preview.summary.changes)
      ? preview.summary.changes
      : Array.isArray(preview.summary.diffs)
        ? preview.summary.diffs
        : Array.isArray(preview.summary.items)
          ? preview.summary.items
          : undefined;
    if (rawList && rawList.length > 0) {
      const parsed: CopilotCandidateDiffEntry[] = [];
      for (const raw of rawList) {
        const entry = entryFromSummaryItem(raw);
        if (entry) parsed.push(entry);
      }
      if (parsed.length > 0) {
        return {
          diffEntries: parsed.slice(0, MAX_DIFF_PREVIEW_ITEMS),
          diffTruncated:
            summaryTruncated || parsed.length > MAX_DIFF_PREVIEW_ITEMS,
          diffSource: "engine-diff",
        };
      }
    }
  }

  if (preview.commands.length > 0) {
    const entries = buildCommandDiffEntries(preview.commands);
    return {
      diffEntries: entries.slice(0, MAX_DIFF_PREVIEW_ITEMS),
      diffTruncated:
        summaryTruncated || entries.length > MAX_DIFF_PREVIEW_ITEMS,
      diffSource: "command-preview",
    };
  }

  return {
    diffEntries: [],
    diffTruncated: summaryTruncated,
    diffSource: "none",
  };
}

export interface CandidatePreviewParams {
  readonly ctx: WebPluginContext;
  readonly format: PluginFormat;
  readonly candidateId: string;
  readonly label: string;
  readonly diffSummary?: string | undefined;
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
  const derived = deriveCandidateDiffEntries({
    summary: preview.summary,
    commands: preview.commands,
  });
  return {
    id: params.candidateId,
    label: params.label,
    diffSummary: params.diffSummary ?? "",
    diffEntries: derived.diffEntries,
    diffTruncated: derived.diffTruncated,
    diffSource: derived.diffSource,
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

export function applyToolActivityUpdate(
  messages: readonly CopilotMessage[],
  toolCallId: string,
  updater: (tool: CopilotToolActivity) => CopilotToolActivity,
): readonly CopilotMessage[] | null {
  let changed = false;
  const next = messages.map((msg) => {
    if (!msg.tools.some((t) => t.id === toolCallId)) return msg;
    changed = true;
    return {
      ...msg,
      tools: msg.tools.map((tool) =>
        tool.id === toolCallId ? updater(tool) : tool,
      ),
    };
  });
  return changed ? next : null;
}

export function appendProposedToolCalls(
  tools: readonly CopilotToolActivity[],
  calls: readonly { readonly id: string; readonly name: string }[],
): readonly CopilotToolActivity[] {
  const additions: CopilotToolActivity[] = [];
  for (const call of calls) {
    if (
      !tools.some((t) => t.id === call.id) &&
      !additions.some((t) => t.id === call.id)
    ) {
      additions.push({
        id: call.id,
        name: call.name,
        summary: `Proposed: ${call.name}`,
        state: "pending",
      });
    }
  }
  return additions.length > 0 ? [...tools, ...additions] : tools;
}

export function computeHostStatePatch(
  ctx: WebPluginContext,
  state: CopilotState,
  contentRevision: string | undefined,
  approvedRevision: number | null,
): {
  readonly patch: Partial<CopilotState>;
  readonly clearApprovedRevision: boolean;
} {
  const documentId = ctx.getDocumentId();
  const revision = ctx.getRevision();
  const selection = ctx.getSelection();
  const patch: { -readonly [K in keyof CopilotState]?: CopilotState[K] } = {};
  if (documentId !== state.documentId) patch.documentId = documentId;
  if (revision !== state.revision) patch.revision = revision;
  if (contentRevision !== state.contentRevision) {
    patch.contentRevision = contentRevision;
  }
  if (selection !== state.selection) patch.selection = selection;
  if (
    state.lastReceipt?.committed === true &&
    state.status === "applied" &&
    (ctx.getSavedRevision?.() ?? 0) >= state.lastReceipt.revision &&
    !(ctx.isModified?.() ?? true)
  ) {
    patch.status = "saved";
  }
  let clearApprovedRevision = false;
  if (approvedRevision !== null && revision !== approvedRevision) {
    clearApprovedRevision = true;
    patch.canUndo = false;
  }
  return { patch, clearApprovedRevision };
}

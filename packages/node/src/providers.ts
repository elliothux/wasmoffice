import type {
  EditState,
  ProtocolDocxProofingConflictGroup,
  ProtocolDocxProofingDuplicate,
  ProtocolDocxProofingFragment,
  ProtocolDocxProofingScopeResult,
  ProtocolDocxProofingValidatedSuggestion,
  ProtocolInsertDocxProviderCitationResult,
  ProtocolValidateDocxProofingSuggestionsResult,
} from "@wasmoffice/docx/core";
import type {
  ProtocolApplyPdfOcrLayerResult,
  ProtocolClearPdfOcrLayerResult,
  ProtocolExportSearchablePdfResult,
} from "@wasmoffice/pdf/core";
import { DocumentError } from "@wasmoffice/wasm";
import type { Docx } from "./docx.js";
import type { NodeCallOptions } from "./io.js";
import {
  assertOcrMaxPixelsBudget,
  createBoundedPdfOcrImageProvider,
  resolveOcrImagePixels,
  type BoundedPdfOcrImageProviderOptions,
  type NodeOcrImageProvider,
  type NodeOcrImageProviderContext,
  type NodeOcrImageResult,
} from "./ocr-budget.js";
import type { Pdf } from "./pdf.js";
import { getSessionHandle, type NodeSessionHandle } from "./pool.js";

export {
  createBoundedPdfOcrImageProvider,
  type BoundedPdfOcrImageProviderOptions,
  type NodeOcrImageProvider,
  type NodeOcrImageProviderContext,
  type NodeOcrImageResult,
};

export type NodeProviderKind = "ocr" | "proofing" | "citation";

export interface NodeProviderBudgets {
  readonly maxPages: number;
  readonly maxPixels: number;
  readonly maxCharacters: number;
  readonly timeoutMs: number;
  readonly maxResponseBytes: number;
}

export const DEFAULT_NODE_PROVIDER_BUDGETS: Readonly<NodeProviderBudgets> =
  Object.freeze({
    maxPages: 10,
    maxPixels: 32_000_000,
    maxCharacters: 20_000,
    timeoutMs: 30_000,
    maxResponseBytes: 2 * 1024 * 1024,
  });

export interface NodeRemoteAuthorizationRequest {
  readonly kind: NodeProviderKind;
  readonly providerId: string;
  readonly providerName: string;
  readonly revision: number;
  readonly requestId: string;
  readonly language: string;
  readonly pageIds: readonly string[];
  readonly pageCount: number;
  readonly paragraphIds: readonly number[];
  readonly characterCount: number;
  readonly pixelCount: number;
  readonly summary: string;
}

export type NodeAuthorizeRemoteCallback = (
  request: NodeRemoteAuthorizationRequest,
  signal: AbortSignal,
) => boolean | Promise<boolean>;

export interface NodeProviderRequestContext {
  readonly revision: number;
  readonly requestId: string;
  readonly language: string;
  readonly signal: AbortSignal;
}

export interface NodeOcrPageInput {
  readonly pageId: string;
  readonly pageIndex: number;
  readonly width: number;
  readonly height: number;
  readonly rotation: number;
  readonly imageWidth?: number | undefined;
  readonly imageHeight?: number | undefined;
  readonly imageBytes?: Uint8Array | undefined;
  readonly language?: string | undefined;
}

export interface NodeOcrItem {
  readonly pageId: string;
  readonly text: string;
  readonly readingOrder: number;
  readonly confidence: number;
  readonly quad: readonly [
    number,
    number,
    number,
    number,
    number,
    number,
    number,
    number,
  ];
  readonly coordSpace?: "display" | "image" | undefined;
  readonly imageWidth?: number | undefined;
  readonly imageHeight?: number | undefined;
  readonly language?: string | undefined;
}

export interface NodeOcrProvider {
  readonly id: string;
  readonly name: string;
  readonly remote?: boolean | undefined;
  recognize(request: {
    readonly pages: readonly NodeOcrPageInput[];
    readonly language: string;
    readonly context: NodeProviderRequestContext;
  }): Promise<{
    readonly items: readonly NodeOcrItem[];
    readonly language?: string | undefined;
  }>;
}

export interface NodeProofingProvider {
  readonly id: string;
  readonly name: string;
  readonly remote?: boolean | undefined;
  check(request: {
    readonly fragments: readonly {
      readonly fragmentId: string;
      readonly paragraphId: number;
      readonly text: string;
      readonly language: string;
    }[];
    readonly language: string;
    readonly context: NodeProviderRequestContext;
  }): Promise<{
    readonly suggestions: readonly {
      readonly id: string;
      readonly fragmentId: string;
      readonly startUtf16: number;
      readonly endUtf16: number;
      readonly originalText: string;
      readonly replacement: string;
      readonly kind?: string | undefined;
      readonly message?: string | undefined;
    }[];
  }>;
}

export interface NodeCitationEntry {
  readonly sourceId: string;
  readonly tag?: string | undefined;
  readonly kind?: string | undefined;
  readonly author: string;
  readonly title: string;
  readonly year: string;
  readonly publisher: string;
  readonly url: string;
  readonly displayText: string;
}

export interface NodeCitationProvider {
  readonly id: string;
  readonly name: string;
  readonly remote?: boolean | undefined;
  search(request: {
    readonly query: string;
    readonly limit?: number | undefined;
    readonly language: string;
    readonly context: NodeProviderRequestContext;
  }): Promise<{ readonly items: readonly NodeCitationEntry[] }>;
}

const encoder = new TextEncoder();

function requireHandle(
  owner: object,
  format: "docx" | "pdf",
): NodeSessionHandle {
  const handle = getSessionHandle(owner);
  if (!handle || handle.format !== format) {
    throw new DocumentError(
      "invalid-operation",
      `Expected an open ${format.toUpperCase()} session`,
      "",
      -1,
      "input",
    );
  }
  return handle;
}

function resolveBudgets(
  input?: Partial<NodeProviderBudgets>,
): NodeProviderBudgets {
  return Object.freeze({
    maxPages: input?.maxPages ?? DEFAULT_NODE_PROVIDER_BUDGETS.maxPages,
    maxPixels: input?.maxPixels ?? DEFAULT_NODE_PROVIDER_BUDGETS.maxPixels,
    maxCharacters:
      input?.maxCharacters ?? DEFAULT_NODE_PROVIDER_BUDGETS.maxCharacters,
    timeoutMs: input?.timeoutMs ?? DEFAULT_NODE_PROVIDER_BUDGETS.timeoutMs,
    maxResponseBytes:
      input?.maxResponseBytes ?? DEFAULT_NODE_PROVIDER_BUDGETS.maxResponseBytes,
  });
}

function assertResponseBytes(value: unknown, maxBytes: number): void {
  const serialized = JSON.stringify(value);
  if (typeof serialized !== "string") {
    throw new DocumentError(
      "invalid-operation",
      "Provider response must be JSON-serializable",
      "",
      -1,
      "input",
    );
  }
  const len = encoder.encode(serialized).byteLength;
  if (len > maxBytes) {
    throw new DocumentError(
      "limit-exceeded",
      `Provider response exceeds maxResponseBytes (${len} > ${maxBytes})`,
      "",
      -1,
      "input",
    );
  }
}

async function runWithDeadline<T>(
  timeoutMs: number,
  externalSignal: AbortSignal | undefined,
  task: (signal: AbortSignal) => Promise<T>,
): Promise<T> {
  externalSignal?.throwIfAborted();
  const controller = new AbortController();
  const onExternal = () => controller.abort(externalSignal?.reason);
  externalSignal?.addEventListener("abort", onExternal, { once: true });
  const timer = setTimeout(
    () =>
      controller.abort(new Error(`Provider timed out after ${timeoutMs}ms`)),
    timeoutMs,
  );
  try {
    return await new Promise<T>((resolve, reject) => {
      const onAbort = () =>
        reject(
          controller.signal.reason instanceof Error
            ? controller.signal.reason
            : new Error("Provider request aborted"),
        );
      controller.signal.addEventListener("abort", onAbort, { once: true });
      task(controller.signal).then(
        (val) => {
          controller.signal.removeEventListener("abort", onAbort);
          resolve(val);
        },
        (err: unknown) => {
          controller.signal.removeEventListener("abort", onAbort);
          reject(err);
        },
      );
    });
  } finally {
    clearTimeout(timer);
    externalSignal?.removeEventListener("abort", onExternal);
  }
}

async function authorizeIfRemote(
  provider: {
    readonly id: string;
    readonly name: string;
    readonly remote?: boolean | undefined;
  },
  authorizeRemote: NodeAuthorizeRemoteCallback | undefined,
  request: NodeRemoteAuthorizationRequest,
  signal: AbortSignal,
): Promise<void> {
  if (provider.remote !== true) return;
  if (!authorizeRemote) {
    throw new DocumentError(
      "forbidden-operation",
      `Remote ${request.kind} provider "${provider.name}" requires authorizeRemote`,
      "",
      -1,
      "input",
    );
  }
  const allowed = await authorizeRemote(Object.freeze(request), signal);
  if (!allowed) {
    throw new DocumentError(
      "forbidden-operation",
      `Remote ${request.kind} request was denied`,
      "",
      -1,
      "input",
    );
  }
}

export interface ApplyPdfOcrOptions extends NodeCallOptions {
  readonly pageIds: readonly string[];
  readonly language?: string | undefined;
  readonly profile?: Readonly<Record<string, string>> | undefined;
  readonly budgets?: Partial<NodeProviderBudgets> | undefined;
  readonly authorizeRemote?: NodeAuthorizeRemoteCallback | undefined;
  readonly imageProvider?: NodeOcrImageProvider | undefined;
}

export interface ApplyPdfOcrSummary {
  readonly revision: number;
  readonly appliedPageIds: readonly string[];
  readonly acceptedCount: number;
  readonly droppedDuplicates: number;
  readonly totalItems: number;
}

/** Runs OCR on explicitly selected PDF pages and applies deduplicated session spans. */
export async function applyPdfOcrWithProvider(
  pdf: Pdf,
  provider: NodeOcrProvider,
  options: ApplyPdfOcrOptions,
): Promise<ApplyPdfOcrSummary> {
  const handle = requireHandle(pdf, "pdf");
  const budgets = resolveBudgets(options.budgets);
  assertOcrMaxPixelsBudget(budgets.maxPixels);
  const uniqueIds = [...new Set(options.pageIds)];
  if (uniqueIds.length === 0 || uniqueIds.length > budgets.maxPages) {
    throw new DocumentError(
      "limit-exceeded",
      `OCR page count must be between 1 and ${budgets.maxPages}`,
      "",
      -1,
      "input",
    );
  }
  const allPages = await pdf.pages(options);
  const language = options.language ?? "und";
  const requestId = globalThis.crypto.randomUUID();
  const profile = options.profile ?? {};
  const startRevision = handle.revision;

  return runWithDeadline(budgets.timeoutMs, options.signal, async (signal) => {
    const pages: NodeOcrPageInput[] = [];
    let pixelCount = 0;
    for (let i = 0; i < uniqueIds.length; i++) {
      signal.throwIfAborted();
      const pageId = uniqueIds[i]!;
      const page = allPages.find((item) => item.id === pageId);
      if (!page) {
        throw new DocumentError(
          "invalid-page",
          `Page "${pageId}" does not exist in PDF`,
          "",
          -1,
          "input",
        );
      }
      const remainingPixels = budgets.maxPixels - pixelCount;
      if (remainingPixels <= 0) {
        throw new DocumentError(
          "limit-exceeded",
          `OCR request exhausted maxPixels (${pixelCount} >= ${budgets.maxPixels}) before page "${pageId}"`,
          "",
          -1,
          "input",
        );
      }
      const context: NodeOcrImageProviderContext = Object.freeze({
        pageId: page.id,
        pageIndex: page.index,
        pageNumber: page.index + 1,
        width: page.width,
        height: page.height,
        rotation: page.rotation,
        maxPixels: budgets.maxPixels,
        usedPixels: pixelCount,
        remainingPixels,
        pageCount: uniqueIds.length,
        remainingPages: uniqueIds.length - i,
      });
      const image = options.imageProvider
        ? await options.imageProvider(pageId, signal, context)
        : undefined;
      signal.throwIfAborted();
      const pagePixels = resolveOcrImagePixels(page.width, page.height, image);
      if (pagePixels > remainingPixels) {
        throw new DocumentError(
          "limit-exceeded",
          `OCR request exceeds maxPixels (${pixelCount} + ${pagePixels} > ${budgets.maxPixels})`,
          "",
          -1,
          "input",
        );
      }
      pixelCount += pagePixels;
      pages.push({
        pageId: page.id,
        pageIndex: page.index,
        width: page.width,
        height: page.height,
        rotation: page.rotation,
        ...(image?.imageWidth !== undefined
          ? { imageWidth: image.imageWidth }
          : {}),
        ...(image?.imageHeight !== undefined
          ? { imageHeight: image.imageHeight }
          : {}),
        ...(image?.imageBytes !== undefined
          ? { imageBytes: image.imageBytes.slice() }
          : {}),
        language,
      });
    }

    await authorizeIfRemote(
      provider,
      options.authorizeRemote,
      {
        kind: "ocr",
        providerId: provider.id,
        providerName: provider.name,
        revision: startRevision,
        requestId,
        language,
        pageIds: uniqueIds,
        pageCount: pages.length,
        paragraphIds: [],
        characterCount: 0,
        pixelCount,
        summary: `Send ${pages.length} selected page(s) (${pixelCount} px) for OCR`,
      },
      signal,
    );

    const response = await provider.recognize({
      pages,
      language,
      context: { revision: startRevision, requestId, language, signal },
    });
    assertResponseBytes(response, budgets.maxResponseBytes);
    const allowedPages = new Set(uniqueIds);
    for (const item of response.items) {
      if (!allowedPages.has(item.pageId)) {
        throw new DocumentError(
          "invalid-operation",
          `OCR item references unselected page "${item.pageId}"`,
          "",
          -1,
          "input",
        );
      }
    }

    return handle.runExclusive(
      async (tx) => {
        if (tx.revision !== startRevision) {
          throw new DocumentError(
            "stale-revision",
            "PDF revision changed during OCR",
            "",
            -1,
            "input",
          );
        }
        let acceptedCount = 0;
        let droppedDuplicates = 0;
        let totalItems = 0;
        const appliedPageIds: string[] = [];
        for (const pageId of uniqueIds) {
          const items = response.items.filter((item) => item.pageId === pageId);
          if (items.length === 0) continue;
          const res = await tx.executeRaw<ProtocolApplyPdfOcrLayerResult>({
            operation: "applyPdfOcrLayer",
            revision: tx.revision,
            pageId,
            items,
            profile,
            language: response.language ?? language,
          });
          tx.setRevision(res.revision);
          acceptedCount += res.acceptedCount;
          droppedDuplicates += res.droppedDuplicates;
          totalItems += res.totalItems;
          appliedPageIds.push(pageId);
        }
        return {
          revision: tx.revision,
          appliedPageIds,
          acceptedCount,
          droppedDuplicates,
          totalItems,
        };
      },
      { signal },
    );
  });
}

/** Clears session OCR layer for one page or the entire PDF document. */
export function clearPdfOcrLayer(
  pdf: Pdf,
  options?: NodeCallOptions & { readonly pageId?: string | undefined },
): Promise<ProtocolClearPdfOcrLayerResult> {
  const handle = requireHandle(pdf, "pdf");
  return handle.runExclusive(async (tx) => {
    const res = await tx.executeRaw<ProtocolClearPdfOcrLayerResult>(
      {
        operation: "clearPdfOcrLayer",
        revision: tx.revision,
        ...(options?.pageId !== undefined ? { pageId: options.pageId } : {}),
      },
      options,
    );
    tx.setRevision(res.revision);
    return res;
  }, options);
}

/** Exports a new searchable PDF copy without mutating the source session or bytes. */
export function exportSearchablePdf(
  pdf: Pdf,
  options?: NodeCallOptions,
): Promise<ProtocolExportSearchablePdfResult> {
  const handle = requireHandle(pdf, "pdf");
  return handle.executeRaw<ProtocolExportSearchablePdfResult>(
    {
      operation: "exportSearchablePdf",
      revision: handle.revision,
    },
    options,
  );
}

export interface ProofreadDocxOptions extends NodeCallOptions {
  readonly selection?: boolean | undefined;
  readonly paragraphIds?: readonly number[] | undefined;
  readonly language?: string | undefined;
  readonly maxParagraphs?: number | undefined;
  readonly budgets?: Partial<NodeProviderBudgets> | undefined;
  readonly authorizeRemote?: NodeAuthorizeRemoteCallback | undefined;
}

export interface ProofreadDocxResult {
  readonly revision: number;
  readonly requestId: string;
  readonly language: string;
  readonly suggestions: readonly ProtocolDocxProofingValidatedSuggestion[];
  readonly conflictGroups: readonly ProtocolDocxProofingConflictGroup[];
  readonly droppedDuplicates: readonly ProtocolDocxProofingDuplicate[];
  readonly protectedFragments: readonly ProtocolDocxProofingFragment[];
}

/** Runs scoped proofing over explicit DOCX selection or paragraph IDs and validates returned offsets. */
export async function proofreadDocxWithProvider(
  docx: Docx,
  provider: NodeProofingProvider,
  options?: ProofreadDocxOptions,
): Promise<ProofreadDocxResult> {
  const handle = requireHandle(docx, "docx");
  const budgets = resolveBudgets(options?.budgets);
  const useSelection =
    options?.paragraphIds && options.paragraphIds.length > 0
      ? false
      : (options?.selection ?? true);

  return runWithDeadline(budgets.timeoutMs, options?.signal, async (signal) => {
    const scope = await handle.executeRaw<ProtocolDocxProofingScopeResult>(
      {
        operation: "prepareDocxProofingScope",
        revision: handle.revision,
        selection: useSelection,
        ...(options?.paragraphIds !== undefined
          ? { paragraphIds: options.paragraphIds }
          : {}),
        ...(options?.language !== undefined
          ? { language: options.language }
          : {}),
        ...(options?.maxParagraphs !== undefined
          ? { maxParagraphs: options.maxParagraphs }
          : {}),
        maxChars: budgets.maxCharacters,
      },
      { signal },
    );

    const protectedFragments = scope.fragments.filter((f) => !f.editable);
    const editableFragments = scope.fragments.filter((f) => f.editable);
    if (editableFragments.length === 0) {
      return {
        revision: scope.revision,
        requestId: scope.requestId,
        language: scope.language,
        suggestions: [],
        conflictGroups: [],
        droppedDuplicates: [],
        protectedFragments,
      };
    }

    const characterCount = editableFragments.reduce(
      (sum, f) => sum + f.text.length,
      0,
    );
    const paragraphIds = [
      ...new Set(editableFragments.map((f) => f.paragraphId)),
    ];
    await authorizeIfRemote(
      provider,
      options?.authorizeRemote,
      {
        kind: "proofing",
        providerId: provider.id,
        providerName: provider.name,
        revision: scope.revision,
        requestId: scope.requestId,
        language: scope.language,
        pageIds: [],
        pageCount: 0,
        paragraphIds,
        characterCount,
        pixelCount: 0,
        summary: `Send ${editableFragments.length} fragment(s) (${characterCount} chars) for proofing`,
      },
      signal,
    );

    const response = await provider.check({
      fragments: editableFragments.map((f) => ({
        fragmentId: f.fragmentId,
        paragraphId: f.paragraphId,
        text: f.text,
        language: f.language,
      })),
      language: scope.language,
      context: {
        revision: scope.revision,
        requestId: scope.requestId,
        language: scope.language,
        signal,
      },
    });
    assertResponseBytes(response, budgets.maxResponseBytes);

    if (handle.revision !== scope.revision) {
      throw new DocumentError(
        "stale-revision",
        "DOCX revision changed during proofing",
        "",
        -1,
        "input",
      );
    }

    const validated =
      await handle.executeRaw<ProtocolValidateDocxProofingSuggestionsResult>(
        {
          operation: "validateDocxProofingSuggestions",
          revision: scope.revision,
          requestId: scope.requestId,
          fragments: editableFragments.map((f) => ({
            fragmentId: f.fragmentId,
            paragraphId: f.paragraphId,
            segments: f.segments,
          })),
          suggestions: response.suggestions,
        },
        { signal },
      );

    return {
      revision: validated.revision,
      requestId: validated.requestId,
      language: scope.language,
      suggestions: validated.suggestions,
      conflictGroups: validated.conflictGroups,
      droppedDuplicates: validated.droppedDuplicates,
      protectedFragments,
    };
  });
}

/** Atomically applies one validated DOCX proofing suggestion preserving undo/redo history. */
export function applyDocxProofingSuggestion(
  docx: Docx,
  suggestion: {
    readonly revision: number;
    readonly paragraphId: number;
    readonly startUtf16: number;
    readonly endUtf16: number;
    readonly originalText: string;
    readonly replacement: string;
    readonly trackAuthor?: string | undefined;
    readonly trackDate?: string | undefined;
  },
  options?: NodeCallOptions,
): Promise<EditState> {
  const handle = requireHandle(docx, "docx");
  return handle.runExclusive(async (tx) => {
    const state = await tx.executeRaw<EditState>(
      {
        operation: "applyDocxProofingSuggestion",
        ...suggestion,
      },
      options,
    );
    tx.setRevision(state.revision);
    return state;
  }, options);
}

/** Queries a CitationProvider and returns restricted bibliographic metadata entries. */
export async function searchCitationsWithProvider(
  docx: Docx,
  provider: NodeCitationProvider,
  query: string,
  options?: NodeCallOptions & {
    readonly limit?: number | undefined;
    readonly language?: string | undefined;
    readonly budgets?: Partial<NodeProviderBudgets> | undefined;
    readonly authorizeRemote?: NodeAuthorizeRemoteCallback | undefined;
  },
): Promise<readonly NodeCitationEntry[]> {
  const handle = requireHandle(docx, "docx");
  const budgets = resolveBudgets(options?.budgets);
  const trimmed = query.trim();
  if (!trimmed || trimmed.length > budgets.maxCharacters) {
    throw new DocumentError(
      "limit-exceeded",
      `Citation query must be 1..${budgets.maxCharacters} characters`,
      "",
      -1,
      "input",
    );
  }
  const language = options?.language ?? "und";
  const requestId = globalThis.crypto.randomUUID();

  return runWithDeadline(budgets.timeoutMs, options?.signal, async (signal) => {
    await authorizeIfRemote(
      provider,
      options?.authorizeRemote,
      {
        kind: "citation",
        providerId: provider.id,
        providerName: provider.name,
        revision: handle.revision,
        requestId,
        language,
        pageIds: [],
        pageCount: 0,
        paragraphIds: [],
        characterCount: trimmed.length,
        pixelCount: 0,
        summary: `Search citations with ${trimmed.length}-character query`,
      },
      signal,
    );
    const response = await provider.search({
      query: trimmed,
      ...(options?.limit !== undefined ? { limit: options.limit } : {}),
      language,
      context: { revision: handle.revision, requestId, language, signal },
    });
    assertResponseBytes(response, budgets.maxResponseBytes);
    return response.items.map((item) =>
      Object.freeze({
        sourceId: item.sourceId,
        ...(item.tag !== undefined ? { tag: item.tag } : {}),
        ...(item.kind !== undefined ? { kind: item.kind } : {}),
        author: item.author,
        title: item.title,
        year: item.year,
        publisher: item.publisher,
        url: item.url,
        displayText: item.displayText,
      }),
    );
  });
}

/** Inserts a provider citation into DOCX with sourceId deduplication and explicit static fallback opt-in. */
export function insertDocxProviderCitation(
  docx: Docx,
  entry: NodeCitationEntry,
  options?: NodeCallOptions & {
    readonly allowStaticFallback?: boolean | undefined;
    readonly profile?: Readonly<Record<string, string>> | undefined;
  },
): Promise<
  Omit<ProtocolInsertDocxProviderCitationResult, "state"> & {
    readonly state: EditState;
  }
> {
  const handle = requireHandle(docx, "docx");
  return handle.runExclusive(async (tx) => {
    const res = await tx.executeRaw<
      Omit<ProtocolInsertDocxProviderCitationResult, "state"> & {
        readonly state: EditState;
      }
    >(
      {
        operation: "insertDocxProviderCitation",
        revision: tx.revision,
        sourceId: entry.sourceId,
        ...(entry.tag !== undefined ? { tag: entry.tag } : {}),
        ...(entry.kind !== undefined ? { kind: entry.kind } : {}),
        author: entry.author,
        title: entry.title,
        year: entry.year,
        publisher: entry.publisher,
        url: entry.url,
        displayText: entry.displayText,
        allowStaticFallback: options?.allowStaticFallback ?? false,
        profile: options?.profile ?? {},
      },
      { ...options, ensureBundledFonts: true },
    );
    if (res.inserted) tx.setRevision(res.state.revision);
    return res;
  }, options);
}

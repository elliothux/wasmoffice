import {
  DEFAULT_PROVIDER_BUDGETS,
  ProviderError,
  type AuthorizeRemoteCallback,
  type CitationEntry,
  type CitationProvider,
  type CitationResponse,
  type OcrItem,
  type OcrPageInput,
  type OcrProvider,
  type OcrResponse,
  type ProofingFragmentInput,
  type ProofingProvider,
  type ProofingResponse,
  type ProofingSuggestion,
  type ProviderBudgets,
  type ProviderCallOptions,
  type ProviderDocumentContext,
  type ProviderKind,
  type ProviderManagerOptions,
  type ProviderRequestContext,
  type ProviderRunResult,
  type RemoteAuthorizationRequest,
} from "./provider-types.js";

export type * from "./provider-types.js";
export { DEFAULT_PROVIDER_BUDGETS, ProviderError } from "./provider-types.js";

const encoder = new TextEncoder();
let fallbackRequestSeq = 0;

function createRequestId(explicit?: string): string {
  if (explicit !== undefined && explicit.length > 0) return explicit;
  if (typeof globalThis.crypto?.randomUUID === "function") {
    return globalThis.crypto.randomUUID();
  }
  fallbackRequestSeq += 1;
  return `provider-${Date.now()}-${fallbackRequestSeq}`;
}

function normalizePositiveInt(
  value: number | undefined,
  fallback: number,
  name: string,
): number {
  const resolved = value ?? fallback;
  if (!Number.isSafeInteger(resolved) || resolved <= 0) {
    throw new ProviderError(
      "provider-budget",
      `Provider budget ${name} must be a positive integer`,
    );
  }
  return resolved;
}

function resolveBudgets(input?: Partial<ProviderBudgets>): ProviderBudgets {
  return Object.freeze({
    maxPages: normalizePositiveInt(
      input?.maxPages,
      DEFAULT_PROVIDER_BUDGETS.maxPages,
      "maxPages",
    ),
    maxPixels: normalizePositiveInt(
      input?.maxPixels,
      DEFAULT_PROVIDER_BUDGETS.maxPixels,
      "maxPixels",
    ),
    maxCharacters: normalizePositiveInt(
      input?.maxCharacters,
      DEFAULT_PROVIDER_BUDGETS.maxCharacters,
      "maxCharacters",
    ),
    maxConcurrency: normalizePositiveInt(
      input?.maxConcurrency,
      DEFAULT_PROVIDER_BUDGETS.maxConcurrency,
      "maxConcurrency",
    ),
    timeoutMs: normalizePositiveInt(
      input?.timeoutMs,
      DEFAULT_PROVIDER_BUDGETS.timeoutMs,
      "timeoutMs",
    ),
    maxResponseBytes: normalizePositiveInt(
      input?.maxResponseBytes,
      DEFAULT_PROVIDER_BUDGETS.maxResponseBytes,
      "maxResponseBytes",
    ),
  });
}

function assertResponseSize(value: unknown, maxBytes: number): void {
  let serialized: string;
  try {
    serialized = JSON.stringify(value);
  } catch (error) {
    throw new ProviderError(
      "provider-invalid-response",
      "Provider response could not be serialized for budget inspection",
      { cause: error },
    );
  }
  if (typeof serialized !== "string") {
    throw new ProviderError(
      "provider-invalid-response",
      "Provider response must be a JSON-compatible object",
    );
  }
  const byteLength = encoder.encode(serialized).byteLength;
  if (byteLength > maxBytes) {
    throw new ProviderError(
      "provider-budget",
      `Provider response exceeds maxResponseBytes (${byteLength} > ${maxBytes})`,
    );
  }
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function requireWellFormedString(value: unknown, field: string): string {
  if (typeof value !== "string" || !value.isWellFormed()) {
    throw new ProviderError(
      "provider-invalid-response",
      `Provider response field "${field}" must be a well-formed string`,
    );
  }
  return value;
}

function optionalWellFormedString(
  value: unknown,
  field: string,
): string | undefined {
  if (value === undefined) return undefined;
  return requireWellFormedString(value, field);
}

function sanitizeOcrPages(
  pages: readonly OcrPageInput[],
  budgets: ProviderBudgets,
): { readonly pages: readonly OcrPageInput[]; readonly pixelCount: number } {
  if (pages.length === 0) {
    throw new ProviderError(
      "provider-budget",
      "Select at least one page for OCR",
    );
  }
  if (pages.length > budgets.maxPages) {
    throw new ProviderError(
      "provider-budget",
      `OCR request exceeds maxPages (${pages.length} > ${budgets.maxPages})`,
    );
  }
  const seen = new Set<string>();
  let totalPixels = 0;
  const sanitized: OcrPageInput[] = [];
  for (const page of pages) {
    if (!page.pageId || seen.has(page.pageId)) {
      throw new ProviderError(
        "provider-budget",
        "OCR request contains an empty or duplicate pageId",
      );
    }
    seen.add(page.pageId);
    if (
      !Number.isSafeInteger(page.pageIndex) ||
      page.pageIndex < 0 ||
      !Number.isFinite(page.width) ||
      page.width <= 0 ||
      !Number.isFinite(page.height) ||
      page.height <= 0 ||
      !Number.isFinite(page.rotation)
    ) {
      throw new ProviderError(
        "provider-budget",
        `OCR page "${page.pageId}" has invalid geometry`,
      );
    }
    const pxWidth = page.imageWidth ?? Math.ceil(page.width);
    const pxHeight = page.imageHeight ?? Math.ceil(page.height);
    if (
      !Number.isFinite(pxWidth) ||
      pxWidth <= 0 ||
      !Number.isFinite(pxHeight) ||
      pxHeight <= 0
    ) {
      throw new ProviderError(
        "provider-budget",
        `OCR page "${page.pageId}" has invalid pixel dimensions`,
      );
    }
    totalPixels += pxWidth * pxHeight;
    if (totalPixels > budgets.maxPixels) {
      throw new ProviderError(
        "provider-budget",
        `OCR request exceeds maxPixels (${totalPixels} > ${budgets.maxPixels})`,
      );
    }
    const clean: OcrPageInput = {
      pageId: page.pageId,
      pageIndex: page.pageIndex,
      width: page.width,
      height: page.height,
      rotation: page.rotation,
      ...(page.imageWidth !== undefined ? { imageWidth: page.imageWidth } : {}),
      ...(page.imageHeight !== undefined
        ? { imageHeight: page.imageHeight }
        : {}),
      ...(page.imageBytes !== undefined
        ? { imageBytes: page.imageBytes.slice() }
        : {}),
      ...(page.language !== undefined ? { language: page.language } : {}),
    };
    sanitized.push(Object.freeze(clean));
  }
  return { pages: Object.freeze(sanitized), pixelCount: totalPixels };
}

function validateOcrResponse(
  raw: unknown,
  allowedPageIds: ReadonlySet<string>,
  maxBytes: number,
): OcrResponse {
  assertResponseSize(raw, maxBytes);
  if (!isPlainRecord(raw) || !Array.isArray(raw.items)) {
    throw new ProviderError(
      "provider-invalid-response",
      "OCR provider must return an object with an items array",
    );
  }
  const language = optionalWellFormedString(raw.language, "language");
  const items: OcrItem[] = [];
  for (const entry of raw.items) {
    if (!isPlainRecord(entry)) {
      throw new ProviderError(
        "provider-invalid-response",
        "OCR item must be an object",
      );
    }
    const pageId = requireWellFormedString(entry.pageId, "items[].pageId");
    if (!allowedPageIds.has(pageId)) {
      throw new ProviderError(
        "provider-invalid-response",
        `OCR item references unselected page "${pageId}"`,
      );
    }
    const text = requireWellFormedString(entry.text, "items[].text");
    const readingOrder = entry.readingOrder;
    const confidence = entry.confidence;
    if (
      typeof readingOrder !== "number" ||
      !Number.isSafeInteger(readingOrder) ||
      readingOrder < 0 ||
      typeof confidence !== "number" ||
      !Number.isFinite(confidence) ||
      confidence < 0 ||
      confidence > 1
    ) {
      throw new ProviderError(
        "provider-invalid-response",
        "OCR item has invalid readingOrder or confidence",
      );
    }
    if (!Array.isArray(entry.quad) || entry.quad.length !== 8) {
      throw new ProviderError(
        "provider-invalid-response",
        "OCR item quad must contain exactly 8 finite numbers",
      );
    }
    const q: number[] = [];
    for (const coord of entry.quad) {
      if (typeof coord !== "number" || !Number.isFinite(coord)) {
        throw new ProviderError(
          "provider-invalid-response",
          "OCR item quad contains a non-finite coordinate",
        );
      }
      q.push(coord);
    }
    const quad: OcrItem["quad"] = [
      q[0]!,
      q[1]!,
      q[2]!,
      q[3]!,
      q[4]!,
      q[5]!,
      q[6]!,
      q[7]!,
    ];
    const coordSpace = entry.coordSpace;
    if (
      coordSpace !== undefined &&
      coordSpace !== "display" &&
      coordSpace !== "image"
    ) {
      throw new ProviderError(
        "provider-invalid-response",
        'OCR item coordSpace must be "display" or "image"',
      );
    }
    const imageWidth = entry.imageWidth;
    const imageHeight = entry.imageHeight;
    if (
      (imageWidth !== undefined &&
        (typeof imageWidth !== "number" ||
          !Number.isFinite(imageWidth) ||
          imageWidth <= 0)) ||
      (imageHeight !== undefined &&
        (typeof imageHeight !== "number" ||
          !Number.isFinite(imageHeight) ||
          imageHeight <= 0))
    ) {
      throw new ProviderError(
        "provider-invalid-response",
        "OCR item image dimensions must be positive finite numbers",
      );
    }
    const itemLanguage = optionalWellFormedString(
      entry.language,
      "items[].language",
    );
    items.push(
      Object.freeze({
        pageId,
        text,
        readingOrder,
        confidence,
        quad: Object.freeze(quad),
        ...(coordSpace !== undefined ? { coordSpace } : {}),
        ...(typeof imageWidth === "number" ? { imageWidth } : {}),
        ...(typeof imageHeight === "number" ? { imageHeight } : {}),
        ...(itemLanguage !== undefined ? { language: itemLanguage } : {}),
      }),
    );
  }
  return Object.freeze({
    items: Object.freeze(items),
    ...(language !== undefined ? { language } : {}),
  });
}

function sanitizeProofingFragments(
  fragments: readonly ProofingFragmentInput[],
  budgets: ProviderBudgets,
): {
  readonly fragments: readonly ProofingFragmentInput[];
  readonly characterCount: number;
  readonly paragraphIds: readonly number[];
} {
  if (fragments.length === 0) {
    throw new ProviderError(
      "provider-budget",
      "Select text or paragraphs before running proofing",
    );
  }
  const seen = new Set<string>();
  const paragraphIds: number[] = [];
  const seenParagraphs = new Set<number>();
  let characterCount = 0;
  const sanitized: ProofingFragmentInput[] = [];
  for (const fragment of fragments) {
    if (!fragment.fragmentId || seen.has(fragment.fragmentId)) {
      throw new ProviderError(
        "provider-budget",
        "Proofing request contains an empty or duplicate fragmentId",
      );
    }
    seen.add(fragment.fragmentId);
    characterCount += fragment.text.length;
    if (characterCount > budgets.maxCharacters) {
      throw new ProviderError(
        "provider-budget",
        `Proofing request exceeds maxCharacters (${characterCount} > ${budgets.maxCharacters})`,
      );
    }
    if (!seenParagraphs.has(fragment.paragraphId)) {
      seenParagraphs.add(fragment.paragraphId);
      paragraphIds.push(fragment.paragraphId);
    }
    sanitized.push(
      Object.freeze({
        fragmentId: fragment.fragmentId,
        paragraphId: fragment.paragraphId,
        text: fragment.text,
        language: fragment.language,
      }),
    );
  }
  return {
    fragments: Object.freeze(sanitized),
    characterCount,
    paragraphIds: Object.freeze(paragraphIds),
  };
}

function validateProofingResponse(
  raw: unknown,
  allowedFragments: ReadonlySet<string>,
  maxBytes: number,
): ProofingResponse {
  assertResponseSize(raw, maxBytes);
  if (!isPlainRecord(raw) || !Array.isArray(raw.suggestions)) {
    throw new ProviderError(
      "provider-invalid-response",
      "Proofing provider must return an object with a suggestions array",
    );
  }
  const suggestions: ProofingSuggestion[] = [];
  for (const entry of raw.suggestions) {
    if (!isPlainRecord(entry)) {
      throw new ProviderError(
        "provider-invalid-response",
        "Proofing suggestion must be an object",
      );
    }
    const id = requireWellFormedString(entry.id, "suggestions[].id");
    const fragmentId = requireWellFormedString(
      entry.fragmentId,
      "suggestions[].fragmentId",
    );
    if (!allowedFragments.has(fragmentId)) {
      throw new ProviderError(
        "provider-invalid-response",
        `Proofing suggestion references out-of-scope fragment "${fragmentId}"`,
      );
    }
    const startUtf16 = entry.startUtf16;
    const endUtf16 = entry.endUtf16;
    if (
      typeof startUtf16 !== "number" ||
      !Number.isSafeInteger(startUtf16) ||
      startUtf16 < 0 ||
      typeof endUtf16 !== "number" ||
      !Number.isSafeInteger(endUtf16) ||
      endUtf16 < startUtf16
    ) {
      throw new ProviderError(
        "provider-invalid-response",
        "Proofing suggestion has invalid UTF-16 range",
      );
    }
    const originalText = requireWellFormedString(
      entry.originalText,
      "suggestions[].originalText",
    );
    const replacement = requireWellFormedString(
      entry.replacement,
      "suggestions[].replacement",
    );
    const kind = optionalWellFormedString(entry.kind, "suggestions[].kind");
    const message = optionalWellFormedString(
      entry.message,
      "suggestions[].message",
    );
    suggestions.push(
      Object.freeze({
        id,
        fragmentId,
        startUtf16,
        endUtf16,
        originalText,
        replacement,
        ...(kind !== undefined ? { kind } : {}),
        ...(message !== undefined ? { message } : {}),
      }),
    );
  }
  return Object.freeze({ suggestions: Object.freeze(suggestions) });
}

function validateCitationResponse(
  raw: unknown,
  maxBytes: number,
): CitationResponse {
  assertResponseSize(raw, maxBytes);
  if (!isPlainRecord(raw) || !Array.isArray(raw.items)) {
    throw new ProviderError(
      "provider-invalid-response",
      "Citation provider must return an object with an items array",
    );
  }
  const items: CitationEntry[] = [];
  for (const entry of raw.items) {
    if (!isPlainRecord(entry)) {
      throw new ProviderError(
        "provider-invalid-response",
        "Citation item must be an object",
      );
    }
    const sourceId = requireWellFormedString(
      entry.sourceId,
      "items[].sourceId",
    );
    if (!sourceId.trim()) {
      throw new ProviderError(
        "provider-invalid-response",
        "Citation item sourceId must not be empty",
      );
    }
    const tag = optionalWellFormedString(entry.tag, "items[].tag");
    const kind = optionalWellFormedString(entry.kind, "items[].kind");
    items.push(
      Object.freeze({
        sourceId,
        ...(tag !== undefined ? { tag } : {}),
        ...(kind !== undefined ? { kind } : {}),
        author: requireWellFormedString(entry.author ?? "", "items[].author"),
        title: requireWellFormedString(entry.title ?? "", "items[].title"),
        year: requireWellFormedString(entry.year ?? "", "items[].year"),
        publisher: requireWellFormedString(
          entry.publisher ?? "",
          "items[].publisher",
        ),
        url: requireWellFormedString(entry.url ?? "", "items[].url"),
        displayText: requireWellFormedString(
          entry.displayText,
          "items[].displayText",
        ),
      }),
    );
  }
  return Object.freeze({ items: Object.freeze(items) });
}

interface ActiveRequest {
  readonly kind: ProviderKind;
  readonly controller: AbortController;
  readonly documentId: string;
  readonly contentVersion: string;
  readonly revision: number;
  readonly selectionScoped: boolean;
}

/**
 * Coordinates OCR, proofing, and citation provider requests with strict
 * scoping, budgets, remote authorization, cancellation, and stale rejection.
 */
export class ProviderManager {
  private readonly budgets: ProviderBudgets;
  private authorizeRemote: AuthorizeRemoteCallback | undefined;
  private readonly getDocumentContext: () => ProviderDocumentContext;
  private readonly active = new Map<string, ActiveRequest>();
  private disposed = false;

  constructor(options: ProviderManagerOptions) {
    this.budgets = resolveBudgets(options.budgets);
    this.authorizeRemote = options.authorizeRemote;
    this.getDocumentContext = options.getDocumentContext;
  }

  setAuthorizeRemote(callback: AuthorizeRemoteCallback | undefined): void {
    this.authorizeRemote = callback;
  }

  get activeCount(): number {
    return this.active.size;
  }

  cancelAll(reason = "Cancelled all provider requests"): void {
    for (const entry of this.active.values()) {
      entry.controller.abort(new ProviderError("provider-cancelled", reason));
    }
    this.active.clear();
  }

  cancelKind(kind: ProviderKind, reason = `Cancelled ${kind} requests`): void {
    for (const [id, entry] of this.active) {
      if (entry.kind !== kind) continue;
      entry.controller.abort(new ProviderError("provider-cancelled", reason));
      this.active.delete(id);
    }
  }

  onDocumentSwitch(): void {
    this.cancelAll("Document switched");
  }

  onSelectionChanged(): void {
    for (const [id, entry] of this.active) {
      if (!entry.selectionScoped) continue;
      entry.controller.abort(
        new ProviderError("provider-cancelled", "Selection changed"),
      );
      this.active.delete(id);
    }
  }

  dispose(): void {
    this.disposed = true;
    this.cancelAll("Provider manager disposed");
  }

  private checkFresh(
    expected: ProviderDocumentContext,
    signal: AbortSignal,
  ): void {
    if (this.disposed || signal.aborted) {
      const reason = signal.reason;
      if (reason instanceof ProviderError) throw reason;
      throw new ProviderError(
        "provider-cancelled",
        reason instanceof Error ? reason.message : "Provider request cancelled",
      );
    }
    const current = this.getDocumentContext();
    if (
      current.documentId !== expected.documentId ||
      current.contentVersion !== expected.contentVersion ||
      current.revision !== expected.revision
    ) {
      throw new ProviderError(
        "provider-stale",
        "Document changed while provider request was running",
      );
    }
  }

  private async execute<T>(params: {
    readonly kind: ProviderKind;
    readonly provider: {
      readonly id: string;
      readonly name: string;
      readonly remote?: boolean | undefined;
    };
    readonly scope: Omit<
      RemoteAuthorizationRequest,
      | "kind"
      | "providerId"
      | "providerName"
      | "documentId"
      | "contentVersion"
      | "revision"
      | "requestId"
      | "language"
    >;
    readonly options?: ProviderCallOptions | undefined;
    readonly defaultSelectionScoped: boolean;
    readonly invoke: (context: ProviderRequestContext) => Promise<unknown>;
    readonly validate: (raw: unknown) => T;
  }): Promise<ProviderRunResult<T>> {
    if (this.disposed) {
      throw new ProviderError(
        "provider-cancelled",
        "Provider manager is disposed",
      );
    }
    if (this.active.size >= this.budgets.maxConcurrency) {
      throw new ProviderError(
        "provider-budget",
        `Provider concurrency limit reached (${this.budgets.maxConcurrency})`,
      );
    }
    const doc = this.getDocumentContext();
    const requestId = createRequestId(params.options?.requestId);
    const language = params.options?.language ?? doc.language ?? "und";
    const controller = new AbortController();
    const externalSignal = params.options?.signal;
    if (externalSignal?.aborted) {
      throw new ProviderError(
        "provider-cancelled",
        "Provider request was aborted before start",
      );
    }
    const onExternalAbort = () => {
      controller.abort(
        new ProviderError("provider-cancelled", "Caller aborted request"),
      );
    };
    externalSignal?.addEventListener("abort", onExternalAbort, { once: true });
    const timer = setTimeout(() => {
      controller.abort(
        new ProviderError(
          "provider-timeout",
          `Provider request timed out after ${this.budgets.timeoutMs}ms`,
        ),
      );
    }, this.budgets.timeoutMs);

    const record: ActiveRequest = {
      kind: params.kind,
      controller,
      documentId: doc.documentId,
      contentVersion: doc.contentVersion,
      revision: doc.revision,
      selectionScoped:
        params.options?.selectionScoped ?? params.defaultSelectionScoped,
    };
    this.active.set(requestId, record);

    const raceAbort = <R>(promise: Promise<R>): Promise<R> =>
      new Promise<R>((resolve, reject) => {
        if (controller.signal.aborted) {
          const reason = controller.signal.reason;
          reject(
            reason instanceof ProviderError
              ? reason
              : new ProviderError("provider-cancelled", "Request aborted"),
          );
          return;
        }
        const onAbort = () => {
          const reason = controller.signal.reason;
          reject(
            reason instanceof ProviderError
              ? reason
              : new ProviderError("provider-cancelled", "Request aborted"),
          );
        };
        controller.signal.addEventListener("abort", onAbort, { once: true });
        promise.then(
          (value) => {
            controller.signal.removeEventListener("abort", onAbort);
            resolve(value);
          },
          (error: unknown) => {
            controller.signal.removeEventListener("abort", onAbort);
            reject(error);
          },
        );
      });

    try {
      if (params.provider.remote === true) {
        if (!this.authorizeRemote) {
          throw new ProviderError(
            "provider-denied",
            `Remote ${params.kind} provider "${params.provider.name}" requires host authorization`,
          );
        }
        const authRequest: RemoteAuthorizationRequest = Object.freeze({
          kind: params.kind,
          providerId: params.provider.id,
          providerName: params.provider.name,
          documentId: doc.documentId,
          contentVersion: doc.contentVersion,
          revision: doc.revision,
          requestId,
          language,
          pageIds: Object.freeze([...params.scope.pageIds]),
          pageCount: params.scope.pageCount,
          paragraphIds: Object.freeze([...params.scope.paragraphIds]),
          characterCount: params.scope.characterCount,
          pixelCount: params.scope.pixelCount,
          summary: params.scope.summary,
        });
        const allowed = await raceAbort(
          Promise.resolve(this.authorizeRemote(authRequest, controller.signal)),
        );
        this.checkFresh(doc, controller.signal);
        if (!allowed) {
          throw new ProviderError(
            "provider-denied",
            `User or host denied remote ${params.kind} request`,
          );
        }
      }

      const context: ProviderRequestContext = Object.freeze({
        documentId: doc.documentId,
        contentVersion: doc.contentVersion,
        revision: doc.revision,
        requestId,
        language,
        signal: controller.signal,
      });

      const raw = await raceAbort(params.invoke(context));
      this.checkFresh(doc, controller.signal);
      const response = params.validate(raw);
      return Object.freeze({
        requestId,
        documentId: doc.documentId,
        contentVersion: doc.contentVersion,
        revision: doc.revision,
        language,
        response,
      });
    } catch (error) {
      if (error instanceof ProviderError) throw error;
      if (controller.signal.aborted) {
        const reason = controller.signal.reason;
        if (reason instanceof ProviderError) throw reason;
        throw new ProviderError(
          "provider-cancelled",
          "Provider request cancelled",
          { cause: error },
        );
      }
      throw new ProviderError(
        "provider-failed",
        error instanceof Error ? error.message : String(error),
        { cause: error },
      );
    } finally {
      clearTimeout(timer);
      externalSignal?.removeEventListener("abort", onExternalAbort);
      if (this.active.get(requestId) === record) {
        this.active.delete(requestId);
      }
    }
  }

  runOcr(
    provider: OcrProvider | undefined,
    pages: readonly OcrPageInput[],
    options?: ProviderCallOptions,
  ): Promise<ProviderRunResult<OcrResponse>> {
    if (!provider) {
      return Promise.reject(
        new ProviderError("provider-missing", "No OCR provider is configured"),
      );
    }
    let prepared: ReturnType<typeof sanitizeOcrPages>;
    try {
      prepared = sanitizeOcrPages(pages, this.budgets);
    } catch (error) {
      return Promise.reject(error);
    }
    const allowedPageIds = new Set(prepared.pages.map((page) => page.pageId));
    return this.execute({
      kind: "ocr",
      provider,
      scope: {
        pageIds: [...allowedPageIds],
        pageCount: prepared.pages.length,
        paragraphIds: [],
        characterCount: 0,
        pixelCount: prepared.pixelCount,
        summary: `Send ${prepared.pages.length} selected page(s) (${prepared.pixelCount} px) for OCR`,
      },
      options,
      defaultSelectionScoped: false,
      invoke: (context) =>
        provider.recognize(
          Object.freeze({
            pages: prepared.pages,
            language: context.language,
            context,
          }),
        ),
      validate: (raw) =>
        validateOcrResponse(raw, allowedPageIds, this.budgets.maxResponseBytes),
    });
  }

  runProofing(
    provider: ProofingProvider | undefined,
    fragments: readonly ProofingFragmentInput[],
    options?: ProviderCallOptions,
  ): Promise<ProviderRunResult<ProofingResponse>> {
    if (!provider) {
      return Promise.reject(
        new ProviderError(
          "provider-missing",
          "No proofing provider is configured",
        ),
      );
    }
    let prepared: ReturnType<typeof sanitizeProofingFragments>;
    try {
      prepared = sanitizeProofingFragments(fragments, this.budgets);
    } catch (error) {
      return Promise.reject(error);
    }
    const allowedFragments = new Set(
      prepared.fragments.map((fragment) => fragment.fragmentId),
    );
    return this.execute({
      kind: "proofing",
      provider,
      scope: {
        pageIds: [],
        pageCount: 0,
        paragraphIds: prepared.paragraphIds,
        characterCount: prepared.characterCount,
        pixelCount: 0,
        summary: `Send ${prepared.fragments.length} fragment(s) (${prepared.characterCount} chars) for proofing`,
      },
      options,
      defaultSelectionScoped: true,
      invoke: (context) =>
        provider.check(
          Object.freeze({
            fragments: prepared.fragments,
            language: context.language,
            context,
          }),
        ),
      validate: (raw) =>
        validateProofingResponse(
          raw,
          allowedFragments,
          this.budgets.maxResponseBytes,
        ),
    });
  }

  runCitationSearch(
    provider: CitationProvider | undefined,
    query: string,
    options?: ProviderCallOptions & { readonly limit?: number | undefined },
  ): Promise<ProviderRunResult<CitationResponse>> {
    if (!provider) {
      return Promise.reject(
        new ProviderError(
          "provider-missing",
          "No citation provider is configured",
        ),
      );
    }
    const trimmed = query.trim();
    if (!trimmed) {
      return Promise.reject(
        new ProviderError("provider-budget", "Enter a citation query first"),
      );
    }
    if (trimmed.length > this.budgets.maxCharacters) {
      return Promise.reject(
        new ProviderError(
          "provider-budget",
          `Citation query exceeds maxCharacters (${trimmed.length} > ${this.budgets.maxCharacters})`,
        ),
      );
    }
    const limit = options?.limit;
    if (limit !== undefined && (!Number.isSafeInteger(limit) || limit <= 0)) {
      return Promise.reject(
        new ProviderError(
          "provider-budget",
          "Citation limit must be a positive integer",
        ),
      );
    }
    return this.execute({
      kind: "citation",
      provider,
      scope: {
        pageIds: [],
        pageCount: 0,
        paragraphIds: [],
        characterCount: trimmed.length,
        pixelCount: 0,
        summary: `Search citations with ${trimmed.length}-character query`,
      },
      options,
      defaultSelectionScoped: false,
      invoke: (context) =>
        provider.search(
          Object.freeze({
            query: trimmed,
            ...(limit !== undefined ? { limit } : {}),
            language: context.language,
            context,
          }),
        ),
      validate: (raw) =>
        validateCitationResponse(raw, this.budgets.maxResponseBytes),
    });
  }
}

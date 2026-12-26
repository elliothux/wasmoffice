export type ProviderKind = "ocr" | "proofing" | "citation";

export interface ProviderBudgets {
  readonly maxPages: number;
  readonly maxPixels: number;
  readonly maxCharacters: number;
  readonly maxConcurrency: number;
  readonly timeoutMs: number;
  readonly maxResponseBytes: number;
}

export const DEFAULT_PROVIDER_BUDGETS: Readonly<ProviderBudgets> =
  Object.freeze({
    maxPages: 10,
    maxPixels: 32_000_000,
    maxCharacters: 20_000,
    maxConcurrency: 2,
    timeoutMs: 30_000,
    maxResponseBytes: 2 * 1024 * 1024,
  });

export interface ProviderDocumentContext {
  readonly documentId: string;
  readonly contentVersion: string;
  readonly revision: number;
  readonly language?: string | undefined;
}

export interface ProviderRequestContext {
  readonly documentId: string;
  readonly contentVersion: string;
  readonly revision: number;
  readonly requestId: string;
  readonly language: string;
  readonly signal: AbortSignal;
}

/** Explicit scope disclosure sent to `authorizeRemote` before any remote provider call. */
export interface RemoteAuthorizationRequest {
  readonly kind: ProviderKind;
  readonly providerId: string;
  readonly providerName: string;
  readonly documentId: string;
  readonly contentVersion: string;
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

export type AuthorizeRemoteCallback = (
  request: RemoteAuthorizationRequest,
  signal: AbortSignal,
) => boolean | Promise<boolean>;

export interface OcrPageInput {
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

export interface OcrRequest {
  readonly pages: readonly OcrPageInput[];
  readonly language: string;
  readonly context: ProviderRequestContext;
}

export interface OcrItem {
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

export interface OcrResponse {
  readonly items: readonly OcrItem[];
  readonly language?: string | undefined;
}

export interface OcrProvider {
  readonly id: string;
  readonly name: string;
  readonly remote?: boolean | undefined;
  recognize(request: OcrRequest): Promise<OcrResponse>;
}

export interface ProofingFragmentInput {
  readonly fragmentId: string;
  readonly paragraphId: number;
  readonly text: string;
  readonly language: string;
}

export interface ProofingRequest {
  readonly fragments: readonly ProofingFragmentInput[];
  readonly language: string;
  readonly context: ProviderRequestContext;
}

export interface ProofingSuggestion {
  readonly id: string;
  readonly fragmentId: string;
  readonly startUtf16: number;
  readonly endUtf16: number;
  readonly originalText: string;
  readonly replacement: string;
  readonly kind?: string | undefined;
  readonly message?: string | undefined;
}

export interface ProofingResponse {
  readonly suggestions: readonly ProofingSuggestion[];
}

export interface ProofingProvider {
  readonly id: string;
  readonly name: string;
  readonly remote?: boolean | undefined;
  check(request: ProofingRequest): Promise<ProofingResponse>;
}

export interface CitationQueryRequest {
  readonly query: string;
  readonly limit?: number | undefined;
  readonly language: string;
  readonly context: ProviderRequestContext;
}

/** Restricted bibliographic metadata permitted from citation providers. */
export interface CitationEntry {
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

export interface CitationResponse {
  readonly items: readonly CitationEntry[];
}

export interface CitationProvider {
  readonly id: string;
  readonly name: string;
  readonly remote?: boolean | undefined;
  search(request: CitationQueryRequest): Promise<CitationResponse>;
}

export type ProviderErrorCode =
  | "provider-missing"
  | "provider-denied"
  | "provider-budget"
  | "provider-timeout"
  | "provider-cancelled"
  | "provider-stale"
  | "provider-invalid-response"
  | "provider-failed";

export class ProviderError extends Error {
  readonly code: ProviderErrorCode;

  constructor(
    code: ProviderErrorCode,
    message: string,
    options?: ErrorOptions,
  ) {
    super(message, options);
    this.name = "ProviderError";
    this.code = code;
  }
}

export interface ProviderManagerOptions {
  readonly budgets?: Partial<ProviderBudgets> | undefined;
  readonly authorizeRemote?: AuthorizeRemoteCallback | undefined;
  readonly getDocumentContext: () => ProviderDocumentContext;
}

export interface ProviderCallOptions {
  readonly language?: string | undefined;
  readonly signal?: AbortSignal | undefined;
  readonly requestId?: string | undefined;
  readonly selectionScoped?: boolean | undefined;
}

export interface ProviderRunResult<T> {
  readonly requestId: string;
  readonly documentId: string;
  readonly contentVersion: string;
  readonly revision: number;
  readonly language: string;
  readonly response: T;
}

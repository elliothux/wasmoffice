import type {
  ProtocolDiffItem,
  ProtocolDiffPageResult,
} from "@wasmoffice/wasm/protocol-manifest";
import type { EditorSnapshot } from "@wasmoffice/web-core/editor-state";
import type { DocxReviewView } from "../core/docx-command-review.js";
import { DocumentError } from "../core/foundation.js";
import type { PageLayout } from "../core/preview.js";
import type {
  ProtocolCloseDocxDiffRequest,
  ProtocolCloseDocxDiffResult,
  ProtocolCompareDocxRequest,
  ProtocolCompareDocxResult,
  ProtocolDocxDiffGeometryRequest,
  ProtocolDocxDiffGeometryResult,
  ProtocolGetDocxDiffPageRequest,
} from "../core/protocol.generated.js";

export const DEFAULT_PAGE_SIZE = 50;
export const MIN_PAGE_SIZE = 1;
export const MAX_PAGE_SIZE = 500;
export const MAX_ZOOM = 4;

export type DocxCompareTarget = Uint8Array | { readonly candidateId: string };
export type DocxDiffStatus = "loading" | "ready" | "stale" | "error" | "closed";
export type DocxDiffItem = ProtocolDiffItem;
export type DocxDiffGeometry = ProtocolDocxDiffGeometryResult;

export interface DocxDiffState {
  readonly status: DocxDiffStatus;
  readonly diffId: string | null;
  readonly leftRevision: number;
  readonly rightRevision: number | null;
  readonly total: number;
  readonly offset: number;
  readonly limit: number;
  readonly items: readonly DocxDiffItem[];
  readonly activeIndex: number;
  readonly activeItem: DocxDiffItem | null;
  readonly activeGeometry: DocxDiffGeometry | null;
  readonly truncated: boolean;
  readonly unrefinedRanges: readonly unknown[];
  readonly stale: boolean;
  readonly error: string | null;
  readonly zoom: number;
}

export interface DocxCompareOptions {
  readonly reviewView?: DocxReviewView | "final" | undefined;
  readonly maxBlocks?: number | undefined;
  readonly maxGapLcs?: number | undefined;
  readonly maxDiffs?: number | undefined;
  readonly pageSize?: number | undefined;
  readonly signal?: AbortSignal | undefined;
  readonly restoreFocus?: (() => void) | undefined;
}

export interface DocxDiffClient {
  execute(
    command: { readonly operation: "compareDocx" } & ProtocolCompareDocxRequest,
  ): Promise<ProtocolCompareDocxResult>;
  execute(
    command: {
      readonly operation: "getDocxDiffPage";
    } & ProtocolGetDocxDiffPageRequest,
  ): Promise<ProtocolDiffPageResult>;
  execute(
    command: {
      readonly operation: "docxDiffGeometry";
    } & ProtocolDocxDiffGeometryRequest,
  ): Promise<ProtocolDocxDiffGeometryResult>;
  execute(
    command: {
      readonly operation: "closeDocxDiff";
    } & ProtocolCloseDocxDiffRequest,
  ): Promise<ProtocolCloseDocxDiffResult>;
}

export interface DocxDiffHost {
  read<T>(operation: () => Promise<T>): Promise<T>;
  snapshot(): EditorSnapshot;
  layout(): PageLayout;
  subscribe?: ((listener: () => void) => () => void) | undefined;
  setZoom?: ((zoom: number) => Promise<void>) | undefined;
  restoreFocus?: (() => void) | undefined;
}

export interface DocxDiffController {
  getState(): DocxDiffState;
  subscribe(listener: () => void): () => void;
  loadPage(offset: number, limit?: number): Promise<void>;
  next(): Promise<void>;
  previous(): Promise<void>;
  goTo(indexOrId: number | string): Promise<void>;
  setZoom(zoom: number): Promise<void>;
  recompute(
    target?: DocxCompareTarget,
    options?: DocxCompareOptions,
  ): Promise<void>;
  close(): Promise<void>;
}

export interface CompareConfig {
  readonly reviewView: DocxReviewView | "final" | undefined;
  readonly maxBlocks: number | undefined;
  readonly maxGapLcs: number | undefined;
  readonly maxDiffs: number | undefined;
  readonly pageSize: number;
  readonly restoreFocus: (() => void) | undefined;
}

export const EMPTY_ITEMS: readonly DocxDiffItem[] = Object.freeze([]);
export const EMPTY_RANGES: readonly unknown[] = Object.freeze([]);
export const RESET_DIFF_FIELDS = {
  diffId: null,
  rightRevision: null,
  total: 0,
  offset: 0,
  items: EMPTY_ITEMS,
  activeIndex: -1,
  activeItem: null,
  activeGeometry: null,
  truncated: false,
  unrefinedRanges: EMPTY_RANGES,
  stale: false,
} as const;

export const errorMessage = (error: unknown): string =>
  error instanceof Error ? error.message : String(error);

export const isDocumentErrorCode = (error: unknown, code: string): boolean =>
  error instanceof DocumentError && error.code === code;

export function abortError(signal: AbortSignal): Error {
  if (signal.reason instanceof Error) return signal.reason;
  if (signal.reason !== undefined) return new Error(String(signal.reason));
  return new DOMException("The operation was aborted.", "AbortError");
}

export function linkAbortSignal(
  target: AbortController,
  external: AbortSignal | undefined,
): () => void {
  if (!external) return () => {};
  if (external.aborted) {
    target.abort(external.reason);
    return () => {};
  }
  const onAbort = (): void => target.abort(external.reason);
  external.addEventListener("abort", onAbort, { once: true });
  return () => external.removeEventListener("abort", onAbort);
}

export function raceAbort<T>(
  promise: Promise<T>,
  signal: AbortSignal,
): Promise<T> {
  if (signal.aborted) {
    promise.catch(() => {});
    return Promise.reject(abortError(signal));
  }
  return new Promise<T>((resolve, reject) => {
    const onAbort = (): void => reject(abortError(signal));
    signal.addEventListener("abort", onAbort, { once: true });
    promise.then(
      (value) => {
        signal.removeEventListener("abort", onAbort);
        resolve(value);
      },
      (error: unknown) => {
        signal.removeEventListener("abort", onAbort);
        reject(error);
      },
    );
  });
}

export function validatePageSize(limit: number): number {
  if (
    !Number.isInteger(limit) ||
    limit < MIN_PAGE_SIZE ||
    limit > MAX_PAGE_SIZE
  ) {
    throw new RangeError(
      `Diff page size must be an integer between ${MIN_PAGE_SIZE} and ${MAX_PAGE_SIZE}`,
    );
  }
  return limit;
}

export function validateOffset(offset: number): number {
  if (!Number.isInteger(offset) || offset < 0) {
    throw new RangeError("Diff page offset must be a non-negative integer");
  }
  return offset;
}

export function validateZoom(zoom: number): number {
  if (
    typeof zoom !== "number" ||
    !Number.isFinite(zoom) ||
    zoom <= 0 ||
    zoom > MAX_ZOOM
  ) {
    throw new RangeError(`Zoom must be a finite number in (0, ${MAX_ZOOM}]`);
  }
  return zoom;
}

export function validateTarget(target: DocxCompareTarget): void {
  if (!(target instanceof Uint8Array) && target.candidateId.length === 0) {
    throw new Error("Comparison target candidateId must be a non-empty string");
  }
}

export function mergeConfig(
  base: CompareConfig | undefined,
  options: DocxCompareOptions | undefined,
): CompareConfig {
  return {
    reviewView:
      options && "reviewView" in options
        ? options.reviewView
        : base?.reviewView,
    maxBlocks:
      options && "maxBlocks" in options ? options.maxBlocks : base?.maxBlocks,
    maxGapLcs:
      options && "maxGapLcs" in options ? options.maxGapLcs : base?.maxGapLcs,
    maxDiffs:
      options && "maxDiffs" in options ? options.maxDiffs : base?.maxDiffs,
    pageSize: validatePageSize(
      options?.pageSize ?? base?.pageSize ?? DEFAULT_PAGE_SIZE,
    ),
    restoreFocus:
      options && "restoreFocus" in options
        ? options.restoreFocus
        : base?.restoreFocus,
  };
}

export function buildCompareRequest(
  revision: number,
  target: DocxCompareTarget,
  config: CompareConfig,
): { readonly operation: "compareDocx" } & ProtocolCompareDocxRequest {
  const base =
    target instanceof Uint8Array
      ? { operation: "compareDocx" as const, revision, rightBytes: target }
      : {
          operation: "compareDocx" as const,
          revision,
          candidateId: target.candidateId,
        };
  return {
    ...base,
    ...(config.reviewView !== undefined
      ? { reviewView: config.reviewView }
      : {}),
    ...(config.maxBlocks !== undefined ? { maxBlocks: config.maxBlocks } : {}),
    ...(config.maxGapLcs !== undefined ? { maxGapLcs: config.maxGapLcs } : {}),
    ...(config.maxDiffs !== undefined ? { maxDiffs: config.maxDiffs } : {}),
  };
}

export function freezeGeometry(geometry: DocxDiffGeometry): DocxDiffGeometry {
  return Object.freeze({
    itemId: geometry.itemId,
    leftPage: geometry.leftPage,
    leftRects: Object.freeze(
      geometry.leftRects.map((r) => Object.freeze({ ...r })),
    ),
    rightPage: geometry.rightPage,
    rightRects: Object.freeze(
      geometry.rightRects.map((r) => Object.freeze({ ...r })),
    ),
    locatable: geometry.locatable,
  });
}

export async function closeRemoteDiff(
  client: DocxDiffClient,
  diffId: string,
): Promise<void> {
  try {
    await client.execute({ operation: "closeDocxDiff", diffId });
  } catch {
    // Session or worker may already be closed, disposed, or evicted.
  }
}

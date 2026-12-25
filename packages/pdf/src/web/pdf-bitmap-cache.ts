import {
  ViewportResourceBudget,
  type ResourceReloadDiagnostic,
  type ViewportResourceLoader,
} from "@wasmoffice/web-core/viewport-resource-budget";

/** Bounded offscreen canvas LRU cache for rendered PDF image pages (<= 64 MiB). */
export interface CachedPdfPageBitmap {
  readonly canvas: HTMLCanvasElement;
  readonly width: number;
  readonly height: number;
  readonly cssWidth: string;
  readonly cssHeight: string;
  readonly scale: number;
  readonly rasterDpr: number;
  readonly bytes: number;
}

const defaultMaxBytes = 64 * 1024 * 1024;

function disposeCachedBitmap(entry: CachedPdfPageBitmap): void {
  entry.canvas.width = entry.canvas.height = 0;
}

function pageIdFromKey(key: string): string | undefined {
  const first = key.indexOf(":");
  if (first < 0) return undefined;
  const last = key.lastIndexOf(":");
  if (last <= first) return undefined;
  const secondLast = key.lastIndexOf(":", last - 1);
  if (secondLast <= first) return undefined;
  return key.slice(first + 1, secondLast);
}

/**
 * Bounded offscreen canvas LRU cache for PDF pages backed by
 * `ViewportResourceBudget` with active-window prefetch cancellation,
 * active/unsaved page pinning, reload metadata preservation, and diagnostics.
 */
export class PdfBitmapCache {
  readonly budget: ViewportResourceBudget<CachedPdfPageBitmap>;
  private readonly keyPages = new Map<string, string>();
  private readonly explicitPinnedKeys = new Set<string>();
  private readonly pinnedPages = new Set<string>();
  private readonly unsavedPages = new Set<string>();
  private readonly pageOrder = new Map<string, number>();
  private activePageId: string | undefined;

  constructor(private readonly maxBytes = defaultMaxBytes) {
    this.budget = new ViewportResourceBudget<CachedPdfPageBitmap>({
      maxBytes,
      dispose: (entry, key) => {
        disposeCachedBitmap(entry);
        this.keyPages.delete(key);
      },
    });
  }

  get bytes(): number {
    return this.budget.bytes;
  }

  get size(): number {
    return this.budget.size;
  }

  key(revision: number, page: string, zoom: number, dpr: number): string {
    return `${revision}:${page}:${zoom}:${dpr}`;
  }

  private resolvePageIndex(
    pageId: string | undefined,
    explicit?: number,
  ): number {
    if (explicit !== undefined) return explicit;
    if (pageId !== undefined) {
      const mapped = this.pageOrder.get(pageId);
      if (mapped !== undefined) return mapped;
      const numeric = Number.parseInt(pageId, 10);
      if (Number.isFinite(numeric)) return numeric;
    }
    return this.budget.activePage;
  }

  private syncPins(): void {
    const nextPinned = new Set<string>(this.explicitPinnedKeys);
    for (const [key, pageId] of this.keyPages) {
      if (
        pageId === this.activePageId ||
        this.pinnedPages.has(pageId) ||
        this.unsavedPages.has(pageId)
      ) {
        nextPinned.add(key);
      }
    }
    this.budget.setPinnedKeys(nextPinned);
  }

  /** Set the active page and adjacent window, aborting stale out-of-window prefetches. */
  setActiveWindow(
    activePage: number,
    neighborPages: Iterable<number> = [],
    activePageId?: string,
  ): void {
    if (activePageId !== undefined) {
      this.activePageId = activePageId;
      this.pageOrder.set(activePageId, activePage);
    }
    this.syncPins();
    this.budget.setActiveWindow(activePage, neighborPages);
  }

  pinKey(key: string): void {
    this.explicitPinnedKeys.add(key);
    this.budget.pin(key);
  }

  unpinKey(key: string): void {
    this.explicitPinnedKeys.delete(key);
    this.syncPins();
  }

  pinPage(page: string): void {
    this.pinnedPages.add(page);
    this.syncPins();
  }

  unpinPage(page: string): void {
    this.pinnedPages.delete(page);
    this.syncPins();
  }

  setPinnedPages(pages: Iterable<string>): void {
    this.pinnedPages.clear();
    for (const page of pages) this.pinnedPages.add(page);
    this.syncPins();
  }

  setUnsavedPages(pages: Iterable<string>): void {
    this.unsavedPages.clear();
    for (const page of pages) this.unsavedPages.add(page);
    this.syncPins();
  }

  registerPageOrder(pages: readonly string[]): void {
    this.pageOrder.clear();
    for (const [index, id] of pages.entries()) this.pageOrder.set(id, index);
  }

  get(key: string): CachedPdfPageBitmap | undefined {
    return this.budget.get(key);
  }

  store(
    key: string,
    source: HTMLCanvasElement,
    scale: number,
    pageIndex?: number,
  ): boolean {
    const width = source.width;
    const height = source.height;
    if (width <= 0 || height <= 0) return false;
    const bytes = width * height * 4;
    if (bytes > this.maxBytes) return false;
    const canvas = document.createElement("canvas");
    canvas.width = width;
    canvas.height = height;
    const context = canvas.getContext("2d");
    if (!context) {
      canvas.width = canvas.height = 0;
      return false;
    }
    context.drawImage(source, 0, 0);
    const cssWidthPx = parseFloat(source.style.width);
    const rasterDpr =
      Number.isFinite(cssWidthPx) && cssWidthPx > 0
        ? width / cssWidthPx
        : window.devicePixelRatio;
    const pageId = pageIdFromKey(key);
    const resolvedIndex = this.resolvePageIndex(pageId, pageIndex);
    if (pageId !== undefined) {
      this.keyPages.set(key, pageId);
      if (
        pageId === this.activePageId ||
        this.pinnedPages.has(pageId) ||
        this.unsavedPages.has(pageId)
      ) {
        this.budget.pin(key);
      }
    }
    this.budget.put(
      key,
      resolvedIndex,
      {
        canvas,
        width,
        height,
        cssWidth: source.style.width,
        cssHeight: source.style.height,
        scale,
        rasterDpr,
        bytes,
      },
      bytes,
    );
    return true;
  }

  acquire(
    key: string,
    pageIndex: number,
    load: ViewportResourceLoader<CachedPdfPageBitmap>,
  ): Promise<CachedPdfPageBitmap> {
    const pageId = pageIdFromKey(key);
    if (pageId !== undefined) this.keyPages.set(key, pageId);
    return this.budget.acquire(key, pageIndex, load);
  }

  retry(key: string): Promise<CachedPdfPageBitmap> {
    return this.budget.retry(key);
  }

  diagnostics(): readonly ResourceReloadDiagnostic[] {
    return this.budget.diagnostics();
  }

  clearDiagnostics(): void {
    this.budget.clearDiagnostics();
  }

  delete(key: string): void {
    this.budget.delete(key);
    this.keyPages.delete(key);
    this.explicitPinnedKeys.delete(key);
  }

  clear(): void {
    this.budget.clear();
    this.keyPages.clear();
    this.explicitPinnedKeys.clear();
  }

  dispose(): void {
    this.keyPages.clear();
    this.explicitPinnedKeys.clear();
    this.pinnedPages.clear();
    this.unsavedPages.clear();
    this.pageOrder.clear();
    this.budget.dispose();
  }
}

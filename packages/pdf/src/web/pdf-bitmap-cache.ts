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

export class PdfBitmapCache {
  private readonly entries = new Map<string, CachedPdfPageBitmap>();
  private totalBytes = 0;

  constructor(private readonly maxBytes = defaultMaxBytes) {}

  get bytes(): number {
    return this.totalBytes;
  }

  get size(): number {
    return this.entries.size;
  }

  key(revision: number, page: string, zoom: number, dpr: number): string {
    return `${revision}:${page}:${zoom}:${dpr}`;
  }

  get(key: string): CachedPdfPageBitmap | undefined {
    const entry = this.entries.get(key);
    if (!entry) return undefined;
    // Promote to most-recently-used.
    this.entries.delete(key);
    this.entries.set(key, entry);
    return entry;
  }

  store(key: string, source: HTMLCanvasElement, scale: number): boolean {
    const width = source.width;
    const height = source.height;
    if (width <= 0 || height <= 0) return false;
    const bytes = width * height * 4;
    if (bytes > this.maxBytes) return false;
    this.delete(key);
    while (this.totalBytes + bytes > this.maxBytes && this.entries.size > 0) {
      const oldest = this.entries.keys().next().value;
      if (oldest === undefined) break;
      this.delete(oldest);
    }
    if (this.totalBytes + bytes > this.maxBytes) return false;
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
    this.entries.set(key, {
      canvas,
      width,
      height,
      cssWidth: source.style.width,
      cssHeight: source.style.height,
      scale,
      rasterDpr,
      bytes,
    });
    this.totalBytes += bytes;
    return true;
  }

  delete(key: string): void {
    const existing = this.entries.get(key);
    if (!existing) return;
    existing.canvas.width = existing.canvas.height = 0;
    this.entries.delete(key);
    this.totalBytes -= existing.bytes;
  }

  clear(): void {
    for (const entry of this.entries.values()) {
      entry.canvas.width = entry.canvas.height = 0;
    }
    this.entries.clear();
    this.totalBytes = 0;
  }
}

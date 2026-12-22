import type { PdfLayout } from "../core/pdf.js";
import { CanvasSurface } from "@wasmoffice/web-core/canvas-surface";
import { documentFailure } from "@wasmoffice/web-core/connection";
import { imageTargets } from "@wasmoffice/web-core/image";
import type { PdfSurfaceBitmap } from "../core/pdf-frame.js";
import type { PdfClient } from "./pdf.js";
import type {
  CachedPdfPageBitmap,
  PdfBitmapCache,
} from "./pdf-bitmap-cache.js";

export class PdfCanvas extends CanvasSurface {
  private cachedRasterDpr: number | undefined;
  private imageContents = new Map<string, string>();

  async prepare(
    client: PdfClient,
    layout: PdfLayout,
    zoom?: number,
  ): Promise<void> {
    try {
      const { bitmaps, diagnostics } = layout.images.length
        ? await client.prepareBitmaps(
            layout.id,
            layout.images,
            zoom === undefined
              ? undefined
              : [
                  ...imageTargets(
                    layout,
                    (zoom * 96 * window.devicePixelRatio) / 72,
                  ),
                ],
          )
        : { bitmaps: [], diagnostics: [] };
      layout.diagnostics = [
        ...new Set([...layout.diagnostics, ...diagnostics]),
      ];
      this.useBitmaps(bitmaps);
    } catch (error) {
      this.retainImages(new Set());
      this.imageContents.clear();
      throw documentFailure("image", error);
    }
  }
  useBitmaps(bitmaps: PdfSurfaceBitmap[]): void {
    this.cachedRasterDpr = undefined;
    const retained = new Set<string>();
    const contents = new Map<string, string>();
    for (const { key, contentId } of bitmaps) {
      if (contentId === undefined) continue;
      contents.set(key, contentId);
      if (this.imageContents.get(key) === contentId) retained.add(key);
    }
    this.retainImages(retained);
    this.adoptBitmaps(
      bitmaps,
      bitmaps.map(({ key }) => key),
    );
    this.imageContents = contents;
  }
  async releasePage(
    client: PdfClient,
    previous: PdfLayout,
    revision: number,
    zoom: number,
    scale: number,
    cache: PdfBitmapCache,
  ): Promise<void> {
    if (previous.images.length && previous.revision === revision)
      cache.store(
        cache.key(revision, previous.page, zoom, window.devicePixelRatio),
        this.canvas,
        scale,
      );
    await client.execute({
      operation: "releasePdfView",
      layoutId: previous.id,
    });
  }
  async paintPage(
    client: PdfClient,
    layout: PdfLayout,
    zoom: number,
    cache: PdfBitmapCache,
    closing: () => boolean,
    bitmaps?: PdfSurfaceBitmap[],
  ): Promise<number | undefined> {
    if (closing()) return;
    if (bitmaps) this.useBitmaps(bitmaps);
    else {
      const cached = layout.images.length
        ? cache.get(
            cache.key(
              layout.revision,
              layout.page,
              zoom,
              window.devicePixelRatio,
            ),
          )
        : undefined;
      if (cached) return this.blitCached(cached);
      await this.prepare(client, layout, zoom);
      if (closing()) return;
    }
    return this.drawRetained(client, layout, 0, zoom);
  }
  blitCached(entry: CachedPdfPageBitmap): number {
    this.invalidatePaint();
    this.cachedRasterDpr = entry.rasterDpr;
    for (const canvas of [this.canvas, this.overlay]) {
      if (canvas.width !== entry.width) canvas.width = entry.width;
      if (canvas.height !== entry.height) canvas.height = entry.height;
      canvas.style.width = entry.cssWidth;
      canvas.style.height = entry.cssHeight;
    }
    const context = this.canvas.getContext("2d");
    if (!context) throw new Error("Canvas is unavailable");
    context.save();
    try {
      context.resetTransform();
      context.clearRect(0, 0, entry.width, entry.height);
      context.drawImage(entry.canvas, 0, 0);
    } finally {
      context.restore();
    }
    this.clearOverlay(entry.scale);
    return entry.scale;
  }
  override clearOverlay(cssScale: number): CanvasRenderingContext2D {
    const context = super.clearOverlay(cssScale);
    if (this.cachedRasterDpr !== undefined) {
      const scale = cssScale * this.cachedRasterDpr;
      context.setTransform(scale, 0, 0, scale, 0, 0);
    }
    return context;
  }
  selection(quads: number[][], scale: number): void {
    const context = this.clearOverlay(scale);
    context.fillStyle = "rgba(37,99,235,0.25)";
    for (const quad of quads) {
      context.beginPath();
      context.moveTo(quad[0]!, quad[1]!);
      for (let i = 2; i < 8; i += 2) context.lineTo(quad[i]!, quad[i + 1]!);
      context.closePath();
      context.fill();
    }
  }
}

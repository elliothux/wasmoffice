import type { DrawingBatch } from "@wasmoffice/wasm/abi/drawing";
import {
  canvasToImageBitmap,
  createCanvas2D,
  hasCoarseCanvasCoverage,
} from "./canvas-context.js";
import { CanvasRenderer } from "./drawing.js";
import { closeSurfaceBitmaps, type SurfaceBitmap } from "./image.js";

/** Rasterize a thumbnail using OffscreenCanvas or DOM canvas fallback. */
export async function rasterThumbnail(
  layout: DrawingBatch,
  bitmaps: readonly SurfaceBitmap[],
  signal: AbortSignal,
  options?: {
    smoothing?: ImageSmoothingQuality;
    proportionalStrokes?: boolean;
  },
): Promise<ImageBitmap> {
  try {
    signal.throwIfAborted();
    const page = layout.regions[0];
    if (!page || !(page.width > 0 && page.height > 0))
      throw new Error("Invalid thumbnail region");
    const edge = Math.max(page.width, page.height);
    const scale = Math.min(1 / 3, 256 / edge);
    const width = Math.ceil(page.width * scale);
    const height = Math.ceil(page.height * scale);
    // Coarse coverage can turn subpixel connector strokes into visible bands.
    const contextOptions =
      options?.proportionalStrokes && hasCoarseCanvasCoverage()
        ? { willReadFrequently: true }
        : undefined;
    const { canvas, context } = createCanvas2D(width, height, contextOptions);
    const renderer = new CanvasRenderer(
      undefined,
      new Map(
        bitmaps.flatMap(({ key, pixels }) => (pixels ? [[key, pixels]] : [])),
      ),
      new Map(
        bitmaps.flatMap(({ key, colors }) => (colors ? [[key, colors]] : [])),
      ),
      options?.proportionalStrokes ? Math.min(1.5, 1024 / edge) / scale : 1,
    );
    try {
      if (options?.smoothing) context.imageSmoothingQuality = options.smoothing;
      context.setTransform(scale, 0, 0, scale, 0, 0);
      renderer.drawRegion(
        context,
        options?.proportionalStrokes
          ? { ...layout, regions: [{ ...page, strokeRaster: "fractional" }] }
          : layout,
        0,
        new Map(bitmaps.map(({ key, bitmap }) => [key, bitmap])),
      );
      signal.throwIfAborted();
      return await canvasToImageBitmap(canvas);
    } finally {
      renderer.dispose();
      canvas.width = canvas.height = 0;
    }
  } finally {
    closeSurfaceBitmaps(bitmaps);
  }
}

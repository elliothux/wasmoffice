import type { DrawingBatch } from "@open-document/wasm/abi/drawing";
import { CanvasRenderer } from "./drawing.js";
import { closeSurfaceBitmaps, type SurfaceBitmap } from "./image.js";

/** Rasterize within the Worker and consume the temporary image resources. */
export function rasterThumbnail(
  layout: DrawingBatch,
  bitmaps: readonly SurfaceBitmap[],
  signal: AbortSignal,
  smoothing?: ImageSmoothingQuality,
): ImageBitmap {
  try {
    signal.throwIfAborted();
    const page = layout.regions[0];
    if (!page || !(page.width > 0 && page.height > 0))
      throw new Error("Invalid thumbnail region");
    const scale = Math.min(1 / 3, 256 / Math.max(page.width, page.height));
    const canvas = new OffscreenCanvas(
      Math.ceil(page.width * scale),
      Math.ceil(page.height * scale),
    );
    const renderer = new CanvasRenderer(
      undefined,
      new Map(
        bitmaps.flatMap(({ key, pixels }) => (pixels ? [[key, pixels]] : [])),
      ),
      new Map(
        bitmaps.flatMap(({ key, colors }) => (colors ? [[key, colors]] : [])),
      ),
    );
    try {
      const context = canvas.getContext("2d");
      if (!context) throw new Error("Thumbnail canvas is unavailable");
      if (smoothing) context.imageSmoothingQuality = smoothing;
      context.setTransform(scale, 0, 0, scale, 0, 0);
      renderer.drawRegion(
        context,
        layout,
        0,
        new Map(bitmaps.map(({ key, bitmap }) => [key, bitmap])),
      );
      signal.throwIfAborted();
      return canvas.transferToImageBitmap();
    } finally {
      renderer.dispose();
      canvas.width = canvas.height = 0;
    }
  } finally {
    closeSurfaceBitmaps(bitmaps);
  }
}

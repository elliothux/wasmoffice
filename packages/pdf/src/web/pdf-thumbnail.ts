import { isCanvasUnavailableError } from "@wasmoffice/web-core/connection";
import { imageTargets } from "@wasmoffice/web-core/image";
import { rasterThumbnail } from "@wasmoffice/web-core/thumbnail";
import type { PdfClient } from "./pdf.js";

async function renderPdfThumbnailOnMainThread(
  client: PdfClient,
  revision: number,
  page: string,
  profile: Record<string, string>,
  signal?: AbortSignal,
): Promise<ImageBitmap> {
  const layout = await client.execute({
    operation: "renderPdfPage",
    revision,
    page,
    profile,
    activate: false,
    reuse: true,
  });
  try {
    signal?.throwIfAborted();
    const region = layout.regions[0];
    const scale =
      region && Math.min(1 / 3, 256 / Math.max(region.width, region.height));
    const { bitmaps } = layout.images.length
      ? await client.prepareBitmaps(
          layout.id,
          layout.images,
          scale === undefined ? undefined : [...imageTargets(layout, scale)],
        )
      : { bitmaps: [] };
    return await rasterThumbnail(
      layout,
      bitmaps,
      signal ?? new AbortController().signal,
    );
  } finally {
    if (!layout.reused)
      await client
        .execute({ operation: "releasePdfView", layoutId: layout.id })
        .catch(() => undefined);
  }
}

/** Thumbnail drawing borrows retained views and releases only views it creates. */
export async function pdfThumbnail(
  client: PdfClient,
  revision: number,
  page: string,
  profile: Record<string, string>,
  signal?: AbortSignal,
): Promise<ImageBitmap> {
  try {
    return await client.previewBackground(
      {
        operation: "previewPdfBackground",
        revision,
        page,
        profile,
      },
      signal,
    );
  } catch (error) {
    if (!isCanvasUnavailableError(error)) throw error;
    signal?.throwIfAborted();
    return renderPdfThumbnailOnMainThread(
      client,
      revision,
      page,
      profile,
      signal,
    );
  }
}

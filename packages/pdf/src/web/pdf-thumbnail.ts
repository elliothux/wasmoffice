import type { PdfClient } from "./pdf.js";

/** Thumbnail drawing borrows retained views and releases only views it creates. */
export async function pdfThumbnail(
  client: PdfClient,
  revision: number,
  page: string,
  profile: Record<string, string>,
  signal?: AbortSignal,
): Promise<ImageBitmap> {
  return client.previewBackground(
    {
      operation: "previewPdfBackground",
      revision,
      page,
      profile,
    },
    signal,
  );
}

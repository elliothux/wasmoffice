import { decodeImage } from "@open-document/web-core/image";
import type { PdfSession } from "../core/pdf.js";
import type { PdfRasterPixels } from "../core/pdf-types.js";

export async function decodeRaster(
  session: PdfSession,
  bytes: Uint8Array,
  signal: AbortSignal,
): Promise<PdfRasterPixels> {
  const window =
    bytes.length <= session.inputLimits().rgbaBytes ? bytes.length : 65536;
  for (let offset = 0; ;) {
    signal.throwIfAborted();
    const result = session.execute({
      operation: "rasterHeaderPdf",
      bytes: bytes.subarray(offset, offset + window),
      offset,
      total: bytes.length,
      decode: true,
    });
    if ("bytes" in result) return result;
    if ("nextOffset" in result) {
      offset = result.nextOffset;
      continue;
    }
    const { bitmap, rgba } = await decodeImage(bytes, result, signal);
    const { width, height } = bitmap;
    bitmap.close();
    return { width, height, bytes: rgba };
  }
}

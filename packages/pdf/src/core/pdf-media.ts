import type {
  PdfAnnotationStyle,
  PdfPlacement,
  PdfRasterPixels,
} from "./pdf-types.js";

export type PdfRasterEdit =
  | {
      operation: "insertPdfRaster";
      revision: number;
      page: string;
      profile: Record<string, string>;
      bytes: Uint8Array;
      replace?: { object: string; placement: PdfPlacement };
    }
  | {
      operation: "insertPdfRasterStamp";
      revision: number;
      page: string;
      pageSize: { width: number; height: number };
      bytes: Uint8Array;
      signature: boolean;
      style?: PdfAnnotationStyle | undefined;
    };

export function pdfRasterEdit(command: PdfRasterEdit, image: PdfRasterPixels) {
  const pixels = {
    pixelWidth: image.width,
    pixelHeight: image.height,
    bytes: image.bytes,
  };
  if (command.operation === "insertPdfRaster") {
    const { revision, page, profile, replace } = command;
    const width = Math.min(200, image.width);
    return {
      ...pixels,
      operation: "addPdfImage" as const,
      revision,
      page,
      profile,
      placement: replace?.placement ?? {
        x: 20,
        y: 20,
        width,
        height: (width * image.height) / image.width,
        rotation: 0,
      },
      ...(replace ? { replace: replace.object } : {}),
    };
  }
  const { revision, page, signature, style, pageSize } = command;
  const x = Math.min(20, pageSize.width / 10);
  const y = Math.min(20, pageSize.height / 10);
  const width = Math.min(
    200,
    pageSize.width - x * 2,
    ((pageSize.height - y * 2) * image.width) / image.height,
  );
  return {
    ...pixels,
    operation: "addPdfStampAnnotation" as const,
    revision,
    page,
    signature,
    style: style ?? {
      placement: {
        x,
        y,
        width,
        height: (width * image.height) / image.width,
        rotation: 0,
      },
      color: "000000",
      opacity: 1,
      border: 0,
      author: "",
      text: "",
    },
  };
}

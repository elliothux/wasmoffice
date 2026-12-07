import type { FrameRequest } from "@open-document/web-core/frame";
import type { ImageTarget, SurfaceBitmap } from "@open-document/web-core/image";
import type { PdfCommand, PdfLayout } from "./pdf-types.js";

export interface PdfViewRequest {
  page?: string;
  profile: Record<string, string>;
  readingPages?: string[];
  imageScale?: number;
}

type PdfFrameEdit = Extract<
  PdfCommand,
  { operation: "setPdfFieldValue" | "movePdfObject" }
>;
export type PdfFrameRequest = FrameRequest<PdfFrameEdit, PdfViewRequest>;

export type PdfBitmapRequest = {
  operation: "preparePdfBitmaps";
  layoutId: number;
  images: string[];
  targets?: [string, ImageTarget][];
};

export type PdfThumbnailRequest = {
  operation: "previewPdfBackground";
  revision: number;
  page: string;
  profile: Record<string, string>;
};

export interface PdfSurfaceBitmap extends SurfaceBitmap {
  readonly contentId?: string;
}

export interface PdfPresentation {
  layout: PdfLayout;
  bitmaps: PdfSurfaceBitmap[];
}

export interface PdfFramePresentation extends PdfPresentation {
  views: PdfPresentation[];
  limitedPages: string[];
}

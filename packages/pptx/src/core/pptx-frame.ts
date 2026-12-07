import type { FrameRequest } from "@open-document/web-core/frame";
import type { SurfaceBitmap } from "@open-document/web-core/image";
import type { PptxCommand } from "./pptx-command.js";
import type { PptxGeometry } from "./pptx-objects.js";
import type { PptxLayout } from "./pptx-output.js";

export interface PptxViewRequest {
  profile: Record<string, string>;
  knownImages: string[];
  gridScale?: number;
  imageScale?: number;
}

const frameEdits = new Set<string>([
  "replacePptx",
  "deletePptx",
  "finishPptx",
  "commitPptxFrame",
  "commitPptxDrag",
  "commitPptxTableDivider",
  "cancelPptx",
  "editPptxObjects",
  "editPptxSlides",
  "undoPptx",
  "redoPptx",
  "pastePptxFragment",
  "pastePptxObjects",
  "replacePptxMatches",
]);

export function presentsPptx(command: PptxCommand): boolean {
  return frameEdits.has(command.operation);
}

export type PptxFrameRequest = FrameRequest<PptxCommand, PptxViewRequest> & {
  compositionText?: string;
};

export type PptxPresentationRequest = PptxViewRequest & {
  operation: "presentPptx";
};

export interface PptxBitmapRequest {
  operation: "preparePptxBitmaps";
  keys: string[];
  knownImages: string[];
  preview?: string;
}

export type PptxPreviewRequest = {
  operation: "previewPptxBackground";
  slide: string;
  revision: number;
  profile: Record<string, string>;
};

export interface PptxBitmaps {
  bitmaps: SurfaceBitmap[];
  identities: [source: string, identity: string][];
  diagnostics?: string[];
}

export interface PptxPresentation extends PptxBitmaps {
  layout: PptxLayout;
  selection: PptxGeometry;
  imageScale: number;
}

import type { FrameRequest } from "@open-document/web-core/frame";
import type { XlsxCommand } from "./xlsx-command.js";
import type { XlsxSelectionGeometry, XlsxViewport } from "./xlsx.js";
import type { XlsxBitmaps } from "./xlsx-media.js";

export type CellReplace = Extract<XlsxCommand, { operation: "replaceXlsx" }>;
export type GridViewportRequest = Extract<
  XlsxCommand,
  { operation: "viewportXlsx" }
>;
type Navigate = Extract<XlsxCommand, { operation: "navigateXlsx" }>;

export interface XlsxFrameView {
  movement?: Pick<Navigate, "direction" | "extend">;
  viewport: Omit<GridViewportRequest, "operation" | "sheet">;
  knownPictures: [string, string][];
}

export type XlsxFrameRequest = FrameRequest<CellReplace, XlsxFrameView>;

export interface XlsxPresentation extends XlsxBitmaps {
  layout: XlsxViewport;
  selection: XlsxSelectionGeometry;
}

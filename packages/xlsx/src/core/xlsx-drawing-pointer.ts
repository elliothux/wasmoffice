import { record, integer } from "@open-document/wasm/abi/validation";
import type { XlsxViewport } from "./xlsx-grid.js";
import type { XlsxQuery } from "./xlsx-query.js";
import type { DrawRect } from "@open-document/wasm/abi/drawing";

export interface XlsxDrawingRegion {
  rect: DrawRect;
  clip: DrawRect;
  frame?: DrawRect;
  pane?: DrawRect;
}
export interface XlsxDrawingSelection {
  revision: number;
  sheet: string;
  id: string | null;
  regions: XlsxDrawingRegion[];
  rotation?: number;
  canRotate?: boolean;
  canMove?: false;
  canResize?: false;
  /** Source text of an editable shape, returned by explicit selection. */
  shapeText?: string;
}
export interface XlsxDrawingGesture {
  handle: number;
  dx: number;
  dy: number;
  commit: boolean;
  /** Absolute clockwise angle in DrawingML units, supplied for handle 9. */
  rotation?: number;
  /** Overrides the selected object for a non-committing rotation preview. */
  previewObjectId?: string;
  viewport?: {
    originX: number;
    originY: number;
    scrollX: number;
    scrollY: number;
  };
}
export interface XlsxDrawingPreview {
  query: XlsxQuery | null;
  drawing: XlsxViewport | null;
  selection: XlsxDrawingSelection;
}
export interface XlsxAnalysisPreview {
  query: XlsxQuery | null;
  drawing: XlsxViewport | null;
}
export function checkDrawingGesture(value: XlsxDrawingGesture): void {
  if (
    value.previewObjectId !== undefined &&
    (typeof value.previewObjectId !== "string" ||
      value.previewObjectId.length === 0 ||
      value.handle !== 9 ||
      value.commit !== false)
  )
    throw new Error(
      "A preview object ID requires a worksheet rotation preview",
    );
  if (
    !integer(value.handle, 0, 9) ||
    (value.handle === 9
      ? !integer(value.rotation, 0, 21599999)
      : value.rotation !== undefined) ||
    ![value.dx, value.dy].every(
      (n) => Number.isFinite(n) && Math.abs(n) <= 14400,
    ) ||
    typeof value.commit !== "boolean"
  )
    throw new Error("Invalid worksheet object pointer delta");
  if (value.viewport !== undefined) {
    const view = record(value.viewport);
    if (
      Object.keys(view).length !== 4 ||
      ![view.originX, view.originY].every(
        (n) =>
          typeof n === "number" && Number.isFinite(n) && n >= 0 && n <= 14400,
      ) ||
      ![view.scrollX, view.scrollY].every(
        (n) =>
          typeof n === "number" && Number.isFinite(n) && n >= 0 && n <= 1e9,
      )
    )
      throw new Error("Invalid worksheet object pointer viewport");
  }
}

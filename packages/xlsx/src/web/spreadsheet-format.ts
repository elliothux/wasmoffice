import type { XlsxClearMode } from "../core/xlsx.js";
import {
  copiedCellFormat,
  type CopiedCellFormat,
  type XlsxCellFormat,
  type XlsxFormatting,
  type XlsxQuery,
} from "../core/xlsx.js";
import type { XlsxClient } from "./xlsx.js";
import type { SheetEdit } from "./spreadsheet-host.js";

export function createSpreadsheetFormatting(host: {
  client(): XlsxClient;
  state(): XlsxQuery;
  read<T>(action: () => Promise<T>): Promise<T>;
  change(action: SheetEdit): Promise<void>;
}) {
  const { client, state, read, change } = host;
  return {
    autoFit: (axis: "rows" | "columns") =>
      change(() => autoFitGrid(client(), state(), axis)),
    capture: () => read(() => captureGridFormat(client(), state().revision)),
    apply: (format: CopiedCellFormat) =>
      change(() => applyCopiedGridFormat(client(), state(), format)),
    format: (patch: XlsxCellFormat, verify?: () => void) =>
      change(() => formatGrid(client(), state(), patch, verify)),
    clear: (mode: XlsxClearMode = "contents") =>
      change(() => clearGrid(client(), state(), mode)),
  };
}

export function captureGridFormat(
  client: XlsxClient,
  revision: number,
): Promise<CopiedCellFormat> {
  return client.execute({ operation: "captureXlsxFormat", revision });
}

export function autoFitGrid(
  client: XlsxClient,
  query: XlsxQuery,
  axis: "rows" | "columns",
) {
  const range = query.selection.range;
  return client.execute({
    operation: "autoFitXlsx",
    revision: query.revision,
    sheet: query.sheet,
    first: axis === "rows" ? range.top : range.left,
    last: axis === "rows" ? range.bottom : range.right,
    axis: axis,
  });
}

export function formatGrid(
  client: XlsxClient,
  query: XlsxQuery,
  patch: XlsxCellFormat,
  verify?: () => void,
) {
  verify?.();
  checkFormatFonts(patch, query.formatting);
  return client.execute({
    operation: "formatXlsxCells",
    revision: query.revision,
    patch: patch,
  });
}

export function checkFontMapping(_key: string): void {}

export function checkCopiedFormatFonts(
  format: CopiedCellFormat,
  current: XlsxFormatting,
): void {
  copiedCellFormat(format);
  for (const row of format.cells)
    for (const patch of row) checkFormatFonts(patch, current);
}

export function applyCopiedGridFormat(
  client: XlsxClient,
  state: XlsxQuery,
  format: CopiedCellFormat,
) {
  checkCopiedFormatFonts(format, state.formatting);
  return client.execute({
    operation: "applyXlsxFormat",
    revision: state.revision,
    format,
  });
}

export function checkFormatFonts(
  patch: XlsxCellFormat,
  current: XlsxFormatting,
): void {
  if (
    patch.family === undefined &&
    patch.bold === undefined &&
    patch.italic === undefined
  )
    return;
  const sources =
    patch.family !== undefined &&
    patch.bold !== undefined &&
    patch.italic !== undefined
      ? [patch.family]
      : current.fontKeys;
  for (const source of sources) {
    const parts = source.split("|");
    const key =
      (patch.family ?? parts[0]!) +
      ((patch.bold ?? parts.includes("bold")) ? "|bold" : "") +
      ((patch.italic ?? parts.includes("italic")) ? "|italic" : "");
    checkFontMapping(key);
  }
}

export function clearGrid(
  client: XlsxClient,
  state: XlsxQuery,
  mode: XlsxClearMode,
): Promise<XlsxQuery> {
  if (mode !== "contents") checkFontMapping(state.normalFont);
  return client.execute({
    operation: "clearXlsx",
    revision: state.revision,
    mode,
  });
}

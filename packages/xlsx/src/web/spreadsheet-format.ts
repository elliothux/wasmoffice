import type { XlsxClearMode } from "../core/xlsx.js";
import {
  copiedCellFormat,
  type CopiedCellFormat,
  type XlsxCellFormat,
  type XlsxFormatting,
  type XlsxQuery,
} from "../core/xlsx.js";
import type { XlsxClient } from "./xlsx.js";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import type { SheetEdit } from "./spreadsheet-host.js";

export function createSpreadsheetFormatting(host: {
  client(): XlsxClient;
  state(): XlsxQuery;
  profile(): Record<string, string>;
  read<T>(action: () => Promise<T>): Promise<T>;
  change(action: SheetEdit): Promise<void>;
}) {
  const { client, state, profile, read, change } = host;
  return {
    autoFit: (axis: "rows" | "columns") =>
      change(() => autoFitGrid(client(), state(), axis, profile())),
    capture: () => read(() => captureGridFormat(client(), state().revision)),
    apply: (format: CopiedCellFormat) =>
      change(() => applyCopiedGridFormat(client(), state(), format, profile())),
    format: (patch: XlsxCellFormat, verify?: () => void) =>
      change(() => formatGrid(client(), state(), patch, profile(), verify)),
    clear: (mode: XlsxClearMode = "contents") =>
      change(() => clearGrid(client(), state(), profile(), mode)),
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
  profile: Record<string, string>,
) {
  const range = query.selection.range;
  return client.execute({
    operation: "autoFitXlsx",
    revision: query.revision,
    sheet: query.sheet,
    first: axis === "rows" ? range.top : range.left,
    last: axis === "rows" ? range.bottom : range.right,
    axis: axis,
    profile: profile,
  });
}

export function formatGrid(
  client: XlsxClient,
  query: XlsxQuery,
  patch: XlsxCellFormat,
  profile: Record<string, string>,
  verify?: () => void,
) {
  verify?.();
  checkFormatFonts(patch, query.formatting, profile);
  return client.execute({
    operation: "formatXlsxCells",
    revision: query.revision,
    patch: patch,
  });
}

export function checkFontMapping(
  key: string,
  profile: Record<string, string>,
): void {
  const parts = key.split("|");
  const fallback = `*${parts.includes("bold") ? "|bold" : ""}${parts.includes("italic") ? "|italic" : ""}`;
  if (!profile[key] && !profile[fallback] && !profile["*"])
    throw new DocumentError(
      "missing-font",
      `Missing font profile mapping: ${key}`,
      "",
      -1,
    );
}

export function checkCopiedFormatFonts(
  format: CopiedCellFormat,
  current: XlsxFormatting,
  profile: Record<string, string>,
): void {
  copiedCellFormat(format);
  for (const row of format.cells)
    for (const patch of row) checkFormatFonts(patch, current, profile);
}

export function applyCopiedGridFormat(
  client: XlsxClient,
  state: XlsxQuery,
  format: CopiedCellFormat,
  profile: Record<string, string>,
) {
  checkCopiedFormatFonts(format, state.formatting, profile);
  return client.execute({
    operation: "applyXlsxFormat",
    revision: state.revision,
    format,
  });
}

export function checkFormatFonts(
  patch: XlsxCellFormat,
  current: XlsxFormatting,
  profile: Record<string, string>,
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
    checkFontMapping(key, profile);
  }
}

export function clearGrid(
  client: XlsxClient,
  state: XlsxQuery,
  profile: Record<string, string>,
  mode: XlsxClearMode,
): Promise<XlsxQuery> {
  if (mode !== "contents") checkFontMapping(state.normalFont, profile);
  return client.execute({
    operation: "clearXlsx",
    revision: state.revision,
    mode,
  });
}

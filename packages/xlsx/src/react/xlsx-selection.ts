import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import type { UiSnapshot } from "./context.js";

export function hasMultipleAreas(
  selection: SpreadsheetEditor["currentState"]["selection"],
): boolean {
  return selection.areas.length > 1;
}

export const singleRangeMessage =
  "Select one contiguous range for this operation";

export function singleRangeHelp(locale: UiSnapshot["locale"]): string {
  return locale === "zh-CN"
    ? "请先选择一个连续区域再执行此操作"
    : singleRangeMessage;
}

export function columnLabel(index: number): string {
  let label = "";
  while (index > 0) {
    index--;
    label = String.fromCharCode(65 + (index % 26)) + label;
    index = Math.floor(index / 26);
  }
  return label;
}

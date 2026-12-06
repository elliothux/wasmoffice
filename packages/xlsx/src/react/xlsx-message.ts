import { singleRangeHelp, singleRangeMessage } from "./xlsx-selection.js";
import type { UiSnapshot } from "./context.js";

import { worksheetMessage } from "../web/spreadsheet-messages.js";

export function xlsxMessage(
  locale: UiSnapshot["locale"],
  message: string,
): string {
  if (message === singleRangeMessage) return singleRangeHelp(locale);
  return worksheetMessage(locale, message);
}

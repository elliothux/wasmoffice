import type { XlsxQuery } from "../core/xlsx.js";

export type SheetEdit = () => Promise<XlsxQuery>;

/** Domain operations use the editor's current state and transaction barriers. */
export interface SpreadsheetHost {
  read<T>(action: () => Promise<T>, commitDraft?: boolean): Promise<T>;
  change(
    action: SheetEdit,
    focusGrid?: boolean | "reference",
    nonBlocking?: boolean,
  ): Promise<void>;
  state(): XlsxQuery;
}

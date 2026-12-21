import type { SpreadsheetEditor } from "@wasmoffice/xlsx/web";
import type { Product } from "@wasmoffice/ui/types";

export function xlsxCatalog(editor: SpreadsheetEditor): readonly unknown[] {
  const q = editor.currentState;
  return [
    q.sheet,
    q.sheetEditReason,
    q.sheetCopyReason,
    q.sheetRenameReason,
    q.sheetDeleteReason,
    q.sheets.map(({ id, name, state }) => [id, name, state]),
  ];
}

export const observeXlsx: NonNullable<Product<SpreadsheetEditor>["observe"]> = (
  region,
  editor,
  task,
) => {
  const q = editor.currentState;
  const snapshot = editor.getSnapshot();
  switch (region) {
    case "ribbon":
      return [
        q.formatting,
        q.frozen.readOnlyReason,
        q.split,
        q.splitEditReason,
        q.readOnlyReason,
        q.selection,
        snapshot.draft,
        snapshot.data.printVisible,
      ];
    case "before-surface":
      return [
        q.selection.address,
        q.selection.sheet,
        q.cells[0]?.calculationReason,
      ];
    case "status":
      return [q.statistics];
    case "properties":
      switch (task) {
        case "format":
          return [q.sheet, q.selection, q.formatting, snapshot.busy];
        case "conditional":
          return [q.sheet, q.selection.areas, q.conditionalFormats];
        case "find":
          return [];
        case "sheets":
          return [
            q.sheet,
            q.sheets,
            q.sheetEditReason,
            q.sheetCopyReason,
            q.sheetRenameReason,
            q.sheetDeleteReason,
            q.workbookProtection,
          ];
        case "dimensions":
          return [q.sheet, q.selection, q.dimensions];
        case "tables":
          return [
            q.sheet,
            q.selection,
            q.tables,
            q.tableStyles,
            q.readOnlyReason,
          ];
        case "sort":
          return [q.sheet, q.selection, q.filter, q.readOnlyReason];
        case "filter":
          return [q.sheet, q.selection, q.filter, snapshot.revision];
        case "outline":
          return [q.sheet, q.selection, q.outline, q.readOnlyReason];
        case "names":
          return [q.sheet, q.selection, q.names];
        case "validation":
          return [
            q.sheet,
            q.selection,
            q.dataValidation,
            q.iteration,
            q.contentRevision,
            q.readOnlyReason,
          ];
        case "print":
          return [
            q.sheet,
            q.selection,
            q.printSetup,
            q.printRange,
            q.headerFooter,
          ];
        case "view":
          return [
            q.sheet,
            q.view,
            q.frozen,
            q.split,
            q.splitEditReason,
            snapshot.data.printVisible,
          ];
        default:
          return undefined;
      }
    default:
      return [];
  }
};

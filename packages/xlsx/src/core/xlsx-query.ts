import type { XlsxTable, XlsxTableStyleChoice } from "./xlsx-tables.js";
import type { XlsxOutline } from "./xlsx-outline.js";
import type { XlsxHyperlink, XlsxNote } from "./xlsx-sheet.js";
import type { XlsxNames } from "./xlsx-names.js";
import type { XlsxStatistics } from "./xlsx-statistics.js";
import type { XlsxFilterState } from "./xlsx-filter.js";
import type { XlsxConditionalState } from "./xlsx-conditional.js";
import type { XlsxValidationState } from "./xlsx-validation.js";
import type { XlsxSparklines } from "./xlsx-sparkline.js";
import type {
  XlsxPrintSetup,
  XlsxPrintRange,
  XlsxHeaderFooter,
} from "./xlsx-print.js";
import type { XlsxFormatting } from "./xlsx-format.js";
import type { CellRange, XlsxCell } from "./xlsx.js";
import type { XlsxProtection } from "./xlsx-protection.js";
import type { XlsxSplitPane } from "./xlsx-split.js";
import type {
  XlsxExternalWorkbook,
  XlsxIterationSettings,
} from "./xlsx-what-if.js";

export interface XlsxQuery {
  sparklines: XlsxSparklines;
  protection: XlsxProtection;
  workbookProtection: XlsxProtection;
  tables: XlsxTable[];
  tableStyles: XlsxTableStyleChoice[];
  outline: XlsxOutline;
  hyperlink: XlsxHyperlink;
  note: XlsxNote;
  names: XlsxNames;
  statistics: XlsxStatistics;
  filter: XlsxFilterState;
  conditionalFormats: XlsxConditionalState;
  dataValidation: XlsxValidationState;
  printSetup: XlsxPrintSetup & { readOnlyReason: string };
  printRange: XlsxPrintRange & { readOnlyReason: string };
  headerFooter: XlsxHeaderFooter & { readOnlyReason: string };
  revision: number;
  contentRevision: number;
  mainPart: string;
  fontKeys: string[];
  normalFont: string;
  merging: {
    range: string;
    ranges: string[];
    merged: boolean;
    discarded: number;
    discardedNotes: number;
    mergeReason: string;
    unmergeReason: string;
  };
  sheets: {
    id: string;
    name: string;
    state: "visible" | "hidden" | "veryHidden";
    kind: "worksheet" | "chartsheet";
    protected: boolean;
  }[];
  sheet: string;
  /** The queried sheet contains a SpreadsheetML drawing reference. */
  hasDrawing: boolean;
  cells: XlsxCell[];
  selection: {
    sheet: string;
    range: CellRange;
    address: string;
    anchor: string;
    focus?: string | undefined;
    /** Selected rectangles in order, with the active rectangle last. */
    areas: CellRange[];
    /** Exact anchor and focus cells per selected rectangle, in the same order as `areas`. */
    areaEndpoints?: { anchor: string; focus: string }[] | undefined;
  };
  canUndo: boolean;
  canRedo: boolean;
  historyBytes: number;
  readOnlyReason: string;
  sheetEditReason: string;
  sheetRenameReason: string;
  sheetCopyReason: string;
  sheetDeleteReason: string;
  dimensions: {
    rowHeight: number | null;
    columnWidth: number | null;
    readOnlyReason: string;
  };
  frozen: { rows: number; columns: number; readOnlyReason: string };
  split: XlsxSplitPane | null;
  splitEditReason: string;
  view: {
    gridLines: boolean;
    headings: boolean;
    rtl: boolean;
    formulas: boolean;
    zoomScale: number;
    readOnlyReason: string;
  };
  formatting: XlsxFormatting;
  diagnostics: string[];
  date1904: boolean;
  iteration: XlsxIterationSettings;
  externalReferences: XlsxExternalWorkbook[];
}

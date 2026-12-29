import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import { DocumentError, type Budget } from "@wasmoffice/wasm/abi/session";
import type { EngineHandle } from "@wasmoffice/wasm";
import type { RequestOptions } from "@wasmoffice/web-core/protocol";
import { openSaveStream } from "@wasmoffice/web-core/save-stream";
import { type XlsxCommand, type XlsxResult } from "../core/xlsx-command.js";
import type { XlsxQuery } from "../core/xlsx.js";
import { resetCellClipboard } from "./spreadsheet-clipboard.js";

export * from "../core/xlsx-comments.js";
export {
  checkXlsxSubtotalSettings,
  subtotalFunctions,
  type XlsxSubtotalSettings,
  type XlsxSubtotals,
} from "../core/xlsx.js";
export {
  checkXlsxConsolidateSettings,
  consolidateFunctions,
  type XlsxConsolidateSettings,
  type XlsxConsolidation,
} from "../core/xlsx.js";
export {
  type XlsxTimeline,
  checkXlsxTimelineSettings,
  type XlsxTimelineSettings,
  type XlsxTimelineRange,
  type XlsxTimelineEdit,
  type XlsxTimelineView,
  type XlsxTimelineGesture,
  type XlsxAnalysisPreview,
  type XlsxTimelines,
} from "../core/xlsx.js";
export {
  checkXlsxSlicerSettings,
  checkXlsxDrawingFrame,
} from "../core/xlsx.js";
export type {
  XlsxSlicer,
  XlsxSlicerMember,
  XlsxSlicers,
  XlsxSlicerEdit,
  XlsxSlicerView,
  XlsxSlicerGesture,
  XlsxSlicerSettings,
  XlsxDrawingFrame,
} from "../core/xlsx.js";
export {
  xlsxChartKinds,
  checkXlsxChartSettings,
  checkXlsxChartFrame,
} from "../core/xlsx.js";
export type {
  XlsxChartSettings,
  XlsxDrawingClipboard,
  XlsxChartFrame,
  XlsxChart,
  XlsxCharts,
} from "../core/xlsx.js";
export { xlsxShapeKinds, checkXlsxShapeSettings } from "../core/xlsx.js";
export type {
  XlsxShapeKind,
  XlsxShapeSettings,
  XlsxShape,
  XlsxShapes,
} from "../core/xlsx.js";

export type {
  XlsxPictureSettings,
  XlsxPicture,
  XlsxPictures,
  XlsxDrawingSelection,
  XlsxDrawingGesture,
  XlsxDrawingPreview,
} from "../core/xlsx.js";
export {
  xlsxPivotAggregates,
  xlsxPivotValueModes,
  xlsxPivotBaseModes,
  xlsxPivotCompareModes,
  xlsxPivotDateUnits,
  checkXlsxPivotSettings,
} from "../core/xlsx.js";
export type {
  XlsxPivotSettings,
  XlsxPivotFilter,
  XlsxPivotNumberGroup,
  XlsxPivotDateGroup,
  XlsxPivotValue,
  XlsxPivotBaseItem,
  XlsxPivotPreview,
  XlsxPivots,
  XlsxPivotEdit,
} from "../core/xlsx.js";

export type { XlsxProtection } from "../core/xlsx.js";
export type {
  XlsxSparkline,
  XlsxSparklineKind,
  XlsxSparklineEdit,
  XlsxSparklines,
} from "../core/xlsx.js";
export type {
  CopiedCell,
  CopiedCells,
  CopiedConditional,
  CopiedValidation,
  CopiedHyperlink,
  CopiedNotes,
  CopiedSparkline,
  XlsxPasteMode,
} from "../core/xlsx.js";

export type { XlsxSheetEdit, XlsxClearMode } from "../core/xlsx.js";
export type {
  XlsxOutline,
  XlsxTable,
  XlsxTableColumn,
  XlsxTableEdit,
  XlsxTableTotal,
  XlsxTableStyle,
  XlsxTableStyleElement,
  XlsxTableStyleChoice,
  XlsxTableTotalFunction,
  XlsxOutlineGroup,
  XlsxOutlineEdit,
} from "../core/xlsx.js";
export {
  checkXlsxTextColumnSettings,
  xlsxTableStyleRegions,
} from "../core/xlsx.js";
export type { XlsxTextColumnType } from "../core/xlsx.js";
export type { XlsxTextColumnSettings, XlsxTextColumns } from "../core/xlsx.js";
export type { XlsxFillTarget, XlsxFillPreview } from "../core/xlsx.js";
export type { XlsxStatistics } from "../core/xlsx.js";
export type { XlsxDuplicateSettings, XlsxDuplicates } from "../core/xlsx.js";
export {
  checkXlsxSheetEdit,
  checkXlsxHyperlinkTarget,
  type XlsxHyperlink,
  type XlsxNote,
} from "../core/xlsx.js";
export type { XlsxName, XlsxNames, XlsxNameEdit } from "../core/xlsx.js";
export type { XlsxSortSettings, XlsxSortKey } from "../core/xlsx.js";
export type {
  XlsxFilterValues,
  XlsxFilterColumn,
  XlsxFilterCondition,
  XlsxFilterOperator,
  XlsxCustomFilter,
  XlsxRankFilter,
  XlsxAverageFilter,
  XlsxDateFilter,
  XlsxCalendarFilter,
  XlsxRelativeDateFilter,
  XlsxColorFilter,
  XlsxIconFilter,
  XlsxFilterSettings,
  XlsxFilterState,
} from "../core/xlsx.js";
export { xlsxRelativeDatePeriods, spreadsheetDate } from "../core/xlsx.js";
export type {
  XlsxConditionalFormat,
  XlsxConditionalRank,
  XlsxConditionalAverage,
  XlsxConditionalRule,
  XlsxConditionalState,
  XlsxConditionalStop,
  XlsxConditionalThreshold,
  XlsxDataBar,
  XlsxIconSet,
  XlsxIconThreshold,
} from "../core/xlsx.js";
export {
  conditionalThresholds,
  conditionalDatePeriods,
  conditionalIconSets,
} from "../core/xlsx.js";
export { validationKinds, validationOperators } from "../core/xlsx.js";
export type { XlsxDataValidation, XlsxValidationState } from "../core/xlsx.js";
export type {
  XlsxPrintSetup,
  XlsxPrintRange,
  XlsxHeaderFooter,
  XlsxDelimitedOptions,
  XlsxFindOptions,
  XlsxSearchResult,
} from "../core/xlsx.js";
export { xlsxNumberFormats, xlsxBorderStyles } from "../core/xlsx.js";
export type {
  XlsxCellFormat,
  XlsxFormatting,
  XlsxCellBorder,
  CopiedCellFormat,
  XlsxSelectionGeometry,
} from "../core/xlsx.js";
export type { XlsxInputLimits } from "../core/xlsx.js";
export type {
  XlsxExternalWorkbook,
  XlsxGoalSeekResult,
  XlsxGoalSeekSettings,
  XlsxIterationSettings,
  XlsxSpill,
} from "../core/xlsx.js";
import { XlsxWorkerSession } from "../headless.js";

import { checkViewCommand } from "@wasmoffice/web-core/view-mode";

const viewCommands = new Set<XlsxCommand["operation"]>([
  "queryXlsx",
  "viewportXlsx",
  "hitXlsx",
  "copyXlsx",
  "navigateXlsx",
  "selectXlsx",
  "selectionXlsx",
  "formulaAssistXlsx",
  "inspectXlsxFull",
  "renderXlsxTarget",
  "extractXlsxRows",
  "extractXlsxBlocks",
  "searchXlsxStructured",
  "numberFormatSamplesXlsx",
  "selectDrawingXlsx",
  "captureDrawingXlsx",
  "chartSeriesAtXlsx",
  "findXlsx",
  "saveXlsx",
  "exportXlsxCsv",
  "exportXlsxPdf",
  "printXlsx",
  "picturesXlsx",
  "prepareImageXlsx",
  "imageXlsx",
  "shapesXlsx",
  "getXlsxChart",
  "pivotsXlsx",
  "slicersXlsx",
  "timelinesXlsx",
  "threadsXlsx",
  "xlsxPageGeometryIndex",
  "compileXlsxTemplate",
  "generateXlsxTemplate",
  "compareXlsx",
  "getXlsxDiffPage",
  "closeXlsxDiff",
  "outlineXlsx",
  "readXlsxScope",
  "auditXlsx",
]);

const maxBlobSaveBytes = 64 * 1024 * 1024;
const xlsxMime =
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";

export class XlsxClient extends XlsxWorkerSession {
  readOnly = false;
  private rangeBacked = false;
  private openedBytes = 0;
  private hostSaveCallback = false;
  private requiresHostSave = false;
  private pendingHandle: Promise<FileSystemFileHandle> | undefined;

  isRangeBacked(): boolean {
    return this.rangeBacked;
  }

  wantsHostSave(): boolean {
    return (
      this.rangeBacked &&
      (this.hostSaveCallback ||
        this.requiresHostSave ||
        this.openedBytes > maxBlobSaveBytes)
    );
  }

  markRequiresHostSave(): void {
    this.requiresHostSave = true;
  }

  armHostSave(
    name: string,
    hostCallback: boolean,
  ): Promise<FileSystemFileHandle> | undefined {
    this.pendingHandle = undefined;
    this.hostSaveCallback = hostCallback;
    if (
      !this.rangeBacked ||
      hostCallback ||
      (!this.requiresHostSave && this.openedBytes <= maxBlobSaveBytes)
    )
      return undefined;
    const choose = (
      globalThis as typeof globalThis & {
        showSaveFilePicker?: (options: {
          suggestedName: string;
          types: {
            description: string;
            accept: Record<string, readonly string[]>;
          }[];
        }) => Promise<FileSystemFileHandle>;
      }
    ).showSaveFilePicker;
    if (!choose)
      throw new DocumentError(
        "save-destination-unavailable",
        "This browser cannot save to a chosen file",
        "",
        -1,
        "save",
      );
    const pending = choose({
      suggestedName: name,
      types: [
        {
          description: "Excel",
          accept: { [xlsxMime]: [".xlsx"] },
        },
      ],
    });
    pending.catch(() => undefined);
    this.pendingHandle = pending;
    return pending;
  }

  takeHostSave(): Promise<FileSystemFileHandle> | undefined {
    const pending = this.pendingHandle;
    this.pendingHandle = undefined;
    return pending;
  }

  streamSave(revision: number): ReadableStream<Uint8Array> {
    return openSaveStream((port) => this.postSaveStream(revision, port));
  }

  override async openFile(
    file: Blob | HttpRangeFile,
    budget?: Budget,
    date?: string,
    row?: number,
    signal?: AbortSignal,
  ): Promise<XlsxQuery> {
    const result = await super.openFile(file, budget, date, row, signal);
    this.rangeBacked = true;
    this.openedBytes = file.size;
    this.hostSaveCallback = false;
    this.requiresHostSave = false;
    this.pendingHandle = undefined;
    return result;
  }

  protected override checkCommand(command: XlsxCommand): void {
    if (
      command.operation !== "editXlsxSheet" ||
      command.change.action !== "scrollSlicer"
    )
      checkViewCommand(this.readOnly, viewCommands, command.operation);
    super.checkCommand(command);
  }

  static override async open(
    engine: EngineHandle,
    workerUrl: URL,
    signal?: AbortSignal,
  ): Promise<XlsxClient> {
    return new XlsxClient(await this.connect(engine, workerUrl, signal));
  }
  override async execute<C extends XlsxCommand>(
    command: C,
    options?: RequestOptions,
  ): Promise<XlsxResult<C>> {
    this.checkCommand(command);
    const result = await super.execute(command, options);
    if (
      command.operation === "openXlsx" ||
      command.operation === "createXlsx" ||
      command.operation === "importXlsxDelimited"
    ) {
      this.rangeBacked = false;
      this.openedBytes = 0;
      this.hostSaveCallback = false;
      this.requiresHostSave = false;
      this.pendingHandle = undefined;
      resetCellClipboard(this);
    }
    return result;
  }
}

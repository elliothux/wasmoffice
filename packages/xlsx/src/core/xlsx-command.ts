import { isFontPendingResult } from "@wasmoffice/wasm/abi/session";
import type {
  ProtocolXlsxPublicCommand,
  ProtocolXlsxRequestMap,
  ProtocolXlsxResultMap,
  XlsxInternalOperation,
  XlsxPublicOperation,
} from "./protocol.generated.js";
import { xlsxSheetCommands } from "./xlsx-command-sheet.js";
import { xlsxDrawingCommands } from "./xlsx-command-drawing.js";
import { xlsxCommentCommands } from "./xlsx-command-comment.js";
import { xlsxWhatIfCommands } from "./xlsx-what-if.js";
import { xlsxP26P28Commands } from "./xlsx-p26-p28.js";
import { xlsxP31P35Commands } from "./xlsx-p31-p35.js";
import { xlsxP36Commands } from "./xlsx-p36.js";
import { xlsxP43Commands } from "./xlsx-p43.js";
import {
  expandXlsxViewport,
  type CompactXlsxViewport,
  type XlsxViewport,
} from "./xlsx-grid.js";

export const xlsxCommands = {
  ...xlsxSheetCommands,
  ...xlsxDrawingCommands,
  ...xlsxCommentCommands,
  ...xlsxWhatIfCommands,
  ...xlsxP26P28Commands,
  ...xlsxP31P35Commands,
  ...xlsxP36Commands,
  ...xlsxP43Commands,
};

export type XlsxCommand = {
  [Operation in keyof typeof xlsxCommands]: {
    operation: Operation;
  } & Parameters<(typeof xlsxCommands)[Operation]>[1];
}[keyof typeof xlsxCommands];

type AssertExactXlsxOperations = [XlsxCommand["operation"]] extends [
  XlsxPublicOperation,
]
  ? [XlsxPublicOperation] extends [XlsxCommand["operation"]]
    ? true
    : never
  : never;
const _assertXlsxOperations: AssertExactXlsxOperations = true;
void _assertXlsxOperations;

type XlsxAllOperation = XlsxPublicOperation | XlsxInternalOperation;
type AssertExactXlsxProtocolMaps = [keyof ProtocolXlsxRequestMap] extends [
  XlsxAllOperation,
]
  ? [XlsxAllOperation] extends [keyof ProtocolXlsxRequestMap]
    ? [keyof ProtocolXlsxResultMap] extends [XlsxAllOperation]
      ? [XlsxAllOperation] extends [keyof ProtocolXlsxResultMap]
        ? [ProtocolXlsxPublicCommand["operation"]] extends [XlsxPublicOperation]
          ? [XlsxPublicOperation] extends [
              ProtocolXlsxPublicCommand["operation"],
            ]
            ? true
            : never
          : never
        : never
      : never
    : never
  : never;
const _assertXlsxProtocolMaps: AssertExactXlsxProtocolMaps = true;
void _assertXlsxProtocolMaps;

// Commands whose TS wrappers transform arguments (defaults, randomSeed, passwordSalt,
// flattened gesture/frame payloads, or optional fields) before invoking the wire protocol.
type XlsxAdaptedOperation =
  | "clearXlsx"
  | "createXlsx"
  | "drawingGestureXlsx"
  | "editXlsxSheet"
  | "exportXlsxCsv"
  | "findXlsx"
  | "frameXlsxSlicer"
  | "frameXlsxTimeline"
  | "importXlsxDelimited"
  | "insertPictureXlsx"
  | "navigateXlsx"
  | "openXlsx"
  | "pasteXlsx"
  | "pasteXlsxCells"
  | "pictureResourceXlsx"
  | "prepareImageXlsx"
  | "printXlsx"
  | "replaceXlsx"
  | "replaceXlsxMatches"
  | "slicerGestureXlsx"
  | "timelineGestureXlsx"
  | "viewportXlsx";
type XlsxDirectOperation = Exclude<XlsxPublicOperation, XlsxAdaptedOperation>;
type XlsxCmdArg<K extends XlsxDirectOperation> = Parameters<
  (typeof xlsxCommands)[K]
>[1] extends undefined
  ? Record<never, never>
  : undefined extends Parameters<(typeof xlsxCommands)[K]>[1]
    ? | Record<never, never>
      | Exclude<Parameters<(typeof xlsxCommands)[K]>[1], undefined>
    : Parameters<(typeof xlsxCommands)[K]>[1];
type XlsxRequestMismatches = {
  [K in XlsxDirectOperation]: XlsxCmdArg<K> extends ProtocolXlsxRequestMap[K]
    ? never
    : K;
}[XlsxDirectOperation];
const _assertXlsxDirectRequests: { [K in XlsxRequestMismatches]: true } = {};
void _assertXlsxDirectRequests;

export type XlsxResult<C extends XlsxCommand> = C extends {
  operation: "viewportXlsx";
}
  ? XlsxViewport
  : ReturnType<(typeof xlsxCommands)[C["operation"]]>;

export function decodeXlsxResult<C extends XlsxCommand>(
  command: C,
  result: unknown,
): XlsxResult<C> {
  if (isFontPendingResult(result)) return result as XlsxResult<C>;
  return (
    command.operation === "viewportXlsx"
      ? expandXlsxViewport(result as CompactXlsxViewport)
      : result
  ) as XlsxResult<C>;
}

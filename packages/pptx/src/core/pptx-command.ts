import type {
  PptxInternalOperation,
  PptxPublicOperation,
  ProtocolPptxPublicCommand,
  ProtocolPptxRequestMap,
  ProtocolPptxResultMap,
} from "./protocol.generated.js";
import type { PptxShowCommand } from "./pptx-show.js";
import type { PptxSearchCommand } from "./pptx-search.js";
import type { PptxOutputCommand } from "./pptx-output.js";
import type { Budget } from "@wasmoffice/wasm/abi/session";
import type { PptxSlideEdit } from "./pptx-slides.js";
import type {
  PptxObjectEdit,
  PptxSelection,
  PptxPoint,
} from "./pptx-objects.js";
import type { DrawRect } from "@wasmoffice/wasm/abi/drawing";
import type { PptxImportCommand } from "./pptx-import.js";
import { pptxP26P28Commands, type PptxP26P28Command } from "./pptx-p26-p28.js";
import { pptxP31P35Commands, type PptxP31P35Command } from "./pptx-p31-p35.js";
import { pptxP36Commands, type PptxP36Command } from "./pptx-p36.js";
import { pptxP43Commands, type PptxP43Command } from "./pptx-p43.js";

export const pptxCommands = {
  ...pptxP26P28Commands,
  ...pptxP31P35Commands,
  ...pptxP36Commands,
  ...pptxP43Commands,
};

type DragCoordinates = {
  revision: number;
  dx: number;
  dy: number;
  handle: number;
  start?: PptxPoint;
  tolerance?: number;
  shift?: boolean;
  center?: boolean;
};

export type PptxCommand =
  | PptxImportCommand
  | PptxShowCommand
  | PptxSearchCommand
  | PptxOutputCommand
  | PptxP26P28Command
  | PptxP31P35Command
  | PptxP36Command
  | PptxP43Command
  | { operation: "createPptx"; budget: Budget; dateTime?: string }
  | {
      operation: "openPptx";
      bytes: Uint8Array;
      budget: Budget;
      dateTime?: string;
    }
  | {
      operation: "dateTimePptx";
      revision: number;
      dateTime?: string;
      profile: Record<string, string>;
    }
  | { operation: "queryPptx" }
  | { operation: "rasterHeaderPptx"; bytes: Uint8Array; verify?: true }
  | { operation: "followPptxHyperlink"; revision: number }
  | {
      operation: "editPptxSlides";
      revision: number;
      slide: string;
      change: PptxSlideEdit;
      profile: Record<string, string>;
    }
  | {
      operation: "editPptxObjects";
      revision: number;
      change: PptxObjectEdit;
      profile: Record<string, string>;
    }
  | {
      operation: "replacePptxObjectImage";
      revision: number;
      slide: string;
      object: string;
      bytes: Uint8Array;
    }
  | {
      operation: "replaceAllPptx";
      revision: number;
      text: string;
      replacement: string;
      slide?: string | undefined;
      matchCase?: boolean | undefined;
      wholeWord?: boolean | undefined;
      profile?: Record<string, string> | undefined;
    }
  | ({ operation: "selectPptx"; revision: number } & PptxSelection)
  | {
      operation: "objectFragmentImagesPptx";
      revision: number;
      fragment: string;
      prepareImages?: true;
    }
  | {
      operation: "objectFragmentMediaPptx";
      revision: number;
      fragment: string;
    }
  | {
      operation: "objectFragmentResourcesPptx";
      revision: number;
      fragment: string;
      verifyImages?: true;
    }
  | {
      operation: "pastePptxFragment" | "pastePptxObjects";
      revision: number;
      fragment: string;
      profile: Record<string, string>;
    }
  | {
      operation: "replacePptx";
      revision: number;
      text: string;
      profile: Record<string, string>;
      candidateId?: number;
      inputGroup?: number | undefined;
    }
  | {
      operation: "deletePptx";
      revision: number;
      backward: boolean;
      profile: Record<string, string>;
    }
  | {
      operation: "undoPptx" | "redoPptx" | "savePptx" | "copyPptx";
      revision: number;
    }
  | {
      operation: "layoutPptx";
      profile: Record<string, string>;
      encodedImages?: boolean;
    }
  | {
      operation: "hitPptx";
      layoutId: number;
      x: number;
      y: number;
      tolerance: number;
      /** Return editable group text members at this point. */
      text?: boolean;
    }
  | { operation: "selectionPptx"; layoutId: number; gridScale?: number }
  | {
      operation: "navigatePptx";
      revision: number;
      layoutId: number;
      direction:
        "next" | "previous" | "left" | "right" | "up" | "down" | "home" | "end";
      extend: boolean;
    }
  | ({
      operation: "beginPptx";
      revision: number;
      kind: "text" | "transform" | "connector" | "adjustment";
    } & ({ candidateOnly: true } | { candidateOnly?: false }))
  | ({
      operation: "beginGuidePptx";
      revision: number;
      tolerance: number;
    } & PptxPoint)
  | ({
      operation: "beginTableDividerPptx";
      revision: number;
      layoutId: number;
      tolerance: number;
    } & PptxPoint)
  | {
      operation: "previewTableDividerPptx" | "commitPptxTableDivider";
      revision: number;
      candidateId: number;
      dx: number;
      dy: number;
      profile: Record<string, string>;
    }
  | ({
      operation: "transformPptx";
      revision: number;
      candidateId: number;
      slidePosition?: boolean;
    } & DrawRect)
  | ({
      operation: "commitPptxFrame";
      revision: number;
      profile: Record<string, string>;
    } & DrawRect)
  | (DragCoordinates & {
      operation: "commitPptxDrag";
      profile: Record<string, string>;
    } & (
        | { candidateId: number; kind?: never }
        | {
            kind: "transform" | "connector" | "adjustment";
            candidateId?: never;
          }
      ))
  | (DragCoordinates & { operation: "dragPptx" } & (
        | { candidateId: number; kind?: never }
        | {
            kind: "transform" | "connector" | "adjustment";
            candidateId?: never;
          }
      ) &
      ({ candidateOnly: true } | { candidateOnly?: false }))
  | (DragCoordinates & { operation: "previewTransformPptx" } & (
        | { candidateId: number; kind?: never }
        | { kind: "transform"; candidateId?: never }
      ))
  | (DragCoordinates & { operation: "previewAdjustmentPptx" } & (
        | { candidateId: number; kind?: never }
        | { kind: "adjustment"; candidateId?: never }
      ))
  | (DragCoordinates & {
      operation: "previewPointerPptx";
      kind: "transform" | "adjustment" | "connector";
      layoutId: number;
      profile: Record<string, string>;
    })
  | {
      operation: "finishPptx";
      revision: number;
      candidateId: number;
      profile: Record<string, string>;
    }
  | { operation: "cancelPptx"; revision: number; candidateId: number }
  | {
      operation: "imagePptx";
      key: string;
      preview?: string;
      width: number;
      height: number;
      bytes: Uint8Array;
    };

const names: ReadonlySet<string> = new Set([
  "openPptx",
  "createPptx",
  "queryPptx",
  "rasterHeaderPptx",
  "inspectPptxSlides",
  "importPptxSlides",
  "dateTimePptx",
  "followPptxHyperlink",
  "findPptx",
  "replaceAllPptx",
  "replacePptxMatches",
  "editPptxObjects",
  "editPptxSlides",
  "selectPptx",
  "replacePptx",
  "deletePptx",
  "undoPptx",
  "redoPptx",
  "savePptx",
  "copyPptx",
  "pastePptxFragment",
  "pastePptxObjects",
  "objectFragmentImagesPptx",
  "objectFragmentMediaPptx",
  "objectFragmentResourcesPptx",
  "layoutPptx",
  "printLayoutPptx",
  "previewKeysPptx",
  "previewPptx",
  "previewOpacityPptx",
  "previewShapeAdjustmentPptx",
  "previewCropPptx",
  "hitPptx",
  "selectionPptx",
  "navigatePptx",
  "beginPptx",
  "beginGuidePptx",
  "beginTableDividerPptx",
  "previewTableDividerPptx",
  "transformPptx",
  "dragPptx",
  "previewTransformPptx",
  "previewAdjustmentPptx",
  "previewPointerPptx",
  "finishPptx",
  "commitPptxFrame",
  "commitPptxDrag",
  "commitPptxTableDivider",
  "cancelPptx",
  "prepareImagePptx",
  "mediaBytesPptx",
  "mediaSpanPptx",
  "imagePptx",
  "imageKeysPptx",
  "exportPptxPdf",
  "controlShowPptx",
  "inkShowPptx",
  "mediaShowPptx",
  "layoutShowPptx",
  "imageKeysShowPptx",
  "inspectPptxFull",
  "renderPptxTarget",
  "decodePptxImageRgba",
  "extractPptxBlocks",
  "searchPptxStructured",
  "pptxPinnedImages",
  "pptxPageGeometryIndex",
  "compilePptxTemplate",
  "generatePptxTemplate",
  "executeBatchPptx",
  "comparePptx",
  "getPptxDiffPage",
  "closePptxDiff",
  "upsertPptxCustomObject",
  "deletePptxCustomObject",
  "duplicatePptxCustomObject",
  "listPptxCustomObjects",
]);
export function isPptxCommand(value: {
  operation: string;
}): value is PptxCommand {
  return names.has(value.operation);
}

export function checkPptxTextFragment(
  value: unknown,
  maxUnits: number,
): asserts value is string {
  if (
    typeof value !== "string" ||
    value.length > maxUnits ||
    !value.isWellFormed()
  )
    throw new Error("Invalid PPTX text fragment");
}

export function checkPptxObjectFragment(
  value: unknown,
  maxUnits: number,
): asserts value is string {
  if (
    typeof value !== "string" ||
    value.length > maxUnits ||
    !value.isWellFormed()
  )
    throw new Error("Invalid PPTX object fragment");
}

type AssertExactPptxOperations = [PptxCommand["operation"]] extends [
  PptxPublicOperation,
]
  ? [PptxPublicOperation] extends [PptxCommand["operation"]]
    ? true
    : never
  : never;
const _assertPptxOperations: AssertExactPptxOperations = true;
void _assertPptxOperations;

type PptxAllOperation = PptxPublicOperation | PptxInternalOperation;
type AssertExactPptxProtocolMaps = [keyof ProtocolPptxRequestMap] extends [
  PptxAllOperation,
]
  ? [PptxAllOperation] extends [keyof ProtocolPptxRequestMap]
    ? [keyof ProtocolPptxResultMap] extends [PptxAllOperation]
      ? [PptxAllOperation] extends [keyof ProtocolPptxResultMap]
        ? [ProtocolPptxPublicCommand["operation"]] extends [PptxPublicOperation]
          ? [PptxPublicOperation] extends [
              ProtocolPptxPublicCommand["operation"],
            ]
            ? true
            : never
          : never
        : never
      : never
    : never
  : never;
const _assertPptxProtocolMaps: AssertExactPptxProtocolMaps = true;
void _assertPptxProtocolMaps;

// Commands whose TS wrappers supply defaults (e.g., `dateTime`) before calling the wire protocol.
type PptxDirectOperation = Exclude<PptxPublicOperation, "dateTimePptx">;
type CommandFor<C, K extends string> = C extends { operation: infer Op }
  ? K extends Op
    ? Omit<C, "operation">
    : never
  : never;
type PptxRequestMismatches = {
  [K in PptxDirectOperation]: [CommandFor<PptxCommand, K>] extends [never]
    ? K
    : CommandFor<PptxCommand, K> extends ProtocolPptxRequestMap[K]
      ? never
      : K;
}[PptxDirectOperation];
const _assertPptxDirectRequests: { [K in PptxRequestMismatches]: true } = {};
void _assertPptxDirectRequests;

import type {
  PdfInternalOperation,
  PdfPublicOperation,
  ProtocolPdfPublicCommand,
  ProtocolPdfRequestMap,
  ProtocolPdfResultMap,
} from "./protocol.generated.js";
import type { WasmExports } from "@wasmoffice/wasm";
import {
  WasmSession,
  checkByteInput,
  isFontPendingResult,
  type CancelFontOperationControlResult,
  type InputLimits,
} from "@wasmoffice/wasm/abi/session";

import type { StreamChunk } from "@wasmoffice/wasm/range-session";
import type {
  PdfBudget,
  PdfCommand as LegacyPdfCommand,
  PdfLayout,
  PdfQuery,
  PdfResult as LegacyPdfResult,
} from "./pdf-types.js";
import {
  pdfP26P28Commands,
  type PdfP26P28Command,
  type PdfP26P28Result,
} from "./pdf-p26-p28.js";
import {
  pdfP31P35Commands,
  type PdfP31P35Command,
  type PdfP31P35Result,
} from "./pdf-p31-p35.js";
import {
  pdfP36Commands,
  type PdfP36Command,
  type PdfP36Result,
} from "./pdf-p36.js";
import {
  pdfP40P43Commands,
  type PdfP40P43Command,
  type PdfP40P43Result,
} from "./pdf-p40-p43.js";
export type {
  PdfOfficeBudget,
  PdfBudget,
  PdfMetadata,
  PdfDestination,
  PdfNavigation,
  PdfRangeSelection,
  PdfPlacement,
  PdfImageCrop,
  PdfTextSpec,
  PdfLineCap,
  PdfAnnotationAppearance,
  PdfDrawingAnnotation,
  PdfAnnotationStyle,
  PdfAnnotationDetails,
  PdfAnnotationThread,
  PdfFieldDesign,
  PdfFieldWidgetDesign,
  PdfFieldDesignQuery,
  PdfRedactionRegion,
  PdfRedactionAffected,
  PdfRedactionPreview,
  PdfOfficeConversion,
  PdfObject,
  PdfObjects,
  PdfPage,
  PdfAnnotation,
  PdfField,
  PdfQuery,
  PdfTextSpan,
  PdfText,
  PdfLayout,
  PdfSearch,
  PdfSelection,
  PdfHit,
  PdfImage,
  PdfSaveRestriction,
  PdfEncryptionOptions,
  PdfRasterPixels,
} from "./pdf-types.js";

export interface PdfRuntime {
  call<T = unknown>(request: object): T;
  outputBytes(slot: number): Uint8Array;
}

export const pdfCommands = {
  ...pdfP26P28Commands,
  ...pdfP31P35Commands,
  ...pdfP36Commands,
  ...pdfP40P43Commands,
};

export type PdfCommand =
  | LegacyPdfCommand
  | PdfP26P28Command
  | PdfP31P35Command
  | PdfP36Command
  | PdfP40P43Command;

export type PdfResult<C extends PdfCommand> = C extends PdfP26P28Command
  ? PdfP26P28Result<C>
  : C extends PdfP31P35Command
    ? PdfP31P35Result<C>
    : C extends PdfP36Command
      ? PdfP36Result<C>
      : C extends PdfP40P43Command
        ? PdfP40P43Result<C>
        : C extends LegacyPdfCommand
          ? LegacyPdfResult<C>
          : never;

function isWrappedPdfCommand(
  command: PdfCommand,
): command is
  PdfP26P28Command | PdfP31P35Command | PdfP36Command | PdfP40P43Command {
  return Object.hasOwn(pdfCommands, command.operation);
}

export interface PdfInputLimits extends InputLimits {
  readonly exportBytes: number;
  readonly rgbaBytes: number;
  readonly importBytes: number;
  readonly inkStrokeCount: number;
  readonly inkCoordinates: number;
  readonly textUnits: number;
}

export function checkPdfByteInput(
  command: PdfCommand,
  limits: PdfInputLimits,
): void {
  if (!("bytes" in command)) return;
  checkByteInput(
    command.bytes,
    command.operation === "openPdf"
      ? command.budget.fileBytes
      : command.operation === "insertPdfPages" ||
          command.operation === "replacePdfPages"
        ? limits.importBytes
        : limits.rgbaBytes,
  );
}

const operations: ReadonlySet<string> = new Set([
  "rasterHeaderPdf",
  "defaultPdfBudget",
  "defaultPdfOfficeBudget",
  "convertPdfOffice",
  "previewPdfRedaction",
  "exportPdfRedaction",
  "openPdf",
  "createPdf",
  "queryPdf",
  "pdfObjects",
  "addPdfText",
  "setPdfPageNumbers",
  "createPdfField",
  "pdfFieldDesign",
  "updatePdfFieldDesign",
  "renamePdfField",
  "deletePdfField",
  "duplicatePdfField",
  "replacePdfText",
  "addPdfImage",
  "movePdfObject",
  "cropPdfImage",
  "deletePdfObject",
  "selectPdfRange",
  "selectedPdfRange",
  "cropPdfPage",
  "resizePdfPage",
  "pdfNavigation",
  "insertPdfPages",
  "replacePdfPages",
  "insertBlankPdfPage",
  "extractPdfPages",
  "splitPdfFiles",
  "splitPdfPage",
  "splitPdfPageGrid",
  "nupPdfPages",
  "exportPdfText",
  "pdfMetadata",
  "setPdfMetadata",
  "renderPdfPage",
  "releasePdfView",
  "extractPdfText",
  "extractPdfDocumentText",
  "searchPdfPage",
  "searchPdfDocument",
  "hitTestPdf",
  "selectPdf",
  "selectedPdfText",
  "imagePdf",
  "decodedImagePdf",
  "reorderPdfPages",
  "rotatePdfPages",
  "rotatePdfDocumentPages",
  "deletePdfPages",
  "addPdfNote",
  "highlightPdfText",
  "markPdfText",
  "addPdfDrawingAnnotation",
  "pdfAnnotation",
  "pdfAnnotationThread",
  "editPdfAnnotation",
  "replyPdfAnnotation",
  "deletePdfAnnotationThread",
  "addPdfInkAnnotation",
  "addPdfStampAnnotation",
  "updatePdfAnnotation",
  "deletePdfAnnotation",
  "setPdfFieldValue",
  "undoPdf",
  "redoPdf",
  "savePdf",
  "saveEncryptedPdf",
  "inspectPdfFull",
  "renderPdfTarget",
  "extractPdfBlocks",
  "searchPdfStructured",
  "pdfPageGeometryIndex",
  "compilePdfTemplate",
  "generatePdfTemplate",
  "executeBatchPdf",
  "applyPdfOcrLayer",
  "clearPdfOcrLayer",
  "exportSearchablePdf",
  "inspectPdfSignatures",
  "extractPdfSignatureMaterial",
  "preparePdfIncrementalSign",
  "commitPdfIncrementalSign",
  "cancelPdfIncrementalSign",
  "upsertPdfCustomObject",
  "deletePdfCustomObject",
  "duplicatePdfCustomObject",
  "listPdfCustomObjects",
]);
export function isPdfCommand(value: {
  operation: string;
}): value is PdfCommand {
  return operations.has(value.operation);
}
/** Decode compact display and byte payloads at the Wasm boundary. */
function decodePdfOutput<C extends PdfCommand>(
  command: C,
  value: unknown,
  decode: (slot: number) => Uint8Array,
): PdfResult<C> {
  if (isFontPendingResult(value)) return value as PdfResult<C>;
  if (command.operation === "renderPdfPage") {
    const { spans, ...layout } = value as Omit<PdfLayout, "spans"> & {
      spans: [
        start: number,
        end: number,
        text: string,
        quad:
          | [number, number, number, number]
          | [number, number, number, number, number, number, number, number],
        source: string,
        mapped: boolean,
        invisible: boolean,
      ][];
    };
    value = {
      ...layout,
      spans: spans.map(
        ([start, end, text, quad, source, mapped, invisible]) => {
          const [x0, y0, x2, y2] = quad;
          return {
            start,
            end,
            text,
            quad: quad.length === 4 ? [x0, y0, x0, y2, x2, y2, x2, y0] : quad,
            source,
            mapped,
            invisible,
          };
        },
      ),
    } satisfies PdfLayout;
  } else if (
    command.operation === "rasterHeaderPdf" &&
    value !== null &&
    typeof value === "object" &&
    "bytes" in value &&
    typeof value.bytes === "number"
  ) {
    value = { ...value, bytes: decode(value.bytes) };
  } else if (command.operation === "splitPdfFiles") {
    const output = value as { files: { name: string; bytes: number }[] };
    value = {
      ...output,
      files: output.files.map((file) => ({
        ...file,
        bytes: decode(file.bytes),
      })),
    };
  } else if (
    command.operation === "convertPdfOffice" ||
    command.operation === "exportPdfRedaction" ||
    command.operation === "exportPdfText" ||
    command.operation === "savePdf" ||
    command.operation === "saveEncryptedPdf" ||
    command.operation === "extractPdfPages" ||
    command.operation === "imagePdf" ||
    command.operation === "decodedImagePdf"
  ) {
    const output = value as { bytes: number | null };
    value = {
      ...output,
      bytes: output.bytes === null ? null : decode(output.bytes),
    };
  }
  return value as PdfResult<C>;
}
/** PDF input and edits share one source object graph and one bounded history. */
export class PdfSession extends WasmSession<PdfInputLimits> {
  private readonly pendingDecoders = new Map<
    number,
    (raw: unknown) => unknown
  >();
  private readonly runtime: PdfRuntime = {
    call: <T>(request: object) => this.call<T>(request),
    outputBytes: (slot) => this.outputBytes(slot),
  };

  constructor(exports: WasmExports, handle: unknown) {
    super(exports, handle, "pdf");
  }

  override resumeFontOperation(operationId: number): unknown {
    const decoder = this.pendingDecoders.get(operationId);
    const res = super.resumeFontOperation(operationId);
    if (isFontPendingResult(res)) {
      if (decoder && res.pending.operationId !== operationId) {
        this.pendingDecoders.delete(operationId);
        this.pendingDecoders.set(res.pending.operationId, decoder);
      }
      return res;
    }
    this.pendingDecoders.delete(operationId);
    return decoder ? decoder(res) : res;
  }

  override cancelFontOperation(
    operationId: number,
  ): CancelFontOperationControlResult {
    this.pendingDecoders.delete(operationId);
    return super.cancelFontOperation(operationId);
  }

  override close(): void {
    this.pendingDecoders.clear();
    super.close();
  }

  defaultPdfBudget(): PdfBudget {
    return this.execute({ operation: "defaultPdfBudget" });
  }
  /** @internal Used by the file-owning Worker. */
  defaultFileBudget(): PdfBudget {
    return this.call({ operation: "pdfFileBudget" });
  }
  /** @internal Used by the file-owning Worker. */
  startReader(size: number, budget: PdfBudget): void {
    this.call({ operation: "startPdfReader", size, budget });
  }
  /** @internal Used by the file-owning Worker. */
  openReader(): PdfQuery {
    return this.call({ operation: "openPdfReader" });
  }
  /** @internal Used by the file-owning Worker. */
  recoverReader(bytes: Uint8Array, budget: PdfBudget): PdfQuery {
    return this.call({ operation: "recoverPdfReader", bytes, budget });
  }
  supplyRange(bytes: Uint8Array): void {
    this.call({ operation: "supplyPdfRange", bytes });
  }
  /** @internal Used by the file-owning Worker. */
  cancelRange(): void {
    this.call({ operation: "cancelPdfRange" });
  }
  beginStream(revision: number): void {
    this.call({ operation: "beginPdfStream", revision });
  }
  pullStream(): StreamChunk {
    const value = this.call<Omit<StreamChunk, "bytes"> & { bytes: number }>({
      operation: "pullPdfStream",
    });
    return { ...value, bytes: this.outputBytes(value.bytes) };
  }
  cancelStream(): void {
    this.call({ operation: "cancelPdfStream" });
  }
  execute<C extends PdfCommand>(command: C): PdfResult<C> {
    if (isWrappedPdfCommand(command)) {
      const handler = pdfCommands[command.operation] as (
        runtime: PdfRuntime,
        command: C,
      ) => PdfResult<C>;
      return handler(this.runtime, command);
    }
    if (
      command.operation === "openPdf" ||
      command.operation === "rasterHeaderPdf" ||
      command.operation === "insertPdfPages" ||
      command.operation === "replacePdfPages" ||
      command.operation === "addPdfImage" ||
      command.operation === "addPdfStampAnnotation" ||
      command.operation === "decodedImagePdf"
    )
      checkPdfByteInput(command, this.inputLimits());
    const input =
      command.operation === "saveEncryptedPdf"
        ? {
            ...command,
            restrictions: command.restrictions ?? [],
            bytes: globalThis.crypto.getRandomValues(new Uint8Array(48)),
          }
        : command;
    const raw = this.call(input);
    if (isFontPendingResult(raw)) {
      this.pendingDecoders.set(raw.pending.operationId, (res) =>
        decodePdfOutput(command, res, (slot) => this.outputBytes(slot)),
      );
      return raw as PdfResult<C>;
    }
    return decodePdfOutput(command, raw, (slot) => this.outputBytes(slot));
  }
}

type AssertExactPdfOperations = [PdfCommand["operation"]] extends [
  PdfPublicOperation,
]
  ? [PdfPublicOperation] extends [PdfCommand["operation"]]
    ? true
    : never
  : never;
const _assertPdfOperations: AssertExactPdfOperations = true;
void _assertPdfOperations;

type PdfAllOperation = PdfPublicOperation | PdfInternalOperation;
type AssertExactPdfProtocolMaps = [keyof ProtocolPdfRequestMap] extends [
  PdfAllOperation,
]
  ? [PdfAllOperation] extends [keyof ProtocolPdfRequestMap]
    ? [keyof ProtocolPdfResultMap] extends [PdfAllOperation]
      ? [PdfAllOperation] extends [keyof ProtocolPdfResultMap]
        ? [ProtocolPdfPublicCommand["operation"]] extends [PdfPublicOperation]
          ? [PdfPublicOperation] extends [ProtocolPdfPublicCommand["operation"]]
            ? true
            : never
          : never
        : never
      : never
    : never
  : never;
const _assertPdfProtocolMaps: AssertExactPdfProtocolMaps = true;
void _assertPdfProtocolMaps;

// `saveEncryptedPdf` attaches 48 random entropy bytes and defaults `restrictions` inside `execute`.
type PdfDirectOperation = Exclude<PdfPublicOperation, "saveEncryptedPdf">;
type CommandFor<C, K extends string> = C extends { operation: infer Op }
  ? K extends Op
    ? Omit<C, "operation">
    : never
  : never;
type OptionalKeys<T> = {
  [P in keyof T]-?: Record<never, never> extends Pick<T, P> ? P : never;
}[keyof T];
// `splitPdfPage` and `splitPdfPageGrid` accept `page: Json?` on the wire so the model
// returns `invalid-page` for missing/malformed identities; `PdfCommand` requires `page: string`.
type PdfWireNullablePageOp = "splitPdfPage" | "splitPdfPageGrid";
type PdfExcludedOptionalKey<K extends PdfDirectOperation> =
  K extends PdfWireNullablePageOp ? "page" : never;
type PdfRequestMismatches = {
  [K in PdfDirectOperation]: [CommandFor<PdfCommand, K>] extends [never]
    ? K
    : CommandFor<PdfCommand, K> extends ProtocolPdfRequestMap[K]
      ? Exclude<
          keyof ProtocolPdfRequestMap[K],
          keyof CommandFor<PdfCommand, K>
        > extends never
        ? Exclude<
            keyof CommandFor<PdfCommand, K>,
            keyof ProtocolPdfRequestMap[K]
          > extends never
          ? Exclude<
              Exclude<
                OptionalKeys<ProtocolPdfRequestMap[K]>,
                PdfExcludedOptionalKey<K>
              >,
              Exclude<
                OptionalKeys<CommandFor<PdfCommand, K>>,
                PdfExcludedOptionalKey<K>
              >
            > extends never
            ? Exclude<
                Exclude<
                  OptionalKeys<CommandFor<PdfCommand, K>>,
                  PdfExcludedOptionalKey<K>
                >,
                Exclude<
                  OptionalKeys<ProtocolPdfRequestMap[K]>,
                  PdfExcludedOptionalKey<K>
                >
              > extends never
              ? never
              : K
            : K
          : K
        : K
      : K;
}[PdfDirectOperation];
const _assertPdfDirectRequests: { [K in PdfRequestMismatches]: true } = {};
void _assertPdfDirectRequests;

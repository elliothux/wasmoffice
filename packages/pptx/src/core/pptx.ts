import type { WasmExports } from "@wasmoffice/wasm";
import type { EngineReaderMetrics } from "@wasmoffice/wasm/range-session";
import { checkImageRectangle } from "./pptx-image-rectangle.js";
import type { PptxCommand } from "./pptx-command.js";
import { validPptxShapeAdjustment } from "./pptx-object-edit.js";
import { integer, record } from "@wasmoffice/wasm/abi/validation";
import { checkPptxImportInput, type PptxImportInfo } from "./pptx-import.js";
export { checkPptxImportInput } from "./pptx-import.js";
export type { PptxImportInfo } from "./pptx-import.js";
import type { PptxFragmentMedia } from "./pptx-media.js";
import {
  checkPptxTextFragment,
  checkPptxObjectFragment,
} from "./pptx-command.js";
import {
  pptxP26P28Commands,
  type PptxDecodeImageRgbaResult,
  type PptxRenderTargetResult,
  type PptxRuntime,
} from "./pptx-p26-p28.js";
import type {
  ProtocolAuditReport,
  ProtocolCustomObjectDeleteResult,
  ProtocolCustomObjectListResult,
  ProtocolCustomObjectMutationResult,
  ProtocolDiffPageResult,
  ProtocolDocumentOutlineResult,
  ProtocolPageGeometryIndex,
  ProtocolScopeReadResult,
} from "@wasmoffice/wasm/protocol-manifest";
import { pptxP31P35Commands } from "./pptx-p31-p35.js";
import { pptxP36Commands } from "./pptx-p36.js";
import type {
  ProtocolClosePptxDiffResult,
  ProtocolComparePptxResult,
  ProtocolCompilePptxTemplateResult,
  ProtocolExecuteBatchPptxResult,
  ProtocolExtractPptxBlocksResult,
  ProtocolGeneratePptxTemplateResult,
  ProtocolPptxInspectFullResult,
  ProtocolPptxPinnedImagesResult,
  ProtocolSearchPptxStructuredResult,
} from "./protocol.generated.js";
export {
  checkPptxTextFragment,
  checkPptxObjectFragment,
} from "./pptx-command.js";
export type { PptxCommand } from "./pptx-command.js";
import {
  checkPptxShow,
  type PptxShowState,
  type PptxShowLayout,
} from "./pptx-show.js";
export type {
  MathFormat,
  PptxMathTarget,
  PptxMathValue,
  PptxMathItem,
  PptxMathEdit,
} from "./pptx-math.js";
export type { PptxChart } from "./pptx-chart.js";
export { pptxInsertKinds } from "./pptx-object-edit.js";
export type {
  PptxDrawingPreset,
  PptxPictureRecolor,
} from "./pptx-picture-appearance.js";
import type { PptxMediaPlayback } from "./pptx-media.js";
export type {
  PptxMedia,
  PptxMediaPlayback,
  PptxFragmentMedia,
} from "./pptx-media.js";
export { mediaImageCommand } from "./pptx-show-media.js";
export type { PptxConnectorEnd, PptxConnector } from "./pptx-connectors.js";
export {
  pptxPlaceholderTypes,
  type PptxPlaceholder,
  type PptxPlaceholderType,
} from "./pptx-placeholder.js";
export {
  checkPptxShow,
  type PptxShowAction,
  type PptxShowState,
  type PptxShowLayout,
  type PptxShowInkChange,
  type PptxShowMediaChange,
  type PptxShowMediaState,
} from "./pptx-show.js";
import {
  checkPptxObjectEdit,
  type PptxSelection,
  type PptxHit,
  type PptxGeometry,
  type PptxTable,
  type PptxHyperlink,
} from "./pptx-objects.js";
export {
  checkPptxObjectEdit,
  type PptxObjectEdit,
  type PptxSelection,
  type PptxPoint,
  type PptxHit,
  type PptxGeometry,
  type PptxTable,
  type PptxHyperlink,
  type PptxTableStyle,
  type PptxDash,
  type PptxCap,
  type PptxJoin,
  type PptxLineEnd,
} from "./pptx-objects.js";
import {
  checkPptxSlideEdit,
  type PptxPlaybackState,
  type PptxComments,
  type PptxBackground,
  type PptxSections,
  type PptxSlideLayouts,
} from "./pptx-slides.js";
export {
  checkPptxSlideEdit,
  type PptxTransition,
  type PptxAdvance,
  type PptxAnimation,
  type PptxBackgroundFill,
  type PptxBackground,
  type PptxSlideEdit,
  type PptxSection,
  type PptxSections,
  type PptxSlideLayouts,
  type PptxComments,
  type PptxComment,
  type PptxCommentAuthor,
} from "./pptx-slides.js";
import {
  OfficeSession,
  DocumentError,
  type InputLimits,
} from "@wasmoffice/wasm/abi/session";
import { preparePptxSearch, type PptxSearchResult } from "./pptx-search.js";
export type { PptxFindOptions, PptxSearchResult } from "./pptx-search.js";
export { preparePptxSearch, pptxFindOptions } from "./pptx-search.js";
import { presentationDateTime } from "./pptx-clock.js";
import type { PptxFooter } from "./pptx-footer.js";
export type { PptxFooter, PptxFooterContent } from "./pptx-footer.js";
import type { PptxThemeColor, PptxThemeFont } from "./pptx-theme.js";
export type {
  PptxThemeColor,
  PptxThemeSlot,
  PptxThemeFont,
} from "./pptx-theme.js";
import type { PptxFormatting, PptxParagraphFormatting } from "./pptx-format.js";
export type {
  PptxEffectKind,
  PptxEffectSettings,
  PptxGraphicEffects,
  PptxTextAppearance,
} from "./pptx-effect.js";
export type {
  PptxTextFormat,
  PptxFormatting,
  PptxTextSpacing,
  PptxListFormat,
  PptxParagraphFormat,
  PptxParagraphTab,
  PptxParagraphFormatting,
} from "./pptx-format.js";
import type {
  PptxPrintLayout,
  PptxLayout,
  PptxPointerPreview,
} from "./pptx-output.js";
import type {
  EncodedImage,
  ImagePreparation,
  RasterHeader,
} from "@wasmoffice/wasm/abi/drawing";
export type {
  PptxPrintLayout,
  PptxPrintPaper,
  PptxLayout,
  PptxPointerPreview,
} from "./pptx-output.js";

import type { PptxEditView, PptxGuides, PptxSnapping } from "./pptx-view.js";
export type {
  PptxEditView,
  PptxMasterTextStyle,
  PptxMasterTextStyles,
  PptxMasterParagraphFormat,
  PptxMasterParagraphStyle,
  PptxGuide,
  PptxSpacing,
  PptxSizeMatch,
  PptxGuides,
  PptxSnapSettings,
  PptxSnapping,
} from "./pptx-view.js";
import type { PptxObject } from "./pptx-query.js";
export type { PptxObject } from "./pptx-query.js";
export interface PptxQuery extends PptxPlaybackState {
  mediaPlayback: {
    value: PptxMediaPlayback | null;
    reason: string;
  };
  editView: PptxEditView;
  guides: PptxGuides;
  snapping: PptxSnapping;
  table: PptxTable | null;
  themeColors: PptxThemeColor[];
  themeFonts: PptxThemeFont[];
  revision: number;
  contentRevision: number;
  formatting: PptxFormatting;
  paragraph: PptxParagraphFormatting;
  textHyperlink: {
    value: PptxHyperlink | null;
    mixed: boolean;
    reason: string;
  };
  groupReason: string;
  ungroupReason: string;
  width: number;
  height: number;
  slide: string;
  slides: { id: string; hidden: boolean; title: string }[];
  objects: PptxObject[];
  fontKeys: string[];
  imageKeys: string[];
  selection: PptxSelection;
  transformFrame: {
    x: number;
    y: number;
    width: number;
    height: number;
    line: boolean;
  } | null;
  canUndo: boolean;
  canRedo: boolean;
  historyBytes: number;
  candidateId: number | null;
  readOnlyReason: string;
  slideOrderReason: string;
  slideSizeReason: string;
  slideVisibilityReason: string;
  firstSlideNumber: number;
  sections: PptxSections;
  background: {
    value: PptxBackground;
    explicit: boolean;
    reason: string;
  };
  notes: { text: string; reason: string };
  footer: PptxFooter;
  comments: PptxComments;
  slideLayout: PptxSlideLayouts;
  diagnostics: string[];
  approximations: string[];
}
type PreflightImage<C> = C extends
  { prepareImages: true } | { prepareResources: true }
  ? EncodedImage
  : ("prepareImages" | "prepareResources") & keyof C extends never
    ? string
    : EncodedImage | string;

type PreflightMedia<C> = C extends { prepareResources: true }
  ? Uint8Array
  : "prepareResources" extends keyof C
    ? Uint8Array | string
    : string;

interface FragmentResources<Bytes = Uint8Array> {
  images: EncodedImage<Bytes>[];
  media: PptxFragmentMedia<Bytes>[];
}

type Result<C extends PptxCommand> = C["operation"] extends "inspectPptxSlides"
  ? PptxImportInfo<PreflightImage<C>, PreflightMedia<C>>
  : C["operation"] extends "controlShowPptx" | "inkShowPptx" | "mediaShowPptx"
    ? PptxShowState
    : C["operation"] extends "layoutShowPptx"
      ? PptxShowLayout
      : C["operation"] extends "findPptx"
        ? PptxSearchResult
        : C["operation"] extends
              | "printLayoutPptx"
              | "previewPptx"
              | "previewOpacityPptx"
              | "previewShapeAdjustmentPptx"
              | "previewCropPptx"
          ? PptxPrintLayout
          : C["operation"] extends "layoutPptx"
            ? PptxLayout
            : C["operation"] extends "hitPptx"
              ? PptxHit
              : C["operation"] extends "selectionPptx"
                ? PptxGeometry
                : C["operation"] extends "prepareImagePptx"
                  ? ImagePreparation
                  : C["operation"] extends
                        "savePptx" | "mediaBytesPptx" | "exportPptxPdf"
                    ? Uint8Array
                    : C["operation"] extends
                          | "imageKeysPptx"
                          | "imageKeysShowPptx"
                          | "previewKeysPptx"
                      ? string[]
                      : C["operation"] extends "copyPptx"
                        ? {
                            text: string;
                            fragment: string | null;
                            reason: string;
                          }
                        : C["operation"] extends "imagePptx"
                          ? { key: string; recolored?: Uint8Array }
                          : C["operation"] extends "objectFragmentImagesPptx"
                            ? PreflightImage<C>[]
                            : C["operation"] extends "objectFragmentMediaPptx"
                              ? PptxFragmentMedia[]
                              : C["operation"] extends "objectFragmentResourcesPptx"
                                ? FragmentResources
                                : C["operation"] extends "inspectPptxFull"
                                  ? ProtocolPptxInspectFullResult
                                  : C["operation"] extends "renderPptxTarget"
                                    ? PptxRenderTargetResult
                                    : C["operation"] extends "decodePptxImageRgba"
                                      ? PptxDecodeImageRgbaResult
                                      : C["operation"] extends "extractPptxBlocks"
                                        ? ProtocolExtractPptxBlocksResult
                                        : C["operation"] extends "searchPptxStructured"
                                          ? ProtocolSearchPptxStructuredResult
                                          : C["operation"] extends "pptxPinnedImages"
                                            ? ProtocolPptxPinnedImagesResult
                                            : C["operation"] extends "pptxPageGeometryIndex"
                                              ? ProtocolPageGeometryIndex
                                              : C["operation"] extends "compilePptxTemplate"
                                                ? ProtocolCompilePptxTemplateResult
                                                : C["operation"] extends "generatePptxTemplate"
                                                  ? ProtocolGeneratePptxTemplateResult
                                                  : C["operation"] extends "executeBatchPptx"
                                                    ? ProtocolExecuteBatchPptxResult
                                                    : C["operation"] extends "comparePptx"
                                                      ? ProtocolComparePptxResult
                                                      : C["operation"] extends "getPptxDiffPage"
                                                        ? ProtocolDiffPageResult
                                                        : C["operation"] extends "closePptxDiff"
                                                          ? ProtocolClosePptxDiffResult
                                                          : C["operation"] extends "outlinePptx"
                                                            ? ProtocolDocumentOutlineResult
                                                            : C["operation"] extends "readPptxScope"
                                                              ? ProtocolScopeReadResult
                                                              : C["operation"] extends "auditPptx"
                                                                ? ProtocolAuditReport
                                                                : C["operation"] extends
                                                                      | "upsertPptxCustomObject"
                                                                      | "duplicatePptxCustomObject"
                                                                  ? ProtocolCustomObjectMutationResult
                                                                  : C["operation"] extends "deletePptxCustomObject"
                                                                    ? ProtocolCustomObjectDeleteResult
                                                                    : C["operation"] extends "listPptxCustomObjects"
                                                                      ? ProtocolCustomObjectListResult
                                                                      : PptxQuery;
export type PptxResult<C extends PptxCommand> = C extends {
  operation: "replaceAllPptx";
}
  ? { replacements: number; state: PptxQuery }
  : C extends {
        operation: "beginPptx" | "dragPptx";
        candidateOnly: true;
      }
    ? number
    : C extends { operation: "previewTransformPptx" | "previewAdjustmentPptx" }
      ? Omit<PptxQuery, "objects" | "candidateId"> & {
          changedObjects: PptxQuery["objects"];
          candidateId: number;
        }
      : C extends { operation: "previewPointerPptx" }
        ? PptxPointerPreview
        : C extends { operation: "dragPptx" }
          ? PptxQuery & { candidateId: number }
          : C["operation"] extends "rasterHeaderPptx"
            ? RasterHeader
            : Result<C>;

export { isPptxCommand } from "./pptx-command.js";

export interface PptxInputLimits extends InputLimits {
  readonly exportBytes: number;
  readonly textFragmentUnits: number;
  readonly objectFragmentUnits: number;
  readonly importBytes: number;
  readonly imageBytes: number;
  readonly mediaBytes: number;
  readonly rgbaBytes: number;
  readonly showInkBatchPoints: number;
}

/** Check host values and core-defined byte limits before platform work or encoding. */
export function checkPptxInput(
  command: PptxCommand,
  limits: PptxInputLimits,
): void {
  if (
    command.operation === "beginTableDividerPptx" &&
    (!integer(command.revision, 0, 0x7fffffff) ||
      !integer(command.layoutId, 0, 0x7fffffff) ||
      !Number.isFinite(command.x) ||
      !Number.isFinite(command.y) ||
      !Number.isFinite(command.tolerance) ||
      command.tolerance < 0 ||
      command.tolerance > 72)
  )
    throw new Error("Invalid PPTX table divider hit request");
  if (
    command.operation === "previewTableDividerPptx" &&
    (!integer(command.revision, 0, 0x7fffffff) ||
      !integer(command.candidateId, 0, 0x7fffffff) ||
      !Number.isFinite(command.dx) ||
      !Number.isFinite(command.dy))
  )
    throw new Error("Invalid PPTX table divider preview request");
  if (
    command.operation === "inspectPptxSlides" ||
    command.operation === "importPptxSlides"
  )
    checkPptxImportInput(
      command.bytes,
      command.indices,
      command.operation === "importPptxSlides",
    );
  if (
    command.operation === "controlShowPptx" ||
    command.operation === "inkShowPptx" ||
    command.operation === "mediaShowPptx" ||
    command.operation === "layoutShowPptx"
  )
    checkPptxShow(command, limits.showInkBatchPoints);
  if (command.operation === "imageKeysPptx" && "reveal" in command) {
    const reveal = record(command.reveal);
    if (
      command.all !== false ||
      command.hidden !== false ||
      Object.keys(command).length !== 4 ||
      Object.keys(command).some(
        (key) => !["operation", "all", "hidden", "reveal"].includes(key),
      ) ||
      Object.keys(reveal).length !== 3 ||
      Object.keys(reveal).some(
        (key) => !["revision", "slide", "object"].includes(key),
      ) ||
      !integer(reveal.revision, 0, 0x7fffffff) ||
      typeof reveal.slide !== "string" ||
      !reveal.slide ||
      reveal.slide.length > 1024 ||
      !reveal.slide.isWellFormed() ||
      typeof reveal.object !== "string" ||
      !reveal.object ||
      reveal.object.length > 1024 ||
      !reveal.object.isWellFormed()
    )
      throw new Error("Invalid PPTX object reveal image request");
  }
  if (command.operation === "editPptxObjects")
    checkPptxObjectEdit(command.change);
  if (command.operation === "editPptxSlides")
    checkPptxSlideEdit(command.change);
  if (
    command.operation === "previewPptx" &&
    command.currentImages !== undefined &&
    typeof command.currentImages !== "boolean"
  )
    throw new DocumentError(
      "invalid-operation",
      "Invalid PPTX preview image registry option",
      "",
      -1,
    );
  if (
    command.operation === "previewOpacityPptx" &&
    (!integer(command.revision, 0, 0x7fffffff) ||
      typeof command.slide !== "string" ||
      command.slide.length === 0 ||
      (command.action !== "fillOpacity" &&
        command.action !== "strokeOpacity" &&
        command.action !== "imageOpacity") ||
      !Number.isFinite(command.opacity) ||
      command.opacity < 0 ||
      command.opacity > 1)
  )
    throw new DocumentError(
      "invalid-operation",
      "Invalid PPTX opacity preview",
      "",
      -1,
    );
  if (
    command.operation === "previewShapeAdjustmentPptx" &&
    (!integer(command.revision, 0, 0x7fffffff) ||
      typeof command.slide !== "string" ||
      command.slide.length === 0 ||
      !validPptxShapeAdjustment(command.name, command.value))
  )
    throw new DocumentError(
      "invalid-operation",
      "Invalid PPTX shape adjustment preview",
      "",
      -1,
    );
  if (command.operation === "previewCropPptx") {
    if (
      (command.resizeFrame !== undefined &&
        typeof command.resizeFrame !== "boolean") ||
      !integer(command.revision, 0, 0x7fffffff) ||
      typeof command.slide !== "string" ||
      command.slide.length === 0
    )
      throw new DocumentError(
        "invalid-operation",
        "Invalid PPTX crop preview",
        "",
        -1,
      );
    checkImageRectangle("crop", command.crop);
  }
  if (command.operation === "pastePptxFragment")
    checkPptxTextFragment(command.fragment, limits.textFragmentUnits);
  if (
    command.operation === "pastePptxObjects" ||
    command.operation === "objectFragmentImagesPptx" ||
    command.operation === "objectFragmentMediaPptx" ||
    command.operation === "objectFragmentResourcesPptx"
  )
    checkPptxObjectFragment(command.fragment, limits.objectFragmentUnits);
  const check = (bytes: Uint8Array, ceiling: number): void => {
    if (bytes.length > ceiling)
      throw new DocumentError(
        "limit-exceeded",
        "PPTX input exceeds budget",
        "",
        -1,
      );
  };
  if (
    command.operation === "inspectPptxSlides" ||
    command.operation === "importPptxSlides"
  )
    check(command.bytes, limits.importBytes);
  else if (command.operation === "rasterHeaderPptx")
    check(command.bytes, limits.imageBytes);
  else if (command.operation === "imagePptx")
    check(command.bytes, limits.rgbaBytes);
  else if (command.operation === "openPptx")
    check(
      command.bytes,
      Math.min(command.budget.fileBytes, command.budget.retainedBytes),
    );
  else if (
    command.operation === "editPptxObjects" &&
    (command.change.action === "insertMedia" ||
      command.change.action === "fillMedia")
  ) {
    check(command.change.bytes, limits.mediaBytes);
    check(command.change.poster, limits.imageBytes);
  } else if (
    command.operation === "editPptxObjects" &&
    (command.change.action === "insertExternalMedia" ||
      command.change.action === "fillExternalMedia")
  ) {
    if (command.change.header instanceof Uint8Array)
      check(command.change.header, 64);
    check(command.change.poster, limits.imageBytes);
  } else if (command.operation === "replacePptxObjectImage") {
    check(command.bytes, Math.min(limits.imageBytes, 33_554_432));
  } else if (
    (command.operation === "editPptxObjects" &&
      (command.change.action === "insertImage" ||
        command.change.action === "imageFill" ||
        command.change.action === "replaceImage")) ||
    (command.operation === "editPptxSlides" &&
      command.change.action === "backgroundImage")
  ) {
    check(command.change.bytes, limits.imageBytes);
    if (
      command.operation === "editPptxObjects" &&
      command.change.action === "insertImage" &&
      command.change.svgBytes instanceof Uint8Array
    ) {
      check(command.change.svgBytes, limits.imageBytes);
    }
  }
}

/** One presentation per core session. Commands retain format-specific semantics. */
export class PptxSession extends OfficeSession<PptxInputLimits> {
  private readonly runtime: PptxRuntime;

  constructor(exports: WasmExports, handle: unknown) {
    super(exports, handle, "pptx");
    this.runtime = {
      call: (request) => this.call(request),
      outputBytes: (slot) => this.outputBytes(slot),
    };
  }

  /** @internal Used by the file-owning Worker. */
  fileBudget(): ReturnType<OfficeSession["defaultBudget"]> {
    return this.call({ operation: "fileBudgetPptx" });
  }

  /** @internal Used by the file-owning Worker. */
  startReader(
    size: number,
    budget: ReturnType<OfficeSession["defaultBudget"]>,
    dateTime?: string,
  ): void {
    this.call({
      operation: "startPptxReader",
      size,
      budget,
      dateTime: presentationDateTime(dateTime),
    });
  }

  /** @internal Used by the file-owning Worker. */
  openReader(): PptxQuery {
    return this.call({ operation: "openPptxReader" });
  }

  /** @internal Used by the file-owning Worker. */
  readerMetrics(): EngineReaderMetrics {
    return this.call({ operation: "readerMetricsPptx" });
  }

  /** @internal Used by the file-owning Worker. */
  cancelRange(): void {
    this.call({ operation: "cancelPptxRange" });
  }

  /** @internal Used by the file-owning Worker. */
  supplyRange(bytes: Uint8Array): void {
    this.call({ operation: "supplyPptxRange", bytes });
  }

  /** @internal File offset of one stored picture. */
  imageSpan(key: string): { offset: number; length: number } {
    return this.storedSpan("imageSpanPptx", key);
  }

  /** @internal Header dimensions of one stored picture. */
  imageHeader(key: string): { width: number; height: number } {
    const header = this.call<{ width: number; height: number }>({
      operation: "imageHeaderPptx",
      key,
    });
    if (
      !Number.isSafeInteger(header.width) ||
      !Number.isSafeInteger(header.height) ||
      header.width < 1 ||
      header.height < 1
    )
      throw new Error("Invalid stored image header");
    return header;
  }

  /** @internal File offset of one stored media part. */
  mediaSpan(key: string): { offset: number; length: number } {
    return this.storedSpan("mediaSpanPptx", key);
  }

  private storedSpan(
    operation: "imageSpanPptx" | "mediaSpanPptx",
    key: string,
  ): { offset: number; length: number } {
    const span = this.call<{ offset: string; length: string }>({
      operation,
      key,
    });
    const offset = Number(span.offset);
    const length = Number(span.length);
    if (
      !Number.isSafeInteger(offset) ||
      !Number.isSafeInteger(length) ||
      offset < 0 ||
      length < 0
    )
      throw new Error("Invalid stored media span");
    return { offset, length };
  }

  /** @internal Used by the file-owning Worker. */
  beginStream(revision: number): void {
    this.call({ operation: "beginPptxStream", revision });
  }

  /** @internal Used by the file-owning Worker. */
  pullStream(): {
    offset: string;
    bytes: Uint8Array;
    more: boolean;
    validated: boolean;
    host?: boolean;
    hostPart?: string;
    hostAt?: string;
    hostBytes?: number;
  } {
    const chunk = this.call<{
      offset: string;
      bytes: number;
      more: boolean;
      validated: boolean;
      host?: boolean;
      host_part?: string;
      host_at?: string;
      host_bytes?: number;
    }>({ operation: "pullPptxStream" });
    return {
      offset: chunk.offset,
      bytes: this.outputBytes(chunk.bytes),
      more: chunk.more,
      validated: chunk.validated,
      ...(chunk.host
        ? {
            host: true,
            hostPart: chunk.host_part,
            hostAt: chunk.host_at,
            hostBytes: chunk.host_bytes,
          }
        : {}),
    };
  }

  /** @internal Used by the file-owning Worker. */
  cancelStream(): void {
    this.call({ operation: "cancelPptxStream" });
  }

  execute<C extends PptxCommand>(command: C): PptxResult<C> {
    checkPptxInput(command, this.inputLimits());
    let value: unknown;
    if (
      command.operation === "findPptx" ||
      command.operation === "replacePptxMatches"
    )
      value = this.call(preparePptxSearch(command));
    else if (
      command.operation === "savePptx" ||
      command.operation === "mediaBytesPptx" ||
      command.operation === "exportPptxPdf"
    )
      value = this.bytes(command);
    else if (command.operation === "prepareImagePptx") {
      const image = this.call<ImagePreparation<number>>(command);
      value = { ...image, bytes: this.outputBytes(image.bytes) };
    } else if (command.operation === "imagePptx") {
      const { key, recolored } = this.call<{ key: string; recolored?: number }>(
        command,
      );
      value =
        recolored === undefined
          ? { key }
          : { key, recolored: this.outputBytes(recolored) };
    } else if (command.operation === "inspectPptxSlides") {
      const info =
        this.call<PptxImportInfo<EncodedImage<number> | number, number>>(
          command,
        );
      value = {
        ...info,
        images: info.images.map((image) =>
          typeof image === "number"
            ? this.outputBase64(image)
            : this.readImage(image),
        ),
        media: info.media.map((clip) => ({
          ...clip,
          bytes:
            command.prepareResources === true
              ? this.outputBytes(clip.bytes)
              : this.outputBase64(clip.bytes),
        })),
      };
    } else if (command.operation === "objectFragmentResourcesPptx") {
      const resources = this.call<FragmentResources<number>>(command);
      value = {
        images: resources.images.map((image) => this.readImage(image)),
        media: resources.media.map((clip) => ({
          ...clip,
          bytes: this.outputBytes(clip.bytes),
        })),
      };
    } else if (command.operation === "objectFragmentImagesPptx") {
      value =
        command.prepareImages === true
          ? this.call<EncodedImage<number>[]>(command).map((image) =>
              this.readImage(image),
            )
          : this.call<number[]>(command).map((slot) => this.outputBase64(slot));
    } else if (command.operation === "objectFragmentMediaPptx") {
      value = this.call<PptxFragmentMedia<number>[]>(command).map((clip) => ({
        ...clip,
        bytes: this.outputBase64(clip.bytes),
      }));
    } else if (
      command.operation === "openPptx" ||
      command.operation === "createPptx" ||
      command.operation === "dateTimePptx"
    )
      value = this.call({
        ...command,
        dateTime: presentationDateTime(command.dateTime),
      });
    else if (command.operation === "inspectPptxFull")
      value = pptxP26P28Commands.inspectPptxFull(this.runtime, command);
    else if (command.operation === "renderPptxTarget")
      value = pptxP26P28Commands.renderPptxTarget(this.runtime, command);
    else if (command.operation === "decodePptxImageRgba")
      value = pptxP26P28Commands.decodePptxImageRgba(this.runtime, command);
    else if (command.operation === "extractPptxBlocks")
      value = pptxP26P28Commands.extractPptxBlocks(this.runtime, command);
    else if (command.operation === "searchPptxStructured")
      value = pptxP26P28Commands.searchPptxStructured(this.runtime, command);
    else if (command.operation === "pptxPinnedImages")
      value = pptxP31P35Commands.pptxPinnedImages(this.runtime);
    else if (command.operation === "pptxPageGeometryIndex")
      value = pptxP31P35Commands.pptxPageGeometryIndex(this.runtime, command);
    else if (command.operation === "compilePptxTemplate")
      value = pptxP31P35Commands.compilePptxTemplate(this.runtime, command);
    else if (command.operation === "generatePptxTemplate")
      value = pptxP31P35Commands.generatePptxTemplate(this.runtime, command);
    else if (command.operation === "executeBatchPptx")
      value = pptxP31P35Commands.executeBatchPptx(this.runtime, command);
    else if (command.operation === "comparePptx")
      value = pptxP31P35Commands.comparePptx(this.runtime, command);
    else if (command.operation === "getPptxDiffPage")
      value = pptxP31P35Commands.getPptxDiffPage(this.runtime, command);
    else if (command.operation === "closePptxDiff")
      value = pptxP31P35Commands.closePptxDiff(this.runtime, command);
    else if (command.operation === "outlinePptx")
      value = pptxP36Commands.outlinePptx(this.runtime, command);
    else if (command.operation === "readPptxScope")
      value = pptxP36Commands.readPptxScope(this.runtime, command);
    else if (command.operation === "auditPptx")
      value = pptxP36Commands.auditPptx(this.runtime, command);
    else if (command.operation === "layoutPptx") value = this.call(command);
    else value = this.call(command);
    return value as PptxResult<C>;
  }

  private readImage(image: EncodedImage<number>): EncodedImage {
    return { ...image, bytes: this.outputBytes(image.bytes) };
  }
}

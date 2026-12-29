import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import {
  presentsPptx,
  type PptxPresentation,
  type PptxViewRequest,
} from "../core/pptx-frame.js";
import type { FramePresentation } from "@wasmoffice/web-core/frame";
import type { RequestOptions } from "@wasmoffice/web-core/protocol";

import {
  rethrowImportInspectionError,
  rethrowRejectedEdit,
} from "./presentation-input-error.js";
import type { EngineHandle } from "@wasmoffice/wasm";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { verifyEncodedImage } from "@wasmoffice/web-core/image";
import {
  verifyPresentationFile,
  verifyPresentationMedia,
} from "./presentation-media.js";
export {
  preparePresentationFile,
  preparePresentationMedia,
} from "./presentation-media.js";
import { openSaveStream } from "@wasmoffice/web-core/save-stream";
import type { PptxCommand, PptxQuery, PptxResult } from "../core/pptx.js";
export type {
  PptxInputLimits,
  MathFormat,
  PptxMathTarget,
  PptxMathValue,
  PptxMathItem,
  PptxMathEdit,
  PptxQuery,
  PptxPrintPaper,
  PptxChart,
  PptxGuide,
  PptxSpacing,
  PptxSizeMatch,
  PptxGuides,
  PptxSnapSettings,
  PptxSnapping,
  PptxMedia,
  PptxMediaPlayback,
  PptxFragmentMedia,
  PptxImportInfo,
  PptxPlaceholder,
  PptxPlaceholderType,
  PptxEditView,
  PptxMasterTextStyle,
  PptxMasterTextStyles,
  PptxMasterParagraphFormat,
  PptxMasterParagraphStyle,
  PptxTable,
  PptxTableStyle,
  PptxTransition,
  PptxAdvance,
  PptxAnimation,
  PptxShowAction,
  PptxShowState,
  PptxShowLayout,
  PptxShowInkChange,
  PptxShowMediaChange,
  PptxShowMediaState,
  PptxThemeColor,
  PptxThemeFont,
  PptxThemeSlot,
  PptxObjectEdit,
  PptxConnectorEnd,
  PptxConnector,
  PptxHyperlink,
  PptxDash,
  PptxCap,
  PptxLineEnd,
  PptxJoin,
  PptxFindOptions,
  PptxSearchResult,
  PptxSlideEdit,
  PptxFooter,
  PptxFooterContent,
  PptxCommentAuthor,
  PptxComment,
  PptxComments,
  PptxBackgroundFill,
  PptxBackground,
  PptxSection,
  PptxSections,
  PptxSlideLayouts,
  PptxTextFormat,
  PptxTextAppearance,
  PptxEffectKind,
  PptxEffectSettings,
  PptxGraphicEffects,
  PptxFormatting,
  PptxTextSpacing,
  PptxListFormat,
  PptxParagraphFormat,
  PptxParagraphTab,
  PptxParagraphFormatting,
} from "../core/pptx.js";
export {
  checkPptxSlideEdit,
  pptxPlaceholderTypes,
  pptxInsertKinds,
} from "../core/pptx.js";
import { PptxWorkerSession } from "../headless.js";

import { checkViewCommand } from "@wasmoffice/web-core/view-mode";

const viewCommands = new Set<PptxCommand["operation"]>([
  "queryPptx",
  "layoutPptx",
  "selectionPptx",
  "selectPptx",
  "navigatePptx",
  "hitPptx",
  "findPptx",
  "copyPptx",
  "inspectPptxFull",
  "renderPptxTarget",
  "extractPptxBlocks",
  "searchPptxStructured",
  "savePptx",
  "exportPptxPdf",
  "printLayoutPptx",
  "previewKeysPptx",
  "previewPptx",
  "previewOpacityPptx",
  "previewShapeAdjustmentPptx",
  "previewCropPptx",
  "imageKeysPptx",
  "imagePptx",
  "prepareImagePptx",
  "mediaBytesPptx",
  "followPptxHyperlink",
  "rasterHeaderPptx",
  "layoutShowPptx",
  "imageKeysShowPptx",
  "mediaShowPptx",
  "controlShowPptx",
  "cancelPptx",
  "pptxPinnedImages",
  "pptxPageGeometryIndex",
  "compilePptxTemplate",
  "generatePptxTemplate",
  "comparePptx",
  "getPptxDiffPage",
  "closePptxDiff",
  "outlinePptx",
  "readPptxScope",
  "auditPptx",
]);

export class PptxClient extends PptxWorkerSession {
  readOnly = false;
  private presentation: (() => PptxViewRequest) | undefined;
  private readonly frames = new WeakMap<
    PptxQuery,
    FramePresentation<PptxPresentation>
  >();

  configurePresentation(view: () => PptxViewRequest): void {
    this.presentation = view;
  }

  takePresentation(
    state: PptxQuery,
  ): FramePresentation<PptxPresentation> | undefined {
    const presentation = this.frames.get(state);
    this.frames.delete(state);
    return presentation;
  }

  async commitComposition(
    command: Extract<PptxCommand, { operation: "finishPptx" }>,
    text: string,
  ): Promise<PptxQuery> {
    this.checkCommand(command);
    const update = { ...command, operation: "replacePptx" as const, text };
    this.checkCommand(update);
    if (!this.presentation) {
      await super.execute(update);
      return super.execute(command);
    }
    const frame = await this.dispatchFrame(command, this.presentation(), text);
    this.frames.set(frame.state, frame.presentation);
    return frame.state;
  }

  protected override checkCommand(command: PptxCommand): void {
    checkViewCommand(this.readOnly, viewCommands, command.operation);
    super.checkCommand(command);
  }

  private readonly events = new AbortController();
  private initialBytes = 0;
  private openedBytes = 0;
  private externalBytes = 0;
  private forceHostSave = false;
  private pendingHandle: Promise<FileSystemFileHandle> | undefined;

  private resetPackage(bytes: number): void {
    this.initialBytes = bytes;
    this.openedBytes = bytes;
    this.externalBytes = 0;
    this.forceHostSave = false;
    this.pendingHandle = undefined;
  }

  /** A package above 32 MiB, or one with a file-backed clip, cannot be a byte array. */
  wantsHostSave(): boolean {
    const recovered = this.recoveryResourceBytes();
    return (
      this.forceHostSave ||
      Math.max(this.openedBytes, this.initialBytes + recovered.embedded) >
        32 * 1024 * 1024 ||
      this.externalBytes > 0 ||
      recovered.external > 0
    );
  }

  /** Call during the Save click, before any await, so the file dialog keeps the gesture. */
  armHostSave(
    name: string,
    hostCallback: boolean,
  ): Promise<FileSystemFileHandle> | undefined {
    this.pendingHandle = undefined;
    if (!this.wantsHostSave() || hostCallback) return undefined;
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
          description: "PowerPoint",
          accept: {
            "application/vnd.openxmlformats-officedocument.presentationml.presentation":
              [".pptx"],
          },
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
    budget?: Parameters<PptxWorkerSession["openFile"]>[1],
    dateTime?: string,
    signal?: AbortSignal,
  ): Promise<PptxQuery> {
    this.resetPackage(file.size);
    return super.openFile(file, budget, dateTime, signal);
  }
  static override async open(
    engine: EngineHandle,
    workerUrl: URL,
    signal?: AbortSignal,
  ): Promise<PptxClient> {
    return new PptxClient(await this.connect(engine, workerUrl, signal));
  }
  override async execute<C extends PptxCommand>(
    command: C,
    options?: RequestOptions,
  ): Promise<PptxResult<C>> {
    this.checkCommand(command);
    if (command.operation === "openPptx")
      this.resetPackage(command.bytes.byteLength);
    if (command.operation === "createPptx") this.resetPackage(0);
    if (
      command.operation === "inspectPptxSlides" ||
      command.operation === "importPptxSlides"
    ) {
      command = {
        ...command,
        bytes: new Uint8Array(command.bytes),
        indices: [...command.indices],
      };
    }
    if (command.operation === "importPptxSlides") {
      const before = await this.execute({ operation: "queryPptx" });
      const info = await this.execute({
        operation: "inspectPptxSlides",
        revision: command.revision,
        bytes: command.bytes,
        indices: command.indices,
        prepareResources: true,
        verifyImages: true,
      });
      for (const image of info.images)
        await verifyEncodedImage(image.bytes, image.header, this.events.signal);
      for (const media of info.media)
        await verifyPresentationMedia(
          media.bytes,
          media.kind,
          media.contentType,
          this.inputLimits(),
          this.events.signal,
        );
      const after = await this.execute({ operation: "queryPptx" });
      if (
        after.revision !== command.revision ||
        JSON.stringify(after.selection) !== JSON.stringify(before.selection)
      )
        throw new Error("Selection changed during slide import preparation");
    }
    if (
      command.operation === "editPptxObjects" &&
      (command.change.action === "insertMedia" ||
        command.change.action === "fillMedia")
    ) {
      const poster = new Uint8Array(command.change.poster);
      const before =
        command.change.action === "fillMedia"
          ? await this.execute({ operation: "queryPptx" })
          : null;
      await verifyPresentationMedia(
        command.change.bytes,
        command.change.kind,
        command.change.contentType,
        this.inputLimits(),
        this.events.signal,
      );
      await this.verifyRaster(poster);
      if (before) {
        const after = await this.execute({ operation: "queryPptx" });
        if (
          after.revision !== command.revision ||
          JSON.stringify(after.selection) !== JSON.stringify(before.selection)
        )
          throw new Error("Selection changed during media preparation");
      }
      command = { ...command, change: { ...command.change, poster } };
    }
    if (
      command.operation === "editPptxObjects" &&
      (command.change.action === "insertExternalMedia" ||
        command.change.action === "fillExternalMedia") &&
      command.change.file instanceof Blob
    ) {
      const file = command.change.file;
      const poster = new Uint8Array(command.change.poster);
      await verifyPresentationFile(
        file,
        command.change.kind,
        command.change.contentType,
        this.events.signal,
      );
      await this.verifyRaster(poster);
      command = { ...command, change: { ...command.change, file, poster } };
    }
    if (command.operation === "pastePptxObjects") {
      const before = await this.execute({ operation: "queryPptx" });
      const { images, media } = await this.execute({
        operation: "objectFragmentResourcesPptx",
        revision: command.revision,
        fragment: command.fragment,
        verifyImages: true,
      });
      for (const image of images)
        await verifyEncodedImage(image.bytes, image.header, this.events.signal);
      for (const clip of media)
        await verifyPresentationMedia(
          clip.bytes,
          clip.kind,
          clip.contentType,
          this.inputLimits(),
          this.events.signal,
        );
      const after = await this.execute({ operation: "queryPptx" });
      if (
        after.revision !== command.revision ||
        JSON.stringify(after.selection) !== JSON.stringify(before.selection)
      )
        throw new Error("Selection changed during object paste preparation");
    }
    if (
      (command.operation === "editPptxObjects" &&
        (command.change.action === "insertImage" ||
          command.change.action === "imageFill" ||
          command.change.action === "replaceImage")) ||
      (command.operation === "editPptxSlides" &&
        command.change.action === "backgroundImage")
    ) {
      const bytes = new Uint8Array(command.change.bytes);
      await this.verifyRaster(bytes);
      if (
        command.operation === "editPptxObjects" &&
        command.change.action === "insertImage" &&
        command.change.svgBytes instanceof Uint8Array
      ) {
        const svgBytes = new Uint8Array(command.change.svgBytes);
        command = {
          ...command,
          change: { ...command.change, bytes, svgBytes },
        };
      } else {
        command = { ...command, change: { ...command.change, bytes } };
      }
    }
    const externalFile =
      command.operation === "editPptxObjects" &&
      (command.change.action === "insertExternalMedia" ||
        command.change.action === "fillExternalMedia") &&
      command.change.file instanceof Blob
        ? command.change.file
        : undefined;
    const grown =
      !externalFile &&
      "change" in command &&
      "bytes" in command.change &&
      command.change.bytes instanceof Uint8Array
        ? command.change.bytes.byteLength +
          ("svgBytes" in command.change &&
          command.change.svgBytes instanceof Uint8Array
            ? command.change.svgBytes.byteLength
            : 0)
        : 0;
    const result = (
      this.presentation && presentsPptx(command)
        ? this.dispatchFrame(command, this.presentation()).then((frame) => {
            this.frames.set(frame.state, frame.presentation);
            return frame.state as PptxResult<C>;
          })
        : super.execute(command, options)
    ).then((value) => {
      if (externalFile) this.externalBytes += externalFile.size;
      else if (grown > 0) this.openedBytes += grown;
      return value;
    });
    if (command.operation === "inspectPptxSlides")
      return result.catch(rethrowImportInspectionError);
    if (
      command.operation === "editPptxObjects" ||
      command.operation === "editPptxSlides"
    ) {
      const { action } = command.change;
      return result.catch((error: unknown) =>
        rethrowRejectedEdit(action, error),
      );
    }
    if (command.operation === "savePptx")
      return result.catch((error: unknown) => {
        if (
          error instanceof Error &&
          error.message.includes("exceeds the in-memory save")
        )
          this.forceHostSave = true;
        throw error;
      });
    return result;
  }
  private async verifyRaster(bytes: Uint8Array): Promise<void> {
    const header = await this.execute({
      operation: "rasterHeaderPptx",
      bytes,
      verify: true,
    });
    await verifyEncodedImage(bytes, header, this.events.signal);
  }
  override dispose(): void {
    this.events.abort();
    super.dispose();
  }
}

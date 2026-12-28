import {
  backgroundCheckpoint,
  runCompositeDispatchFrame,
  runWithFontReplay,
  serveDocument,
} from "@wasmoffice/web-core/worker";
import type { OfficeCommand } from "@wasmoffice/web-core/protocol";
import type { PptxCommand } from "../core/pptx-command.js";
import { instantiatePptx } from "../core/engine.js";
import type { PptxSession } from "../core/pptx.js";
import type { PptxResult } from "../core/pptx.js";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import {
  forgetPptxFile,
  openedPptx,
  pptxRangeStats,
  readPptxAsset,
  readPptxFile,
  rememberPptxFile,
  type PptxFileCommand,
} from "./file.js";
import {
  clearExternalMedia,
  describeExternalMedia,
  externalMediaFile,
  mediaKeys,
  rememberExternalMedia,
} from "./external-media.js";
import { savePptxBytes, savePptxToPort } from "./save-file.js";
import type {
  PptxBitmapRequest,
  PptxFrameRequest,
  PptxPresentationRequest,
  PptxPreviewRequest,
} from "../core/pptx-frame.js";
import {
  exportPptxPdf,
  preparePptxBitmaps,
  presentPptx,
  previewPptx,
} from "./presentation.js";

type PptxOperation = OfficeCommand<PptxCommand | PptxFileCommand>;

async function execute(
  session: PptxSession,
  command: PptxOperation,
  signal?: AbortSignal,
): Promise<unknown> {
  if (command.operation === "budget") return session.defaultBudget();
  if (command.operation === "fileBudgetPptx") return session.fileBudget();
  if (command.operation === "rangeStatsPptx") return pptxRangeStats(session);
  if (
    command.operation === "openPptxFile" ||
    command.operation === "openPptx" ||
    command.operation === "createPptx"
  ) {
    clearExternalMedia();
    forgetPptxFile(session);
  }
  if (command.operation === "savePptxStream")
    return savePptxToPort(session, command.revision, command.port, signal);
  if (command.operation === "openPptxFile") {
    const { file, dateTime } = command;
    const budget = command.budget ?? session.fileBudget();
    const read = rememberPptxFile(session, file);
    const started = performance.now();
    session.startReader(file.size, budget, dateTime);
    try {
      const result = await readPptxFile(
        session,
        () => session.openReader(),
        signal,
      );
      read.stats.targetMs = performance.now() - started;
      return result;
    } catch (error) {
      forgetPptxFile(session);
      throw error;
    }
  }
  if (command.operation === "mediaBytesPptx") {
    const external = externalMediaFile(command.key);
    if (external) return external;
    const opened = openedPptx(session);
    if (opened) {
      try {
        const span = await readPptxFile(
          session,
          () => session.mediaSpan(command.key),
          signal,
        );
        return await readPptxAsset(opened, span, signal);
      } catch (error) {
        if (
          !(error instanceof DocumentError) ||
          error.code !== "unsupported-package"
        )
          throw error;
      }
    }
  }
  if (
    command.operation === "prepareImagePptx" &&
    command.encodedImages === true
  ) {
    const opened = openedPptx(session);
    if (opened) {
      try {
        const span = await readPptxFile(
          session,
          () => session.imageSpan(command.key),
          signal,
        );
        const header = await readPptxFile(
          session,
          () => session.imageHeader(command.key),
          signal,
        );
        return {
          kind: "encoded",
          bytes: await readPptxAsset(opened, span, signal),
          header: {
            width: header.width,
            height: header.height,
            allowTranspose: true,
          },
        };
      } catch (error) {
        if (
          !(error instanceof DocumentError) ||
          (error.code !== "unsupported-package" &&
            error.code !== "invalid-image")
        )
          throw error;
      }
    }
  }
  if (command.operation === "savePptx")
    return savePptxBytes(session, command.revision, signal);
  if (
    command.operation === "editPptxObjects" &&
    (command.change.action === "insertExternalMedia" ||
      command.change.action === "fillExternalMedia") &&
    command.change.file instanceof Blob
  ) {
    const file = command.change.file;
    const described = await describeExternalMedia(
      file,
      command.revision,
      signal,
    );
    const { file: _ignored, ...change } = command.change;
    const prepared = {
      ...command,
      change: { ...change, ...described },
      deferQuery: true,
    };
    const run = <T>(operation: () => T) =>
      openedPptx(session)
        ? readPptxFile(session, operation, signal)
        : Promise.resolve(operation());
    const before = await run(() => session.execute({ operation: "queryPptx" }));
    const previous = new Set(mediaKeys(before));
    await run(() => session.execute(prepared));
    const query = await run(() => session.execute({ operation: "queryPptx" }));
    rememberExternalMedia(
      mediaKeys(query).filter((key) => !previous.has(key)),
      file,
    );
    return query;
  }
  const file = openedPptx(session);
  if (!file) return session.execute(command);
  if (
    command.operation === "editPptxSlides" ||
    command.operation === "editPptxObjects" ||
    command.operation === "commitPptxFrame" ||
    command.operation === "undoPptx" ||
    command.operation === "redoPptx"
  ) {
    // The model stops for missing ranges before it publishes an edit or history step.
    const commit = { ...command, deferQuery: true };
    await readPptxFile(session, () => session.execute(commit), signal);
    // The new selection can reference cold parts. Read them without replaying the edit.
    return readPptxFile(
      session,
      () => session.execute({ operation: "queryPptx" }),
      signal,
    );
  }
  if (
    command.operation === "selectPptx" ||
    command.operation === "selectionPptx" ||
    command.operation === "queryPptx" ||
    command.operation === "layoutPptx" ||
    command.operation === "followPptxHyperlink" ||
    command.operation === "copyPptx" ||
    command.operation === "printLayoutPptx" ||
    command.operation === "exportPptxPdf" ||
    command.operation === "imageKeysPptx" ||
    command.operation === "imageKeysShowPptx" ||
    command.operation === "imagePptx" ||
    command.operation === "previewKeysPptx" ||
    command.operation === "previewPptx" ||
    command.operation === "previewOpacityPptx" ||
    command.operation === "previewShapeAdjustmentPptx" ||
    command.operation === "previewPointerPptx" ||
    command.operation === "previewCropPptx" ||
    command.operation === "beginTableDividerPptx" ||
    command.operation === "previewTableDividerPptx" ||
    command.operation === "prepareImagePptx" ||
    command.operation === "mediaBytesPptx" ||
    command.operation === "controlShowPptx" ||
    command.operation === "layoutShowPptx" ||
    command.operation === "inkShowPptx" ||
    command.operation === "mediaShowPptx"
  )
    return readPptxFile(session, () => session.execute(command), signal);
  try {
    return session.execute(command);
  } catch (error) {
    session.cancelRange();
    throw error;
  }
}

serveDocument(
  (module) => instantiatePptx(module).deferSceneRegions(),
  async (
    session,
    command:
      | PptxOperation
      | PptxFrameRequest
      | PptxPresentationRequest
      | PptxBitmapRequest
      | PptxPreviewRequest,
    signal,
  ) => {
    const dispatch = async <C extends PptxCommand>(next: C) =>
      (await execute(session, next)) as PptxResult<C>;
    switch (command.operation) {
      case "dispatchFrame":
        if (command.compositionText !== undefined) {
          const finish = command.command;
          if (finish.operation !== "finishPptx")
            throw new Error("Composition text requires an active candidate");
          await dispatch({
            ...finish,
            operation: "replacePptx",
            text: command.compositionText,
          });
        }
        return runCompositeDispatchFrame(
          () => dispatch(command.command),
          (opId) =>
            openedPptx(session)
              ? readPptxFile(
                  session,
                  () => session.resumeFontOperation(opId),
                  signal,
                )
              : Promise.resolve(session.resumeFontOperation(opId)),
          () => presentPptx(dispatch, command.present, signal),
          (opId) => session.cancelFontOperation(opId),
        );
      case "presentPptx":
        return runWithFontReplay(
          () => presentPptx(dispatch, command, signal),
          (opId) => session.cancelFontOperation(opId),
        );
      case "preparePptxBitmaps":
        return preparePptxBitmaps(
          dispatch,
          command.keys,
          command.knownImages,
          signal,
          command.preview,
        );
      case "previewPptxBackground":
        return runWithFontReplay(
          () =>
            previewPptx(
              async (next) => {
                await backgroundCheckpoint(signal);
                return dispatch(next);
              },
              command,
              signal,
            ),
          (opId) => session.cancelFontOperation(opId),
        );
      case "exportPptxPdf":
        return runWithFontReplay(
          () => exportPptxPdf(dispatch, command, signal),
          (opId) => session.cancelFontOperation(opId),
        );
      default:
        return execute(session, command, signal);
    }
  },
);

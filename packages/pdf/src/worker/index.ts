import {
  backgroundCheckpoint,
  serveDocument,
} from "@wasmoffice/web-core/worker";
import {
  readSourceRanges,
  type RangeSource,
} from "@wasmoffice/wasm/range-source";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { writeStreamSave } from "@wasmoffice/wasm/range-session";
import { writeSavePort } from "@wasmoffice/web-core/save-port";
import type { PdfCommand, PdfResult } from "../core/pdf-types.js";
import type { PdfSession } from "../core/pdf.js";
import { instantiatePdf } from "../core/engine.js";
import type { PdfDecodeRequest, PdfFileCommand } from "../headless.js";
import { pdfRasterEdit, type PdfRasterEdit } from "../core/pdf-media.js";
import { decodeRaster } from "./decode-raster.js";
import { pdfFileSource } from "./file-source.js";
import { completeFrame } from "@wasmoffice/web-core/frame";
import { rasterThumbnail } from "@wasmoffice/web-core/thumbnail";
import type {
  PdfBitmapRequest,
  PdfFrameRequest,
  PdfThumbnailRequest,
} from "../core/pdf-frame.js";
import {
  preparePdfBitmaps,
  presentPdf,
  presentPdfFrame,
} from "./presentation.js";

const files = new WeakMap<PdfSession, ReturnType<typeof pdfFileSource>>();

async function readFile<T>(
  session: PdfSession,
  file: RangeSource,
  run: () => T,
  signal: AbortSignal,
): Promise<T> {
  try {
    for (;;) {
      try {
        return await readSourceRanges(
          file,
          () => {
            signal.throwIfAborted();
            return run();
          },
          (bytes) => {
            signal.throwIfAborted();
            session.supplyRange(bytes);
          },
        );
      } catch (error) {
        if (
          !(error instanceof DocumentError) ||
          error.code !== "pdf-work-pending"
        )
          throw error;
        await backgroundCheckpoint(signal);
      }
    }
  } catch (error) {
    session.cancelRange();
    throw error;
  }
}

async function execute(
  session: PdfSession,
  command: PdfCommand | PdfFileCommand,
  signal: AbortSignal,
): Promise<unknown> {
  if (command.operation === "pdfFileBudget") return session.defaultFileBudget();
  if (command.operation === "pdfRangeStats")
    return files.get(session)?.stats ?? null;
  if (command.operation === "savePdfStream") {
    const file = files.get(session);
    if (!file) throw new Error("PDF is not range-backed");
    await writeSavePort(command.port, signal, (emit) =>
      writeStreamSave(
        {
          beginStream: () => session.beginStream(command.revision),
          pullStream: () => session.pullStream(),
          cancelStream: () => session.cancelStream(),
          supplyRange: (bytes) => session.supplyRange(bytes),
        },
        file,
        emit,
        signal,
      ),
    );
    return null;
  }
  if (command.operation === "openPdfFile") {
    const { file } = command;
    if (!(file instanceof Blob)) throw new TypeError("Expected a PDF file");
    session.startReader(
      file.size,
      command.budget ?? session.defaultFileBudget(),
    );
    const source = pdfFileSource(file);
    try {
      const result = await readFile(
        session,
        source,
        () => session.openReader(),
        signal,
      );
      files.set(session, source);
      return result;
    } catch (error) {
      if (
        !(error instanceof DocumentError) ||
        error.code !== "invalid-pdf" ||
        file.size > 8 * 1024 * 1024
      )
        throw error;
      const bytes = new Uint8Array(await file.arrayBuffer());
      signal.throwIfAborted();
      const bounded = session.defaultPdfBudget();
      const budget = command.budget ?? session.defaultFileBudget();
      const result = session.recoverReader(bytes, {
        ...budget,
        fileBytes: Math.min(bounded.fileBytes, budget.fileBytes),
        outputBytes: Math.min(bounded.outputBytes, budget.outputBytes),
      });
      files.delete(session);
      return result;
    }
  }
  if (command.operation === "openPdf" || command.operation === "createPdf") {
    const result = session.execute(command);
    files.delete(session);
    return result;
  }
  const file = files.get(session);
  return file
    ? readFile(session, file, () => session.execute(command), signal)
    : session.execute(command);
}

serveDocument(
  instantiatePdf,
  async (
    session,
    command:
      | PdfCommand
      | PdfFileCommand
      | PdfFrameRequest
      | PdfBitmapRequest
      | PdfThumbnailRequest
      | PdfRasterEdit
      | PdfDecodeRequest,
    signal,
  ) => {
    const dispatch = async <C extends PdfCommand>(next: C) =>
      (await execute(session, next, signal)) as PdfResult<C>;
    switch (command.operation) {
      case "decodePdfRaster":
        return decodeRaster(session, command.bytes, signal);
      case "insertPdfRaster":
      case "insertPdfRasterStamp": {
        const image = await decodeRaster(session, command.bytes, signal);
        signal.throwIfAborted();
        return dispatch(pdfRasterEdit(command, image));
      }
      case "dispatchFrame":
        return completeFrame(await dispatch(command.command), (state) =>
          presentPdfFrame(
            dispatch,
            command.present,
            state.revision,
            command.present.page ?? state.page,
            signal,
          ),
        );
      case "preparePdfBitmaps":
        return preparePdfBitmaps(dispatch, command, signal);
      case "searchPdfPage":
        await backgroundCheckpoint(signal);
        return dispatch(command);
      case "previewPdfBackground": {
        const { layout, bitmaps } = await presentPdf(
          dispatch,
          {
            operation: "renderPdfPage",
            revision: command.revision,
            page: command.page,
            profile: command.profile,
            activate: false,
            reuse: true,
          },
          signal,
          true,
          () => backgroundCheckpoint(signal),
          "thumbnail",
        );
        return rasterThumbnail(layout, bitmaps, signal);
      }
      default:
        return execute(session, command, signal);
    }
  },
);

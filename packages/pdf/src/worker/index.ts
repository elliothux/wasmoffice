import {
  backgroundCheckpoint,
  serveDocument,
} from "@open-document/web-core/worker";
import {
  readSourceRanges,
  type RangeSource,
} from "@open-document/wasm/range-source";
import type { PdfCommand, PdfResult } from "../core/pdf-types.js";
import type { PdfSession } from "../core/pdf.js";
import { instantiatePdf } from "../core/engine.js";
import type { PdfDecodeRequest, PdfFileCommand } from "../headless.js";
import { pdfRasterEdit, type PdfRasterEdit } from "../core/pdf-media.js";
import { decodeRaster } from "./decode-raster.js";
import { pdfFileSource } from "./file-source.js";
import { completeFrame } from "@open-document/web-core/frame";
import { rasterThumbnail } from "@open-document/web-core/thumbnail";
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

const files = new WeakMap<PdfSession, RangeSource>();

async function readFile<T>(
  session: PdfSession,
  file: RangeSource,
  run: () => T,
): Promise<T> {
  try {
    return await readSourceRanges(file, run, (bytes) =>
      session.supplyRange(bytes),
    );
  } catch (error) {
    session.cancelRange();
    throw error;
  }
}

async function execute(
  session: PdfSession,
  command: PdfCommand | PdfFileCommand,
): Promise<unknown> {
  if (command.operation === "pdfFileBudget") return session.defaultFileBudget();
  if (command.operation === "openPdfFile") {
    const { file } = command;
    if (!(file instanceof Blob)) throw new TypeError("Expected a PDF file");
    session.startReader(
      file.size,
      command.budget ?? session.defaultFileBudget(),
    );
    const source = pdfFileSource(file);
    const result = await readFile(session, source, () => session.openReader());
    files.set(session, source);
    return result;
  }
  if (command.operation === "openPdf" || command.operation === "createPdf") {
    const result = session.execute(command);
    files.delete(session);
    return result;
  }
  const file = files.get(session);
  return file
    ? readFile(session, file, () => session.execute(command))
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
      (await execute(session, next)) as PdfResult<C>;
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
        return execute(session, command);
    }
  },
);

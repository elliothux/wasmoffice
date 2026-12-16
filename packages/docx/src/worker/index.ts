import { serveDocument } from "@wasmoffice/web-core/worker";
import type { OfficeCommand } from "@wasmoffice/web-core/protocol";
import type { DocxCommand } from "../core/docx-command.js";
import { instantiateDocx } from "../core/engine.js";
import { completeFrame } from "@wasmoffice/web-core/frame";
import {
  docxSelectionRequest,
  type DocxFrameRequest,
  type DocxPresentationRequest,
} from "../core/docx-frame.js";
import { exportDocxPdf, presentDocx } from "./presentation.js";
import { prepareDocxPaste } from "./document-fragment-images.js";
import { readDocumentRanges } from "@wasmoffice/wasm/range-session";
import {
  docxRangeStats,
  openDocxFile,
  openedDocx,
  saveDocxStream,
  type DocxFileCommand,
} from "./file.js";

serveDocument(
  (module) => instantiateDocx(module).deferSceneRegions(),
  async (
    session,
    command: OfficeCommand<
      DocxCommand | DocxFileCommand | DocxFrameRequest | DocxPresentationRequest
    >,
    signal,
  ) => {
    switch (command.operation) {
      case "budget":
        return session.defaultBudget();
      case "fileBudgetDocx":
        return session.fileBudget();
      case "rangeStatsDocx":
        return docxRangeStats(session);
      case "openDocxFile":
        return openDocxFile(session, command.file, command.budget);
      case "saveDocx":
        return saveDocxStream(session, signal);
      case "presentDocx":
        return presentDocx(session, command, signal);
      case "exportPdf":
        return exportDocxPdf(session, command, signal);
      case "dispatchFrame":
        await prepareDocxPaste(session, command.command);
        return completeFrame(session.execute(command.command), (state) =>
          presentDocx(
            session,
            {
              operation: "presentDocx",
              ...command.present,
              selectionView: docxSelectionRequest(state),
            },
            signal,
          ),
        );
      default: {
        await prepareDocxPaste(session, command);
        const open = openedDocx(session);
        if (!open) return session.execute(command);
        return readDocumentRanges(
          open.source,
          () => session.execute(command),
          (bytes) => session.supplyRange(bytes),
        );
      }
    }
  },
);

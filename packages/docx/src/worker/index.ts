import {
  runCompositeDispatchFrame,
  runWithFontReplay,
  serveDocument,
} from "@wasmoffice/web-core/worker";
import type { OfficeCommand } from "@wasmoffice/web-core/protocol";
import type { DocxCommand } from "../core/docx-command.js";
import { instantiateDocx } from "../core/engine.js";
import {
  docxSelectionRequest,
  type DocxFrameRequest,
  type DocxPresentationRequest,
} from "../core/docx-frame.js";
import { exportDocxPdf, presentDocx } from "./presentation.js";
import { prepareDocxPaste } from "./document-fragment-images.js";
import {
  docxRangeStats,
  openDocxFile,
  readDocxFile,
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
        return openDocxFile(session, command.file, command.budget, signal);
      case "saveDocx":
        return saveDocxStream(session, signal);
      case "presentDocx":
        return runWithFontReplay(
          () => presentDocx(session, command, signal),
          (opId) => session.cancelFontOperation(opId),
        );
      case "exportPdf":
        return runWithFontReplay(
          () => exportDocxPdf(session, command, signal),
          (opId) => session.cancelFontOperation(opId),
        );
      case "dispatchFrame":
        await prepareDocxPaste(session, command.command);
        return runCompositeDispatchFrame(
          () =>
            readDocxFile(
              session,
              () => session.execute(command.command),
              signal,
            ),
          (opId) =>
            readDocxFile(
              session,
              () => session.resumeFontOperation(opId),
              signal,
            ),
          (state: Parameters<typeof docxSelectionRequest>[0]) =>
            presentDocx(
              session,
              {
                operation: "presentDocx",
                ...command.present,
                selectionView: docxSelectionRequest(state),
              },
              signal,
            ),
          (opId) => session.cancelFontOperation(opId),
        );
      default: {
        await prepareDocxPaste(session, command);
        return readDocxFile(session, () => session.execute(command), signal);
      }
    }
  },
);

import { serveDocument } from "@open-document/web-core/worker";
import type { OfficeCommand } from "@open-document/web-core/protocol";
import type { DocxCommand } from "../core/docx-command.js";
import { instantiateDocx } from "../core/engine.js";
import { completeFrame } from "@open-document/web-core/frame";
import {
  docxSelectionRequest,
  type DocxFrameRequest,
  type DocxPresentationRequest,
} from "../core/docx-frame.js";
import { exportDocxPdf, presentDocx } from "./presentation.js";
import { prepareDocxPaste } from "./document-fragment-images.js";

serveDocument(
  instantiateDocx,
  async (
    session,
    command: OfficeCommand<
      DocxCommand | DocxFrameRequest | DocxPresentationRequest
    >,
    signal,
  ) => {
    switch (command.operation) {
      case "budget":
        return session.defaultBudget();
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
      default:
        await prepareDocxPaste(session, command);
        return session.execute(command);
    }
  },
);

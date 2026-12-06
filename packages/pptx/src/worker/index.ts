import type { CompactLayoutRequest } from "../core/pptx-layout-rows.js";
import { serveDocument } from "@open-document/web-core/worker";
import type { OfficeCommand } from "@open-document/web-core/protocol";
import type { PptxCommand } from "../core/pptx-command.js";
import { instantiatePptx } from "../core/engine.js";
import type { PptxSession } from "../core/pptx.js";
import { readPptxFile, type PptxFileCommand } from "./file.js";

const files = new WeakMap<PptxSession, Blob>();

serveDocument(
  instantiatePptx,
  async (
    session,
    command: OfficeCommand<
      PptxCommand | PptxFileCommand | CompactLayoutRequest
    >,
  ) => {
    if (command.operation === "budget") return session.defaultBudget();
    if (command.operation === "fileBudgetPptx") return session.fileBudget();
    if (command.operation === "openPptxFile") {
      const { file, dateTime } = command;
      if (!(file instanceof Blob)) throw new TypeError("Expected a PPTX file");
      const budget = command.budget ?? session.fileBudget();
      session.startReader(file.size, budget, dateTime);
      const result = await readPptxFile(session, file, () =>
        session.openReader(),
      );
      files.set(session, file);
      return result;
    }
    const file = files.get(session);
    if (command.operation === "layoutPptx") {
      const layout = () =>
        "compactImageRows" in command && command.compactImageRows === true
          ? session.layoutForWorker(command.profile)
          : session.execute(command);
      return file ? readPptxFile(session, file, layout) : layout();
    }
    if (!file) return session.execute(command);
    if (
      (command.operation === "editPptxSlides" &&
        (command.change.action === "copy" ||
          command.change.action === "delete")) ||
      (command.operation === "editPptxObjects" &&
        command.change.action === "visibility")
    ) {
      // Range requests during this call stop before the commit boundary.
      const commit = { ...command, deferQuery: true };
      await readPptxFile(session, file, () => session.execute(commit));
      // The new selection can reference cold parts. Only replay the readback.
      return readPptxFile(session, file, () =>
        session.execute({ operation: "queryPptx" }),
      );
    }
    if (
      command.operation === "selectPptx" ||
      command.operation === "queryPptx" ||
      command.operation === "followPptxHyperlink" ||
      command.operation === "copyPptx" ||
      command.operation === "printLayoutPptx" ||
      command.operation === "exportPptxPdf" ||
      command.operation === "imageKeysPptx" ||
      command.operation === "imageKeysShowPptx" ||
      command.operation === "previewKeysPptx" ||
      command.operation === "previewPptx" ||
      command.operation === "previewOpacityPptx" ||
      command.operation === "previewShapeAdjustmentPptx" ||
      command.operation === "previewCropPptx" ||
      command.operation === "beginTableDividerPptx" ||
      command.operation === "previewTableDividerPptx" ||
      command.operation === "prepareImagePptx" ||
      command.operation === "mediaBytesPptx" ||
      command.operation === "controlShowPptx" ||
      command.operation === "layoutShowPptx" ||
      command.operation === "inkShowPptx" ||
      command.operation === "mediaShowPptx" ||
      command.operation === "savePptx"
    )
      return readPptxFile(session, file, () => session.execute(command));
    try {
      return session.execute(command);
    } catch (error) {
      session.cancelRange();
      throw error;
    }
  },
);

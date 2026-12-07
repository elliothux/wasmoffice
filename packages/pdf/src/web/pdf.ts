import type { EngineHandle } from "@open-document/wasm";
import type { PdfCommand } from "../core/pdf.js";
import type { PdfRasterEdit } from "../core/pdf-media.js";
export type { PdfInputLimits } from "../core/pdf.js";
import { PdfWorkerSession } from "../headless.js";

import { checkViewCommand } from "@open-document/web-core/view-mode";

const viewCommands = new Set<PdfCommand["operation"]>([
  "queryPdf",
  "renderPdfPage",
  "releasePdfView",
  "hitTestPdf",
  "selectPdf",
  "selectPdfRange",
  "selectedPdfRange",
  "selectedPdfText",
  "searchPdfPage",
  "extractPdfText",
  "imagePdf",
  "decodedImagePdf",
  "pdfNavigation",
  "pdfMetadata",
  "pdfObjects",
  "pdfAnnotation",
  "pdfFieldDesign",
  "savePdf",
  "extractPdfPages",
  "exportPdfText",
  "defaultPdfOfficeBudget",
  "convertPdfOffice",
  "rasterHeaderPdf",
]);

export class PdfClient extends PdfWorkerSession {
  readOnly = false;

  protected override checkCommand(command: PdfCommand): void {
    checkViewCommand(this.readOnly, viewCommands, command.operation);
    super.checkCommand(command);
  }

  static override async open(
    engine: EngineHandle,
    workerUrl: URL,
    signal?: AbortSignal,
  ): Promise<PdfClient> {
    return new PdfClient(await this.connect(engine, workerUrl, signal));
  }
  override async editRaster(command: PdfRasterEdit) {
    checkViewCommand(this.readOnly, new Set<string>(), command.operation);
    return super.editRaster(command);
  }
}

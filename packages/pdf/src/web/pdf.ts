import type { EngineHandle } from "@wasmoffice/wasm";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import type { PdfCommand } from "../core/pdf.js";
import type { PdfRasterEdit } from "../core/pdf-media.js";
export type { PdfInputLimits } from "../core/pdf.js";
import { PdfWorkerSession } from "../headless.js";

import { checkViewCommand } from "@wasmoffice/web-core/view-mode";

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
  "inspectPdfFull",
  "renderPdfTarget",
  "extractPdfBlocks",
  "searchPdfStructured",
  "pdfPageGeometryIndex",
  "outlinePdf",
  "readPdfScope",
  "auditPdf",
  "compilePdfTemplate",
  "generatePdfTemplate",
  "exportSearchablePdf",
  "inspectPdfSignatures",
  "extractPdfSignatureMaterial",
  "listPdfCustomObjects",
]);

export class PdfClient extends PdfWorkerSession {
  readOnly = false;
  private saveHandle: Promise<FileSystemFileHandle> | undefined;

  armHostSave(
    name: string,
    hostCallback: boolean,
  ): Promise<FileSystemFileHandle> | undefined {
    this.saveHandle = undefined;
    if (!this.rangeBacked || hostCallback) return undefined;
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
    const handle = choose({
      suggestedName: name,
      types: [{ description: "PDF", accept: { "application/pdf": [".pdf"] } }],
    });
    handle.catch(() => undefined);
    this.saveHandle = handle;
    return handle;
  }

  takeHostSave(): Promise<FileSystemFileHandle> | undefined {
    const handle = this.saveHandle;
    this.saveHandle = undefined;
    return handle;
  }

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

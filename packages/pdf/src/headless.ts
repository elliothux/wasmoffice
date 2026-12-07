import type { EngineHandle } from "@open-document/wasm";
import { engineModule } from "@open-document/wasm/loader";
import type { Connection } from "@open-document/web-core/connection";
import { openWorkerConnection } from "@open-document/web-core/worker-connection";
import type {
  RequestOptions,
  WorkerOperation,
} from "@open-document/web-core/protocol";
import type { FrameCommit } from "@open-document/web-core/frame";
import type { PdfRasterEdit } from "./core/pdf-media.js";
import type { PdfRasterPixels } from "./core/pdf-types.js";
import type {
  PdfBitmapRequest,
  PdfFramePresentation,
  PdfFrameRequest,
  PdfSurfaceBitmap,
  PdfThumbnailRequest,
} from "./core/pdf-frame.js";
import { type PdfCommand, type PdfQuery, type PdfResult } from "./core/pdf.js";
import {
  checkPdfByteInput,
  type PdfInputLimits,
  type PdfBudget,
} from "./core/pdf.js";
export type { PdfCommand, PdfResult } from "./core/pdf.js";

export type PdfFileCommand =
  | { operation: "pdfFileBudget" }
  | { operation: "openPdfFile"; file: Blob; budget?: PdfBudget };

export type PdfDecodeRequest = {
  operation: "decodePdfRaster";
  bytes: Uint8Array;
};
type Operation = WorkerOperation<
  | PdfCommand
  | PdfFileCommand
  | PdfFrameRequest
  | PdfBitmapRequest
  | PdfThumbnailRequest
  | PdfRasterEdit
  | PdfDecodeRequest
>;

/** An asynchronous PDF session with bytes and Blob input. */
export class PdfWorkerSession {
  protected constructor(
    private readonly connection: Connection<Operation, PdfInputLimits>,
  ) {}

  createSceneRaster() {
    return this.connection.createSceneRaster();
  }

  static async open(
    engine: EngineHandle,
    workerUrl: URL,
    signal?: AbortSignal,
  ): Promise<PdfWorkerSession> {
    return new PdfWorkerSession(await this.connect(engine, workerUrl, signal));
  }

  protected static connect(
    engine: EngineHandle,
    workerUrl: URL,
    signal?: AbortSignal,
  ) {
    return openWorkerConnection<Operation, PdfInputLimits>(
      engineModule(engine),
      workerUrl,
      signal,
    );
  }

  async defaultBudget(): Promise<PdfBudget> {
    return this.execute({ operation: "defaultPdfBudget" });
  }

  async defaultFileBudget(): Promise<PdfBudget> {
    return (await this.connection.request({
      operation: "pdfFileBudget",
    })) as PdfBudget;
  }

  /** Open a read-only PDF by requesting only the required file ranges. */
  async openFile(file: Blob, budget?: PdfBudget): Promise<PdfQuery> {
    return (await this.connection.request({
      operation: "openPdfFile",
      file,
      ...(budget === undefined ? {} : { budget }),
    })) as PdfQuery;
  }

  async addFont(bytes: Uint8Array, identity: string): Promise<void> {
    await this.connection.request({ operation: "font", bytes, identity });
  }

  inputLimits(): PdfInputLimits {
    return this.connection.inputLimits();
  }

  protected checkCommand(command: PdfCommand): void {
    checkPdfByteInput(command, this.inputLimits());
  }

  async execute<C extends PdfCommand>(
    command: C,
    options?: RequestOptions,
  ): Promise<PdfResult<C>> {
    this.checkCommand(command);
    return (await this.connection.request(command, options)) as PdfResult<C>;
  }

  async dispatchFrame(
    request: PdfFrameRequest,
  ): Promise<FrameCommit<PdfQuery, PdfFramePresentation>> {
    this.checkCommand(request.command);
    return (await this.connection.request(request)) as FrameCommit<
      PdfQuery,
      PdfFramePresentation
    >;
  }

  async prepareBitmaps(
    layoutId: number,
    images: string[],
    targets?: PdfBitmapRequest["targets"],
  ): Promise<{ bitmaps: PdfSurfaceBitmap[]; diagnostics: string[] }> {
    return (await this.connection.request({
      operation: "preparePdfBitmaps",
      layoutId,
      images,
      ...(targets && { targets }),
    })) as { bitmaps: PdfSurfaceBitmap[]; diagnostics: string[] };
  }

  async editRaster(command: PdfRasterEdit): Promise<PdfQuery> {
    this.checkRaster(command.bytes);
    return (await this.connection.request(command)) as PdfQuery;
  }

  async decodeRaster(bytes: Uint8Array): Promise<PdfRasterPixels> {
    this.checkRaster(bytes);
    return (await this.connection.request({
      operation: "decodePdfRaster",
      bytes,
    })) as PdfRasterPixels;
  }

  private checkRaster(bytes: Uint8Array): void {
    this.checkCommand({
      operation: "rasterHeaderPdf",
      bytes: bytes.subarray(0, 65536),
      total: bytes.length,
      offset: 0,
    });
  }

  async previewBackground(
    request: PdfThumbnailRequest,
    signal?: AbortSignal,
  ): Promise<ImageBitmap> {
    return (await this.connection.request(request, {
      lane: "background",
      ...(signal ? { signal } : {}),
    })) as ImageBitmap;
  }

  dispose(): void {
    this.connection.dispose();
  }
}

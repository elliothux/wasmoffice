import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import { openSaveStream } from "@wasmoffice/web-core/save-stream";
import type { EngineHandle } from "@wasmoffice/wasm";
import type {
  RecoverableConnection,
  RecoveryOptions,
} from "@wasmoffice/web-core/recoverable-connection";
import { openWorkerConnection } from "@wasmoffice/web-core/worker-connection";
import type {
  RequestOptions,
  WorkerOperation,
} from "@wasmoffice/web-core/protocol";
import type { FrameCommit } from "@wasmoffice/web-core/frame";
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
  | { operation: "pdfRangeStats" }
  | { operation: "savePdfStream"; revision: number; port: MessagePort }
  | {
      operation: "openPdfFile";
      file: Blob | HttpRangeFile;
      budget?: PdfBudget;
    };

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

export interface PdfRangeStats {
  bytesRead: number;
  reads: number;
}

/** An asynchronous PDF session with bytes and Blob input. */
export class PdfWorkerSession {
  private fileOpen = false;

  get rangeBacked(): boolean {
    return this.fileOpen;
  }

  protected constructor(
    private readonly connection: RecoverableConnection<
      Operation,
      PdfInputLimits
    >,
  ) {}

  enableRecovery(options: RecoveryOptions) {
    return this.connection.enableRecovery(options);
  }

  recoverWorker() {
    return this.connection.recoverWorker();
  }

  recoveryStatus() {
    return this.connection.recoveryStatus;
  }

  subscribeRecovery(listener: () => void) {
    return this.connection.subscribeRecovery(listener);
  }

  confirmRecoverySave(...args: Parameters<typeof this.connection.confirmSave>) {
    return this.connection.confirmSave(...args);
  }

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
      engine,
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

  /** Open a PDF by requesting only the required file ranges. */
  async openFile(
    file: Blob | HttpRangeFile,
    budget?: PdfBudget,
    signal?: AbortSignal,
  ): Promise<PdfQuery> {
    const result = (await this.connection.request(
      {
        operation: "openPdfFile",
        file,
        ...(budget === undefined ? {} : { budget }),
      },
      signal ? { signal } : undefined,
    )) as PdfQuery;
    this.fileOpen = result.rangeBacked;
    return result;
  }

  async rangeStats(): Promise<PdfRangeStats | null> {
    return (await this.connection.request({
      operation: "pdfRangeStats",
    })) as PdfRangeStats | null;
  }

  streamSave(
    revision: number,
    signal?: AbortSignal,
  ): ReadableStream<Uint8Array> {
    return openSaveStream((port) =>
      this.connection.request(
        { operation: "savePdfStream", revision, port },
        signal ? { signal } : {},
        [port],
      ),
    );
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
    const result = (await this.connection.request(
      command,
      options,
    )) as PdfResult<C>;
    if (command.operation === "openPdf" || command.operation === "createPdf")
      this.fileOpen = false;
    return result;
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

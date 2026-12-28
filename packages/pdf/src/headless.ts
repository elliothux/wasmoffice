import { DocumentError, type EngineHandle } from "@wasmoffice/wasm";
import type { FontControlOptions } from "@wasmoffice/web-core/connection";
import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import { openSaveStream } from "@wasmoffice/web-core/save-stream";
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
import {
  PluginHost,
  applySaveBytesTransform,
  buildCommitEventFromResult,
  isSaveCommandOperation,
  toCommandRecord,
  validateRewrittenSessionCommand,
  type CorePlugin,
  type PluginTeardown,
  type SessionPluginOptions,
} from "@wasmoffice/web-core/plugins";
import {
  assertValidBatchWireCommand,
  commitPreview,
  previewTransaction,
  runTransaction,
  type SessionTransactionOptions,
  type TransactionBuilder,
  type TransactionCommitMeta,
  type TransactionOptions,
  type TransactionPreview,
  type TransactionResult,
  type TransactionWireCommand,
} from "@wasmoffice/web-core/transaction";
import type { PdfRasterEdit } from "./core/pdf-media.js";
import type { PdfRasterPixels } from "./core/pdf-types.js";
import type { ProtocolExecuteBatchPdfRequest } from "./core/protocol.generated.js";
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

type PdfBatchRequest = {
  operation: "executeBatchPdf";
} & ProtocolExecuteBatchPdfRequest;

type Operation = WorkerOperation<
  | PdfCommand
  | PdfFileCommand
  | PdfFrameRequest
  | PdfBitmapRequest
  | PdfThumbnailRequest
  | PdfRasterEdit
  | PdfDecodeRequest
  | PdfBatchRequest
>;

export interface PdfRangeStats {
  bytesRead: number;
  reads: number;
}

export interface PdfTransactionOptions extends SessionTransactionOptions {
  readonly onBeforeCommand?: (
    command: TransactionWireCommand,
  ) => TransactionWireCommand | Promise<TransactionWireCommand>;
  readonly onCommit?: (
    result: TransactionResult,
    meta: TransactionCommitMeta,
  ) => void;
}

/** An asynchronous PDF session with bytes and Blob input. */
export class PdfWorkerSession {
  private fileOpen = false;
  private lastRevision = 0;
  protected readonly pluginHost: PluginHost;

  get rangeBacked(): boolean {
    return this.fileOpen;
  }

  protected constructor(
    private readonly connection: RecoverableConnection<
      Operation,
      PdfInputLimits
    >,
  ) {
    this.pluginHost = new PluginHost({
      format: "pdf",
      tier: "core",
      isReplaying: () => this.connection.isReplaying,
      getRevision: () => this.lastRevision,
    });
  }

  get isReplaying(): boolean {
    return this.connection.isReplaying;
  }

  get plugins(): PluginHost {
    return this.pluginHost;
  }

  usePlugins(plugins: readonly CorePlugin[]): Promise<PluginTeardown> {
    return this.pluginHost.install(plugins);
  }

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
    pluginOptions?: SessionPluginOptions,
  ): Promise<PdfWorkerSession> {
    const session = new PdfWorkerSession(
      await this.connect(engine, workerUrl, signal),
    );
    if (pluginOptions?.onPluginError) {
      session.pluginHost.setErrorHandler(pluginOptions.onPluginError);
    }
    if (pluginOptions?.plugins?.length) {
      try {
        await session.usePlugins(pluginOptions.plugins);
      } catch (error) {
        session.dispose();
        throw error;
      }
    }
    return session;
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
    this.lastRevision = result.revision;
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

  configureFonts(
    options: FontControlOptions,
    signal?: AbortSignal,
  ): Promise<void> {
    return this.connection.configureFonts(options, signal);
  }

  inputLimits(): PdfInputLimits {
    return this.connection.inputLimits();
  }

  protected checkCommand(command: PdfCommand): void {
    checkPdfByteInput(command, this.inputLimits());
  }

  private async currentRevision(): Promise<number> {
    const state = (await this.connection.request({
      operation: "queryPdf",
    })) as PdfQuery;
    this.lastRevision = state.revision;
    return state.revision;
  }

  private transactionOptions(
    options?: PdfTransactionOptions,
  ): TransactionOptions {
    const onBeforeCommand =
      options?.onBeforeCommand ??
      (this.pluginHost.hasBeforeCommand
        ? async (wire: TransactionWireCommand) => {
            const decision = await this.pluginHost.runBeforeCommand(
              { ...wire },
              (rewritten) => ({
                ...assertValidBatchWireCommand("pdf", rewritten),
              }),
            );
            if (decision.action === "reject") {
              throw new DocumentError(
                "forbidden-operation",
                decision.reason,
                "",
                -1,
              );
            }
            return assertValidBatchWireCommand("pdf", decision.command);
          }
        : undefined);
    const onCommit =
      options?.onCommit ??
      (this.pluginHost.hasOnCommit
        ? (result: TransactionResult, meta: TransactionCommitMeta) => {
            this.pluginHost.emitCommit({
              format: meta.format,
              operation: "executeBatchPdf",
              revision: result.revision,
              contentRevision: result.contentRevision,
              changed: result.changed,
              label: meta.label,
              summary: result.summary,
              source: "transaction",
            });
          }
        : undefined);
    return {
      format: "pdf",
      revision: options?.revision ?? (() => this.currentRevision()),
      ...(options?.requestOptions !== undefined
        ? { requestOptions: options.requestOptions }
        : {}),
      isReplaying: () => this.connection.isReplaying,
      ...(onBeforeCommand !== undefined ? { onBeforeCommand } : {}),
      ...(onCommit !== undefined ? { onCommit } : {}),
      execute: async (command, requestOptions) => {
        const result = await this.connection.request(
          {
            operation: "executeBatchPdf",
            revision: command.revision,
            label: command.label,
            commands: command.commands,
            ...(command.attachments !== undefined
              ? { attachments: command.attachments }
              : {}),
            ...(command.dryRun !== undefined ? { dryRun: command.dryRun } : {}),
            ...(command.candidateId !== undefined
              ? { candidateId: command.candidateId }
              : {}),
          },
          requestOptions,
        );
        if (
          result !== null &&
          typeof result === "object" &&
          "revision" in result &&
          typeof result.revision === "number"
        ) {
          this.lastRevision = result.revision;
        }
        return result;
      },
    };
  }

  transaction(
    label: string,
    fn: (tx: TransactionBuilder) => void,
    options?: PdfTransactionOptions,
  ): Promise<TransactionResult> {
    return runTransaction(this.transactionOptions(options), label, fn);
  }

  previewTransaction(
    label: string,
    fn: (tx: TransactionBuilder) => void,
    options?: PdfTransactionOptions,
  ): Promise<TransactionPreview> {
    return previewTransaction(this.transactionOptions(options), label, fn);
  }

  commitPreview(
    preview: TransactionPreview,
    options?: PdfTransactionOptions,
  ): Promise<TransactionResult> {
    return commitPreview(this.transactionOptions(options), preview);
  }

  async execute<C extends PdfCommand>(
    command: C,
    options?: RequestOptions,
  ): Promise<PdfResult<C>> {
    let effective: C = command;
    if (!this.connection.isReplaying && this.pluginHost.hasBeforeCommand) {
      const decision = await this.pluginHost.runBeforeCommand(
        toCommandRecord(command),
        (rewritten) =>
          validateRewrittenSessionCommand("pdf", command.operation, rewritten),
      );
      if (decision.action === "reject") {
        throw new DocumentError("forbidden-operation", decision.reason, "", -1);
      }
      const validated: { readonly operation: string } =
        validateRewrittenSessionCommand(
          "pdf",
          command.operation,
          decision.command,
        );
      effective = validated as C;
    }
    this.checkCommand(effective);
    let result = await this.connection.request(effective, options);
    if (
      effective.operation === "openPdf" ||
      effective.operation === "createPdf"
    ) {
      this.fileOpen = false;
    }
    if (
      result !== null &&
      typeof result === "object" &&
      "revision" in result &&
      typeof result.revision === "number"
    ) {
      this.lastRevision = result.revision;
    }
    if (
      !this.connection.isReplaying &&
      this.pluginHost.hasBeforeSave &&
      isSaveCommandOperation(effective.operation)
    ) {
      result = await applySaveBytesTransform(result, (bytes) =>
        this.pluginHost.runBeforeSave(bytes),
      );
    }
    if (!this.connection.isReplaying && this.pluginHost.hasOnCommit) {
      const event = buildCommitEventFromResult(
        "pdf",
        effective.operation,
        result,
      );
      if (event) this.pluginHost.emitCommit(event);
    }
    return result as PdfResult<C>;
  }

  async dispatchFrame(
    request: PdfFrameRequest,
  ): Promise<FrameCommit<PdfQuery, PdfFramePresentation>> {
    this.checkCommand(request.command);
    const frame = (await this.connection.request(request)) as FrameCommit<
      PdfQuery,
      PdfFramePresentation
    >;
    this.lastRevision = frame.state.revision;
    return frame;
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
    const query = (await this.connection.request(command)) as PdfQuery;
    this.lastRevision = query.revision;
    return query;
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
    this.pluginHost.dispose();
    this.connection.dispose();
  }
}

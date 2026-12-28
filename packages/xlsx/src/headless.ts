import { DocumentError, type EngineHandle } from "@wasmoffice/wasm";
import type { FontControlOptions } from "@wasmoffice/web-core/connection";
import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import type {
  RecoverableConnection,
  RecoveryOptions,
} from "@wasmoffice/web-core/recoverable-connection";
import { openWorkerConnection } from "@wasmoffice/web-core/worker-connection";
import type {
  OfficeCommand,
  RequestOptions,
  WorkerOperation,
} from "@wasmoffice/web-core/protocol";
import type { Budget } from "@wasmoffice/wasm/abi/session";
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
import {
  decodeXlsxResult,
  type XlsxCommand,
  type XlsxResult,
} from "./core/xlsx-command.js";
import type { ProtocolExecuteBatchXlsxRequest } from "./core/protocol.generated.js";
import { checkXlsxByteInput, type XlsxInputLimits } from "./core/xlsx.js";
import { spreadsheetDate } from "./core/xlsx-filter.js";
import type { FrameCommit } from "@wasmoffice/web-core/frame";
import type { XlsxQuery } from "./core/xlsx.js";
import type { XlsxFrameRequest, XlsxPresentation } from "./core/xlsx-frame.js";
import type { XlsxBitmaps, XlsxMediaRequest } from "./core/xlsx-media.js";
import type { XlsxFileCommand } from "./worker/file.js";
import type { RangeReadStats } from "@wasmoffice/wasm/range-session";
import {
  UdfRuntime,
  type UdfArg,
  type UdfBudgets,
  type UdfCachePolicyUpdate,
  type UdfCacheState,
  type UdfCallResult,
  type UdfCellValue,
  type UdfDriveOptions,
  type UdfDriveResult,
  type UdfErrorCode,
  type UdfEvaluationContext,
  type UdfFunctionSpec,
  type UdfHandler,
  type UdfPendingCall,
  type UdfPlugin,
  type UdfReplayInput,
  type UdfResult,
  type UdfReturnKind,
  type UdfRuntimeSnapshot,
  type UdfSessionTransport,
} from "@wasmoffice/web-core/udf-runtime";
import {
  createXlsxUdfHost,
  createXlsxUdfTransport,
  type XlsxUdfHost,
  type XlsxUdfRecalculateRequest,
  type XlsxUdfReplaceRequest,
  type XlsxUdfWireCommand,
} from "./web/udf-host.js";
export type { XlsxCommand, XlsxResult } from "./core/xlsx-command.js";
export type {
  XlsxExternalWorkbook,
  XlsxGoalSeekResult,
  XlsxGoalSeekSettings,
  XlsxIterationSettings,
  XlsxSpill,
} from "./core/xlsx.js";
export {
  UdfRuntime,
  createXlsxUdfHost,
  createXlsxUdfTransport,
  type UdfArg,
  type UdfBudgets,
  type UdfCachePolicyUpdate,
  type UdfCacheState,
  type UdfCallResult,
  type UdfCellValue,
  type UdfDriveOptions,
  type UdfDriveResult,
  type UdfErrorCode,
  type UdfEvaluationContext,
  type UdfFunctionSpec,
  type UdfHandler,
  type UdfPendingCall,
  type UdfPlugin,
  type UdfReplayInput,
  type UdfResult,
  type UdfReturnKind,
  type UdfRuntimeSnapshot,
  type UdfSessionTransport,
  type XlsxUdfHost,
  type XlsxUdfRecalculateRequest,
  type XlsxUdfReplaceRequest,
  type XlsxUdfWireCommand,
};

type XlsxBatchRequest = {
  operation: "executeBatchXlsx";
} & ProtocolExecuteBatchXlsxRequest;

type XlsxOperation = WorkerOperation<
  | OfficeCommand<
      XlsxCommand | XlsxFileCommand | XlsxBatchRequest | XlsxUdfWireCommand
    >
  | XlsxFrameRequest
  | XlsxMediaRequest
>;

export interface XlsxTransactionOptions extends SessionTransactionOptions {
  readonly onBeforeCommand?: (
    command: TransactionWireCommand,
  ) => TransactionWireCommand | Promise<TransactionWireCommand>;
  readonly onCommit?: (
    result: TransactionResult,
    meta: TransactionCommitMeta,
  ) => void;
}

/** An asynchronous Xlsx session. File I/O and platform resources belong to the caller. */
export class XlsxWorkerSession {
  private lastRevision = 0;
  protected readonly pluginHost: PluginHost;
  readonly udf: XlsxUdfHost;

  protected constructor(
    private readonly connection: RecoverableConnection<
      XlsxOperation,
      XlsxInputLimits
    >,
  ) {
    this.pluginHost = new PluginHost({
      format: "xlsx",
      tier: "core",
      isReplaying: () => this.connection.isReplaying,
      getRevision: () => this.lastRevision,
    });
    this.udf = createXlsxUdfHost({
      executeRaw: (command) => this.connection.request(command),
      isReplaying: () => this.connection.isReplaying,
      onQuery: (query) => {
        if (
          query !== null &&
          typeof query === "object" &&
          "revision" in query &&
          typeof query.revision === "number"
        ) {
          this.lastRevision = query.revision;
        }
      },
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
  ): Promise<XlsxWorkerSession> {
    const session = new XlsxWorkerSession(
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
    return openWorkerConnection<XlsxOperation, XlsxInputLimits>(
      engine,
      workerUrl,
      signal,
    );
  }

  async defaultBudget(): Promise<Budget> {
    return (await this.connection.request({ operation: "budget" })) as Budget;
  }

  async defaultFileBudget(): Promise<Budget> {
    return (await this.connection.request({
      operation: "fileBudgetXlsx",
    })) as Budget;
  }

  async openFile(
    file: Blob | HttpRangeFile,
    budget?: Budget,
    date?: string,
    row?: number,
    signal?: AbortSignal,
  ): Promise<XlsxQuery> {
    await this.udf.onFileSwitch();
    const query = (await this.connection.request(
      {
        operation: "openXlsxFile",
        file,
        ...(budget === undefined ? {} : { budget }),
        date: spreadsheetDate(date),
        ...(row === undefined ? {} : { row }),
      },
      signal ? { signal } : undefined,
    )) as XlsxQuery;
    this.lastRevision = query.revision;
    return query;
  }

  async rangeStats(): Promise<RangeReadStats | null> {
    return (await this.connection.request({
      operation: "rangeStatsXlsx",
    })) as RangeReadStats | null;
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

  inputLimits(): XlsxInputLimits {
    return this.connection.inputLimits();
  }

  protected checkCommand(command: XlsxCommand): void {
    checkXlsxByteInput(command, this.inputLimits());
  }

  postSaveStream(
    revision: number,
    port: MessagePort,
    signal?: AbortSignal,
  ): Promise<unknown> {
    return this.connection.request(
      { operation: "saveXlsxStream", revision, port },
      signal ? { signal } : {},
      [port],
    );
  }

  private async currentRevision(): Promise<number> {
    const state = (await this.connection.request({
      operation: "queryXlsx",
    })) as XlsxQuery;
    this.lastRevision = state.revision;
    return state.revision;
  }

  private transactionOptions(
    options?: XlsxTransactionOptions,
  ): TransactionOptions {
    const onBeforeCommand =
      options?.onBeforeCommand ??
      (this.pluginHost.hasBeforeCommand
        ? async (wire: TransactionWireCommand) => {
            const decision = await this.pluginHost.runBeforeCommand(
              { ...wire },
              (rewritten) => ({
                ...assertValidBatchWireCommand("xlsx", rewritten),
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
            return assertValidBatchWireCommand("xlsx", decision.command);
          }
        : undefined);
    const onCommit =
      options?.onCommit ??
      (this.pluginHost.hasOnCommit
        ? (result: TransactionResult, meta: TransactionCommitMeta) => {
            this.pluginHost.emitCommit({
              format: meta.format,
              operation: "executeBatchXlsx",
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
      format: "xlsx",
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
            operation: "executeBatchXlsx",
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
    options?: XlsxTransactionOptions,
  ): Promise<TransactionResult> {
    return runTransaction(this.transactionOptions(options), label, fn);
  }

  previewTransaction(
    label: string,
    fn: (tx: TransactionBuilder) => void,
    options?: XlsxTransactionOptions,
  ): Promise<TransactionPreview> {
    return previewTransaction(this.transactionOptions(options), label, fn);
  }

  commitPreview(
    preview: TransactionPreview,
    options?: XlsxTransactionOptions,
  ): Promise<TransactionResult> {
    return commitPreview(this.transactionOptions(options), preview);
  }

  recalculateWithUdf<TQuery = XlsxQuery>(
    request: XlsxUdfRecalculateRequest,
    options?: UdfDriveOptions,
  ): Promise<UdfDriveResult<TQuery>> {
    return this.udf.recalculate<TQuery>(request, options);
  }

  replaceWithUdf<TQuery = XlsxQuery>(
    request: XlsxUdfReplaceRequest,
    options?: UdfDriveOptions,
  ): Promise<UdfDriveResult<TQuery>> {
    return this.udf.replace<TQuery>(request, options);
  }

  async execute<C extends XlsxCommand>(
    command: C,
    options?: RequestOptions,
  ): Promise<XlsxResult<C>> {
    let effective: C = command;
    if (
      effective.operation === "openXlsx" ||
      effective.operation === "createXlsx" ||
      effective.operation === "importXlsxDelimited"
    ) {
      await this.udf.onFileSwitch();
    } else if (
      effective.operation === "undoXlsx" ||
      effective.operation === "redoXlsx"
    ) {
      await this.udf.onUndo();
    } else if (
      effective.operation === "replaceXlsx" ||
      effective.operation === "setXlsxCell" ||
      effective.operation === "setXlsxFormula" ||
      effective.operation === "clearXlsx" ||
      effective.operation === "pasteXlsx" ||
      effective.operation === "pasteXlsxCells" ||
      effective.operation === "editXlsxSheet" ||
      effective.operation === "recalculateXlsx"
    ) {
      await this.udf.onEdit();
    }
    if (!this.connection.isReplaying && this.pluginHost.hasBeforeCommand) {
      const decision = await this.pluginHost.runBeforeCommand(
        toCommandRecord(command),
        (rewritten) =>
          validateRewrittenSessionCommand("xlsx", command.operation, rewritten),
      );
      if (decision.action === "reject") {
        throw new DocumentError("forbidden-operation", decision.reason, "", -1);
      }
      const validated: { readonly operation: string } =
        validateRewrittenSessionCommand(
          "xlsx",
          command.operation,
          decision.command,
        );
      effective = validated as C;
    }
    this.checkCommand(effective);
    const request =
      effective.operation === "openXlsx" ||
      effective.operation === "createXlsx" ||
      effective.operation === "importXlsxDelimited" ||
      effective.operation === "editXlsxSheet"
        ? { ...effective, date: spreadsheetDate(effective.date) }
        : effective;
    let raw = await this.connection.request(
      request,
      effective.operation === "goalSeekXlsx" && options?.signal
        ? { ...options, awaitCancellation: true }
        : options,
    );
    if (
      raw !== null &&
      typeof raw === "object" &&
      "revision" in raw &&
      typeof raw.revision === "number"
    ) {
      this.lastRevision = raw.revision;
    }
    if (
      !this.connection.isReplaying &&
      this.pluginHost.hasBeforeSave &&
      isSaveCommandOperation(effective.operation)
    ) {
      raw = await applySaveBytesTransform(raw, (bytes) =>
        this.pluginHost.runBeforeSave(bytes),
      );
    }
    const decoded = decodeXlsxResult(effective, raw);
    if (!this.connection.isReplaying && this.pluginHost.hasOnCommit) {
      const event = buildCommitEventFromResult(
        "xlsx",
        effective.operation,
        decoded,
      );
      if (event) this.pluginHost.emitCommit(event);
    }
    return decoded;
  }

  async dispatchFrame(
    request: XlsxFrameRequest,
  ): Promise<FrameCommit<XlsxQuery, XlsxPresentation>> {
    this.checkCommand(request.command);
    const frame = (await this.connection.request(request)) as FrameCommit<
      XlsxQuery,
      XlsxPresentation
    >;
    this.lastRevision = frame.state.revision;
    if (frame.presentation.ok) {
      const scene = frame.presentation.scene;
      scene.layout = decodeXlsxResult(
        {
          operation: "viewportXlsx",
          ...request.present.viewport,
          sheet: frame.state.sheet,
        },
        scene.layout,
      );
    }
    return frame;
  }

  async preparePictures(
    command: XlsxMediaRequest,
    signal?: AbortSignal,
  ): Promise<XlsxBitmaps> {
    if (command.operation === "prepareXlsxUpload") {
      this.checkCommand({
        operation: "pictureResourceXlsx",
        revision: command.revision,
        bytes: command.bytes,
      });
    }
    return (await this.connection.request(
      command,
      signal ? { signal } : undefined,
    )) as XlsxBitmaps;
  }

  dispose(): void {
    this.udf.dispose();
    this.pluginHost.dispose();
    this.connection.dispose();
  }
}

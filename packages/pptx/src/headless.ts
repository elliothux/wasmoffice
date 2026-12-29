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
  WorkerOperation,
} from "@wasmoffice/web-core/protocol";
import type { Budget } from "@wasmoffice/wasm/abi/session";
import type { FrameCommit } from "@wasmoffice/web-core/frame";
import type { RequestOptions } from "@wasmoffice/web-core/protocol";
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
import type {
  PptxBitmapRequest,
  PptxBitmaps,
  PptxFrameRequest,
  PptxPresentation,
  PptxPresentationRequest,
  PptxPreviewRequest,
  PptxViewRequest,
} from "./core/pptx-frame.js";
import type { PptxFileCommand } from "./worker/file.js";
import type { RangeReadStats } from "@wasmoffice/wasm/range-session";
import type { PptxQuery } from "./core/pptx.js";
import { type PptxCommand, type PptxResult } from "./core/pptx.js";
import type { ProtocolExecuteBatchPptxRequest } from "./core/protocol.generated.js";
import { presentationDateTime } from "./core/pptx-clock.js";
import {
  checkPptxInput,
  preparePptxSearch,
  type PptxInputLimits,
} from "./core/pptx.js";
export type { PptxCommand, PptxResult } from "./core/pptx.js";

type PptxBatchRequest = {
  operation: "executeBatchPptx";
} & ProtocolExecuteBatchPptxRequest;

type Operation = WorkerOperation<
  OfficeCommand<
    | PptxCommand
    | PptxFileCommand
    | PptxFrameRequest
    | PptxPresentationRequest
    | PptxBitmapRequest
    | PptxPreviewRequest
    | PptxBatchRequest
  >
>;

export interface PptxTransactionOptions extends SessionTransactionOptions {
  readonly onBeforeCommand?: (
    command: TransactionWireCommand,
  ) => TransactionWireCommand | Promise<TransactionWireCommand>;
  readonly onCommit?: (
    result: TransactionResult,
    meta: TransactionCommitMeta,
  ) => void;
}

/** An asynchronous presentation session with bytes and Blob input. */
export class PptxWorkerSession {
  private lastRevision = 0;
  protected readonly pluginHost: PluginHost;

  protected constructor(
    private readonly connection: RecoverableConnection<
      Operation,
      PptxInputLimits
    >,
  ) {
    this.pluginHost = new PluginHost({
      format: "pptx",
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

  protected recoveryResourceBytes() {
    return this.connection.recoveryResourceBytes();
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
  ): Promise<PptxWorkerSession> {
    const session = new PptxWorkerSession(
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
    return openWorkerConnection<Operation, PptxInputLimits>(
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
      operation: "fileBudgetPptx",
    })) as Budget;
  }

  async rangeStats(): Promise<RangeReadStats | null> {
    return (await this.connection.request({
      operation: "rangeStatsPptx",
    })) as RangeReadStats | null;
  }

  async openFile(
    file: Blob | HttpRangeFile,
    budget?: Budget,
    dateTime?: string,
    signal?: AbortSignal,
  ): Promise<PptxQuery> {
    const query = (await this.connection.request(
      {
        operation: "openPptxFile",
        file,
        ...(budget === undefined ? {} : { budget }),
        ...(dateTime === undefined ? {} : { dateTime }),
      },
      signal ? { signal } : undefined,
    )) as PptxQuery;
    this.lastRevision = query.revision;
    return query;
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

  inputLimits(): PptxInputLimits {
    return this.connection.inputLimits();
  }

  protected checkCommand(command: PptxCommand): void {
    checkPptxInput(command, this.inputLimits());
  }

  protected async dispatchFrame(
    command: PptxCommand,
    present: PptxViewRequest,
    compositionText?: string,
  ): Promise<FrameCommit<PptxQuery, PptxPresentation>> {
    const frame = (await this.connection.request({
      operation: "dispatchFrame",
      command,
      present,
      ...(compositionText === undefined ? {} : { compositionText }),
    })) as FrameCommit<PptxQuery, PptxPresentation>;
    this.lastRevision = frame.state.revision;
    return frame;
  }

  async presentPptx(present: PptxViewRequest): Promise<PptxPresentation> {
    return (await this.connection.request({
      ...present,
      operation: "presentPptx",
    })) as PptxPresentation;
  }

  async preparePptxBitmaps(
    request: Omit<PptxBitmapRequest, "operation">,
    options?: RequestOptions,
  ): Promise<PptxBitmaps> {
    return (await this.connection.request(
      { ...request, operation: "preparePptxBitmaps" },
      options,
    )) as PptxBitmaps;
  }

  async previewPptxBackground(
    request: Omit<PptxPreviewRequest, "operation">,
    signal: AbortSignal,
  ): Promise<ImageBitmap> {
    return (await this.connection.request(
      { ...request, operation: "previewPptxBackground" },
      { lane: "background", signal },
    )) as ImageBitmap;
  }

  postSaveStream(revision: number, port: MessagePort): Promise<unknown> {
    return this.connection.request(
      { operation: "savePptxStream", revision, port },
      {},
      [port],
    );
  }

  private async currentRevision(): Promise<number> {
    const state = (await this.connection.request({
      operation: "queryPptx",
    })) as PptxQuery;
    this.lastRevision = state.revision;
    return state.revision;
  }

  private transactionOptions(
    options?: PptxTransactionOptions,
  ): TransactionOptions {
    const onBeforeCommand =
      options?.onBeforeCommand ??
      (this.pluginHost.hasBeforeCommand
        ? async (wire: TransactionWireCommand) => {
            const decision = await this.pluginHost.runBeforeCommand(
              { ...wire },
              (rewritten) => ({
                ...assertValidBatchWireCommand("pptx", rewritten),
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
            return assertValidBatchWireCommand("pptx", decision.command);
          }
        : undefined);
    const onCommit =
      options?.onCommit ??
      (this.pluginHost.hasOnCommit
        ? (result: TransactionResult, meta: TransactionCommitMeta) => {
            this.pluginHost.emitCommit({
              format: meta.format,
              operation: "executeBatchPptx",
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
      format: "pptx",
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
            operation: "executeBatchPptx",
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
    options?: PptxTransactionOptions,
  ): Promise<TransactionResult> {
    return runTransaction(this.transactionOptions(options), label, fn);
  }

  previewTransaction(
    label: string,
    fn: (tx: TransactionBuilder) => void,
    options?: PptxTransactionOptions,
  ): Promise<TransactionPreview> {
    return previewTransaction(this.transactionOptions(options), label, fn);
  }

  commitPreview(
    preview: TransactionPreview,
    options?: PptxTransactionOptions,
  ): Promise<TransactionResult> {
    return commitPreview(this.transactionOptions(options), preview);
  }

  async execute<C extends PptxCommand>(
    command: C,
    options?: RequestOptions,
  ): Promise<PptxResult<C>> {
    let effective: C = command;
    if (!this.connection.isReplaying && this.pluginHost.hasBeforeCommand) {
      const decision = await this.pluginHost.runBeforeCommand(
        toCommandRecord(command),
        (rewritten) =>
          validateRewrittenSessionCommand("pptx", command.operation, rewritten),
      );
      if (decision.action === "reject") {
        throw new DocumentError("forbidden-operation", decision.reason, "", -1);
      }
      const validated: { readonly operation: string } =
        validateRewrittenSessionCommand(
          "pptx",
          command.operation,
          decision.command,
        );
      effective = validated as C;
    }
    this.checkCommand(effective);
    const request =
      effective.operation === "findPptx" ||
      effective.operation === "replacePptxMatches"
        ? preparePptxSearch(effective)
        : effective.operation === "openPptx" ||
            effective.operation === "createPptx" ||
            effective.operation === "dateTimePptx"
          ? effective.dateTime === undefined
            ? effective
            : {
                ...effective,
                dateTime: presentationDateTime(effective.dateTime),
              }
          : effective;
    let result = await this.connection.request(request, options);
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
        "pptx",
        effective.operation,
        result,
      );
      if (event) this.pluginHost.emitCommit(event);
    }
    return result as PptxResult<C>;
  }

  dispose(): void {
    this.pluginHost.dispose();
    this.connection.dispose();
  }
}

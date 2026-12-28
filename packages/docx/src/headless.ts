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
  DocxEditCommand,
  DocxFrameRequest,
  DocxPresentation,
  DocxPresentationRequest,
  DocxViewRequest,
} from "./core/docx-frame.js";
import type { EditState } from "./core/foundation.js";
import { type DocxCommand, type DocxResult } from "./core/docx-command.js";
import type { ProtocolExecuteBatchDocxRequest } from "./core/protocol.generated.js";
import type { DocxFileCommand } from "./worker/file.js";
import type { RangeReadStats } from "@wasmoffice/wasm/range-session";
import {
  checkDocxInput,
  checkDocxByteInput,
  type DocxInputLimits,
} from "./core/docx-input.js";
export type { DocxCommand, DocxResult } from "./core/docx-command.js";

type DocxBatchRequest = {
  operation: "executeBatchDocx";
} & ProtocolExecuteBatchDocxRequest;

type DocxOperation = WorkerOperation<
  OfficeCommand<
    | DocxCommand
    | DocxFileCommand
    | DocxFrameRequest
    | DocxPresentationRequest
    | DocxBatchRequest
  >
>;

export interface DocxTransactionOptions extends SessionTransactionOptions {
  readonly onBeforeCommand?: (
    command: TransactionWireCommand,
  ) => TransactionWireCommand | Promise<TransactionWireCommand>;
  readonly onCommit?: (
    result: TransactionResult,
    meta: TransactionCommitMeta,
  ) => void;
}

/** An asynchronous Docx session. File I/O and platform resources belong to the caller. */
export class DocxWorkerSession {
  private lastRevision = 0;
  protected readonly pluginHost: PluginHost;

  protected constructor(
    private readonly connection: RecoverableConnection<
      DocxOperation,
      DocxInputLimits
    >,
  ) {
    this.pluginHost = new PluginHost({
      format: "docx",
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
  ): Promise<DocxWorkerSession> {
    const session = new DocxWorkerSession(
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
    return openWorkerConnection<DocxOperation, DocxInputLimits>(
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
      operation: "fileBudgetDocx",
    })) as Budget;
  }

  async openFile(
    file: Blob | HttpRangeFile,
    budget?: Budget,
    signal?: AbortSignal,
  ): Promise<EditState> {
    const state = (await this.connection.request(
      {
        operation: "openDocxFile",
        file,
        ...(budget === undefined ? {} : { budget }),
      },
      signal ? { signal } : undefined,
    )) as EditState;
    this.lastRevision = state.revision;
    return state;
  }

  async rangeStats(): Promise<RangeReadStats | null> {
    return (await this.connection.request({
      operation: "rangeStatsDocx",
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

  inputLimits(): DocxInputLimits {
    return this.connection.inputLimits();
  }

  protected checkCommand(command: DocxCommand): void {
    checkDocxInput(command, () => this.inputLimits());
    checkDocxByteInput(command, this.inputLimits());
  }

  protected async dispatchFrame(
    command: DocxEditCommand,
    present: DocxViewRequest,
  ): Promise<FrameCommit<EditState, DocxPresentation>> {
    this.checkCommand(command);
    const frame = (await this.connection.request({
      operation: "dispatchFrame",
      command,
      present,
    })) as FrameCommit<EditState, DocxPresentation>;
    this.lastRevision = frame.state.revision;
    return frame;
  }

  async presentDocx(
    command: Omit<DocxPresentationRequest, "operation">,
    options?: RequestOptions,
  ): Promise<DocxPresentation> {
    return (await this.connection.request(
      { ...command, operation: "presentDocx" },
      options,
    )) as DocxPresentation;
  }

  private async currentRevision(): Promise<number> {
    const state = (await this.connection.request({
      operation: "editState",
    })) as EditState;
    this.lastRevision = state.revision;
    return state.revision;
  }

  private transactionOptions(
    options?: DocxTransactionOptions,
  ): TransactionOptions {
    const onBeforeCommand =
      options?.onBeforeCommand ??
      (this.pluginHost.hasBeforeCommand
        ? async (wire: TransactionWireCommand) => {
            const decision = await this.pluginHost.runBeforeCommand(
              { ...wire },
              (rewritten) => ({
                ...assertValidBatchWireCommand("docx", rewritten),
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
            return assertValidBatchWireCommand("docx", decision.command);
          }
        : undefined);
    const onCommit =
      options?.onCommit ??
      (this.pluginHost.hasOnCommit
        ? (result: TransactionResult, meta: TransactionCommitMeta) => {
            this.pluginHost.emitCommit({
              format: meta.format,
              operation: "executeBatchDocx",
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
      format: "docx",
      revision: options?.revision ?? (() => this.currentRevision()),
      ...(options?.requestOptions !== undefined
        ? { requestOptions: options.requestOptions }
        : {}),
      ...(options?.trackingAuthor !== undefined
        ? { trackingAuthor: options.trackingAuthor }
        : {}),
      ...(options?.trackingDate !== undefined
        ? { trackingDate: options.trackingDate }
        : {}),
      isReplaying: () => this.connection.isReplaying,
      ...(onBeforeCommand !== undefined ? { onBeforeCommand } : {}),
      ...(onCommit !== undefined ? { onCommit } : {}),
      execute: async (command, requestOptions) => {
        const result = await this.connection.request(
          {
            operation: "executeBatchDocx",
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
            ...(command.trackingAuthor !== undefined
              ? { trackingAuthor: command.trackingAuthor }
              : {}),
            ...(command.trackingDate !== undefined
              ? { trackingDate: command.trackingDate }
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
    options?: DocxTransactionOptions,
  ): Promise<TransactionResult> {
    return runTransaction(this.transactionOptions(options), label, fn);
  }

  previewTransaction(
    label: string,
    fn: (tx: TransactionBuilder) => void,
    options?: DocxTransactionOptions,
  ): Promise<TransactionPreview> {
    return previewTransaction(this.transactionOptions(options), label, fn);
  }

  commitPreview(
    preview: TransactionPreview,
    options?: DocxTransactionOptions,
  ): Promise<TransactionResult> {
    return commitPreview(this.transactionOptions(options), preview);
  }

  async execute<C extends DocxCommand>(command: C): Promise<DocxResult<C>> {
    let effective: C = command;
    if (!this.connection.isReplaying && this.pluginHost.hasBeforeCommand) {
      const decision = await this.pluginHost.runBeforeCommand(
        toCommandRecord(command),
        (rewritten) =>
          validateRewrittenSessionCommand("docx", command.operation, rewritten),
      );
      if (decision.action === "reject") {
        throw new DocumentError("forbidden-operation", decision.reason, "", -1);
      }
      const validated: { readonly operation: string } =
        validateRewrittenSessionCommand(
          "docx",
          command.operation,
          decision.command,
        );
      effective = validated as C;
    }
    this.checkCommand(effective);
    let result = await this.connection.request(effective);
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
        "docx",
        effective.operation,
        result,
      );
      if (event) this.pluginHost.emitCommit(event);
    }
    return result as DocxResult<C>;
  }

  dispose(): void {
    this.pluginHost.dispose();
    this.connection.dispose();
  }
}

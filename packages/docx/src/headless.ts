import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import type { EngineHandle } from "@wasmoffice/wasm";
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
import type {
  DocxEditCommand,
  DocxFrameRequest,
  DocxPresentation,
  DocxPresentationRequest,
  DocxViewRequest,
} from "./core/docx-frame.js";
import type { EditState } from "./core/foundation.js";
import { type DocxCommand, type DocxResult } from "./core/docx-command.js";
import type { DocxFileCommand } from "./worker/file.js";
import type { RangeReadStats } from "@wasmoffice/wasm/range-session";
import {
  checkDocxInput,
  checkDocxByteInput,
  type DocxInputLimits,
} from "./core/docx-input.js";
export type { DocxCommand, DocxResult } from "./core/docx-command.js";

type DocxOperation = WorkerOperation<
  OfficeCommand<
    DocxCommand | DocxFileCommand | DocxFrameRequest | DocxPresentationRequest
  >
>;

/** An asynchronous Docx session. File I/O and platform resources belong to the caller. */
export class DocxWorkerSession {
  protected constructor(
    private readonly connection: RecoverableConnection<
      DocxOperation,
      DocxInputLimits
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
  ): Promise<DocxWorkerSession> {
    return new DocxWorkerSession(await this.connect(engine, workerUrl, signal));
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
    return (await this.connection.request(
      {
        operation: "openDocxFile",
        file,
        ...(budget === undefined ? {} : { budget }),
      },
      signal ? { signal } : undefined,
    )) as EditState;
  }

  async rangeStats(): Promise<RangeReadStats | null> {
    return (await this.connection.request({
      operation: "rangeStatsDocx",
    })) as RangeReadStats | null;
  }

  async addFont(bytes: Uint8Array, identity: string): Promise<void> {
    await this.connection.request({ operation: "font", bytes, identity });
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
    return (await this.connection.request({
      operation: "dispatchFrame",
      command,
      present,
    })) as FrameCommit<EditState, DocxPresentation>;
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

  async execute<C extends DocxCommand>(command: C): Promise<DocxResult<C>> {
    this.checkCommand(command);
    return (await this.connection.request(command)) as DocxResult<C>;
  }

  dispose(): void {
    this.connection.dispose();
  }
}

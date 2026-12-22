import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import type { EngineHandle } from "@wasmoffice/wasm";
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
  decodeXlsxResult,
  type XlsxCommand,
  type XlsxResult,
} from "./core/xlsx-command.js";
import { checkXlsxByteInput, type XlsxInputLimits } from "./core/xlsx.js";
import { spreadsheetDate } from "./core/xlsx-filter.js";
import type { FrameCommit } from "@wasmoffice/web-core/frame";
import type { XlsxQuery } from "./core/xlsx.js";
import type { XlsxFrameRequest, XlsxPresentation } from "./core/xlsx-frame.js";
import type { XlsxBitmaps, XlsxMediaRequest } from "./core/xlsx-media.js";
import type { XlsxFileCommand } from "./worker/file.js";
import type { RangeReadStats } from "@wasmoffice/wasm/range-session";
export type { XlsxCommand, XlsxResult } from "./core/xlsx-command.js";
export type {
  XlsxExternalWorkbook,
  XlsxGoalSeekResult,
  XlsxGoalSeekSettings,
  XlsxIterationSettings,
  XlsxSpill,
} from "./core/xlsx.js";

type XlsxOperation = WorkerOperation<
  | OfficeCommand<XlsxCommand | XlsxFileCommand>
  | XlsxFrameRequest
  | XlsxMediaRequest
>;

/** An asynchronous Xlsx session. File I/O and platform resources belong to the caller. */
export class XlsxWorkerSession {
  protected constructor(
    private readonly connection: RecoverableConnection<
      XlsxOperation,
      XlsxInputLimits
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
  ): Promise<XlsxWorkerSession> {
    return new XlsxWorkerSession(await this.connect(engine, workerUrl, signal));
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
    return (await this.connection.request(
      {
        operation: "openXlsxFile",
        file,
        ...(budget === undefined ? {} : { budget }),
        date: spreadsheetDate(date),
        ...(row === undefined ? {} : { row }),
      },
      signal ? { signal } : undefined,
    )) as XlsxQuery;
  }

  async rangeStats(): Promise<RangeReadStats | null> {
    return (await this.connection.request({
      operation: "rangeStatsXlsx",
    })) as RangeReadStats | null;
  }

  async addFont(bytes: Uint8Array, identity: string): Promise<void> {
    await this.connection.request({ operation: "font", bytes, identity });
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

  async execute<C extends XlsxCommand>(
    command: C,
    options?: RequestOptions,
  ): Promise<XlsxResult<C>> {
    this.checkCommand(command);
    const request =
      command.operation === "openXlsx" ||
      command.operation === "createXlsx" ||
      command.operation === "importXlsxDelimited" ||
      command.operation === "editXlsxSheet"
        ? { ...command, date: spreadsheetDate(command.date) }
        : command;
    return decodeXlsxResult(
      command,
      await this.connection.request(
        request,
        command.operation === "goalSeekXlsx" && options?.signal
          ? { ...options, awaitCancellation: true }
          : options,
      ),
    );
  }

  async dispatchFrame(
    request: XlsxFrameRequest,
  ): Promise<FrameCommit<XlsxQuery, XlsxPresentation>> {
    this.checkCommand(request.command);
    const frame = (await this.connection.request(request)) as FrameCommit<
      XlsxQuery,
      XlsxPresentation
    >;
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
    this.connection.dispose();
  }
}

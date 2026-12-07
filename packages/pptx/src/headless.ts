import type { EngineHandle } from "@open-document/wasm";
import { engineModule } from "@open-document/wasm/loader";
import type { Connection } from "@open-document/web-core/connection";
import { openWorkerConnection } from "@open-document/web-core/worker-connection";
import type {
  OfficeCommand,
  WorkerOperation,
} from "@open-document/web-core/protocol";
import type { Budget } from "@open-document/wasm/abi/session";
import type { FrameCommit } from "@open-document/web-core/frame";
import type { RequestOptions } from "@open-document/web-core/protocol";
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
import type { PptxQuery } from "./core/pptx.js";
import { type PptxCommand, type PptxResult } from "./core/pptx.js";
import {
  checkPptxInput,
  preparePptxSearch,
  type PptxInputLimits,
} from "./core/pptx.js";
export type { PptxCommand, PptxResult } from "./core/pptx.js";

type Operation = WorkerOperation<
  OfficeCommand<
    | PptxCommand
    | PptxFileCommand
    | PptxFrameRequest
    | PptxPresentationRequest
    | PptxBitmapRequest
    | PptxPreviewRequest
  >
>;

/** An asynchronous presentation session with bytes and Blob input. */
export class PptxWorkerSession {
  protected constructor(
    private readonly connection: Connection<Operation, PptxInputLimits>,
  ) {}

  createSceneRaster() {
    return this.connection.createSceneRaster();
  }

  static async open(
    engine: EngineHandle,
    workerUrl: URL,
    signal?: AbortSignal,
  ): Promise<PptxWorkerSession> {
    return new PptxWorkerSession(await this.connect(engine, workerUrl, signal));
  }

  protected static connect(
    engine: EngineHandle,
    workerUrl: URL,
    signal?: AbortSignal,
  ) {
    return openWorkerConnection<Operation, PptxInputLimits>(
      engineModule(engine),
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

  async openFile(
    file: Blob,
    budget?: Budget,
    dateTime?: string,
  ): Promise<PptxQuery> {
    return (await this.connection.request({
      operation: "openPptxFile",
      file,
      ...(budget === undefined ? {} : { budget }),
      ...(dateTime === undefined ? {} : { dateTime }),
    })) as PptxQuery;
  }

  async addFont(bytes: Uint8Array, identity: string): Promise<void> {
    await this.connection.request({ operation: "font", bytes, identity });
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
    return (await this.connection.request({
      operation: "dispatchFrame",
      command,
      present,
      ...(compositionText === undefined ? {} : { compositionText }),
    })) as FrameCommit<PptxQuery, PptxPresentation>;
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

  async execute<C extends PptxCommand>(
    command: C,
    options?: RequestOptions,
  ): Promise<PptxResult<C>> {
    this.checkCommand(command);
    const request =
      command.operation === "findPptx" ||
      command.operation === "replacePptxMatches"
        ? preparePptxSearch(command)
        : command;
    return (await this.connection.request(request, options)) as PptxResult<C>;
  }

  dispose(): void {
    this.connection.dispose();
  }
}

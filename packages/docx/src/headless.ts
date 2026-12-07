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
  DocxEditCommand,
  DocxFrameRequest,
  DocxPresentation,
  DocxPresentationRequest,
  DocxViewRequest,
} from "./core/docx-frame.js";
import type { EditState } from "./core/foundation.js";
import { type DocxCommand, type DocxResult } from "./core/docx-command.js";
import {
  checkDocxInput,
  checkDocxByteInput,
  type DocxInputLimits,
} from "./core/docx-input.js";
export type { DocxCommand, DocxResult } from "./core/docx-command.js";

type DocxOperation = WorkerOperation<
  OfficeCommand<DocxCommand | DocxFrameRequest | DocxPresentationRequest>
>;

/** An asynchronous Docx session. File I/O and platform resources belong to the caller. */
export class DocxWorkerSession {
  protected constructor(
    private readonly connection: Connection<DocxOperation, DocxInputLimits>,
  ) {}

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
      engineModule(engine),
      workerUrl,
      signal,
    );
  }

  async defaultBudget(): Promise<Budget> {
    return (await this.connection.request({ operation: "budget" })) as Budget;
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

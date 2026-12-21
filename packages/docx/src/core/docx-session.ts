import type { WasmExports } from "@wasmoffice/wasm";
import {
  OfficeSession,
  DocumentError,
  type Budget,
} from "@wasmoffice/wasm/abi/session";
import type { StreamChunk } from "@wasmoffice/wasm/range-session";
import { checkDocxByteInput, type DocxInputLimits } from "./docx-input.js";
import {
  docxCommands,
  type DocxCommand,
  type DocxResult,
} from "./docx-command.js";

export interface DocxRuntime {
  inputLimits(): DocxInputLimits;
  call<T = unknown>(request: object): T;
  bytes(request: Record<string, unknown>): Uint8Array;
  outputBytes(slot: number): Uint8Array;
  setRecording(enabled: boolean): void;
  trackingTime(): string;
}

/** One document owns its core state and tracking clock. Handlers have no state. */
export class FoundationSession extends OfficeSession<DocxInputLimits> {
  private recording = false;
  private readonly runtime: DocxRuntime = {
    inputLimits: () => this.inputLimits(),
    call: <T>(request: object) => this.call<T>(request),
    bytes: (request) => this.bytes(request),
    outputBytes: (slot) => this.outputBytes(slot),
    trackingTime: () => this.recoveryClock ?? new Date().toISOString(),
    setRecording: (enabled) => {
      this.recording = enabled;
    },
  };

  constructor(exports: WasmExports, handle: unknown) {
    super(exports, handle, "docx");
  }

  protected override call<T = unknown>(request: object): T {
    return super.call<T>(
      this.recording
        ? { ...request, trackingDate: this.runtime.trackingTime() }
        : request,
    );
  }

  /** @internal Used by the file-owning Worker. */
  fileBudget(): Budget {
    return this.call({ operation: "fileBudgetDocx" });
  }

  /** @internal Used by the file-owning Worker. */
  startReader(size: number, budget: Budget): void {
    this.call({ operation: "startDocxReader", size, budget });
  }

  /** @internal Index is ready when the body and its pagination dependencies are open. */
  indexReader(): {
    readiness: "index";
    indexedRows: number;
    complete: boolean;
  } {
    return this.call({ operation: "indexDocxReader" });
  }

  /** @internal Target-ready returns the normal document query. */
  targetReader(): unknown {
    return this.call({ operation: "targetDocxReader" });
  }

  /** @internal Used by the file-owning Worker. */
  readerMetrics(): {
    peakRangeBytes: number;
    peakEntryCacheBytes: number;
    peakInflateBufferBytes: number;
  } {
    return this.call({ operation: "readerMetricsDocx" });
  }

  /** @internal Used by the file-owning Worker. */
  cancelRange(): void {
    this.call({ operation: "cancelDocxRange" });
  }

  /** @internal Used by the file-owning Worker. */
  supplyRange(bytes: Uint8Array): void {
    this.call({ operation: "supplyDocxRange", bytes });
  }

  /** @internal Used by the file-owning Worker. */
  beginStream(): void {
    this.call({ operation: "beginDocxStream" });
  }

  /** @internal Used by the file-owning Worker. */
  pullStream(): StreamChunk {
    const chunk = this.call<{
      offset: string;
      bytes: number;
      more: boolean;
      validated: boolean;
    }>({ operation: "pullDocxStream" });
    return { ...chunk, bytes: this.outputBytes(chunk.bytes) };
  }

  /** @internal Used by the file-owning Worker. */
  cancelStream(): void {
    this.call({ operation: "cancelDocxStream" });
  }

  execute<C extends DocxCommand>(command: C): DocxResult<C> {
    if (!Object.hasOwn(docxCommands, command.operation))
      throw new DocumentError(
        "invalid-operation",
        "Unknown DOCX command",
        "",
        -1,
      );
    if (
      command.operation === "rasterHeaderDocx" ||
      command.operation === "addImage" ||
      (command.operation === "editPicture" && "bytes" in command.picture) ||
      (command.operation === "setWatermark" &&
        command.value?.kind === "picture" &&
        command.value.image instanceof Uint8Array)
    )
      checkDocxByteInput(command, this.inputLimits());
    const handler = docxCommands[command.operation] as (
      runtime: DocxRuntime,
      command: C,
    ) => DocxResult<C>;
    return handler(this.runtime, command);
  }
}

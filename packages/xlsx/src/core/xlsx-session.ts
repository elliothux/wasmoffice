import type { WasmExports } from "@wasmoffice/wasm";
import {
  OfficeSession,
  DocumentError,
  type Budget,
} from "@wasmoffice/wasm/abi/session";
import type {
  EngineReaderMetrics,
  StreamChunk,
} from "@wasmoffice/wasm/range-session";
import type { XlsxGoalSeekResult } from "./xlsx-what-if.js";
import { checkXlsxByteInput, type XlsxInputLimits } from "./xlsx.js";
import {
  xlsxCommands,
  decodeXlsxResult,
  type XlsxCommand,
  type XlsxResult,
} from "./xlsx-command.js";

export interface XlsxRuntime {
  call<T = unknown>(request: object): T;
  bytes(request: Record<string, unknown>): Uint8Array;
  outputBytes(slot: number): Uint8Array;
}

/** One workbook owns its MoonBit session; command handlers have no state. */
export class XlsxSession extends OfficeSession<XlsxInputLimits> {
  private readonly runtime: XlsxRuntime = {
    call: <T>(request: object) => this.call<T>(request),
    bytes: (request) => this.bytes(request),
    outputBytes: (slot) => this.outputBytes(slot),
  };

  constructor(exports: WasmExports, handle: unknown) {
    super(exports, handle, "xlsx");
  }

  /** @internal Used by the file-owning Worker. */
  fileBudget(): Budget {
    return this.call({ operation: "fileBudgetXlsx" });
  }

  /** @internal Used by the file-owning Worker. */
  startReader(size: number, budget: Budget, date?: string): void {
    this.call({
      operation: "startXlsxReader",
      size,
      budget,
      ...(date === undefined ? {} : { date }),
      randomSeed: crypto.getRandomValues(new Uint8Array(32)),
    });
  }

  /** @internal Workbook structure is ready before the target row is inflated. */
  indexReader(): {
    readiness: "index";
    indexedRows: number;
    complete: boolean;
  } {
    return this.call({ operation: "indexXlsxReader" });
  }

  /** @internal Target-ready returns the workbook query for the requested row. */
  targetReader(row?: number): unknown {
    return this.call({
      operation: "targetXlsxReader",
      ...(row === undefined ? {} : { row }),
    });
  }

  /** @internal Used by the file-owning Worker. */
  readerMetrics(): EngineReaderMetrics {
    return this.call({ operation: "readerMetricsXlsx" });
  }

  /** @internal Used by the file-owning Worker. */
  cancelRange(): void {
    this.call({ operation: "cancelXlsxRange" });
  }

  /** @internal Used by the file-owning Worker. */
  supplyRange(bytes: Uint8Array): void {
    this.call({ operation: "supplyXlsxRange", bytes });
  }

  /** @internal Used by the file-owning Worker. */
  beginStream(revision: number): void {
    this.call({ operation: "beginXlsxStream", revision });
  }

  /** @internal Used by the file-owning Worker. */
  pullStream(): StreamChunk {
    const chunk = this.call<{
      offset: string;
      bytes: number;
      more: boolean;
      validated: boolean;
      host?: boolean;
      host_part?: string;
      host_at?: string;
      host_bytes?: number;
    }>({ operation: "pullXlsxStream" });
    return {
      offset: chunk.offset,
      bytes: this.outputBytes(chunk.bytes),
      more: chunk.more,
      validated: chunk.validated,
      ...(chunk.host
        ? {
            host: true,
            ...(chunk.host_part !== undefined
              ? { hostPart: chunk.host_part }
              : {}),
            ...(chunk.host_at !== undefined ? { hostAt: chunk.host_at } : {}),
            ...(chunk.host_bytes !== undefined
              ? { hostBytes: chunk.host_bytes }
              : {}),
          }
        : {}),
    };
  }

  /** @internal Used by the file-owning Worker. */
  cancelStream(): void {
    this.call({ operation: "cancelXlsxStream" });
  }

  execute<C extends XlsxCommand>(command: C): XlsxResult<C> {
    return decodeXlsxResult(command, this.executeWire(command));
  }

  /** @internal */
  async runGoalSeek(
    command: Extract<XlsxCommand, { operation: "goalSeekXlsx" }>,
    checkpoint: () => Promise<void>,
  ): Promise<XlsxGoalSeekResult> {
    await checkpoint();
    this.call({ ...command, operation: "beginGoalSeekXlsx" });
    try {
      await checkpoint();
      while (!this.call<boolean>({ operation: "stepGoalSeekXlsx" })) {
        await checkpoint();
      }
      await checkpoint();
      return this.call({ operation: "commitGoalSeekXlsx" });
    } finally {
      this.call({ operation: "discardGoalSeekXlsx" });
    }
  }

  /** Keep compact viewport responses in the Worker until the client reads them. */
  executeWire<C extends XlsxCommand>(command: C): unknown {
    if (!Object.hasOwn(xlsxCommands, command.operation))
      throw new DocumentError(
        "invalid-operation",
        "Unknown XLSX command",
        "",
        -1,
      );
    if (
      "bytes" in command ||
      command.operation === "drawingFragmentImageXlsx" ||
      command.operation === "pasteDrawingXlsx"
    )
      checkXlsxByteInput(command, this.inputLimits());
    const handler = xlsxCommands[command.operation] as (
      runtime: XlsxRuntime,
      command: C,
    ) => unknown;
    return handler(this.runtime, command);
  }
}

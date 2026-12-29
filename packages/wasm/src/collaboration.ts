import { sdkAbi } from "@wasmoffice/wasm/engine-source";
import { byteTransportExports, ByteTransport } from "./abi/byte-transport.js";
import { checkByteInput, DocumentError } from "./abi/session.js";
import { hasFields, record } from "./abi/validation.js";
import {
  resolveCollaborationAsset,
  type InspectResourceInput,
} from "./assets.js";
import {
  engineModule,
  evictCachedEngine,
  loadEngine,
  type EngineHandle,
} from "./loader.js";
import {
  preparedInstances,
  tryModuleExports,
  tryModuleImports,
} from "./module-reflection.js";

const maxCollaborationInputBytes = 256 * 1024 * 1024;
const maxCollaborationAttachments = 16;
const maxCollaborationOutputs = 16;

export interface CollaborationExports extends Readonly<
  Record<string, unknown>
> {
  readonly abi_version: () => number;
  readonly abi_memory: WebAssembly.Memory;
  readonly abi_new_bytes: (length: number) => unknown;
  readonly abi_write_bytes: (
    bytes: unknown,
    offset: number,
    count: number,
  ) => void;
  readonly abi_read_bytes: (
    bytes: unknown,
    offset: number,
    count: number,
  ) => void;
  readonly abi_byte_length: (bytes: unknown) => number;
  readonly abi_new_inputs: () => unknown;
  readonly abi_push_bytes: (inputs: unknown, bytes: unknown) => void;
  readonly collab_new: () => unknown;
  readonly collab_call: (
    context: unknown,
    input: string,
    inputs: unknown,
  ) => string;
  readonly collab_output: (context: unknown, slot: number) => unknown;
  readonly collab_close: (context: unknown) => void;
}

export interface CollaborationCallResult {
  readonly value: unknown;
  readonly outputs: readonly Uint8Array<ArrayBuffer>[];
}

const collaborationRequiredFunctions = [
  "abi_version",
  ...byteTransportExports,
  "collab_new",
  "collab_call",
  "collab_output",
  "collab_close",
] as const;

const collaborationInstances = new WeakMap<
  WebAssembly.Module,
  CollaborationExports
>();

function isCollaborationExports(
  exports: WebAssembly.Exports,
): exports is WebAssembly.Exports & CollaborationExports {
  if (!(exports.abi_memory instanceof WebAssembly.Memory)) return false;
  for (const name of collaborationRequiredFunctions) {
    if (typeof exports[name] !== "function") return false;
  }
  return true;
}

function assertAllowedHostImports(module: WebAssembly.Module): void {
  const moduleImports = tryModuleImports(module);
  // Empty {} imports during instantiation reject any non-builtin host import.
  if (moduleImports === undefined) return;
  for (const entry of moduleImports) {
    if (entry.module !== "wasm:js-string" && entry.module !== "_") {
      throw new DocumentError(
        "engine-load",
        `Unexpected collaboration Wasm host import: ${entry.module}.${entry.name}`,
        "",
        -1,
        "engine",
      );
    }
  }
}

export function instantiateCollaboration(
  handle: EngineHandle,
): CollaborationExports {
  const module = engineModule(handle);
  const cached = collaborationInstances.get(module);
  if (cached) return cached;
  assertAllowedHostImports(module);
  const moduleExports = tryModuleExports(module);
  if (moduleExports) {
    for (const name of collaborationRequiredFunctions) {
      if (
        !moduleExports.some(
          (entry) => entry.name === name && entry.kind === "function",
        )
      ) {
        throw new DocumentError(
          "engine-load",
          `Missing collaboration Wasm export: ${name}`,
          "",
          -1,
          "engine",
        );
      }
    }
    if (
      !moduleExports.some(
        (entry) => entry.name === "abi_memory" && entry.kind === "memory",
      )
    ) {
      throw new DocumentError(
        "engine-load",
        "Missing collaboration Wasm export: abi_memory",
        "",
        -1,
        "engine",
      );
    }
  }
  const instance =
    preparedInstances.get(module) ?? new WebAssembly.Instance(module, {});
  if (!moduleExports) {
    for (const name of collaborationRequiredFunctions) {
      if (typeof instance.exports[name] !== "function") {
        throw new DocumentError(
          "engine-load",
          `Missing collaboration Wasm export: ${name}`,
          "",
          -1,
          "engine",
        );
      }
    }
    if (!(instance.exports.abi_memory instanceof WebAssembly.Memory)) {
      throw new DocumentError(
        "engine-load",
        "Missing collaboration Wasm export: abi_memory",
        "",
        -1,
        "engine",
      );
    }
  }
  const version = instance.exports.abi_version;
  if (typeof version !== "function" || version() !== sdkAbi) {
    throw new DocumentError(
      "engine-load",
      `Unsupported collaboration Wasm ABI (expected ${sdkAbi}).`,
      "",
      -1,
      "engine",
    );
  }
  if (!isCollaborationExports(instance.exports)) {
    throw new DocumentError(
      "engine-load",
      "Invalid collaboration Wasm exports.",
      "",
      -1,
      "engine",
    );
  }
  collaborationInstances.set(module, instance.exports);
  return instance.exports;
}

/**
 * Load and verify ONLY the standalone on-demand `collaboration.wasm` module.
 * Never downloads format engines, importers, workers, or fonts.
 */
export async function loadCollaborationEngine(
  options?: InspectResourceInput,
  signal?: AbortSignal,
): Promise<EngineHandle> {
  signal?.throwIfAborted();
  const source = await resolveCollaborationAsset(options, signal);
  try {
    const handle = await loadEngine(source, signal);
    signal?.throwIfAborted();
    instantiateCollaboration(handle);
    return handle;
  } catch (error) {
    if (signal?.aborted) throw error;
    evictCachedEngine(source);
    if (error instanceof DocumentError) throw error;
    throw new DocumentError(
      "engine-load",
      `Cannot load collaboration Wasm: ${error instanceof Error ? error.message : String(error)}`,
      "",
      -1,
      "engine",
      { cause: error, resource: source.url.href },
    );
  }
}

function validateInputs(inputs: readonly Uint8Array[]): void {
  if (inputs.length > maxCollaborationAttachments) {
    throw new DocumentError(
      "limit-exceeded",
      `Collaboration call exceeds max attachments (${maxCollaborationAttachments}).`,
      "",
      -1,
      "input",
    );
  }
  let total = 0;
  for (const part of inputs) {
    checkByteInput(part, maxCollaborationInputBytes);
    total += part.byteLength;
    if (total > maxCollaborationInputBytes) {
      throw new DocumentError(
        "limit-exceeded",
        `Collaboration attachments exceed ${maxCollaborationInputBytes} bytes.`,
        "",
        -1,
        "input",
      );
    }
  }
}

function parseOutputCount(raw: unknown): number {
  if (raw === undefined) return 0;
  if (
    typeof raw !== "number" ||
    !Number.isSafeInteger(raw) ||
    raw < 0 ||
    raw > maxCollaborationOutputs
  ) {
    throw new Error("Invalid Wasm collaboration outputCount");
  }
  return raw;
}

/**
 * Stateful ABI 19 wrapper around one `collaboration.wasm` replica context.
 * Call `close()` when finished to release GC-owned session state.
 */
export class CollaborationWasmSession {
  private readonly exports: CollaborationExports;
  private readonly transport: ByteTransport;
  private readonly context: unknown;
  private isClosed = false;

  constructor(engine: EngineHandle) {
    this.exports = instantiateCollaboration(engine);
    this.transport = new ByteTransport(this.exports);
    this.context = this.exports.collab_new();
  }

  get closed(): boolean {
    return this.isClosed;
  }

  call(
    request: Readonly<Record<string, unknown>>,
    inputs: readonly Uint8Array[] = [],
    signal?: AbortSignal,
  ): CollaborationCallResult {
    signal?.throwIfAborted();
    if (this.isClosed) {
      throw new DocumentError(
        "closed-session",
        "Collaboration session is closed.",
        "",
        -1,
        "input",
      );
    }
    validateInputs(inputs);
    const raw = this.exports.collab_call(
      this.context,
      JSON.stringify(request),
      this.transport.attachments(inputs),
    );
    signal?.throwIfAborted();
    if (typeof raw !== "string") {
      throw new Error("Invalid Wasm collaboration response");
    }
    const envelope = record(JSON.parse(raw));
    if (envelope.ok !== true) {
      const error = record(envelope.error);
      if (
        envelope.ok !== false ||
        !hasFields(error, ["code", "message", "part"], ["offset"]) ||
        typeof error.code !== "string" ||
        typeof error.message !== "string" ||
        typeof error.part !== "string" ||
        typeof error.offset !== "number"
      ) {
        throw new Error("Invalid Wasm collaboration error");
      }
      throw new DocumentError(
        error.code,
        error.message,
        error.part,
        error.offset,
      );
    }
    const value = envelope.value;
    const outputCount =
      value !== null && typeof value === "object" && !Array.isArray(value)
        ? parseOutputCount(record(value).outputCount)
        : 0;
    const outputs: Uint8Array<ArrayBuffer>[] = [];
    for (let slot = 0; slot < outputCount; slot++) {
      outputs.push(
        this.transport.output(this.exports.collab_output(this.context, slot)),
      );
      signal?.throwIfAborted();
    }
    return { value, outputs };
  }

  close(): void {
    if (this.isClosed) return;
    this.isClosed = true;
    this.exports.collab_close(this.context);
  }
}

/**
 * Execute one stateless collaboration call and always close its Wasm context in `finally`.
 */
export function runCollaborationCall(
  engine: EngineHandle,
  request: Readonly<Record<string, unknown>>,
  inputs: readonly Uint8Array[] = [],
  signal?: AbortSignal,
): CollaborationCallResult {
  const session = new CollaborationWasmSession(engine);
  try {
    return session.call(request, inputs, signal);
  } finally {
    session.close();
  }
}

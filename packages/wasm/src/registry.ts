import {
  ABI_VERSION,
  ARTIFACT_DEFINITIONS,
  type ArtifactId,
  STAGING_BYTES,
} from "./protocol.generated.js";
import { WasmOfficeError, isRecord } from "./errors.js";
import {
  type AbortSignalLike,
  type CancelScope,
  createCancelScope,
  downloadBytesChunked,
  type InputListRef,
  packInputs,
  type StagingBytesRef,
  throwIfAborted,
  type WasmAbiExports,
  type WasmBytesRef,
  type WasmMemoryLike,
} from "./transport.js";

export type WasmBytesInput = Uint8Array | ArrayBuffer;

export type WasmBytesLoader = () => WasmBytesInput | Promise<WasmBytesInput>;

export type WasmSource = WasmBytesInput | WasmBytesLoader;

interface WasmCompileBuiltinOptions {
  readonly builtins: readonly string[];
  readonly importedStringConstants: string;
}

interface CompiledWasmModule {
  readonly __wasmModuleBrand?: true;
}

interface CompiledWasmInstance {
  readonly exports: Record<string, unknown>;
}

interface WebAssemblyHostApi {
  compile(
    bytes: Uint8Array,
    options: WasmCompileBuiltinOptions,
  ): Promise<CompiledWasmModule>;
  instantiate(
    module: CompiledWasmModule,
    imports: Record<string, never>,
  ): Promise<CompiledWasmInstance>;
}

function getWebAssemblyHostApi(): WebAssemblyHostApi {
  const candidate = Reflect.get(globalThis, "WebAssembly");
  if (!isRecord(candidate)) {
    throw new WasmOfficeError(
      "UnsupportedConstruct",
      "WebAssembly runtime API is unavailable",
    );
  }
  const compileFn = candidate["compile"];
  const instantiateFn = candidate["instantiate"];
  if (typeof compileFn !== "function" || typeof instantiateFn !== "function") {
    throw new WasmOfficeError(
      "UnsupportedConstruct",
      "WebAssembly runtime API is incomplete",
    );
  }
  return {
    compile(bytes, options) {
      return Promise.resolve(
        Reflect.apply(compileFn, candidate, [bytes, options]),
      );
    },
    instantiate(module, imports) {
      return Promise.resolve(
        Reflect.apply(instantiateFn, candidate, [module, imports]),
      );
    },
  };
}

function isMemoryLike(value: unknown): value is WasmMemoryLike {
  if (!isRecord(value)) {
    return false;
  }
  const buffer = value["buffer"];
  return isRecord(buffer) && typeof buffer["byteLength"] === "number";
}

function isArtifactId(value: string): value is ArtifactId {
  return value in ARTIFACT_DEFINITIONS;
}

function requireExportFn(
  rawExports: Record<string, unknown>,
  artifactId: ArtifactId,
  name: string,
): Function {
  const value = rawExports[name];
  if (typeof value !== "function") {
    throw new WasmOfficeError(
      "Corruption",
      `Artifact '${artifactId}' missing required export '${name}'`,
    );
  }
  return value;
}

function expectReturnNumber(value: unknown, label: string): number {
  if (typeof value !== "number") {
    throw new WasmOfficeError("Corruption", `${label} must return a number`);
  }
  return value;
}

function expectReturnString(value: unknown, label: string): string {
  if (typeof value !== "string") {
    throw new WasmOfficeError("Corruption", `${label} must return a string`);
  }
  return value;
}

function assertAbiExports(
  rawExports: Record<string, unknown>,
  artifactId: ArtifactId,
): WasmAbiExports {
  const memory = rawExports["abi_memory"];
  if (!isMemoryLike(memory)) {
    throw new WasmOfficeError(
      "Corruption",
      `Artifact '${artifactId}' does not export abi_memory`,
    );
  }
  const abiVersionFn = requireExportFn(rawExports, artifactId, "abi_version");
  const newBytesFn = requireExportFn(rawExports, artifactId, "abi_new_bytes");
  const writeBytesFn = requireExportFn(
    rawExports,
    artifactId,
    "abi_write_bytes",
  );
  const readBytesFn = requireExportFn(rawExports, artifactId, "abi_read_bytes");
  const byteLengthFn = requireExportFn(
    rawExports,
    artifactId,
    "abi_byte_length",
  );
  const newInputsFn = requireExportFn(rawExports, artifactId, "abi_new_inputs");
  const pushBytesFn = requireExportFn(rawExports, artifactId, "abi_push_bytes");
  const takeOutputFn = requireExportFn(
    rawExports,
    artifactId,
    "abi_take_output",
  );
  const clearOutputsFn = requireExportFn(
    rawExports,
    artifactId,
    "abi_clear_outputs",
  );
  const cancelNewFn = requireExportFn(rawExports, artifactId, "abi_cancel_new");
  const cancelTriggerFn = requireExportFn(
    rawExports,
    artifactId,
    "abi_cancel_trigger",
  );
  const cancelFreeFn = requireExportFn(
    rawExports,
    artifactId,
    "abi_cancel_free",
  );

  const abiExports: WasmAbiExports = {
    abi_memory: memory,
    abi_version(): number {
      return expectReturnNumber(
        Reflect.apply(abiVersionFn, undefined, []),
        "abi_version",
      );
    },
    abi_new_bytes(length: number): StagingBytesRef {
      const ref: unknown = Reflect.apply(newBytesFn, undefined, [length]);
      if (ref === null || ref === undefined) {
        throw new WasmOfficeError("Corruption", "abi_new_bytes returned null");
      }
      return ref;
    },
    abi_write_bytes(
      target: StagingBytesRef,
      offset: number,
      count: number,
    ): void {
      Reflect.apply(writeBytesFn, undefined, [target, offset, count]);
    },
    abi_read_bytes(input: WasmBytesRef, offset: number, count: number): void {
      Reflect.apply(readBytesFn, undefined, [input, offset, count]);
    },
    abi_byte_length(input: WasmBytesRef): number {
      return expectReturnNumber(
        Reflect.apply(byteLengthFn, undefined, [input]),
        "abi_byte_length",
      );
    },
    abi_new_inputs(): InputListRef {
      const ref: unknown = Reflect.apply(newInputsFn, undefined, []);
      if (ref === null || ref === undefined) {
        throw new WasmOfficeError("Corruption", "abi_new_inputs returned null");
      }
      return ref;
    },
    abi_push_bytes(inputs: InputListRef, staged: StagingBytesRef): void {
      Reflect.apply(pushBytesFn, undefined, [inputs, staged]);
    },
    abi_take_output(handle: number, slot: number): WasmBytesRef {
      const ref: unknown = Reflect.apply(takeOutputFn, undefined, [
        handle,
        slot,
      ]);
      if (ref === null || ref === undefined) {
        throw new WasmOfficeError(
          "Corruption",
          "abi_take_output returned null",
        );
      }
      return ref;
    },
    abi_clear_outputs(handle: number): void {
      Reflect.apply(clearOutputsFn, undefined, [handle]);
    },
    abi_cancel_new(): number {
      return expectReturnNumber(
        Reflect.apply(cancelNewFn, undefined, []),
        "abi_cancel_new",
      );
    },
    abi_cancel_trigger(id: number, reason: string): number {
      return expectReturnNumber(
        Reflect.apply(cancelTriggerFn, undefined, [id, reason]),
        "abi_cancel_trigger",
      );
    },
    abi_cancel_free(id: number): number {
      return expectReturnNumber(
        Reflect.apply(cancelFreeFn, undefined, [id]),
        "abi_cancel_free",
      );
    },
  };

  const actualVersion = abiExports.abi_version();
  if (actualVersion !== ABI_VERSION) {
    throw new WasmOfficeError(
      "VersionMismatch",
      `Artifact '${artifactId}' ABI version mismatch: expected ${ABI_VERSION}, got ${actualVersion}`,
    );
  }
  if (abiExports.abi_memory.buffer.byteLength < STAGING_BYTES) {
    throw new WasmOfficeError(
      "ResourceLimit",
      `Artifact '${artifactId}' abi_memory smaller than ${STAGING_BYTES} bytes`,
    );
  }
  return abiExports;
}

export interface InstantiateArtifactOptions {
  readonly signal?: AbortSignalLike;
}

export interface InstantiatedArtifact {
  readonly artifactId: ArtifactId;
  readonly exports: WasmAbiExports;
  readonly rawExports: Record<string, unknown>;
}

function normalizeBytes(input: WasmBytesInput): Uint8Array {
  return input instanceof Uint8Array ? input : new Uint8Array(input);
}

/**
 * Pure WebAssembly instantiation without fetch, DOM, storage, Worker, or GPU access.
 */
export async function instantiateWasmArtifact(
  artifactId: ArtifactId,
  bytesOrLoader: WasmSource,
  options?: InstantiateArtifactOptions,
): Promise<InstantiatedArtifact> {
  if (!isArtifactId(artifactId)) {
    throw new WasmOfficeError(
      "InvalidTarget",
      `Unknown Wasm artifact id: '${String(artifactId)}'`,
    );
  }
  throwIfAborted(options?.signal);
  const rawInput =
    typeof bytesOrLoader === "function" ? await bytesOrLoader() : bytesOrLoader;
  throwIfAborted(options?.signal);
  const bytes = normalizeBytes(rawInput);
  if (bytes.byteLength === 0) {
    throw new WasmOfficeError(
      "Corruption",
      `Artifact '${artifactId}' byte payload is empty`,
    );
  }
  const wasmApi = getWebAssemblyHostApi();
  const compiled = await wasmApi.compile(bytes, {
    builtins: ["js-string"],
    importedStringConstants: "_",
  });
  throwIfAborted(options?.signal);
  const instance = await wasmApi.instantiate(compiled, {});
  const exports = assertAbiExports(instance.exports, artifactId);
  return {
    artifactId,
    exports,
    rawExports: instance.exports,
  };
}

export interface SessionBinding {
  readonly exports: WasmAbiExports;
  readonly handle: number;
  call(requestJson: string, inputs: InputListRef): string;
  packInputs(
    parts: readonly Uint8Array[],
    signal?: AbortSignalLike,
  ): InputListRef;
  takeOutput(slot: number, signal?: AbortSignalLike): Uint8Array;
  createCancelScope(signal?: AbortSignalLike): CancelScope;
  close(): void;
}

export async function createArtifactSession(
  artifactId: ArtifactId,
  bytesOrLoader: WasmSource,
  signal?: AbortSignalLike,
): Promise<SessionBinding> {
  const def = ARTIFACT_DEFINITIONS[artifactId];
  const instantiated = await instantiateWasmArtifact(
    artifactId,
    bytesOrLoader,
    signal !== undefined ? { signal } : {},
  );
  const newFn = requireExportFn(
    instantiated.rawExports,
    artifactId,
    `${def.exportPrefix}_new`,
  );
  const callFn = requireExportFn(
    instantiated.rawExports,
    artifactId,
    `${def.exportPrefix}_call`,
  );
  const closeFn = requireExportFn(
    instantiated.rawExports,
    artifactId,
    `${def.exportPrefix}_close`,
  );
  const handle = expectReturnNumber(
    Reflect.apply(newFn, undefined, []),
    `${def.exportPrefix}_new`,
  );
  let closed = false;
  return {
    exports: instantiated.exports,
    handle,
    call(requestJson: string, inputs: InputListRef): string {
      if (closed) {
        throw new WasmOfficeError(
          "ClosedSession",
          `${artifactId} session is closed`,
        );
      }
      return expectReturnString(
        Reflect.apply(callFn, undefined, [handle, requestJson, inputs]),
        `${def.exportPrefix}_call`,
      );
    },
    packInputs(
      parts: readonly Uint8Array[],
      uploadSignal?: AbortSignalLike,
    ): InputListRef {
      return packInputs(instantiated.exports, parts, uploadSignal);
    },
    takeOutput(slot: number, downloadSignal?: AbortSignalLike): Uint8Array {
      return downloadBytesChunked(
        instantiated.exports,
        handle,
        slot,
        downloadSignal,
      );
    },
    createCancelScope(opSignal?: AbortSignalLike): CancelScope {
      return createCancelScope(instantiated.exports, opSignal);
    },
    close(): void {
      if (closed) {
        return;
      }
      closed = true;
      instantiated.exports.abi_clear_outputs(handle);
      Reflect.apply(closeFn, undefined, [handle]);
    },
  };
}

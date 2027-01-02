import { STAGING_BYTES } from "./protocol.generated.js";
import { WasmOfficeError } from "./errors.js";

export interface AbortSignalLike {
  readonly aborted: boolean;
  readonly reason?: unknown;
  addEventListener(
    type: "abort",
    listener: () => void,
    options?: { readonly once?: boolean },
  ): void;
  removeEventListener(type: "abort", listener: () => void): void;
}

export interface WasmMemoryLike {
  readonly buffer: ArrayBufferLike;
}

export interface StagingBytesRef {
  readonly __brand?: "StagingBytes";
}

export interface InputListRef {
  readonly __brand?: "InputList";
}

export interface WasmBytesRef {
  readonly __brand?: "WasmBytes";
}

export interface WasmAbiExports {
  readonly abi_memory: WasmMemoryLike;
  abi_version(): number;
  abi_new_bytes(length: number): StagingBytesRef;
  abi_write_bytes(target: StagingBytesRef, offset: number, count: number): void;
  abi_read_bytes(input: WasmBytesRef, offset: number, count: number): void;
  abi_byte_length(input: WasmBytesRef): number;
  abi_new_inputs(): InputListRef;
  abi_push_bytes(inputs: InputListRef, staged: StagingBytesRef): void;
  abi_take_output(handle: number, slot: number): WasmBytesRef;
  abi_clear_outputs(handle: number): void;
  abi_cancel_new(): number;
  abi_cancel_trigger(id: number, reason: string): number;
  abi_cancel_free(id: number): number;
}

export function abortReasonMessage(signal: AbortSignalLike): string {
  const reason = signal.reason;
  if (typeof reason === "string" && reason.length > 0) {
    return reason;
  }
  if (reason instanceof Error && reason.message.length > 0) {
    return reason.message;
  }
  return "cancelled";
}

export function throwIfAborted(signal: AbortSignalLike | undefined): void {
  if (signal !== undefined && signal.aborted) {
    throw new WasmOfficeError("Cancelled", abortReasonMessage(signal));
  }
}

export interface CancelScope {
  readonly cancelId: number;
  dispose(): void;
}

export function createCancelScope(
  exports: WasmAbiExports,
  signal: AbortSignalLike | undefined,
): CancelScope {
  if (signal === undefined) {
    return {
      cancelId: 0,
      dispose() {},
    };
  }
  const cancelId = exports.abi_cancel_new();
  if (signal.aborted) {
    exports.abi_cancel_trigger(cancelId, abortReasonMessage(signal));
  }
  const onAbort = (): void => {
    exports.abi_cancel_trigger(cancelId, abortReasonMessage(signal));
  };
  signal.addEventListener("abort", onAbort, { once: true });
  let disposed = false;
  return {
    cancelId,
    dispose() {
      if (disposed) {
        return;
      }
      disposed = true;
      signal.removeEventListener("abort", onAbort);
      exports.abi_cancel_free(cancelId);
    },
  };
}

/**
 * Copy host bytes into a sealed WasmGC byte buffer via the fixed 64 KiB staging page.
 * Always re-acquires the linear-memory view on every chunk so memory growth never leaves a stale view.
 */
export function uploadBytesChunked(
  exports: WasmAbiExports,
  bytes: Uint8Array,
  signal?: AbortSignalLike,
  stagingLimit: number = STAGING_BYTES,
): StagingBytesRef {
  throwIfAborted(signal);
  const total = bytes.byteLength;
  const maxChunk = Math.min(STAGING_BYTES, Math.max(1, stagingLimit));
  const staged = exports.abi_new_bytes(total);
  for (let offset = 0; offset < total; offset += maxChunk) {
    throwIfAborted(signal);
    const count = Math.min(maxChunk, total - offset);
    const view = new Uint8Array(exports.abi_memory.buffer, 0, count);
    view.set(bytes.subarray(offset, offset + count));
    exports.abi_write_bytes(staged, offset, count);
  }
  return staged;
}

export function packInputs(
  exports: WasmAbiExports,
  parts: readonly Uint8Array[],
  signal?: AbortSignalLike,
  stagingLimit: number = STAGING_BYTES,
): InputListRef {
  const inputs = exports.abi_new_inputs();
  for (const part of parts) {
    const staged = uploadBytesChunked(exports, part, signal, stagingLimit);
    exports.abi_push_bytes(inputs, staged);
  }
  return inputs;
}

/**
 * Take and drain a Wasm output slot through the fixed 64 KiB staging page.
 * Always clears the Wasm output slot immediately and re-acquires the staging view per chunk.
 */
export function downloadBytesChunked(
  exports: WasmAbiExports,
  handle: number,
  slot: number,
  signal?: AbortSignalLike,
  stagingLimit: number = STAGING_BYTES,
): Uint8Array {
  throwIfAborted(signal);
  const maxChunk = Math.min(STAGING_BYTES, Math.max(1, stagingLimit));
  const ref = exports.abi_take_output(handle, slot);
  const total = exports.abi_byte_length(ref);
  const out = new Uint8Array(total);
  for (let offset = 0; offset < total; offset += maxChunk) {
    if (signal !== undefined && signal.aborted) {
      exports.abi_clear_outputs(handle);
      throw new WasmOfficeError("Cancelled", abortReasonMessage(signal));
    }
    const count = Math.min(maxChunk, total - offset);
    exports.abi_read_bytes(ref, offset, count);
    const view = new Uint8Array(exports.abi_memory.buffer, 0, count);
    out.set(view, offset);
  }
  return out;
}

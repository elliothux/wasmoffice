import { sdkAbi } from "@wasmoffice/wasm/engine-source";
import { byteTransportExports } from "./abi/byte-transport.js";
import { DocumentError } from "./abi/session.js";
import { preparedInstances, tryModuleExports } from "./module-reflection.js";

const sha256Pattern = /^[0-9a-f]{64}$/;
const maxEngineBytes = 32 * 1024 * 1024;

declare global {
  namespace WebAssembly {
    interface Module {}
    interface Memory {
      readonly buffer: ArrayBuffer;
    }
    interface CompileOptions {
      builtins?: string[];
      importedStringConstants?: string;
    }
    function compile(
      bytes: ArrayBufferView | ArrayBuffer,
      options?: CompileOptions,
    ): Promise<Module>;
  }
}

export type WasmExports = Readonly<Record<string, unknown>>;

export interface InspectExports extends Readonly<Record<string, unknown>> {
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
  readonly inspect_new: () => unknown;
  readonly inspect_call: (
    context: unknown,
    input: string,
    inputs: unknown,
  ) => string;
  readonly inspect_output: (context: unknown, slot: number) => unknown;
  readonly inspect_close: (context: unknown) => void;
}

export interface EngineSource {
  readonly url: URL;
  readonly build: string;
}

export type EngineInput = EngineSource | Uint8Array | WebAssembly.Module;

declare const engineBrand: unique symbol;
/** An immutable compiled engine; each document owns its context. */
export interface EngineHandle {
  readonly [engineBrand]: true;
}

const modules = new WeakMap<EngineHandle, WebAssembly.Module>();
const builds = new WeakMap<EngineHandle, string>();
const preparations = new WeakMap<
  WebAssembly.Module,
  Promise<WebAssembly.Instance>
>();
const engines = new Map<string, Promise<EngineHandle>>();

/** Share fetch/compile per engine source. Cancellation belongs to each waiter. */
export function loadEngine(
  source: EngineInput,
  signal?: AbortSignal,
): Promise<EngineHandle> {
  signal?.throwIfAborted();
  if (source instanceof WebAssembly.Module)
    return waitForEngine(
      engineHandle(source).catch((cause: unknown) => {
        throw engineFailure(cause);
      }),
      signal,
    );
  if (source instanceof Uint8Array)
    return waitForEngine(
      compileBytes(source, true).catch((cause: unknown) => {
        throw engineFailure(cause);
      }),
      signal,
    );
  if (
    !source.build ||
    !["http:", "https:", "file:"].includes(source.url.protocol)
  )
    return Promise.reject(
      new Error("An absolute engine URL and build identity are required"),
    );
  const key = JSON.stringify([source.url.href, source.build]);
  let shared = engines.get(key);
  if (!shared) {
    const pending = compile(source);
    engines.set(key, pending);
    // The four format engines fit in one realm.
    if (engines.size > 4) engines.delete(engines.keys().next().value!);
    void pending.catch(() => {
      if (engines.get(key) === pending) engines.delete(key);
    });
    shared = pending;
  }
  return waitForEngine(shared, signal);
}

/** @internal Remove a cached engine compilation entry after an asset verification mismatch. */
export function evictCachedEngine(source: EngineSource): void {
  engines.delete(JSON.stringify([source.url.href, source.build]));
}

function waitForEngine(
  pending: Promise<EngineHandle>,
  signal?: AbortSignal,
): Promise<EngineHandle> {
  if (!signal) return pending;
  return new Promise((resolve, reject) => {
    const abort = () => reject(signal.reason);
    signal.addEventListener("abort", abort, { once: true });
    pending
      .then(resolve, reject)
      .finally(() => signal.removeEventListener("abort", abort));
    if (signal.aborted) abort();
  });
}

export async function readBoundedResponseBytes(
  response: Response,
  maxBytes: number,
  label: string,
  part: "engine" | "worker" | "font",
  resource: string,
): Promise<Uint8Array<ArrayBuffer>> {
  const lengthHeader = response.headers.get("content-length");
  if (lengthHeader !== null) {
    const declared = Number(lengthHeader);
    if (Number.isFinite(declared) && declared > maxBytes) {
      throw new DocumentError(
        "engine-load",
        `${label} exceeds ${maxBytes}-byte limit`,
        part,
        -1,
        part,
        { resource },
      );
    }
  }
  if (response.body) {
    const reader = response.body.getReader();
    const chunks: Uint8Array[] = [];
    let total = 0;
    try {
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        total += value.byteLength;
        if (total > maxBytes) {
          await reader.cancel().catch(() => undefined);
          throw new DocumentError(
            "engine-load",
            `${label} exceeds ${maxBytes}-byte limit`,
            part,
            -1,
            part,
            { resource },
          );
        }
        chunks.push(value);
      }
    } finally {
      reader.releaseLock();
    }
    const out = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      out.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return out;
  }
  const bytes = new Uint8Array(await response.arrayBuffer());
  if (bytes.byteLength > maxBytes) {
    throw new DocumentError(
      "engine-load",
      `${label} exceeds ${maxBytes}-byte limit`,
      part,
      -1,
      part,
      { resource },
    );
  }
  return bytes;
}

async function fetchEngineBytes(
  url: URL,
  cache: RequestCache,
): Promise<Uint8Array<ArrayBuffer>> {
  const response = await fetch(url, {
    cache,
    redirect: "error",
  });
  if (!response.ok) throw new Error(`HTTP ${response.status}`);
  return readBoundedResponseBytes(
    response,
    maxEngineBytes,
    "Engine",
    "engine",
    url.href,
  );
}

async function digestSha256Hex(bytes: Uint8Array): Promise<string> {
  if (!globalThis.crypto?.subtle) {
    throw new Error("Web Crypto SHA-256 unavailable for engine check");
  }
  const copy =
    bytes.buffer instanceof ArrayBuffer &&
    bytes.byteOffset === 0 &&
    bytes.byteLength === bytes.buffer.byteLength
      ? (bytes as Uint8Array<ArrayBuffer>)
      : new Uint8Array(bytes);
  return Array.from(
    new Uint8Array(await crypto.subtle.digest("SHA-256", copy)),
    (byte) => byte.toString(16).padStart(2, "0"),
  ).join("");
}

async function compile(source: EngineSource): Promise<EngineHandle> {
  try {
    let bytes = await fetchEngineBytes(source.url, "default");
    if (sha256Pattern.test(source.build)) {
      let actual = await digestSha256Hex(bytes);
      if (actual !== source.build) {
        bytes = await fetchEngineBytes(source.url, "reload");
        actual = await digestSha256Hex(bytes);
        if (actual !== source.build) {
          throw new Error(
            `SHA-256 mismatch: expected ${source.build}, got ${actual}`,
          );
        }
      }
    }
    const handle = await compileBytes(bytes);
    builds.set(handle, source.build);
    return handle;
  } catch (cause) {
    throw engineFailure(cause, source.url.href);
  }
}

function engineFailure(cause: unknown, resource?: string): DocumentError {
  const reason = cause instanceof Error ? cause.message : String(cause);
  return new DocumentError(
    "engine-load",
    `Cannot load Wasm engine${resource ? ` from ${resource}` : ""}: ${reason}`,
    "",
    -1,
    "engine",
    { cause, resource },
  );
}

async function compileBytes(
  bytes: ArrayBuffer | Uint8Array,
  identify = false,
): Promise<EngineHandle> {
  const input: Uint8Array<ArrayBuffer> | ArrayBuffer =
    bytes instanceof Uint8Array
      ? bytes.buffer instanceof ArrayBuffer
        ? (bytes as Uint8Array<ArrayBuffer>)
        : new Uint8Array(bytes)
      : bytes;
  const handle = await engineHandle(
    await WebAssembly.compile(input, {
      builtins: ["js-string"],
      importedStringConstants: "_",
    }),
    input.byteLength,
  );
  if (identify && globalThis.crypto?.subtle)
    builds.set(
      handle,
      Array.from(
        new Uint8Array(await crypto.subtle.digest("SHA-256", input)),
        (byte) => byte.toString(16).padStart(2, "0"),
      ).join(""),
    );
  return handle;
}

/** @internal Raw compiled modules have no persistent build identity. */
export function engineBuild(handle: EngineHandle): string | undefined {
  return builds.get(handle);
}

/** Return the build identity (SHA-256 or build tag) associated with a compiled engine handle. */
export function engineBuildOf(handle: EngineHandle): string | undefined {
  return builds.get(handle);
}

function prepareInstance(
  module: WebAssembly.Module,
): Promise<WebAssembly.Instance> {
  const existing = preparedInstances.get(module);
  if (existing) return Promise.resolve(existing);
  let pending = preparations.get(module);
  if (!pending) {
    pending = WebAssembly.instantiate(module, {})
      .then((instance) => {
        const cached = preparedInstances.get(module);
        if (cached) return cached;
        preparedInstances.set(module, instance);
        return instance;
      })
      .finally(() => preparations.delete(module));
    preparations.set(module, pending);
  }
  return pending;
}

async function engineHandle(
  module: WebAssembly.Module,
  byteLength?: number,
): Promise<EngineHandle> {
  const moduleExports = tryModuleExports(module);
  if (moduleExports !== undefined) {
    if (
      !moduleExports.some(
        (entry) => entry.name === "abi_version" && entry.kind === "function",
      )
    )
      throw new Error("Missing engine ABI export");
    // Chromium caps synchronous main-thread instantiation at 8 MiB.
    if (
      typeof window !== "undefined" &&
      (byteLength === undefined || byteLength > 8 * 1024 * 1024) &&
      !preparedInstances.has(module)
    ) {
      await prepareInstance(module);
    }
  } else {
    // Safari 27.2 JSC throws on Module.exports for WasmGC/js-string modules.
    const instance = await prepareInstance(module);
    if (typeof instance.exports.abi_version !== "function")
      throw new Error("Missing engine ABI export");
  }
  const handle = Object.freeze({}) as EngineHandle;
  modules.set(handle, module);
  return handle;
}

/** Worker initialization clones this Module without transferring or recompiling it. */
export function engineModule(handle: EngineHandle): WebAssembly.Module {
  const module = modules.get(handle);
  if (!module) throw new Error("Invalid engine handle");
  return module;
}

export function instantiateEngine(
  module: WebAssembly.Module,
  format: "docx" | "xlsx" | "pptx" | "pdf",
): { exports: WasmExports; context: unknown } {
  const required = [
    "abi_version",
    ...byteTransportExports,
    `${format}_new`,
    `${format}_call`,
    `${format}_output`,
    `${format}_add_font`,
    `${format}_close`,
  ];
  const moduleExports = tryModuleExports(module);
  if (moduleExports) {
    for (const name of required) {
      if (
        !moduleExports.some(
          (entry) => entry.name === name && entry.kind === "function",
        )
      )
        throw new Error(`Missing ${name} export`);
    }
  }
  const instance =
    preparedInstances.get(module) ?? new WebAssembly.Instance(module, {});
  if (!moduleExports) {
    for (const name of required) {
      if (typeof instance.exports[name] !== "function")
        throw new Error(`Missing ${name} export`);
    }
  }
  const version = instance.exports.abi_version;
  const create = instance.exports[`${format}_new`];
  if (
    typeof version !== "function" ||
    version() !== sdkAbi ||
    typeof create !== "function"
  )
    throw new Error("Unsupported engine ABI");
  preparedInstances.set(module, instance);
  return { exports: instance.exports, context: create() };
}

const inspectRequiredFunctions = [
  "abi_version",
  ...byteTransportExports,
  "inspect_new",
  "inspect_call",
  "inspect_output",
  "inspect_close",
] as const;

function isInspectExports(
  exports: WebAssembly.Exports,
): exports is WebAssembly.Exports & InspectExports {
  if (!(exports.abi_memory instanceof WebAssembly.Memory)) return false;
  for (const name of inspectRequiredFunctions) {
    if (typeof exports[name] !== "function") return false;
  }
  return true;
}

export function instantiateInspect(handle: EngineHandle): InspectExports {
  const module = engineModule(handle);
  const moduleExports = tryModuleExports(module);
  if (moduleExports) {
    for (const name of inspectRequiredFunctions) {
      if (
        !moduleExports.some(
          (entry) => entry.name === name && entry.kind === "function",
        )
      ) {
        throw new Error(`Missing ${name} export`);
      }
    }
    if (
      !moduleExports.some(
        (entry) => entry.name === "abi_memory" && entry.kind === "memory",
      )
    ) {
      throw new Error("Missing abi_memory export");
    }
  }
  const instance =
    preparedInstances.get(module) ?? new WebAssembly.Instance(module, {});
  if (!moduleExports) {
    for (const name of inspectRequiredFunctions) {
      if (typeof instance.exports[name] !== "function") {
        throw new Error(`Missing ${name} export`);
      }
    }
    if (!(instance.exports.abi_memory instanceof WebAssembly.Memory)) {
      throw new Error("Missing abi_memory export");
    }
  }
  const version = instance.exports.abi_version;
  if (typeof version !== "function" || version() !== sdkAbi) {
    throw new Error("Unsupported inspect engine ABI");
  }
  if (!isInspectExports(instance.exports)) {
    throw new Error("Invalid inspect engine exports");
  }
  preparedInstances.set(module, instance);
  return instance.exports;
}

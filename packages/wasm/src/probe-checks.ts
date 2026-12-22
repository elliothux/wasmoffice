import { DocumentError } from "./abi/session.js";
import type { EditorResourceInput } from "./assets.js";

export type RuntimeDiagnosticCode =
  | "wasm-gc-unsupported"
  | "csp-wasm-blocked"
  | "worker-unsupported"
  | "csp-worker-blocked"
  | "worker-transfer-failed";

export interface WorkerProbeResult {
  readonly ok: boolean;
  readonly retryable?: boolean;
  readonly code?:
    "worker-unsupported" | "csp-worker-blocked" | "worker-transfer-failed";
  readonly message?: string;
}

// Minimal valid WasmGC + js-string + importedStringConstants("_") module returning 42.
const wasmGcProbeBytes = new Uint8Array([
  0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00, 0x01, 0x0e, 0x03, 0x5f, 0x01,
  0x7f, 0x00, 0x60, 0x01, 0x6f, 0x01, 0x7f, 0x60, 0x00, 0x01, 0x7f, 0x02, 0x21,
  0x02, 0x0e, 0x77, 0x61, 0x73, 0x6d, 0x3a, 0x6a, 0x73, 0x2d, 0x73, 0x74, 0x72,
  0x69, 0x6e, 0x67, 0x06, 0x6c, 0x65, 0x6e, 0x67, 0x74, 0x68, 0x00, 0x01, 0x01,
  0x5f, 0x02, 0x68, 0x69, 0x03, 0x6f, 0x00, 0x03, 0x02, 0x01, 0x02, 0x07, 0x09,
  0x01, 0x05, 0x70, 0x72, 0x6f, 0x62, 0x65, 0x00, 0x01, 0x0a, 0x12, 0x01, 0x10,
  0x00, 0x41, 0x28, 0xfb, 0x00, 0x00, 0xfb, 0x02, 0x00, 0x00, 0x23, 0x00, 0x10,
  0x00, 0x6a, 0x0b,
]);

export function isAbortError(error: unknown, signal?: AbortSignal): boolean {
  if (signal?.aborted) return true;
  if (error instanceof DocumentError && error.code === "aborted") return true;
  return (
    typeof error === "object" &&
    error !== null &&
    "name" in error &&
    (error as { name?: unknown }).name === "AbortError"
  );
}

export function isCspError(error: unknown): boolean {
  if (error instanceof EvalError) return true;
  if (typeof error !== "object" || error === null) return false;
  const name =
    "name" in error ? String((error as { name?: unknown }).name) : "";
  const msg =
    "message" in error ? String((error as { message?: unknown }).message) : "";
  return (
    name === "SecurityError" ||
    /csp|content security policy|unsafe-eval|wasm-unsafe-eval|worker-src|refused to/i.test(
      msg,
    )
  );
}

export function currentPageOrigin(): string | undefined {
  const origin = globalThis.location?.origin;
  return typeof origin === "string" && origin.length > 0 && origin !== "null"
    ? origin
    : undefined;
}

export function isSameOriginWorkerConfigured(
  resources: EditorResourceInput | undefined,
): boolean {
  if (!resources) return false;
  const pageOrigin = currentPageOrigin();
  const matchesOrigin = (url: URL): boolean =>
    pageOrigin === undefined || url.origin === pageOrigin;
  if ("engine" in resources) return matchesOrigin(resources.workerUrl);
  if ("kind" in resources && resources.kind === "cdn") {
    return matchesOrigin(resources.workerUrl ?? resources.origin);
  }
  const dir = resources.directory;
  if (dir instanceof URL) return matchesOrigin(dir);
  if (typeof dir === "string") {
    if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(dir)) return true;
    try {
      return matchesOrigin(new URL(dir));
    } catch {
      return false;
    }
  }
  return false;
}

export async function probeWasmGc(): Promise<{
  readonly ok: boolean;
  readonly code?: "wasm-gc-unsupported" | "csp-wasm-blocked";
  readonly message?: string;
}> {
  if (
    typeof WebAssembly === "undefined" ||
    typeof WebAssembly.compile !== "function" ||
    typeof WebAssembly.instantiate !== "function"
  ) {
    return {
      ok: false,
      code: "wasm-gc-unsupported",
      message: "WebAssembly runtime is unavailable",
    };
  }
  try {
    const mod = await WebAssembly.compile(wasmGcProbeBytes, {
      builtins: ["js-string"],
      importedStringConstants: "_",
    });
    const instance = await WebAssembly.instantiate(mod, {});
    const probe = instance.exports.probe;
    if (typeof probe !== "function" || probe() !== 42) {
      return {
        ok: false,
        code: "wasm-gc-unsupported",
        message: "WasmGC js-string probe returned an unexpected value",
      };
    }
    return { ok: true };
  } catch (error) {
    return {
      ok: false,
      code: isCspError(error) ? "csp-wasm-blocked" : "wasm-gc-unsupported",
      message: error instanceof Error ? error.message : String(error),
    };
  }
}

const moduleWorkerHeartbeatBytes = [0x57, 0x4f, 0x31, 0x00] as const;

async function probeModuleWorker(
  workerUrl: URL,
  signal?: AbortSignal,
): Promise<WorkerProbeResult> {
  signal?.throwIfAborted();
  if (typeof Worker !== "function") {
    return {
      ok: false,
      code: "worker-unsupported",
      message: "Web Worker API is unavailable",
    };
  }
  const pageOrigin = currentPageOrigin();
  if (pageOrigin !== undefined && workerUrl.origin !== pageOrigin) {
    return {
      ok: false,
      code: "csp-worker-blocked",
      message: `Cross-origin module Worker URL (${workerUrl.origin}) violates browser same-origin policy`,
    };
  }
  let worker: Worker;
  try {
    worker = new Worker(workerUrl.href, { type: "module" });
  } catch (error) {
    const isCsp = isCspError(error);
    return {
      ok: false,
      retryable: !isCsp,
      code: isCsp ? "csp-worker-blocked" : "worker-transfer-failed",
      message: error instanceof Error ? error.message : String(error),
    };
  }
  try {
    return await new Promise<WorkerProbeResult>((resolve, reject) => {
      let settled = false;
      const cleanup = () => {
        clearTimeout(timer);
        worker.removeEventListener("message", onMessage);
        worker.removeEventListener("error", onError);
        worker.removeEventListener("messageerror", onMessageError);
        signal?.removeEventListener("abort", onAbort);
      };
      const finish = (result: WorkerProbeResult) => {
        if (settled) return;
        settled = true;
        cleanup();
        resolve(result);
      };
      const onAbort = () => {
        if (settled) return;
        settled = true;
        cleanup();
        reject(signal?.reason);
      };
      const onMessage = (event: MessageEvent<unknown>) => {
        const data = event.data;
        if (
          typeof data === "object" &&
          data !== null &&
          (data as { operation?: unknown }).operation === "heartbeat"
        ) {
          const payload = (data as { payload?: unknown }).payload;
          if (
            payload instanceof Uint8Array &&
            payload.byteLength === moduleWorkerHeartbeatBytes.length &&
            moduleWorkerHeartbeatBytes.every(
              (byte, idx) => payload[idx] === byte,
            )
          ) {
            finish({ ok: true });
            return;
          }
        }
        finish({
          ok: false,
          retryable: true,
          code: "worker-transfer-failed",
          message: "Module Worker heartbeat verification failed",
        });
      };
      const onError = (event: ErrorEvent) => {
        const msg = event.message || "Module Worker initialization failed";
        finish({
          ok: false,
          retryable: true,
          code: isCspError(event.error ?? new Error(msg))
            ? "csp-worker-blocked"
            : "worker-transfer-failed",
          message: msg,
        });
      };
      const onMessageError = () =>
        finish({
          ok: false,
          retryable: true,
          code: "worker-transfer-failed",
          message: "Module Worker message deserialization failed",
        });
      const timer = setTimeout(
        () =>
          finish({
            ok: false,
            retryable: true,
            code: "worker-transfer-failed",
            message: "Module Worker heartbeat probe timed out",
          }),
        2000,
      );
      signal?.addEventListener("abort", onAbort, { once: true });
      worker.addEventListener("message", onMessage);
      worker.addEventListener("error", onError);
      worker.addEventListener("messageerror", onMessageError);
      try {
        const probeBytes = new Uint8Array(moduleWorkerHeartbeatBytes);
        worker.postMessage({ operation: "heartbeat", payload: probeBytes }, [
          probeBytes.buffer,
        ]);
      } catch (error) {
        finish({
          ok: false,
          retryable: true,
          code: "worker-transfer-failed",
          message: error instanceof Error ? error.message : String(error),
        });
      }
    });
  } finally {
    worker.terminate();
  }
}

export async function probeWorkerTransfer(
  signal?: AbortSignal,
  moduleWorkerUrl?: URL,
): Promise<WorkerProbeResult> {
  if (moduleWorkerUrl) {
    return probeModuleWorker(moduleWorkerUrl, signal);
  }
  signal?.throwIfAborted();
  if (
    typeof Worker !== "function" ||
    typeof Blob !== "function" ||
    typeof URL?.createObjectURL !== "function" ||
    typeof URL?.revokeObjectURL !== "function"
  ) {
    return {
      ok: false,
      code: "worker-unsupported",
      message: "Web Worker or Blob URL API is unavailable",
    };
  }
  const source =
    "self.onmessage=function(e){var d=e.data;if(d instanceof ArrayBuffer){self.postMessage(d,[d]);}else{self.postMessage(null);}};";
  const blobUrl = URL.createObjectURL(
    new Blob([source], { type: "text/javascript" }),
  );
  let worker: Worker | undefined;
  try {
    worker = new Worker(blobUrl);
  } catch (error) {
    URL.revokeObjectURL(blobUrl);
    return {
      ok: false,
      code: isCspError(error) ? "csp-worker-blocked" : "worker-transfer-failed",
      message: error instanceof Error ? error.message : String(error),
    };
  }
  try {
    return await new Promise<WorkerProbeResult>((resolve, reject) => {
      let settled = false;
      const cleanup = () => {
        clearTimeout(timer);
        worker?.removeEventListener("message", onMessage);
        worker?.removeEventListener("error", onError);
        worker?.removeEventListener("messageerror", onMessageError);
        signal?.removeEventListener("abort", onAbort);
      };
      const finish = (result: WorkerProbeResult) => {
        if (settled) return;
        settled = true;
        cleanup();
        resolve(result);
      };
      const onAbort = () => {
        if (settled) return;
        settled = true;
        cleanup();
        reject(signal?.reason);
      };
      const onMessage = (event: MessageEvent<unknown>) => {
        const data = event.data;
        if (data instanceof ArrayBuffer && data.byteLength === 16) {
          const view = new Uint8Array(data);
          if (view[0] === 0x57 && view[15] === 0x4f) {
            finish({ ok: true });
            return;
          }
        }
        finish({
          ok: false,
          code: "worker-transfer-failed",
          message: "Worker ArrayBuffer transfer verification failed",
        });
      };
      const onError = (event: ErrorEvent) => {
        const msg = event.message || "Worker initialization failed";
        finish({
          ok: false,
          code: isCspError(event.error ?? new Error(msg))
            ? "csp-worker-blocked"
            : "worker-transfer-failed",
          message: msg,
        });
      };
      const onMessageError = () =>
        finish({
          ok: false,
          code: "worker-transfer-failed",
          message: "Worker message deserialization failed",
        });
      const timer = setTimeout(
        () =>
          finish({
            ok: false,
            code: "worker-transfer-failed",
            message: "Worker transfer probe timed out",
          }),
        2000,
      );
      signal?.addEventListener("abort", onAbort, { once: true });
      worker.addEventListener("message", onMessage);
      worker.addEventListener("error", onError);
      worker.addEventListener("messageerror", onMessageError);
      const payload = new Uint8Array(16);
      payload[0] = 0x57;
      payload[15] = 0x4f;
      const buffer = payload.buffer;
      worker.postMessage(buffer, [buffer]);
    });
  } finally {
    worker.terminate();
    URL.revokeObjectURL(blobUrl);
  }
}

export function probeCanvasSurfaces(): {
  readonly offscreenCanvas2d: boolean;
  readonly canvas2d: boolean;
} {
  let offscreenCanvas2d = false;
  if (typeof OffscreenCanvas === "function") {
    try {
      const ctx = new OffscreenCanvas(1, 1).getContext("2d");
      if (ctx) {
        ctx.fillRect(0, 0, 1, 1);
        ctx.measureText("a");
        offscreenCanvas2d = true;
      }
    } catch {
      offscreenCanvas2d = false;
    }
  }
  let canvas2d = false;
  if (
    typeof document !== "undefined" &&
    typeof document.createElement === "function"
  ) {
    try {
      const ctx = document.createElement("canvas").getContext("2d");
      if (ctx) {
        ctx.fillRect(0, 0, 1, 1);
        ctx.measureText("a");
        canvas2d = true;
      }
    } catch {
      canvas2d = false;
    }
  }
  return { offscreenCanvas2d, canvas2d };
}

export function probeFontFace(): boolean {
  if (typeof FontFace !== "function") return false;
  try {
    return (
      new FontFace("wasmoffice-probe", new Uint8Array(0)).family ===
      "wasmoffice-probe"
    );
  } catch {
    return false;
  }
}

export function probeCompositionEvent(): boolean {
  if (typeof CompositionEvent !== "function") return false;
  try {
    return (
      new CompositionEvent("compositionupdate", { data: "a" }).data === "a"
    );
  } catch {
    return false;
  }
}

export async function probeReadableStream(): Promise<boolean> {
  if (typeof ReadableStream !== "function") return false;
  try {
    const reader = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(new Uint8Array([1]));
        controller.close();
      },
    }).getReader();
    try {
      const first = await reader.read();
      return (
        !first.done &&
        first.value instanceof Uint8Array &&
        first.value.byteLength === 1
      );
    } finally {
      reader.releaseLock();
    }
  } catch {
    return false;
  }
}

export async function probeMessageChannel(
  signal?: AbortSignal,
): Promise<boolean> {
  if (typeof MessageChannel !== "function") return false;
  signal?.throwIfAborted();
  const channel = new MessageChannel();
  try {
    return await new Promise<boolean>((resolve, reject) => {
      let settled = false;
      const done = (ok: boolean) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        signal?.removeEventListener("abort", onAbort);
        resolve(ok);
      };
      const onAbort = () => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        reject(signal?.reason);
      };
      const timer = setTimeout(() => done(false), 500);
      signal?.addEventListener("abort", onAbort, { once: true });
      channel.port2.onmessage = (ev: MessageEvent<unknown>) => {
        done(
          typeof ev.data === "object" &&
            ev.data !== null &&
            (ev.data as { probe?: unknown }).probe === 1,
        );
      };
      channel.port1.postMessage({ probe: 1 });
    });
  } finally {
    channel.port1.close();
    channel.port2.close();
  }
}

export function probeBlobSliceAndFetch(): boolean {
  if (
    typeof Blob !== "function" ||
    typeof Blob.prototype.slice !== "function" ||
    typeof fetch !== "function" ||
    typeof Request !== "function" ||
    typeof Response !== "function"
  ) {
    return false;
  }
  try {
    const sliced = new Blob([new Uint8Array([1, 2, 3])]).slice(1, 3);
    return sliced.size === 2 && new Response(sliced).body !== null;
  } catch {
    return false;
  }
}

export async function probeCryptoSubtle(): Promise<boolean> {
  if (typeof globalThis.crypto?.subtle?.digest !== "function") return false;
  try {
    return (
      (await crypto.subtle.digest("SHA-256", new Uint8Array([1])))
        .byteLength === 32
    );
  } catch {
    return false;
  }
}

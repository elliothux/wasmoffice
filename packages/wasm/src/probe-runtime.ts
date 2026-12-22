import { sdkAbi, sdkVersion } from "@wasmoffice/wasm/engine-source";
import { DocumentError } from "./abi/session.js";
import {
  loadInspectWasm,
  resolveBrowserResources,
  type EditorResourceInput,
  type OfficeFormat,
} from "./assets.js";
import type {
  InspectCapability,
  InspectCapabilityAction,
  InspectCapabilityStatus,
  InspectDiagnostic,
} from "./inspect.js";
import { engineBuildOf } from "./loader.js";

export type RuntimeTarget = "web" | "server";
export type RuntimeKind = "browser" | "node" | "bun" | "other";

export interface RuntimeIdentity {
  readonly kind: RuntimeKind;
  readonly version?: string;
}

export interface RuntimeAssetStatus {
  readonly status: "ready" | "missing" | "mismatch" | "skipped" | "error";
  readonly source?: string;
  readonly format?: OfficeFormat;
  readonly reason?: string;
}

export type RuntimeDiagnostic = InspectDiagnostic;

export interface ServerProbeResult {
  readonly workerThreads?: boolean;
  readonly fileIo?: boolean;
  readonly assets?: RuntimeAssetStatus;
  readonly missing?: readonly string[];
  readonly retryable?: boolean;
  readonly diagnostics?: readonly RuntimeDiagnostic[];
}

export type ServerProbeHook = (context: {
  readonly format?: OfficeFormat;
  readonly signal?: AbortSignal;
}) => Promise<ServerProbeResult> | ServerProbeResult;

export interface RuntimeProbeOptions {
  readonly target?: RuntimeTarget;
  readonly format?: OfficeFormat;
  readonly resources?: EditorResourceInput;
  readonly signal?: AbortSignal;
  readonly serverProbes?: ServerProbeHook;
}

export interface RuntimeProbeReport {
  readonly target: RuntimeTarget;
  readonly runtime: RuntimeIdentity;
  readonly canView: boolean;
  readonly canEdit: boolean;
  readonly canSave: boolean;
  readonly canRender: boolean;
  readonly canExtract: boolean;
  readonly capabilities: readonly InspectCapability[];
  readonly assets: RuntimeAssetStatus;
  readonly missing: readonly string[];
  readonly retryable: boolean;
  readonly diagnostics: readonly RuntimeDiagnostic[];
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

const runtimeProbeCache = new Map<string, RuntimeProbeReport>();
const serverHookIds = new WeakMap<ServerProbeHook, number>();
let nextServerHookId = 1;

export function clearRuntimeProbeCache(): void {
  runtimeProbeCache.clear();
}

function isAbortError(error: unknown, signal?: AbortSignal): boolean {
  if (signal?.aborted) return true;
  if (error instanceof DocumentError && error.code === "aborted") return true;
  return (
    typeof error === "object" &&
    error !== null &&
    "name" in error &&
    (error as { name?: unknown }).name === "AbortError"
  );
}

function isCspError(error: unknown): boolean {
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

function detectRuntimeIdentity(target: RuntimeTarget): RuntimeIdentity {
  const versions =
    typeof process === "object" &&
    process !== null &&
    typeof process.versions === "object" &&
    process.versions !== null
      ? process.versions
      : undefined;
  if (typeof versions?.bun === "string" && versions.bun.length > 0)
    return { kind: "bun", version: versions.bun };
  if (typeof versions?.node === "string" && versions.node.length > 0)
    return { kind: "node", version: versions.node };
  if (target === "web" || typeof window !== "undefined")
    return { kind: "browser" };
  return { kind: "other" };
}

async function probeWasmGc(): Promise<{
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

type WorkerProbeResult = {
  readonly ok: boolean;
  readonly code?:
    "worker-unsupported" | "csp-worker-blocked" | "worker-transfer-failed";
  readonly message?: string;
};

async function probeWorkerTransfer(
  signal?: AbortSignal,
): Promise<WorkerProbeResult> {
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

function probeCanvasSurfaces(): {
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

function probeFontFace(): boolean {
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

function probeCompositionEvent(): boolean {
  if (typeof CompositionEvent !== "function") return false;
  try {
    return (
      new CompositionEvent("compositionupdate", { data: "a" }).data === "a"
    );
  } catch {
    return false;
  }
}

async function probeReadableStream(): Promise<boolean> {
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

async function probeMessageChannel(signal?: AbortSignal): Promise<boolean> {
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

function probeBlobSliceAndFetch(): boolean {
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

async function probeCryptoSubtle(): Promise<boolean> {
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

async function probeAssets(
  resources: EditorResourceInput | undefined,
  format: OfficeFormat | undefined,
  signal?: AbortSignal,
): Promise<{
  readonly assets: RuntimeAssetStatus;
  readonly retryable: boolean;
  readonly diagnostic?: RuntimeDiagnostic;
}> {
  if (!resources) return { assets: { status: "skipped" }, retryable: false };
  if ("engine" in resources) {
    return {
      assets: {
        status: "ready",
        ...(format !== undefined ? { format } : {}),
        source: resources.workerUrl.href,
      },
      retryable: false,
    };
  }
  try {
    if (format !== undefined) {
      const loaded = await resolveBrowserResources(format, resources, signal);
      return {
        assets: { status: "ready", format, source: loaded.workerUrl.href },
        retryable: false,
      };
    }
    await loadInspectWasm(resources, signal);
    return { assets: { status: "ready" }, retryable: false };
  } catch (error) {
    if (isAbortError(error, signal)) throw error;
    const message = error instanceof Error ? error.message : String(error);
    const resource =
      error instanceof DocumentError ? error.resource : undefined;
    const status = /mismatch|incompatible|invalid|unsafe|escaped|exceeds/i.test(
      message,
    )
      ? "mismatch"
      : /Missing .*\(404\)|Missing SDK asset manifest/i.test(message)
        ? "missing"
        : "error";
    const code =
      status === "mismatch"
        ? "asset-mismatch"
        : status === "missing"
          ? "asset-missing"
          : "asset-load-failed";
    const action =
      status === "mismatch"
        ? "redeploy-matching-assets"
        : status === "missing"
          ? "copy-static-assets"
          : "retry";
    return {
      assets: {
        status,
        ...(format !== undefined ? { format } : {}),
        ...(resource !== undefined ? { source: resource } : {}),
        reason: message,
      },
      retryable: status === "error",
      diagnostic: {
        code,
        severity: "error",
        part: resource ?? "",
        message,
        action,
      },
    };
  }
}

function resourceCacheKey(resources: EditorResourceInput | undefined): string {
  if (!resources) return "none";
  if ("engine" in resources)
    return `preloaded:${engineBuildOf(resources.engine) ?? ""}:${resources.workerUrl.href}`;
  if ("kind" in resources) {
    return resources.kind === "cdn"
      ? `cdn:${resources.origin.origin}:${resources.version}:${resources.pathPrefix}`
      : `static:${String(resources.directory)}`;
  }
  return `dir:${String(resources.directory)}`;
}

function hookCacheKey(hook: ServerProbeHook | undefined): string {
  if (!hook) return "none";
  let id = serverHookIds.get(hook);
  if (id === undefined) {
    id = nextServerHookId++;
    serverHookIds.set(hook, id);
  }
  return String(id);
}

function pushMissing(target: string[], item: string): void {
  if (item.length > 0 && !target.includes(item)) target.push(item);
}

function cap(
  action: InspectCapabilityAction,
  status: InspectCapabilityStatus,
  reason?: string,
  scope?: string,
  requiredResources: readonly string[] = [],
): InspectCapability {
  return {
    action,
    status,
    ...(reason !== undefined ? { reason } : {}),
    ...(scope !== undefined ? { scope } : {}),
    requiredResources,
  };
}

export async function probeRuntime(
  options?: RuntimeProbeOptions,
): Promise<RuntimeProbeReport> {
  const signal = options?.signal;
  signal?.throwIfAborted();
  const target: RuntimeTarget =
    options?.target ?? (typeof window !== "undefined" ? "web" : "server");
  const cacheKey = JSON.stringify([
    target,
    options?.format ?? "*",
    resourceCacheKey(options?.resources),
    hookCacheKey(options?.serverProbes),
    sdkVersion,
    sdkAbi,
  ]);
  const cached = runtimeProbeCache.get(cacheKey);
  if (cached) return cached;

  const runtime = detectRuntimeIdentity(target);
  const diagnostics: RuntimeDiagnostic[] = [];
  const missing: string[] = [];
  let retryable = false;

  const wasmProbe = await probeWasmGc();
  signal?.throwIfAborted();
  if (!wasmProbe.ok) {
    const code = wasmProbe.code ?? "wasm-gc-unsupported";
    pushMissing(missing, code);
    diagnostics.push({
      code,
      severity: "error",
      part: "runtime",
      message:
        wasmProbe.message ?? "WasmGC with js-string builtins is unsupported",
      action:
        code === "csp-wasm-blocked"
          ? "allow-wasm-unsafe-eval"
          : "upgrade-runtime",
    });
  }

  let workerOk = true;
  let offscreenCanvas2d = true;
  let canvas2d = true;
  let fontFaceOk = true;
  let compositionEventOk = true;
  const readableStreamOk = await probeReadableStream();
  let messageChannelOk = true;
  let blobFetchOk = true;
  let fileIoOk = true;
  const cryptoOk = await probeCryptoSubtle();
  signal?.throwIfAborted();

  if (target === "web") {
    const workerRes = await probeWorkerTransfer(signal);
    signal?.throwIfAborted();
    workerOk = workerRes.ok;
    if (!workerRes.ok) {
      const code = workerRes.code ?? "worker-transfer-failed";
      pushMissing(missing, code);
      diagnostics.push({
        code,
        severity: "error",
        part: "worker",
        message: workerRes.message ?? "Worker transfer probe failed",
        action:
          code === "csp-worker-blocked"
            ? "allow-worker-src"
            : "check-worker-runtime",
      });
    }
    const canvasRes = probeCanvasSurfaces();
    offscreenCanvas2d = canvasRes.offscreenCanvas2d;
    canvas2d = canvasRes.canvas2d;
    if (!offscreenCanvas2d) {
      pushMissing(missing, canvas2d ? "offscreen-canvas" : "canvas-2d");
      diagnostics.push({
        code: canvas2d
          ? "offscreen-canvas-unsupported"
          : "canvas-2d-unsupported",
        severity: canvas2d ? "warning" : "error",
        part: "render",
        message: canvas2d
          ? "OffscreenCanvas 2D is unavailable; falling back to DOM Canvas2D"
          : "Canvas 2D rendering surface is unavailable",
        action: canvas2d ? "use-dom-canvas" : "upgrade-runtime",
      });
    }
    fontFaceOk = probeFontFace();
    if (!fontFaceOk) {
      pushMissing(missing, "font-face");
      diagnostics.push({
        code: "font-face-unsupported",
        severity: "warning",
        part: "font",
        message: "FontFace API is unavailable",
        action: "use-fallback-fonts",
      });
    }
    compositionEventOk = probeCompositionEvent();
    if (!compositionEventOk) {
      pushMissing(missing, "composition-event");
      diagnostics.push({
        code: "composition-event-unsupported",
        severity: "warning",
        part: "input",
        message: "CompositionEvent IME input is unavailable",
        action: "disable-ime-composition",
      });
    }
    messageChannelOk = await probeMessageChannel(signal);
    signal?.throwIfAborted();
    if (!messageChannelOk) {
      pushMissing(missing, "message-channel");
      diagnostics.push({
        code: "message-channel-unsupported",
        severity: "warning",
        part: "stream",
        message: "MessageChannel streaming transport is unavailable",
        action: "check-runtime",
      });
    }
    blobFetchOk = probeBlobSliceAndFetch();
    if (!blobFetchOk) {
      pushMissing(missing, "blob-fetch");
      diagnostics.push({
        code: "blob-fetch-unsupported",
        severity: "error",
        part: "io",
        message: "Blob.slice or Fetch API is unavailable",
        action: "upgrade-runtime",
      });
    }
  }

  if (!readableStreamOk) {
    pushMissing(missing, "readable-stream");
    diagnostics.push({
      code: "readable-stream-unsupported",
      severity: "error",
      part: "stream",
      message: "ReadableStream is unavailable",
      action: "upgrade-runtime",
    });
  }
  if (!cryptoOk) {
    pushMissing(missing, "web-crypto");
    diagnostics.push({
      code: "web-crypto-unsupported",
      severity: "warning",
      part: "security",
      message: "Web Crypto SHA-256 digest is unavailable",
      action: "use-secure-context",
    });
  }

  const assetCheck = await probeAssets(
    options?.resources,
    options?.format,
    signal,
  );
  signal?.throwIfAborted();
  let assets = assetCheck.assets;
  if (assetCheck.retryable) retryable = true;
  if (assetCheck.diagnostic) {
    diagnostics.push(assetCheck.diagnostic);
    pushMissing(missing, assetCheck.diagnostic.code);
  }

  if (target === "server" && options?.serverProbes) {
    const hookRes = await options.serverProbes({
      ...(options.format !== undefined ? { format: options.format } : {}),
      ...(signal !== undefined ? { signal } : {}),
    });
    signal?.throwIfAborted();
    if (hookRes.workerThreads === false) {
      workerOk = false;
      pushMissing(missing, "worker-threads");
      diagnostics.push({
        code: "worker-threads-unsupported",
        severity: "error",
        part: "worker",
        message: "Node worker_threads pool is unavailable",
        action: "enable-worker-threads",
      });
    }
    if (hookRes.fileIo === false) {
      fileIoOk = false;
      pushMissing(missing, "file-io");
      diagnostics.push({
        code: "file-io-unsupported",
        severity: "error",
        part: "io",
        message: "Host file I/O probe failed",
        action: "check-permissions",
      });
    }
    if (hookRes.assets) {
      assets = hookRes.assets;
      if (
        assets.status === "missing" ||
        assets.status === "mismatch" ||
        assets.status === "error"
      )
        pushMissing(missing, `asset-${assets.status}`);
    }
    if (hookRes.retryable) retryable = true;
    for (const item of hookRes.missing ?? []) pushMissing(missing, item);
    for (const diag of hookRes.diagnostics ?? []) diagnostics.push(diag);
  }

  const assetsReady = assets.status === "ready" || assets.status === "skipped";
  const canView = wasmProbe.ok && workerOk && assetsReady;
  const canRender =
    canView && (target === "server" || offscreenCanvas2d || canvas2d);
  const canEdit = canView && canRender;
  const canSave =
    canView &&
    readableStreamOk &&
    (target === "server" ? fileIoOk : blobFetchOk);
  const canExtract = canView;
  const blocker = diagnostics[0]?.code;

  const capabilities: readonly InspectCapability[] = [
    cap(
      "view",
      canView ? "supported" : "denied",
      canView ? undefined : (blocker ?? "runtime-unsupported"),
      "runtime",
      canView ? [] : missing,
    ),
    cap(
      "edit",
      !canEdit
        ? "denied"
        : target === "web" && !compositionEventOk
          ? "limited"
          : "supported",
      !canEdit
        ? (blocker ?? "runtime-edit-unsupported")
        : target === "web" && !compositionEventOk
          ? "composition-event-unsupported"
          : undefined,
      !canEdit ? "runtime" : "input",
      !canEdit ? missing : [],
    ),
    cap(
      "save",
      canSave ? "supported" : "denied",
      canSave ? undefined : (blocker ?? "save-transport-unsupported"),
      "runtime",
      canSave ? [] : missing,
    ),
    cap(
      "extract",
      canExtract ? "supported" : "denied",
      canExtract ? undefined : (blocker ?? "runtime-unsupported"),
      "runtime",
      canExtract ? [] : missing,
    ),
    cap(
      "render",
      !canRender
        ? "denied"
        : target === "web" && !offscreenCanvas2d
          ? "limited"
          : "supported",
      !canRender
        ? (blocker ?? "canvas-2d-unsupported")
        : target === "web" && !offscreenCanvas2d
          ? "offscreen-canvas-unsupported"
          : undefined,
      "render",
      !canRender ? missing : [],
    ),
    cap(
      "export",
      canSave && canRender ? "supported" : canExtract ? "limited" : "denied",
      canSave && canRender ? undefined : (blocker ?? "export-limited"),
      "runtime",
      canSave && canRender ? [] : missing,
    ),
  ];

  const report: RuntimeProbeReport = {
    target,
    runtime,
    canView,
    canEdit,
    canSave,
    canRender,
    canExtract,
    capabilities,
    assets,
    missing,
    retryable,
    diagnostics,
  };
  if (canView && !retryable && assetsReady && !signal?.aborted)
    runtimeProbeCache.set(cacheKey, report);
  return report;
}

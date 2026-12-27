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
import {
  isAbortError,
  isSameOriginWorkerConfigured,
  probeBlobSliceAndFetch,
  probeCanvasSurfaces,
  probeCompositionEvent,
  probeCryptoSubtle,
  probeFontFace,
  probeMessageChannel,
  probeReadableStream,
  probeWasmGc,
  probeWorkerTransfer,
} from "./probe-checks.js";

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
  readonly wasm?: boolean;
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

const runtimeProbeCache = new Map<string, RuntimeProbeReport>();
const serverHookIds = new WeakMap<ServerProbeHook, number>();
let nextServerHookId = 1;

export function clearRuntimeProbeCache(): void {
  runtimeProbeCache.clear();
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

async function probeAssets(
  resources: EditorResourceInput | undefined,
  format: OfficeFormat | undefined,
  signal?: AbortSignal,
): Promise<{
  readonly assets: RuntimeAssetStatus;
  readonly retryable: boolean;
  readonly workerUrl?: URL;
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
      workerUrl: resources.workerUrl,
    };
  }
  try {
    if (format !== undefined) {
      const loaded = await resolveBrowserResources(format, resources, signal);
      return {
        assets: { status: "ready", format, source: loaded.workerUrl.href },
        retryable: false,
        workerUrl: loaded.workerUrl,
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

function isAssetFailureStatus(status: RuntimeAssetStatus["status"]): boolean {
  return status === "missing" || status === "mismatch" || status === "error";
}

function mergeAssetStatuses(
  current: RuntimeAssetStatus,
  incoming: RuntimeAssetStatus,
): RuntimeAssetStatus {
  if (isAssetFailureStatus(current.status)) {
    return current;
  }
  if (isAssetFailureStatus(incoming.status)) {
    return incoming;
  }
  if (current.status === "ready") {
    return current;
  }
  return incoming;
}

function resourceCacheKey(resources: EditorResourceInput | undefined): string {
  if (!resources) return "none";
  if ("engine" in resources)
    return `preloaded:${engineBuildOf(resources.engine) ?? ""}:${resources.workerUrl.href}`;
  if ("kind" in resources) {
    return resources.kind === "cdn"
      ? `cdn:${resources.origin.origin}:${resources.version}:${resources.pathPrefix}:${resources.workerUrl?.href ?? ""}`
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

  let wasmOk = wasmProbe.ok;
  let workerOk = true;
  let workerUnverified = false;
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

  if (target === "web") {
    const workerRes = await probeWorkerTransfer(signal, assetCheck.workerUrl);
    signal?.throwIfAborted();
    if (
      !workerRes.ok &&
      workerRes.code === "csp-worker-blocked" &&
      !assetCheck.workerUrl &&
      typeof Worker === "function" &&
      isSameOriginWorkerConfigured(options?.resources)
    ) {
      workerOk = false;
      workerUnverified = true;
      pushMissing(missing, "worker-transfer-unverified");
      diagnostics.push({
        code: "blob-worker-probe-blocked",
        severity: "warning",
        part: "worker",
        message:
          workerRes.message ??
          "Blob URL Worker probe was blocked by CSP; worker transfer remains unverified without a format worker URL",
        action: "pass-format-to-probe-module-worker",
      });
    } else {
      workerOk = workerRes.ok;
      if (!workerRes.ok) {
        if (workerRes.retryable) retryable = true;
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

  if (target === "server" && options?.serverProbes) {
    const hookRes = await options.serverProbes({
      ...(options.format !== undefined ? { format: options.format } : {}),
      ...(signal !== undefined ? { signal } : {}),
    });
    signal?.throwIfAborted();
    if (hookRes.wasm === false) {
      wasmOk = false;
      const hasWasmDiag = (hookRes.diagnostics ?? []).some(
        (d) =>
          d.code === "wasm-compile-failed" ||
          d.code === "wasm-gc-unsupported" ||
          d.code === "csp-wasm-blocked",
      );
      if (!hasWasmDiag) {
        pushMissing(missing, "wasm-compile-failed");
        diagnostics.push({
          code: "wasm-compile-failed",
          severity: "error",
          part: "runtime",
          message: "Bundled Wasm engine compilation failed on this runtime",
          action: "upgrade-runtime",
        });
      }
    }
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
      assets = mergeAssetStatuses(assets, hookRes.assets);
      if (isAssetFailureStatus(hookRes.assets.status)) {
        pushMissing(missing, `asset-${hookRes.assets.status}`);
      }
    }
    if (hookRes.retryable) retryable = true;
    for (const item of hookRes.missing ?? []) pushMissing(missing, item);
    for (const diag of hookRes.diagnostics ?? []) diagnostics.push(diag);
  }

  const assetsReady = assets.status === "ready" || assets.status === "skipped";
  const canView = wasmOk && workerOk && assetsReady;
  const canRender =
    canView && (target === "server" || offscreenCanvas2d || canvas2d);
  const canEdit = canView && canRender;
  const canSave =
    canView &&
    readableStreamOk &&
    (target === "server" ? fileIoOk : blobFetchOk);
  const canExtract = canView;
  const blocker = diagnostics[0]?.code;

  const workerUnknown = workerUnverified && wasmOk && assetsReady;
  const capabilities: readonly InspectCapability[] = workerUnknown
    ? (["view", "edit", "save", "extract", "render", "export"] as const).map(
        (action) =>
          cap(
            action,
            "unknown",
            "blob-worker-probe-blocked",
            "runtime",
            missing,
          ),
      )
    : [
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
          canSave && canRender
            ? "supported"
            : canExtract
              ? "limited"
              : "denied",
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
  const hasErrorDiagnostic = diagnostics.some((d) => d.severity === "error");
  if (
    canView &&
    !retryable &&
    assetsReady &&
    !hasErrorDiagnostic &&
    !signal?.aborted
  ) {
    runtimeProbeCache.set(cacheKey, report);
  }
  return report;
}

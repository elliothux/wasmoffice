import { createHash } from "node:crypto";
import * as fsPromises from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { Worker } from "node:worker_threads";
import { DocumentError } from "@wasmoffice/wasm";
import { assetManifest } from "@wasmoffice/wasm/asset-manifest";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import {
  clearRuntimeProbeCache,
  probeRuntime as wasmProbeRuntime,
  type RuntimeAssetStatus,
  type RuntimeDiagnostic,
  type RuntimeIdentity,
  type RuntimeKind,
  type RuntimeProbeOptions,
  type RuntimeProbeReport,
  type RuntimeTarget,
  type ServerProbeHook,
  type ServerProbeResult,
} from "@wasmoffice/wasm/probe-runtime";
import { loadNodeEngineBytes, loadNodeInspectBytes } from "./assets.js";

export type {
  RuntimeAssetStatus,
  RuntimeDiagnostic,
  RuntimeIdentity,
  RuntimeKind,
  RuntimeProbeOptions,
  RuntimeProbeReport,
  RuntimeTarget,
  ServerProbeHook,
  ServerProbeResult,
};
export { clearRuntimeProbeCache };

const workerProbeScript =
  'import("node:worker_threads").then(({ parentPort }) => { parentPort?.on("message", (buf) => { if (buf instanceof ArrayBuffer) { parentPort.postMessage(buf, [buf]); } else { parentPort?.postMessage(null); } }); parentPort?.postMessage("ready"); });';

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

function isEnoent(error: unknown): boolean {
  return (
    typeof error === "object" &&
    error !== null &&
    "code" in error &&
    (error as NodeJS.ErrnoException).code === "ENOENT"
  );
}

async function probeWorkerThreadsTransfer(
  signal?: AbortSignal,
): Promise<{ readonly ok: boolean; readonly diagnostic?: RuntimeDiagnostic }> {
  signal?.throwIfAborted();
  let worker: Worker;
  try {
    worker = new Worker(workerProbeScript, { eval: true });
  } catch (error) {
    return {
      ok: false,
      diagnostic: {
        code: "worker-threads-unsupported",
        severity: "error",
        part: "worker",
        message: error instanceof Error ? error.message : String(error),
        action: "enable-worker-threads",
      },
    };
  }
  try {
    return await new Promise<{
      readonly ok: boolean;
      readonly diagnostic?: RuntimeDiagnostic;
    }>((resolve, reject) => {
      let settled = false;
      const cleanup = () => {
        clearTimeout(timer);
        worker.off("message", onMessage);
        worker.off("error", onError);
        worker.off("exit", onExit);
        signal?.removeEventListener("abort", onAbort);
      };
      const finish = (result: {
        readonly ok: boolean;
        readonly diagnostic?: RuntimeDiagnostic;
      }) => {
        if (settled) return;
        settled = true;
        cleanup();
        resolve(result);
      };
      const onAbort = () => {
        if (settled) return;
        settled = true;
        cleanup();
        reject(signal?.reason ?? new Error("Aborted"));
      };
      const onMessage = (value: unknown) => {
        if (value === "ready") {
          const payload = new Uint8Array(16);
          payload[0] = 0x57;
          payload[15] = 0x4f;
          const ab = payload.buffer;
          worker.postMessage(ab, [ab]);
          return;
        }
        if (value instanceof ArrayBuffer && value.byteLength === 16) {
          const view = new Uint8Array(value);
          if (view[0] === 0x57 && view[15] === 0x4f) {
            finish({ ok: true });
            return;
          }
        }
        finish({
          ok: false,
          diagnostic: {
            code: "worker-transfer-failed",
            severity: "error",
            part: "worker",
            message: "worker_threads ArrayBuffer transfer verification failed",
            action: "check-worker-runtime",
          },
        });
      };
      const onError = (error: Error) => {
        finish({
          ok: false,
          diagnostic: {
            code: "worker-threads-unsupported",
            severity: "error",
            part: "worker",
            message: error.message || "worker_threads probe failed",
            action: "enable-worker-threads",
          },
        });
      };
      const onExit = (code: number) => {
        finish({
          ok: false,
          diagnostic: {
            code: "worker-threads-unsupported",
            severity: "error",
            part: "worker",
            message: `worker_threads probe exited prematurely (${code})`,
            action: "enable-worker-threads",
          },
        });
      };
      const timer = setTimeout(() => {
        finish({
          ok: false,
          diagnostic: {
            code: "worker-transfer-failed",
            severity: "error",
            part: "worker",
            message: "worker_threads ArrayBuffer transfer probe timed out",
            action: "check-worker-runtime",
          },
        });
      }, 2000);
      signal?.addEventListener("abort", onAbort, { once: true });
      worker.on("message", onMessage);
      worker.on("error", onError);
      worker.on("exit", onExit);
    });
  } finally {
    await worker.terminate().catch(() => undefined);
  }
}

function probeFileIo(): boolean {
  return (
    typeof fsPromises.open === "function" &&
    typeof fsPromises.readFile === "function" &&
    typeof fsPromises.stat === "function" &&
    typeof fsPromises.rename === "function"
  );
}

async function verifyBundledFontsOnDisk(signal?: AbortSignal): Promise<void> {
  for (const font of assetManifest.fonts) {
    signal?.throwIfAborted();
    const specifier = `@wasmoffice/wasm/${font.file}`;
    const path = fileURLToPath(import.meta.resolve(specifier));
    const buffer = await fsPromises.readFile(path);
    signal?.throwIfAborted();
    const actual = createHash("sha256").update(buffer).digest("hex");
    if (actual !== font.sha256) {
      throw new DocumentError(
        "engine-load",
        `Bundled font integrity mismatch (${font.file}): expected ${font.sha256}, got ${actual}`,
        "font",
        -1,
        "font",
        { resource: specifier },
      );
    }
  }
}

async function probeBundledAssets(
  format?: OfficeFormat,
  signal?: AbortSignal,
): Promise<{
  readonly assets: RuntimeAssetStatus;
  readonly retryable?: boolean;
  readonly diagnostic?: RuntimeDiagnostic;
}> {
  signal?.throwIfAborted();
  try {
    await loadNodeInspectBytes();
    signal?.throwIfAborted();
    if (format !== undefined) {
      await loadNodeEngineBytes(format);
      signal?.throwIfAborted();
    }
    await verifyBundledFontsOnDisk(signal);
    return {
      assets: {
        status: "ready",
        ...(format !== undefined ? { format } : {}),
        source: "@wasmoffice/wasm",
      },
    };
  } catch (error) {
    if (isAbortError(error, signal)) throw error;
    const message = error instanceof Error ? error.message : String(error);
    const resource =
      error instanceof DocumentError ? error.resource : undefined;
    const status: RuntimeAssetStatus["status"] = isEnoent(error)
      ? "missing"
      : /mismatch|incompatible/i.test(message)
        ? "mismatch"
        : "error";
    const code =
      status === "missing"
        ? "asset-missing"
        : status === "mismatch"
          ? "asset-mismatch"
          : "asset-load-failed";
    const action =
      status === "missing"
        ? "reinstall-wasmoffice-wasm"
        : status === "mismatch"
          ? "reinstall-matching-assets"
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
        part: resource ?? "assets",
        message,
        action,
      },
    };
  }
}

const nodeServerProbeHook: ServerProbeHook = async ({ format, signal }) => {
  signal?.throwIfAborted();
  const fileIo = probeFileIo();
  const workerRes = await probeWorkerThreadsTransfer(signal);
  signal?.throwIfAborted();
  const assetRes = await probeBundledAssets(format, signal);
  const diagnostics: RuntimeDiagnostic[] = [];
  const missing: string[] = [];
  if (!workerRes.ok) {
    missing.push("worker-threads");
    if (workerRes.diagnostic) diagnostics.push(workerRes.diagnostic);
  }
  if (assetRes.diagnostic) {
    diagnostics.push(assetRes.diagnostic);
    missing.push(assetRes.diagnostic.code);
  }
  return {
    workerThreads: workerRes.ok,
    fileIo,
    assets: assetRes.assets,
    ...(missing.length > 0 ? { missing } : {}),
    ...(assetRes.retryable ? { retryable: true } : {}),
    ...(diagnostics.length > 0 ? { diagnostics } : {}),
  };
};

/**
 * Probe the Node.js/Bun server runtime for WasmGC + js-string builtins,
 * real `node:worker_threads` ArrayBuffer transfer, `node:fs/promises` I/O,
 * and SHA-256 verified `@wasmoffice/wasm` assets.
 */
export function probeRuntime(
  options?: RuntimeProbeOptions,
): Promise<RuntimeProbeReport> {
  return wasmProbeRuntime({
    ...options,
    target: options?.target ?? "server",
    serverProbes: options?.serverProbes ?? nodeServerProbeHook,
  });
}

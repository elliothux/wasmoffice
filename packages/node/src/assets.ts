import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import { dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { DocumentError, loadEngine, type EngineHandle } from "@wasmoffice/wasm";
import {
  engineBuildIds,
  inspectBuildId,
  sdkAbi,
} from "@wasmoffice/wasm/engine-source";
import { assetsManifest } from "@wasmoffice/wasm/assets.manifest";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import { parseFontManifestV1, type FontManifestV1 } from "@wasmoffice/fonts";

const compiledModules = new Map<OfficeFormat, Promise<WebAssembly.Module>>();
const engineHandles = new Map<OfficeFormat, Promise<EngineHandle>>();
let inspectModulePromise: Promise<WebAssembly.Module> | undefined;
let inspectHandlePromise: Promise<EngineHandle> | undefined;
let bundledFontsManifestPromise:
  | Promise<{ readonly dir: string; readonly manifest: FontManifestV1 }>
  | undefined;

function sha256Hex(bytes: Uint8Array): string {
  return createHash("sha256").update(bytes).digest("hex");
}

/** Resolve and verify `@wasmoffice/wasm/inspect.wasm` bytes without loading format engines. */
export function loadNodeInspectBytes(): Promise<Uint8Array> {
  const specifier = "@wasmoffice/wasm/inspect.wasm";
  const path = fileURLToPath(import.meta.resolve(specifier));
  return readFile(path).then((buffer) => {
    const bytes = new Uint8Array(
      buffer.buffer,
      buffer.byteOffset,
      buffer.byteLength,
    );
    const actual = sha256Hex(bytes);
    const manifestEntry = assetsManifest.inspect;
    if (
      assetsManifest.abi !== sdkAbi ||
      actual !== inspectBuildId ||
      actual !== manifestEntry.sha256
    ) {
      throw new DocumentError(
        "engine-load",
        `Inspect engine integrity mismatch (@wasmoffice/wasm): expected ${inspectBuildId}, got ${actual}`,
        "",
        -1,
        "engine",
        { resource: specifier },
      );
    }
    return bytes;
  });
}

/** Compile and cache the verified `@wasmoffice/wasm/inspect.wasm` EngineHandle. */
export function loadNodeInspectHandle(): Promise<EngineHandle> {
  if (!inspectHandlePromise) {
    const modulePending = (inspectModulePromise ??= loadNodeInspectBytes().then(
      (bytes) =>
        WebAssembly.compile(bytes, {
          builtins: ["js-string"],
          importedStringConstants: "_",
        }),
    ));
    void modulePending.catch(() => {
      if (inspectModulePromise === modulePending) {
        inspectModulePromise = undefined;
      }
    });
    const pending = modulePending.then((module) => loadEngine(module));
    inspectHandlePromise = pending;
    void pending.catch(() => {
      if (inspectHandlePromise === pending) inspectHandlePromise = undefined;
    });
  }
  return inspectHandlePromise;
}

/** Resolve and verify one format's Wasm engine from the installed `@wasmoffice/wasm` package. */
export function loadNodeEngineBytes(format: OfficeFormat): Promise<Uint8Array> {
  const specifier = `@wasmoffice/wasm/${format}.wasm`;
  const path = fileURLToPath(import.meta.resolve(specifier));
  return readFile(path).then((buffer) => {
    const bytes = new Uint8Array(
      buffer.buffer,
      buffer.byteOffset,
      buffer.byteLength,
    );
    const actual = sha256Hex(bytes);
    const expectedBuild = engineBuildIds[format];
    const manifestEntry = assetsManifest.engines[format];
    if (
      assetsManifest.abi !== sdkAbi ||
      actual !== expectedBuild ||
      actual !== manifestEntry.sha256
    ) {
      throw new DocumentError(
        "engine-load",
        `Engine integrity mismatch for ${format} (@wasmoffice/wasm): expected ${expectedBuild}, got ${actual}`,
        "",
        -1,
        "engine",
        { resource: specifier },
      );
    }
    return bytes;
  });
}

export function loadNodeModule(
  format: OfficeFormat,
): Promise<WebAssembly.Module> {
  let pending = compiledModules.get(format);
  if (!pending) {
    pending = loadNodeEngineBytes(format).then((bytes) =>
      WebAssembly.compile(bytes, {
        builtins: ["js-string"],
        importedStringConstants: "_",
      }),
    );
    compiledModules.set(format, pending);
    void pending.catch(() => {
      if (compiledModules.get(format) === pending)
        compiledModules.delete(format);
    });
  }
  return pending;
}

export function loadNodeEngine(format: OfficeFormat): Promise<EngineHandle> {
  let pending = engineHandles.get(format);
  if (!pending) {
    pending = loadNodeModule(format).then((module) => loadEngine(module));
    engineHandles.set(format, pending);
    void pending.catch(() => {
      if (engineHandles.get(format) === pending) engineHandles.delete(format);
    });
  }
  return pending;
}

/** Resolve and verify the bundled `fonts/fonts.manifest.json` trust anchor inside `@wasmoffice/wasm`. */
export function loadBundledFontsManifest(): Promise<{
  readonly dir: string;
  readonly manifest: FontManifestV1;
}> {
  if (!bundledFontsManifestPromise) {
    const specifier = "@wasmoffice/wasm/fonts/fonts.manifest.json";
    const manifestPath = fileURLToPath(import.meta.resolve(specifier));
    const pending = readFile(manifestPath).then((buffer) => {
      const bytes = new Uint8Array(
        buffer.buffer,
        buffer.byteOffset,
        buffer.byteLength,
      );
      const actual = sha256Hex(bytes);
      if (actual !== assetsManifest.bundledFontsManifestSha256) {
        throw new DocumentError(
          "font-load",
          `Bundled fonts manifest integrity mismatch (@wasmoffice/wasm): expected ${assetsManifest.bundledFontsManifestSha256}, got ${actual}`,
          "font",
          -1,
          "font",
          { resource: specifier },
        );
      }
      const manifest = parseFontManifestV1(new TextDecoder().decode(bytes));
      return { dir: dirname(manifestPath), manifest };
    });
    bundledFontsManifestPromise = pending;
    void pending.catch(() => {
      if (bundledFontsManifestPromise === pending) {
        bundledFontsManifestPromise = undefined;
      }
    });
  }
  return bundledFontsManifestPromise;
}

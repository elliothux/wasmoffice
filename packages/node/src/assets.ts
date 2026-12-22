import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { DocumentError, loadEngine, type EngineHandle } from "@wasmoffice/wasm";
import {
  engineBuildIds,
  inspectBuildId,
  sdkAbi,
} from "@wasmoffice/wasm/engine-source";
import { assetManifest } from "@wasmoffice/wasm/asset-manifest";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";

const compiledModules = new Map<OfficeFormat, Promise<WebAssembly.Module>>();
const engineHandles = new Map<OfficeFormat, Promise<EngineHandle>>();
let inspectModulePromise: Promise<WebAssembly.Module> | undefined;
let inspectHandlePromise: Promise<EngineHandle> | undefined;
let bundledFontsPromise:
  | Promise<{
      readonly fonts: readonly {
        readonly identity: string;
        readonly bytes: Uint8Array;
      }[];
      readonly profile: Readonly<Record<string, string>>;
    }>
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
    const manifestEntry = assetManifest.inspect;
    if (
      assetManifest.abi !== sdkAbi ||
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
    const manifestEntry = assetManifest.engines[format];
    if (
      assetManifest.abi !== sdkAbi ||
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

export function loadBundledFonts(): Promise<{
  readonly fonts: readonly {
    readonly identity: string;
    readonly bytes: Uint8Array;
  }[];
  readonly profile: Readonly<Record<string, string>>;
}> {
  if (!bundledFontsPromise) {
    const pending = Promise.all(
      assetManifest.fonts.map(async (entry) => {
        const specifier = `@wasmoffice/wasm/${entry.file}`;
        const path = fileURLToPath(import.meta.resolve(specifier));
        const buffer = await readFile(path);
        const bytes = new Uint8Array(
          buffer.buffer,
          buffer.byteOffset,
          buffer.byteLength,
        );
        const actual = sha256Hex(bytes);
        if (actual !== entry.sha256) {
          throw new DocumentError(
            "font-load",
            `Bundled font integrity mismatch for ${entry.file} (@wasmoffice/wasm)`,
            "",
            -1,
            "font",
            { resource: specifier },
          );
        }
        return { identity: entry.identity, bytes };
      }),
    ).then((fonts) => ({ fonts, profile: assetManifest.defaultProfile }));
    bundledFontsPromise = pending;
    void pending.catch(() => {
      if (bundledFontsPromise === pending) bundledFontsPromise = undefined;
    });
  }
  return bundledFontsPromise;
}

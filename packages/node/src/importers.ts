import { createHash } from "node:crypto";
import { readFile, stat } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import {
  DocumentError,
  inspectBytes,
  loadEngine,
  type EngineHandle,
  type InspectFormat,
  type InspectHint,
  type InspectReport,
} from "@wasmoffice/wasm";
import { assetsManifest } from "@wasmoffice/wasm/assets.manifest";
import {
  importerBuildIds,
  sdkAbi,
  sdkVersion,
} from "@wasmoffice/wasm/engine-source";
import {
  importerFamilyForFormat,
  instantiateImporter,
  isImporterFamily,
  runExternalImport,
  type ExternalImportOptions,
  type ExternalImportResult,
  type ImporterFamily,
} from "@wasmoffice/wasm/importers";
import { loadNodeInspectHandle } from "./assets.js";
import {
  assertValidByteBudget,
  checkAborted,
  maxNodeByteBudget,
} from "./io.js";

const maxImporterWasmBytes = 32 * 1024 * 1024;
const sha256Pattern = /^[0-9a-f]{64}$/;

const compiledImporters = new Map<
  ImporterFamily,
  Promise<WebAssembly.Module>
>();
const importerHandles = new Map<ImporterFamily, Promise<EngineHandle>>();

export interface NodeImportExternalOptions extends ExternalImportOptions {
  readonly family?: ImporterFamily | undefined;
  readonly hint?: InspectHint | undefined;
  readonly maxBytes?: number | undefined;
}

export interface NodeExternalImportResult extends ExternalImportResult {
  readonly sourceFormat: InspectFormat;
  readonly importerFamily: ImporterFamily;
  readonly report?: InspectReport | undefined;
}

function sha256Hex(bytes: Uint8Array): string {
  return createHash("sha256").update(bytes).digest("hex");
}

function isSafeRelativeWasmFile(file: string): boolean {
  if (
    typeof file !== "string" ||
    file.length === 0 ||
    file.startsWith("/") ||
    file.includes("\\") ||
    file.includes("\0") ||
    /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(file)
  ) {
    return false;
  }
  const segments = file.split("/");
  return segments.every((seg) => seg !== "" && seg !== "." && seg !== "..");
}

/**
 * Resolve and verify `<family>-import.wasm` directly from `@wasmoffice/wasm` dist.
 * Never invoked when opening ordinary DOCX/XLSX/PPTX/PDF documents.
 */
export async function loadNodeImporterBytes(
  family: ImporterFamily,
): Promise<Uint8Array> {
  if (!isImporterFamily(family)) {
    throw new DocumentError(
      "engine-load",
      `Unsupported importer family: ${String(family)}`,
      "",
      -1,
      "engine",
    );
  }
  if (assetsManifest.version !== sdkVersion || assetsManifest.abi !== sdkAbi) {
    throw new DocumentError(
      "engine-load",
      `Incompatible @wasmoffice/wasm asset manifest for ${family} importer (expected version ${sdkVersion}, ABI ${sdkAbi}).`,
      "",
      -1,
      "engine",
    );
  }
  const manifestEntry = assetsManifest.importers[family];
  const expectedBuild = importerBuildIds[family];
  if (
    !manifestEntry ||
    !isSafeRelativeWasmFile(manifestEntry.file) ||
    !sha256Pattern.test(manifestEntry.sha256) ||
    manifestEntry.sha256 !== expectedBuild
  ) {
    throw new DocumentError(
      "engine-load",
      `Invalid @wasmoffice/wasm manifest entry for ${family} importer.`,
      "",
      -1,
      "engine",
    );
  }
  const specifier = `@wasmoffice/wasm/${manifestEntry.file}`;
  let path: string;
  try {
    path = fileURLToPath(import.meta.resolve(specifier));
  } catch (cause) {
    throw new DocumentError(
      "engine-load",
      `Missing ${family} importer module (${specifier}).`,
      "",
      -1,
      "engine",
      { cause, resource: specifier },
    );
  }
  const info = await stat(path).catch((cause: unknown) => {
    throw new DocumentError(
      "engine-load",
      `Missing ${family} importer file (${specifier}).`,
      "",
      -1,
      "engine",
      { cause, resource: specifier },
    );
  });
  if (!info.isFile() || info.size > maxImporterWasmBytes) {
    throw new DocumentError(
      "engine-load",
      `Invalid or oversized ${family} importer module (${specifier}).`,
      "",
      -1,
      "engine",
      { resource: specifier },
    );
  }
  const buffer = await readFile(path);
  const bytes = new Uint8Array(
    buffer.buffer,
    buffer.byteOffset,
    buffer.byteLength,
  );
  const actual = sha256Hex(bytes);
  if (actual !== expectedBuild || actual !== manifestEntry.sha256) {
    throw new DocumentError(
      "engine-load",
      `Importer integrity mismatch for ${family} (@wasmoffice/wasm): expected ${expectedBuild}, got ${actual}.`,
      "",
      -1,
      "engine",
      { resource: specifier },
    );
  }
  return bytes;
}

/** Compile, ABI-verify, and lazily cache one family importer EngineHandle. */
export function loadNodeImporterHandle(
  family: ImporterFamily,
): Promise<EngineHandle> {
  if (!isImporterFamily(family)) {
    return Promise.reject(
      new DocumentError(
        "engine-load",
        `Unsupported importer family: ${String(family)}`,
        "",
        -1,
        "engine",
      ),
    );
  }
  let pending = importerHandles.get(family);
  if (!pending) {
    let modulePending = compiledImporters.get(family);
    if (!modulePending) {
      modulePending = loadNodeImporterBytes(family).then((bytes) =>
        WebAssembly.compile(bytes, {
          builtins: ["js-string"],
          importedStringConstants: "_",
        }),
      );
      compiledImporters.set(family, modulePending);
      void modulePending.catch(() => {
        if (compiledImporters.get(family) === modulePending) {
          compiledImporters.delete(family);
        }
      });
    }
    pending = modulePending
      .then((module) => loadEngine(module))
      .then((handle) => {
        instantiateImporter(handle);
        return handle;
      });
    importerHandles.set(family, pending);
    void pending.catch(() => {
      if (importerHandles.get(family) === pending) {
        importerHandles.delete(family);
      }
    });
  }
  return pending;
}

function unimportableError(report: InspectReport): DocumentError {
  const code = report.status !== "ok" ? report.status : "unsupported";
  const firstDiag = report.diagnostics[0];
  const message =
    firstDiag?.message ||
    `Cannot import document (format: ${report.format}, status: ${report.status})`;
  return new DocumentError(code, message, firstDiag?.part ?? "", -1, "open");
}

function waitWithSignal<T>(
  pending: Promise<T>,
  signal?: AbortSignal,
): Promise<T> {
  if (!signal) return pending;
  return new Promise((resolve, reject) => {
    const onAbort = () => reject(signal.reason);
    signal.addEventListener("abort", onAbort, { once: true });
    pending
      .then(resolve, reject)
      .finally(() => signal.removeEventListener("abort", onAbort));
    if (signal.aborted) onAbort();
  });
}

/**
 * Inspect (when format is omitted) and import an external document into target
 * OOXML bytes or read-only iWork preview PDF bytes using ONLY the matching
 * `<family>-import.wasm` loaded on demand from `@wasmoffice/wasm`.
 */
export async function importExternalDocument(
  bytes: Uint8Array,
  options?: NodeImportExternalOptions,
): Promise<NodeExternalImportResult> {
  const signal = options?.signal;
  checkAborted(signal);
  if (!(bytes instanceof Uint8Array)) {
    throw new DocumentError(
      "invalid-operation",
      "Expected Uint8Array input for external document import",
      "",
      -1,
      "input",
    );
  }
  const maxBytes =
    options?.maxBytes !== undefined
      ? assertValidByteBudget(options.maxBytes, "maxBytes")
      : maxNodeByteBudget;
  if (bytes.byteLength > maxBytes) {
    throw new DocumentError(
      "limit-exceeded",
      `Input exceeds maxBytes limit (${maxBytes} bytes)`,
      "",
      -1,
      "open",
    );
  }

  let report: InspectReport | undefined;
  let sourceFormat: InspectFormat | string;
  let family: ImporterFamily | undefined;
  if (options?.format !== undefined) {
    sourceFormat = options.format.trim().toLowerCase();
    family = importerFamilyForFormat(sourceFormat);
    if (!family) {
      throw new DocumentError(
        "unsupported",
        `Format "${options.format}" is not handled by an external importer`,
        "",
        -1,
        "input",
      );
    }
    if (options.family !== undefined && options.family !== family) {
      throw new DocumentError(
        "conflict",
        `Importer family "${options.family}" conflicts with format "${sourceFormat}" (expected "${family}")`,
        "",
        -1,
        "input",
      );
    }
  } else {
    const inspectHandle = await waitWithSignal(loadNodeInspectHandle(), signal);
    checkAborted(signal);
    report = await inspectBytes(inspectHandle, bytes, {
      ...(options?.hint !== undefined ? { hint: options.hint } : {}),
      ...(signal !== undefined ? { signal } : {}),
    });
    checkAborted(signal);
    if (report.status !== "ok") {
      throw unimportableError(report);
    }
    sourceFormat = report.format;
    family = report.importerFamily ?? importerFamilyForFormat(report.format);
    if (!family) {
      throw unimportableError(report);
    }
    if (options?.family !== undefined && options.family !== family) {
      throw new DocumentError(
        "conflict",
        `Importer family "${options.family}" conflicts with detected format "${report.format}" (expected "${family}")`,
        "",
        -1,
        "input",
      );
    }
  }

  const handle = await waitWithSignal(loadNodeImporterHandle(family), signal);
  checkAborted(signal);
  const result = await runExternalImport(handle, bytes, {
    format: sourceFormat,
    ...(options?.preferPreview !== undefined
      ? { preferPreview: options.preferPreview }
      : {}),
    ...(options?.budget !== undefined ? { budget: options.budget } : {}),
    ...(signal !== undefined ? { signal } : {}),
  });
  const externalFormats: readonly InspectFormat[] = [
    "odt",
    "ott",
    "ods",
    "ots",
    "odp",
    "otp",
    "hwpx",
    "vsdx",
    "epub",
    "mhtml",
    "eml",
    "doc",
    "xls",
    "xlsb",
    "ppt",
    "rtf",
    "word2003xml",
    "excel2003xml",
    "hwp",
    "msg",
    "pages",
    "numbers",
    "keynote",
  ];
  const resolvedFormat =
    report?.format ??
    externalFormats.find((item) => item === sourceFormat) ??
    "unknown";
  return {
    ...result,
    sourceFormat: resolvedFormat,
    importerFamily: family,
    ...(report !== undefined ? { report } : {}),
  };
}

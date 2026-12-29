import { importerBuildIds, sdkAbi } from "@wasmoffice/wasm/engine-source";
import { byteTransportExports, ByteTransport } from "./abi/byte-transport.js";
import { checkByteInput, DocumentError } from "./abi/session.js";
import { hasFields, record } from "./abi/validation.js";
import {
  resolveImporterAsset,
  type InspectResourceInput,
  type OfficeFormat,
} from "./assets.js";
import type { InspectFormat } from "./inspect.js";
import {
  engineModule,
  evictCachedEngine,
  loadEngine,
  type EngineHandle,
} from "./loader.js";
import { preparedInstances, tryModuleExports } from "./module-reflection.js";

export type ImporterFamily = keyof typeof importerBuildIds;

export const importerFamilies: readonly ImporterFamily[] = [
  "odf",
  "xml-packages",
  "publication",
  "legacy",
  "iwork",
];

const maxImporterInputBytes = 256 * 1024 * 1024;
const maxInt32 = 2_147_483_647;

const formatFamilyMap: Readonly<Record<string, ImporterFamily>> = {
  odt: "odf",
  ott: "odf",
  ods: "odf",
  ots: "odf",
  odp: "odf",
  otp: "odf",
  hwpx: "xml-packages",
  vsdx: "xml-packages",
  epub: "publication",
  mhtml: "publication",
  eml: "publication",
  doc: "legacy",
  xls: "legacy",
  xlsb: "legacy",
  ppt: "legacy",
  rtf: "legacy",
  word2003xml: "legacy",
  excel2003xml: "legacy",
  hwp: "legacy",
  msg: "legacy",
  pages: "iwork",
  numbers: "iwork",
  keynote: "iwork",
};

const formatTargetMap: Readonly<Record<string, "docx" | "xlsx" | "pptx">> = {
  odt: "docx",
  ott: "docx",
  hwpx: "docx",
  epub: "docx",
  mhtml: "docx",
  eml: "docx",
  doc: "docx",
  rtf: "docx",
  word2003xml: "docx",
  hwp: "docx",
  msg: "docx",
  pages: "docx",
  ods: "xlsx",
  ots: "xlsx",
  xls: "xlsx",
  xlsb: "xlsx",
  excel2003xml: "xlsx",
  numbers: "xlsx",
  odp: "pptx",
  otp: "pptx",
  vsdx: "pptx",
  ppt: "pptx",
  keynote: "pptx",
};

const validTargetFormats = new Set<OfficeFormat>([
  "docx",
  "xlsx",
  "pptx",
  "pdf",
]);

export function isImporterFamily(value: unknown): value is ImporterFamily {
  return typeof value === "string" && Object.hasOwn(importerBuildIds, value);
}

export function importerFamilyForFormat(
  format: InspectFormat | string,
): ImporterFamily | undefined {
  const key = format.toLowerCase();
  return Object.hasOwn(formatFamilyMap, key) ? formatFamilyMap[key] : undefined;
}

export function targetFormatForExternal(
  format: InspectFormat | string,
): "docx" | "xlsx" | "pptx" | undefined {
  const key = format.toLowerCase();
  return Object.hasOwn(formatTargetMap, key) ? formatTargetMap[key] : undefined;
}

export function isIworkFormat(format: InspectFormat | string): boolean {
  const key = format.toLowerCase();
  return key === "pages" || key === "numbers" || key === "keynote";
}

export function rewrittenImportedName(
  name: string,
  targetFormat: OfficeFormat,
): string {
  const lastDot = name.lastIndexOf(".");
  const stem = lastDot > 0 ? name.slice(0, lastDot) : name;
  return `${stem}.${targetFormat}`;
}

export interface ExternalImportBudget {
  readonly maxInflateBytes?: number | undefined;
  readonly maxObjects?: number | undefined;
  readonly maxPixels?: number | undefined;
  readonly maxSteps?: number | undefined;
  readonly maxOutputBytes?: number | undefined;
}

export interface ExternalImportOptions {
  readonly format?: InspectFormat | string | undefined;
  readonly preferPreview?: boolean | undefined;
  readonly budget?: ExternalImportBudget | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface ExternalImportDiagnostic {
  readonly code: string;
  readonly severity: string;
  readonly part: string;
  readonly message: string;
}

export interface ExternalImportLossItem {
  readonly code: string;
  readonly sourceObject: string;
  readonly targetPart: string;
  readonly reason: string;
  readonly severity: string;
}

export interface ExternalImportResult {
  readonly targetFormat: OfficeFormat;
  readonly packageBytes: Uint8Array<ArrayBuffer>;
  readonly previewPdfBytes?: Uint8Array<ArrayBuffer>;
  readonly template: boolean;
  readonly previewOnly: boolean;
  readonly previewAvailable: boolean;
  readonly diagnostics: readonly ExternalImportDiagnostic[];
  readonly lossReport: readonly ExternalImportLossItem[];
}

export interface ImporterExports extends Readonly<Record<string, unknown>> {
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
  readonly importer_new: () => unknown;
  readonly importer_call: (
    context: unknown,
    input: string,
    inputs: unknown,
  ) => string;
  readonly importer_output: (context: unknown, slot: number) => unknown;
  readonly importer_close: (context: unknown) => void;
}

const importerRequiredFunctions = [
  "abi_version",
  ...byteTransportExports,
  "importer_new",
  "importer_call",
  "importer_output",
  "importer_close",
] as const;

const importerInstances = new WeakMap<WebAssembly.Module, ImporterExports>();

function isImporterExports(
  exports: WebAssembly.Exports,
): exports is WebAssembly.Exports & ImporterExports {
  if (!(exports.abi_memory instanceof WebAssembly.Memory)) return false;
  for (const name of importerRequiredFunctions) {
    if (typeof exports[name] !== "function") return false;
  }
  return true;
}

export function instantiateImporter(handle: EngineHandle): ImporterExports {
  const module = engineModule(handle);
  const cached = importerInstances.get(module);
  if (cached) return cached;
  const moduleExports = tryModuleExports(module);
  if (moduleExports) {
    for (const name of importerRequiredFunctions) {
      if (
        !moduleExports.some(
          (entry) => entry.name === name && entry.kind === "function",
        )
      ) {
        throw new DocumentError(
          "engine-load",
          `Missing importer Wasm export: ${name}`,
          "",
          -1,
          "engine",
        );
      }
    }
    if (
      !moduleExports.some(
        (entry) => entry.name === "abi_memory" && entry.kind === "memory",
      )
    ) {
      throw new DocumentError(
        "engine-load",
        "Missing importer Wasm export: abi_memory",
        "",
        -1,
        "engine",
      );
    }
  }
  const instance =
    preparedInstances.get(module) ?? new WebAssembly.Instance(module, {});
  if (!moduleExports) {
    for (const name of importerRequiredFunctions) {
      if (typeof instance.exports[name] !== "function") {
        throw new DocumentError(
          "engine-load",
          `Missing importer Wasm export: ${name}`,
          "",
          -1,
          "engine",
        );
      }
    }
    if (!(instance.exports.abi_memory instanceof WebAssembly.Memory)) {
      throw new DocumentError(
        "engine-load",
        "Missing importer Wasm export: abi_memory",
        "",
        -1,
        "engine",
      );
    }
  }
  const version = instance.exports.abi_version;
  if (typeof version !== "function" || version() !== sdkAbi) {
    throw new DocumentError(
      "engine-load",
      `Unsupported importer Wasm ABI (expected ${sdkAbi}).`,
      "",
      -1,
      "engine",
    );
  }
  if (!isImporterExports(instance.exports)) {
    throw new DocumentError(
      "engine-load",
      "Invalid importer Wasm exports.",
      "",
      -1,
      "engine",
    );
  }
  importerInstances.set(module, instance.exports);
  return instance.exports;
}

/**
 * Load and verify ONLY the requested `<family>-import.wasm` module.
 * Never downloads other importer families or ordinary format engines.
 */
export async function loadImporterEngine(
  family: ImporterFamily,
  options?: InspectResourceInput,
  signal?: AbortSignal,
): Promise<EngineHandle> {
  signal?.throwIfAborted();
  const source = await resolveImporterAsset(family, options, signal);
  try {
    const handle = await loadEngine(source, signal);
    signal?.throwIfAborted();
    instantiateImporter(handle);
    return handle;
  } catch (error) {
    if (signal?.aborted) throw error;
    evictCachedEngine(source);
    if (error instanceof DocumentError) throw error;
    throw new DocumentError(
      "engine-load",
      `Cannot load ${family} importer Wasm: ${error instanceof Error ? error.message : String(error)}`,
      "",
      -1,
      "engine",
      { cause: error, resource: source.url.href },
    );
  }
}

function asString(value: unknown, label: string): string {
  if (typeof value !== "string") {
    throw new Error(`Invalid importer response field: ${label}`);
  }
  return value;
}

function asBoolean(value: unknown, label: string): boolean {
  if (typeof value !== "boolean") {
    throw new Error(`Invalid importer response boolean: ${label}`);
  }
  return value;
}

function validateBudgetField(
  name: string,
  value: number | undefined,
  max: number,
): number | undefined {
  if (value === undefined) return undefined;
  if (!Number.isSafeInteger(value) || value < 0 || value > max) {
    throw new DocumentError(
      "invalid-operation",
      `Invalid importer budget field "${name}": expected integer between 0 and ${max}`,
      "",
      -1,
      "input",
    );
  }
  return value;
}

function serializeBudget(
  budget: ExternalImportBudget | undefined,
): Record<string, number> | undefined {
  if (!budget) return undefined;
  const maxInflateBytes = validateBudgetField(
    "maxInflateBytes",
    budget.maxInflateBytes,
    Number.MAX_SAFE_INTEGER,
  );
  const maxObjects = validateBudgetField(
    "maxObjects",
    budget.maxObjects,
    maxInt32,
  );
  const maxPixels = validateBudgetField(
    "maxPixels",
    budget.maxPixels,
    Number.MAX_SAFE_INTEGER,
  );
  const maxSteps = validateBudgetField("maxSteps", budget.maxSteps, maxInt32);
  const maxOutputBytes = validateBudgetField(
    "maxOutputBytes",
    budget.maxOutputBytes,
    Number.MAX_SAFE_INTEGER,
  );
  const out: Record<string, number> = {
    ...(maxInflateBytes !== undefined ? { maxInflateBytes } : {}),
    ...(maxObjects !== undefined ? { maxObjects } : {}),
    ...(maxPixels !== undefined ? { maxPixels } : {}),
    ...(maxSteps !== undefined ? { maxSteps } : {}),
    ...(maxOutputBytes !== undefined ? { maxOutputBytes } : {}),
  };
  return Object.keys(out).length > 0 ? out : undefined;
}

function normalizeDiagnostics(
  raw: unknown,
): readonly ExternalImportDiagnostic[] {
  if (!Array.isArray(raw)) {
    throw new Error("Invalid importer response diagnostics");
  }
  return raw.map((entry, idx) => {
    const obj = record(entry);
    return {
      code: asString(obj.code, `diagnostics[${idx}].code`),
      severity: asString(obj.severity, `diagnostics[${idx}].severity`),
      part: asString(obj.part, `diagnostics[${idx}].part`),
      message: asString(obj.message, `diagnostics[${idx}].message`),
    };
  });
}

function normalizeLossReport(raw: unknown): readonly ExternalImportLossItem[] {
  if (!Array.isArray(raw)) {
    throw new Error("Invalid importer response lossReport");
  }
  return raw.map((entry, idx) => {
    const obj = record(entry);
    return {
      code: asString(obj.code, `lossReport[${idx}].code`),
      sourceObject: asString(
        obj.sourceObject ?? obj.source_object,
        `lossReport[${idx}].sourceObject`,
      ),
      targetPart: asString(
        obj.targetPart ?? obj.target_part,
        `lossReport[${idx}].targetPart`,
      ),
      reason: asString(obj.reason, `lossReport[${idx}].reason`),
      severity: asString(obj.severity, `lossReport[${idx}].severity`),
    };
  });
}

function parseTargetFormat(raw: unknown): OfficeFormat {
  if (typeof raw !== "string") {
    throw new Error("Invalid importer response targetFormat");
  }
  if (raw === "docx" || raw === "xlsx" || raw === "pptx" || raw === "pdf") {
    return raw;
  }
  throw new Error(`Invalid importer response targetFormat: ${raw}`);
}

/**
 * Execute an external format import using ABI 19 exports on a verified importer EngineHandle.
 * Always closes the Wasm importer context in `finally` and honors `AbortSignal`.
 */
export async function runExternalImport(
  engine: EngineHandle,
  inputBytes: Uint8Array,
  options?: ExternalImportOptions,
): Promise<ExternalImportResult> {
  const signal = options?.signal;
  signal?.throwIfAborted();
  checkByteInput(inputBytes, maxImporterInputBytes);
  const serializedBudget = serializeBudget(options?.budget);
  const exports = instantiateImporter(engine);
  const transport = new ByteTransport(exports);
  const context = exports.importer_new();
  try {
    signal?.throwIfAborted();
    const request: Record<string, unknown> = {
      operation: "importBytes",
      bytes: 0,
      ...(options?.format !== undefined ? { format: options.format } : {}),
      ...(options?.preferPreview !== undefined
        ? { preferPreview: options.preferPreview }
        : {}),
      ...(serializedBudget !== undefined ? { budget: serializedBudget } : {}),
    };
    const raw = exports.importer_call(
      context,
      JSON.stringify(request),
      transport.attachments([inputBytes]),
    );
    signal?.throwIfAborted();
    if (typeof raw !== "string") {
      throw new Error("Invalid Wasm importer response");
    }
    const envelope = record(JSON.parse(raw));
    if (envelope.ok !== true) {
      const error = record(envelope.error);
      if (
        envelope.ok !== false ||
        !hasFields(error, ["code", "message", "part"], ["offset"]) ||
        typeof error.code !== "string" ||
        typeof error.message !== "string" ||
        typeof error.part !== "string" ||
        typeof error.offset !== "number"
      ) {
        throw new Error("Invalid Wasm importer error");
      }
      throw new DocumentError(
        error.code,
        error.message,
        error.part,
        error.offset,
      );
    }
    const value = record(envelope.value);
    const targetFormat = parseTargetFormat(value.targetFormat);
    if (!validTargetFormats.has(targetFormat)) {
      throw new Error(`Unsupported importer targetFormat: ${targetFormat}`);
    }
    const template = asBoolean(value.template, "template");
    const previewOnly = asBoolean(value.previewOnly, "previewOnly");
    const previewAvailable = asBoolean(
      value.previewAvailable,
      "previewAvailable",
    );
    if (previewOnly && targetFormat !== "pdf") {
      throw new Error(
        `Invalid importer response: previewOnly result targeted "${targetFormat}" instead of "pdf"`,
      );
    }
    const diagnostics = normalizeDiagnostics(value.diagnostics);
    const lossReport = normalizeLossReport(value.lossReport);
    const packageBytes = transport.output(exports.importer_output(context, 0));
    signal?.throwIfAborted();
    const previewPdfBytes = previewOnly
      ? previewAvailable
        ? packageBytes
        : undefined
      : previewAvailable
        ? transport.output(exports.importer_output(context, 1))
        : undefined;
    signal?.throwIfAborted();
    return {
      targetFormat,
      packageBytes,
      ...(previewPdfBytes !== undefined ? { previewPdfBytes } : {}),
      template,
      previewOnly,
      previewAvailable,
      diagnostics,
      lossReport,
    };
  } finally {
    exports.importer_close(context);
  }
}

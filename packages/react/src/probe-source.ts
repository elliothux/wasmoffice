import {
  DocumentError,
  inspectBytes,
  inspectRangeSource,
  loadInspectWasm,
  type InspectFormat,
  type InspectReport,
  type OfficeFormat,
} from "@wasmoffice/wasm";
import {
  blobRangeSource,
  httpRangeSource,
  openHttpRange,
} from "@wasmoffice/wasm/range-source";
import type {
  ExternalImportDiagnostic,
  ExternalImportLossItem,
  ImporterFamily,
} from "@wasmoffice/wasm/importers";
import { computeBytesDigest } from "@wasmoffice/web-core/reveal";
import { isMarkupFileName, readFile } from "@wasmoffice/ui/file";
import type {
  OfficeDocument,
  ResolvedDocumentInput,
} from "@wasmoffice/ui/types";
import type { OfficeEditorOptions } from "./index.js";

export interface ExternalImportNotice {
  readonly sourceFormat: InspectFormat;
  readonly sourceName: string;
  readonly importerFamily: ImporterFamily;
  readonly targetFormat: OfficeFormat;
  readonly displayName: string;
  readonly imported: boolean;
  readonly template: boolean;
  readonly previewOnly: boolean;
  readonly previewAvailable: boolean;
  readonly diagnostics: readonly ExternalImportDiagnostic[];
  readonly lossReport: readonly ExternalImportLossItem[];
}

export interface ProbedDocument {
  readonly format: OfficeFormat;
  readonly mountDocument: OfficeDocument | File;
  readonly resolved: ResolvedDocumentInput | undefined;
  readonly forceReadOnly: boolean;
  readonly externalImport: ExternalImportNotice | undefined;
}

const maxInspectFileBytes = 256 * 1024 * 1024;
const maxInspectWholeBytes = 64 * 1024 * 1024;
const maxDigestFileBytes = 16 * 1024 * 1024;

const isFileInput = (value: OfficeDocument | File): value is File =>
  typeof File !== "undefined" && value instanceof File;

const isNativeOfficeFormat = (format: InspectFormat): format is OfficeFormat =>
  format === "docx" ||
  format === "xlsx" ||
  format === "pptx" ||
  format === "pdf";

const isMarkupFormat = (format: InspectFormat): format is "markdown" | "html" =>
  format === "markdown" || format === "html";

function isMarkupHint(name: string, mime?: string): boolean {
  if (isMarkupFileName(name)) return true;
  const normalized = mime?.split(";", 1)[0]?.trim().toLowerCase();
  return (
    normalized === "text/markdown" ||
    normalized === "text/x-markdown" ||
    normalized === "text/html" ||
    normalized === "application/xhtml+xml"
  );
}

function resolveProbedRoute(
  report: InspectReport,
  name: string,
  explicitKind: "markdown" | "html" | undefined,
  mime?: string,
): {
  format: OfficeFormat;
  detectedFormat: OfficeFormat | "markdown" | "html";
} {
  if (
    report.status === "conflict" ||
    report.status === "corrupt" ||
    report.status === "encrypted"
  ) {
    throw inspectFailureError(report);
  }
  if (isNativeOfficeFormat(report.format)) {
    if (report.status !== "ok") throw inspectFailureError(report);
    if (explicitKind !== undefined) {
      throw new DocumentError(
        "conflict",
        `Declared markup kind "${explicitKind}" conflicts with detected format "${report.format}"`,
        "",
        -1,
        "container",
      );
    }
    return { format: report.format, detectedFormat: report.format };
  }
  if (isMarkupFormat(report.format)) {
    if (report.status !== "ok") throw inspectFailureError(report);
    if (explicitKind !== undefined && explicitKind !== report.format) {
      throw new DocumentError(
        "conflict",
        `Declared markup kind "${explicitKind}" conflicts with detected format "${report.format}"`,
        "",
        -1,
        "container",
      );
    }
    if (explicitKind === undefined && !isMarkupHint(name, mime)) {
      throw new DocumentError(
        "unsupported",
        `Ambiguous text input requires explicit markup kind ("markdown" or "html") (${name})`,
        "",
        -1,
        "container",
      );
    }
    return { format: "docx", detectedFormat: explicitKind ?? report.format };
  }
  if (report.format === "unknown" && explicitKind !== undefined) {
    return { format: "docx", detectedFormat: explicitKind };
  }
  throw inspectFailureError(report);
}

function inspectFailureError(report: InspectReport): DocumentError {
  const status = report.status !== "ok" ? report.status : "unsupported";
  const detail =
    report.diagnostics[0]?.message ??
    report.risks[0]?.message ??
    (report.missing.length > 0
      ? `missing ${report.missing.join(", ")}`
      : undefined);
  const message = detail
    ? `Document ${status} (${report.format}): ${detail}`
    : `Document ${status} (${report.format})`;
  return new DocumentError(
    status,
    message,
    report.diagnostics[0]?.part ?? "",
    -1,
    "container",
  );
}

const isExternalFormat = (report: InspectReport): boolean =>
  report.importerFamily !== undefined ||
  (!isNativeOfficeFormat(report.format) &&
    !isMarkupFormat(report.format) &&
    report.format !== "unknown");

async function importExternalSource(
  report: InspectReport,
  document: OfficeDocument | File,
  sourceBytes: Uint8Array | undefined,
  resources: OfficeEditorOptions["resources"],
  readOnlyLocked: boolean,
  previewOnlyOption: boolean | undefined,
  explicitKind: "markdown" | "html" | undefined,
  signal?: AbortSignal,
): Promise<ProbedDocument> {
  if (report.status !== "ok") throw inspectFailureError(report);
  if (explicitKind !== undefined) {
    throw new DocumentError(
      "conflict",
      `Declared markup kind "${explicitKind}" conflicts with detected format "${report.format}"`,
      "",
      -1,
      "container",
    );
  }
  const importers = await import("@wasmoffice/wasm/importers");
  signal?.throwIfAborted();
  const family =
    report.importerFamily ?? importers.importerFamilyForFormat(report.format);
  if (!family) throw inspectFailureError(report);
  let bytes = sourceBytes;
  if (!bytes) {
    if (!isFileInput(document) || document.size > maxInspectWholeBytes) {
      throw new DocumentError(
        "limit-exceeded",
        `External format import requires an in-memory file within ${maxInspectWholeBytes} bytes (${document.name})`,
        "",
        -1,
        "container",
      );
    }
    bytes = (
      await readFile(document, signal ?? new AbortController().signal)
    ).slice();
    signal?.throwIfAborted();
  }
  const engine = await importers.loadImporterEngine(family, resources, signal);
  signal?.throwIfAborted();
  const hasPreview = report.capabilities.some(
    (c) => c.action === "embedded-preview" && c.status === "supported",
  );
  const preferPreview =
    family === "iwork" &&
    hasPreview &&
    (previewOnlyOption === true || readOnlyLocked);
  const result = await importers.runExternalImport(engine, bytes, {
    format: report.format,
    preferPreview,
    signal,
  });
  signal?.throwIfAborted();
  const isPreviewPdf = result.previewOnly || result.targetFormat === "pdf";
  const displayName = importers.rewrittenImportedName(
    document.name,
    result.targetFormat,
  );
  const contentVersion = await computeBytesDigest(result.packageBytes);
  signal?.throwIfAborted();
  return {
    format: result.targetFormat,
    mountDocument: { name: displayName, bytes: result.packageBytes },
    resolved: {
      source: result.packageBytes,
      bytes: result.packageBytes,
      contentVersion,
      detectedFormat: result.targetFormat,
      imported: !isPreviewPdf,
    },
    forceReadOnly: isPreviewPdf,
    externalImport: {
      sourceFormat: report.format,
      sourceName: document.name,
      importerFamily: family,
      targetFormat: result.targetFormat,
      displayName,
      imported: !isPreviewPdf,
      template: result.template,
      previewOnly: result.previewOnly,
      previewAvailable: result.previewAvailable,
      diagnostics: result.diagnostics,
      lossReport: result.lossReport,
    },
  };
}

export async function probeDocumentSource(
  document: OfficeDocument | File,
  resources: OfficeEditorOptions["resources"],
  readOnlyLocked: boolean,
  previewOnlyOption: boolean | undefined,
  signal?: AbortSignal,
): Promise<ProbedDocument> {
  // Capture caller byte buffer synchronously before the first await.
  const copiedInputBytes =
    !isFileInput(document) && document.bytes !== undefined
      ? document.bytes.slice()
      : undefined;
  signal?.throwIfAborted();
  const name = document.name;
  if (!isFileInput(document) && document.blank === true) {
    const dot = name.lastIndexOf(".");
    const ext = dot >= 0 ? name.slice(dot + 1).toLowerCase() : "";
    if (ext === "docx" || ext === "xlsx" || ext === "pptx" || ext === "pdf") {
      return {
        format: ext,
        mountDocument: document,
        resolved: undefined,
        forceReadOnly: false,
        externalImport: undefined,
      };
    }
    throw new DocumentError(
      "unsupported",
      `Unsupported blank document format (${name})`,
      "",
      -1,
      "container",
    );
  }
  const handle = await loadInspectWasm(resources, signal);
  signal?.throwIfAborted();
  const explicitKind = !isFileInput(document)
    ? document.markup?.kind
    : undefined;
  const fileMime =
    isFileInput(document) && document.type ? document.type : undefined;
  const hint = fileMime
    ? { filename: name, mime: fileMime }
    : { filename: name };
  const opts = signal ? { hint, signal } : { hint };
  const finishBytes = async (
    report: InspectReport,
    snapshot: Uint8Array,
    mime?: string,
  ): Promise<ProbedDocument> => {
    if (isExternalFormat(report)) {
      return importExternalSource(
        report,
        document,
        snapshot,
        resources,
        readOnlyLocked,
        previewOnlyOption,
        explicitKind,
        signal,
      );
    }
    const route = resolveProbedRoute(report, name, explicitKind, mime);
    const isMarkup = isMarkupFormat(route.detectedFormat);
    const contentVersion = await computeBytesDigest(snapshot);
    signal?.throwIfAborted();
    return {
      format: route.format,
      mountDocument: document,
      resolved: {
        source: snapshot,
        bytes: snapshot,
        ...(isMarkup ? {} : { originalBytes: snapshot }),
        contentVersion,
        detectedFormat: route.detectedFormat,
      },
      forceReadOnly: false,
      externalImport: undefined,
    };
  };
  if (isFileInput(document)) {
    if (document.size <= maxDigestFileBytes) {
      const snapshot = (
        await readFile(document, signal ?? new AbortController().signal)
      ).slice();
      signal?.throwIfAborted();
      const report = await inspectBytes(handle, snapshot, opts);
      signal?.throwIfAborted();
      return finishBytes(report, snapshot, fileMime);
    }
    const report = await inspectRangeSource(
      handle,
      blobRangeSource(document),
      opts,
    );
    signal?.throwIfAborted();
    if (isExternalFormat(report)) {
      return importExternalSource(
        report,
        document,
        undefined,
        resources,
        readOnlyLocked,
        previewOnlyOption,
        explicitKind,
        signal,
      );
    }
    const route = resolveProbedRoute(report, name, explicitKind, fileMime);
    return {
      format: route.format,
      mountDocument: document,
      resolved: {
        source: document,
        ranged: document,
        detectedFormat: route.detectedFormat,
      },
      forceReadOnly: false,
      externalImport: undefined,
    };
  }
  if (document.url !== undefined) {
    const remote = await openHttpRange(
      document.url,
      maxInspectFileBytes,
      maxInspectWholeBytes,
      signal,
    );
    signal?.throwIfAborted();
    if (remote instanceof Uint8Array) {
      const snapshot = remote.slice();
      const report = await inspectBytes(handle, snapshot, opts);
      signal?.throwIfAborted();
      return finishBytes(report, snapshot);
    }
    const report = await inspectRangeSource(
      handle,
      httpRangeSource(remote),
      opts,
    );
    signal?.throwIfAborted();
    if (isExternalFormat(report)) {
      return importExternalSource(
        report,
        document,
        undefined,
        resources,
        readOnlyLocked,
        previewOnlyOption,
        explicitKind,
        signal,
      );
    }
    const route = resolveProbedRoute(report, name, explicitKind);
    return {
      format: route.format,
      mountDocument: document,
      resolved: {
        source: remote,
        ranged: remote,
        detectedFormat: route.detectedFormat,
      },
      forceReadOnly: false,
      externalImport: undefined,
    };
  }
  if (copiedInputBytes !== undefined) {
    const report = await inspectBytes(handle, copiedInputBytes, opts);
    signal?.throwIfAborted();
    return finishBytes(report, copiedInputBytes);
  }
  throw new DocumentError(
    "unsupported",
    `Document input has no readable source (${name})`,
    "",
    -1,
    "input",
  );
}

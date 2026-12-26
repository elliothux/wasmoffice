import { realpath, stat } from "node:fs/promises";
import { basename } from "node:path";
import {
  DocumentError,
  inspectBytes,
  inspectRangeSource,
  type InspectBudget,
  type InspectCapabilityAction,
  type InspectHint,
  type InspectMode,
  type InspectOptions,
  type InspectReport,
  type InspectStatus,
} from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import { loadNodeInspectHandle } from "./assets.js";
import type { CollaborativeDocumentSession } from "./collaboration.js";
import { Docx, type DocxImportMarkupOptions } from "./docx.js";
import {
  asRecord,
  canOpenQuickReport,
  extractFullDetails,
  isNativeOfficeFormat,
  mergeDiagnostics,
  mergeFullMetadata,
  mergeMissing,
  normalizeFullCapabilities,
  normalizeFullDiagnostics,
  normalizeFullRisks,
  parseInspectStatus,
  pruneResolvedQuickMissing,
  resolveEncryptedFlag,
} from "./inspect-normalize.js";
import {
  assertReaderVersionSnapshot,
  assertValidByteBudget,
  checkAborted,
  isFileHandle,
  isRandomAccessReader,
  maxNodeByteBudget,
  prepareOpenInput,
  resolveLocalPath,
  snapshotReaderVersion,
  wrapVersionedReader,
  type ImportedSourceIdentity,
  type NodeCallOptions,
  type NodeFontSource,
  type NodeOpenInput,
} from "./io.js";
import { Pdf } from "./pdf.js";
import {
  attachSessionImportedSourceIdentity,
  attachSessionQuickReport,
  type NodeOpenWithPluginsOptions,
  type NodeSessionHandle,
} from "./pool.js";
import { Pptx } from "./pptx.js";
import { Xlsx } from "./xlsx.js";

export type MarkupKind = "markdown" | "html";

export interface NodeOpenDocumentOptions extends NodeOpenWithPluginsOptions {
  readonly kind?: MarkupKind | undefined;
  readonly hint?: InspectHint | undefined;
  readonly maxChars?: number | undefined;
  readonly maxDepth?: number | undefined;
  readonly maxNodes?: number | undefined;
  readonly maxParagraphs?: number | undefined;
  readonly maxImages?: number | undefined;
  readonly maxImageBytes?: number | undefined;
}

export type OfficeDocumentSession = Docx | Xlsx | Pptx | Pdf;
export type NodeDocumentSession =
  OfficeDocumentSession | CollaborativeDocumentSession;

export interface NodeInspectOptions extends InspectOptions {
  readonly mode?: InspectMode | undefined;
  readonly password?: string | undefined;
  readonly fonts?: readonly NodeFontSource[] | undefined;
  readonly profile?: Readonly<Record<string, string>> | undefined;
  readonly date?: string | undefined;
  readonly rangedThresholdBytes?: number | undefined;
  readonly maxBytes?: number | undefined;
}

export interface NodeSessionInspectOptions extends NodeCallOptions {
  readonly mode?: InspectMode | undefined;
  readonly profile?: Readonly<Record<string, string>> | undefined;
  readonly budget?: InspectBudget | undefined;
}

const defaultQuickBudget: Required<InspectBudget> = {
  maxReadBytes: 1_048_576,
  maxRangeRequests: 32,
  maxMetadataInflateBytes: 262_144,
};

const quickRangeThresholdBytes = 262_144;

function buildSessionQuickReport(
  handle: NodeSessionHandle,
  rawObj: Record<string, unknown>,
  delta?: { readonly bytesRead: number; readonly rangeRequests: number },
): InspectReport {
  const actions: readonly InspectCapabilityAction[] = [
    "view",
    "edit",
    "save",
    "extract",
    "render",
    "export",
  ];
  const encrypted = resolveEncryptedFlag(handle.format, rawObj);
  const missing = Array.isArray(rawObj.missing)
    ? rawObj.missing.filter((part): part is string => typeof part === "string")
    : [];
  const metadataInflatedBytes =
    typeof rawObj.metadataInflatedBytes === "number" &&
    Number.isSafeInteger(rawObj.metadataInflatedBytes) &&
    rawObj.metadataInflatedBytes >= 0
      ? rawObj.metadataInflatedBytes
      : 0;
  return {
    mode: "quick",
    format: handle.format,
    status: parseInspectStatus(rawObj.status),
    ...(encrypted !== undefined ? { encrypted } : {}),
    container: handle.format === "pdf" ? "pdf" : "ooxml",
    metadata: mergeFullMetadata(handle.format, rawObj),
    capabilities: actions.map((action) => ({
      action,
      status: "unknown",
      reason: "session-quick-summary",
      scope: "session",
      requiredResources: [],
    })),
    risks: [],
    diagnostics: [],
    diagnosticsTruncated: false,
    missing,
    metrics: {
      bytesRead: delta?.bytesRead ?? 0,
      rangeRequests: delta?.rangeRequests ?? 0,
      metadataInflatedBytes,
      sourceSize: handle.sourceSize ?? 0,
    },
  };
}

function quickMissingParts(format: OfficeFormat): readonly string[] {
  return format === "docx" || format === "xlsx" || format === "pptx"
    ? ["docProps/core.xml", "docProps/app.xml"]
    : ["metadata"];
}

function validateQuickBudget(budget: InspectBudget | undefined): void {
  if (!budget) return;
  for (const [name, value] of [
    ["maxReadBytes", budget.maxReadBytes],
    ["maxRangeRequests", budget.maxRangeRequests],
    ["maxMetadataInflateBytes", budget.maxMetadataInflateBytes],
  ] as const) {
    if (value !== undefined && (!Number.isSafeInteger(value) || value < 0)) {
      throw new DocumentError(
        "invalid-operation",
        `${name} must be a non-negative integer`,
        "",
        -1,
        "input",
      );
    }
  }
}

function buildIncompleteQuickReport(
  handle: NodeSessionHandle,
  message: string,
  delta: { readonly bytesRead: number; readonly rangeRequests: number },
): InspectReport {
  const missing = quickMissingParts(handle.format);
  return {
    ...buildSessionQuickReport(
      handle,
      { status: "incomplete", missing, metadataInflatedBytes: 0 },
      delta,
    ),
    diagnostics: [
      {
        code: "probe-budget-exceeded",
        severity: "warning",
        part: missing[0] ?? "",
        message,
        action: "inspect-full",
      },
    ],
  };
}

function mergeFullReport(
  format: OfficeFormat,
  raw: unknown,
  quick?: InspectReport,
): InspectReport {
  const rawObj = asRecord(raw) ?? {};
  const encrypted = resolveEncryptedFlag(format, rawObj, quick);
  const fullMissing = Array.isArray(rawObj.missing)
    ? rawObj.missing.filter((part): part is string => typeof part === "string")
    : [];
  const rawStatus =
    typeof rawObj.status === "string"
      ? parseInspectStatus(rawObj.status)
      : undefined;
  const capabilities = normalizeFullCapabilities(rawObj.capabilities);
  const risks = normalizeFullRisks(format, rawObj);
  const fullDiags = normalizeFullDiagnostics(rawObj.diagnostics);
  const prunedQuickMissing = pruneResolvedQuickMissing(
    quick?.missing ?? [],
    rawObj,
    fullMissing,
    rawStatus,
    fullDiags,
  );
  const missing = mergeMissing(prunedQuickMissing, fullMissing);
  let status: InspectStatus;
  if (fullMissing.length > 0 || rawStatus === "incomplete") {
    status = "incomplete";
  } else if (rawStatus !== undefined && rawStatus !== "ok") {
    status = rawStatus;
  } else if (
    quick?.status === "encrypted" ||
    (missing.length === 0 && quick?.status === "incomplete")
  ) {
    status = "ok";
  } else if (missing.length > 0 && quick?.status === "incomplete") {
    status = "incomplete";
  } else {
    status = rawStatus ?? quick?.status ?? "ok";
  }
  const mergedDiags = mergeDiagnostics(
    quick?.diagnostics ?? [],
    fullDiags,
    quick?.diagnosticsTruncated ?? false,
    rawObj.diagnosticsTruncated === true,
  );
  const details = extractFullDetails(format, rawObj);
  return {
    mode: "full",
    format,
    status,
    ...(encrypted !== undefined ? { encrypted } : {}),
    container: quick?.container ?? (format === "pdf" ? "pdf" : "ooxml"),
    metadata: mergeFullMetadata(format, rawObj, quick?.metadata),
    capabilities,
    risks,
    diagnostics: mergedDiags.diagnostics,
    diagnosticsTruncated: mergedDiags.diagnosticsTruncated,
    missing,
    metrics: quick?.metrics ?? {
      bytesRead: 0,
      rangeRequests: 0,
      metadataInflatedBytes: 0,
      sourceSize: 0,
    },
    ...(details !== undefined ? { details } : {}),
  };
}

async function runQuickInspect(
  input: NodeOpenInput,
  options?: NodeInspectOptions,
): Promise<InspectReport> {
  checkAborted(options?.signal);
  const budget: InspectBudget = {
    maxReadBytes:
      options?.budget?.maxReadBytes ?? defaultQuickBudget.maxReadBytes,
    maxRangeRequests:
      options?.budget?.maxRangeRequests ?? defaultQuickBudget.maxRangeRequests,
    maxMetadataInflateBytes:
      options?.budget?.maxMetadataInflateBytes ??
      defaultQuickBudget.maxMetadataInflateBytes,
  };
  let hint = options?.hint;
  if (
    (typeof input === "string" || input instanceof URL) &&
    hint?.filename === undefined
  ) {
    const local = resolveLocalPath(input);
    hint = { ...hint, filename: basename(local) };
  }
  const inspectOpts: InspectOptions = {
    budget,
    ...(hint !== undefined ? { hint } : {}),
    ...(options?.signal !== undefined ? { signal: options.signal } : {}),
  };

  const maxBytes =
    options?.maxBytes !== undefined
      ? assertValidByteBudget(options.maxBytes, "maxBytes")
      : maxNodeByteBudget;
  if (input instanceof Uint8Array && input.byteLength > maxBytes) {
    throw new DocumentError(
      "limit-exceeded",
      `Input exceeds maxBytes limit (${maxBytes} bytes)`,
      "",
      -1,
      "open",
    );
  }

  const inspectHandle = await loadNodeInspectHandle();
  checkAborted(options?.signal);

  if (input instanceof Uint8Array) {
    return await inspectBytes(inspectHandle, input, inspectOpts);
  }

  const maxReadBytes = budget.maxReadBytes ?? defaultQuickBudget.maxReadBytes;
  const forceRanged = maxReadBytes <= 0;
  const threshold = forceRanged
    ? undefined
    : Math.min(
        options?.rangedThresholdBytes ?? quickRangeThresholdBytes,
        maxReadBytes,
        maxBytes,
      );
  const prepared = await prepareOpenInput(input, {
    ...(threshold !== undefined ? { rangedThresholdBytes: threshold } : {}),
    ...(forceRanged ? { forceRanged: true } : {}),
    maxBytes,
    ...(options?.signal !== undefined ? { signal: options.signal } : {}),
  });
  try {
    checkAborted(options?.signal);
    if (prepared.kind === "bytes") {
      return await inspectBytes(inspectHandle, prepared.bytes!, inspectOpts);
    }
    return await inspectRangeSource(
      inspectHandle,
      prepared.reader!,
      inspectOpts,
    );
  } finally {
    await prepared.cleanup?.();
  }
}

function buildInspectCommand(
  format: OfficeFormat,
  profile?: Readonly<Record<string, string>>,
  quickOnly?: boolean,
  budget?: InspectBudget,
): Record<string, unknown> {
  switch (format) {
    case "docx":
    case "xlsx":
    case "pptx": {
      const operation =
        format === "docx"
          ? "inspectDocxFull"
          : format === "xlsx"
            ? "inspectXlsxFull"
            : "inspectPptxFull";
      return quickOnly
        ? {
            operation,
            quickOnly: true,
            ...(budget?.maxMetadataInflateBytes !== undefined
              ? { maxMetadataInflateBytes: budget.maxMetadataInflateBytes }
              : {}),
            ...(budget?.maxReadBytes !== undefined
              ? { maxReadBytes: budget.maxReadBytes }
              : {}),
          }
        : {
            operation,
            ...(format === "docx" && profile !== undefined ? { profile } : {}),
          };
    }
    case "pdf":
      return { operation: "inspectPdfFull" };
  }
}

/**
 * Inspect an already-open session at its current revision without mutating
 * revision, history, active page/slide/sheet, or selection.
 */
export async function inspectOpenSession(
  handle: NodeSessionHandle,
  options?: NodeSessionInspectOptions,
  quickBaseline?: InspectReport,
): Promise<InspectReport> {
  checkAborted(options?.signal);
  handle.assertOpen();
  handle.assertReaderVersion();
  if (
    options?.mode !== undefined &&
    options.mode !== "quick" &&
    options.mode !== "full"
  ) {
    throw new DocumentError(
      "invalid-operation",
      `Unsupported inspect mode: ${String(options.mode)}`,
      "",
      -1,
      "input",
    );
  }
  if (options?.mode === "quick") {
    validateQuickBudget(options.budget);
    const hasCustomBudget = options.budget !== undefined;
    if (!hasCustomBudget) {
      const existing = quickBaseline ?? handle.quickReport;
      if (existing && existing.status === "ok") return existing;
    }
    const maxRangeRequests =
      options.budget?.maxRangeRequests ?? defaultQuickBudget.maxRangeRequests;
    if (handle.isRanged && maxRangeRequests === 0) {
      return buildIncompleteQuickReport(
        handle,
        "Quick inspect exceeded maxRangeRequests (0)",
        { bytesRead: 0, rangeRequests: 0 },
      );
    }
    const callOpts =
      options.signal !== undefined ? { signal: options.signal } : undefined;
    const outcome = await handle.runExclusive(async (tx) => {
      const before = handle.readerMetrics();
      const limited = await handle.runWithRangeRequestLimit(
        maxRangeRequests,
        () =>
          tx.executeRaw<unknown>(
            buildInspectCommand(handle.format, undefined, true, options.budget),
            callOpts,
          ),
      );
      const after = handle.readerMetrics();
      return {
        limited,
        delta: {
          bytesRead: Math.max(0, after.bytesRead - before.bytesRead),
          rangeRequests: Math.max(
            0,
            after.rangeRequests - before.rangeRequests,
          ),
        },
      };
    }, callOpts);
    if (outcome.limited.exceeded) {
      return buildIncompleteQuickReport(
        handle,
        outcome.limited.error.message,
        outcome.delta,
      );
    }
    const rawObj = asRecord(outcome.limited.value) ?? {};
    const report = buildSessionQuickReport(handle, rawObj, outcome.delta);
    if (!hasCustomBudget && report.status === "ok") {
      handle.setQuickReport(report);
    }
    return report;
  }
  const command = buildInspectCommand(handle.format, options?.profile);
  const raw = await handle.executeRaw<unknown>(command, {
    ...(options?.signal !== undefined ? { signal: options.signal } : {}),
    ensureBundledFonts:
      handle.format === "docx" && options?.profile !== undefined,
  });
  return mergeFullReport(
    handle.format,
    raw,
    quickBaseline ?? handle.quickReport,
  );
}

function buildOpenOptions(
  options?: NodeInspectOptions | NodeOpenWithPluginsOptions,
): NodeOpenWithPluginsOptions {
  const plugins = options && "plugins" in options ? options.plugins : undefined;
  return {
    ...(options?.fonts !== undefined ? { fonts: options.fonts } : {}),
    ...(options?.profile !== undefined ? { profile: options.profile } : {}),
    ...(options?.password !== undefined ? { password: options.password } : {}),
    ...(options?.date !== undefined ? { date: options.date } : {}),
    ...(options?.signal !== undefined ? { signal: options.signal } : {}),
    ...(options?.rangedThresholdBytes !== undefined
      ? { rangedThresholdBytes: options.rangedThresholdBytes }
      : {}),
    ...(options?.maxBytes !== undefined ? { maxBytes: options.maxBytes } : {}),
    ...(plugins !== undefined ? { plugins } : {}),
  };
}

function inferMarkupKindFromHint(
  filename?: string,
  mime?: string,
): MarkupKind | undefined {
  if (typeof filename === "string") {
    const lower = filename.toLowerCase();
    if (lower.endsWith(".md") || lower.endsWith(".markdown")) {
      return "markdown";
    }
    if (lower.endsWith(".html") || lower.endsWith(".htm")) {
      return "html";
    }
  }
  if (typeof mime === "string") {
    const normalized = mime.split(";", 1)[0]?.trim().toLowerCase();
    if (normalized === "text/markdown" || normalized === "text/x-markdown") {
      return "markdown";
    }
    if (normalized === "text/html" || normalized === "application/xhtml+xml") {
      return "html";
    }
  }
  return undefined;
}

async function readMarkupBytes(
  input: NodeOpenInput,
  maxBytes: number,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const prepared = await prepareOpenInput(input, {
    forceBytes: true,
    maxBytes,
    ...(signal !== undefined ? { signal } : {}),
  });
  try {
    if (prepared.kind === "bytes") {
      return Uint8Array.from(prepared.bytes!);
    }
    const reader = prepared.reader!;
    if (reader.size > maxBytes) {
      throw new DocumentError(
        "limit-exceeded",
        `Input exceeds maxBytes limit (${maxBytes} bytes)`,
        "",
        -1,
        "open",
      );
    }
    return Uint8Array.from(await reader.read(0, reader.size, signal));
  } finally {
    await prepared.cleanup?.();
  }
}

async function openByFormat(
  format: OfficeFormat,
  input: NodeOpenInput,
  options: NodeOpenWithPluginsOptions,
): Promise<OfficeDocumentSession> {
  switch (format) {
    case "docx":
      return await Docx.open(input, options);
    case "xlsx":
      return await Xlsx.open(input, options);
    case "pptx":
      return await Pptx.open(input, options);
    case "pdf":
      return await Pdf.open(input, options);
  }
}

/**
 * Inspect a file, handle, byte buffer, or RandomAccessReader using `inspect.wasm`
 * in `"quick"` mode (default), or a temporary read-only session in `"full"` mode.
 */
export async function inspect(
  input: NodeOpenInput,
  options?: NodeInspectOptions,
): Promise<InspectReport> {
  checkAborted(options?.signal);
  const mode: InspectMode = options?.mode ?? "quick";
  if (mode !== "quick" && mode !== "full") {
    throw new DocumentError(
      "invalid-operation",
      `Unsupported inspect mode: ${String(mode)}`,
      "",
      -1,
      "input",
    );
  }
  const readerSnapshot = isRandomAccessReader(input)
    ? snapshotReaderVersion(input)
    : undefined;
  const effectiveInput =
    readerSnapshot && isRandomAccessReader(input)
      ? wrapVersionedReader(input, readerSnapshot)
      : input;
  const quick = await runQuickInspect(effectiveInput, options);
  if (readerSnapshot && isRandomAccessReader(input)) {
    assertReaderVersionSnapshot(input, readerSnapshot);
  }
  if (mode === "quick") {
    return quick;
  }
  if (
    !canOpenQuickReport(quick, options?.password) ||
    !isNativeOfficeFormat(quick.format)
  ) {
    return quick;
  }

  const doc = await openByFormat(
    quick.format,
    effectiveInput,
    buildOpenOptions(options),
  );
  attachSessionQuickReport(doc, quick);
  try {
    if (readerSnapshot && isRandomAccessReader(input)) {
      assertReaderVersionSnapshot(input, readerSnapshot);
    }
    return await doc.inspect({
      mode: "full",
      ...(options?.profile !== undefined ? { profile: options.profile } : {}),
      ...(options?.signal !== undefined ? { signal: options.signal } : {}),
    });
  } finally {
    await doc.close().catch(() => undefined);
  }
}

function unopenableError(report: InspectReport): DocumentError {
  const code =
    report.status === "ok" && report.format === "unknown"
      ? "unsupported"
      : report.status;
  const firstDiag = report.diagnostics[0];
  const message =
    firstDiag?.message ||
    `Cannot open document (format: ${report.format}, status: ${report.status})`;
  return new DocumentError(code, message, firstDiag?.part ?? "", -1, "open");
}

/**
 * Probe format using bounded `inspect.wasm`, verify source identity for local
 * paths, and open the matching typed `Docx | Xlsx | Pptx | Pdf` session.
 * Recognizes Markdown and HTML inputs (via `inspect`, explicit `options.kind`,
 * or `.md`/`.html`/`.htm` hints) and routes them through `Docx.importMarkup`
 * without auto-sniffing ambiguous plain text.
 */
export async function openDocument(
  input: NodeOpenInput,
  options?: NodeOpenDocumentOptions,
): Promise<OfficeDocumentSession> {
  checkAborted(options?.signal);
  if (
    options?.kind !== undefined &&
    options.kind !== "markdown" &&
    options.kind !== "html"
  ) {
    throw new DocumentError(
      "invalid-operation",
      `Unsupported markup kind: ${String(options.kind)}`,
      "",
      -1,
      "input",
    );
  }
  const localPath =
    typeof input === "string" || input instanceof URL
      ? resolveLocalPath(input)
      : undefined;
  const beforeStat =
    localPath !== undefined ? await stat(localPath) : undefined;

  const readerSnapshot = isRandomAccessReader(input)
    ? snapshotReaderVersion(input)
    : undefined;
  const effectiveInput =
    readerSnapshot && isRandomAccessReader(input)
      ? wrapVersionedReader(input, readerSnapshot)
      : input;

  const quick = await runQuickInspect(effectiveInput, {
    ...(options?.hint !== undefined ? { hint: options.hint } : {}),
    ...(options?.signal !== undefined ? { signal: options.signal } : {}),
    ...(options?.rangedThresholdBytes !== undefined
      ? { rangedThresholdBytes: options.rangedThresholdBytes }
      : {}),
    ...(options?.maxBytes !== undefined ? { maxBytes: options.maxBytes } : {}),
  });
  if (readerSnapshot && isRandomAccessReader(input)) {
    assertReaderVersionSnapshot(input, readerSnapshot);
  }

  if (localPath !== undefined && beforeStat !== undefined) {
    const afterStat = await stat(localPath);
    if (
      afterStat.dev !== beforeStat.dev ||
      afterStat.ino !== beforeStat.ino ||
      afterStat.mtimeMs !== beforeStat.mtimeMs ||
      afterStat.size !== beforeStat.size
    ) {
      throw new DocumentError(
        "conflict",
        `Source file changed between inspect and open: ${localPath}`,
        "",
        -1,
        "open",
        { resource: localPath },
      );
    }
  }

  const filename =
    options?.hint?.filename ??
    (localPath !== undefined ? basename(localPath) : undefined);
  const hintedMarkup = inferMarkupKindFromHint(filename, options?.hint?.mime);
  const explicitKind = options?.kind;

  let markupKind: MarkupKind | undefined;
  if (
    quick.status === "conflict" ||
    quick.status === "corrupt" ||
    quick.status === "encrypted"
  ) {
    if (!(quick.status === "encrypted" && options?.password !== undefined)) {
      throw unopenableError(quick);
    }
  }
  if (quick.format === "markdown" || quick.format === "html") {
    if (explicitKind !== undefined && explicitKind !== quick.format) {
      throw new DocumentError(
        "conflict",
        `Declared markup kind "${explicitKind}" conflicts with detected format "${quick.format}"`,
        "",
        -1,
        "open",
      );
    }
    if (explicitKind === undefined && hintedMarkup === undefined) {
      // Never auto-sniff ambiguous plain text without an explicit kind or markup hint.
      throw new DocumentError(
        "unsupported",
        `Ambiguous text input requires explicit kind ("markdown" or "html")`,
        "",
        -1,
        "open",
      );
    }
    markupKind = explicitKind ?? quick.format;
  } else if (quick.format === "unknown") {
    if (explicitKind !== undefined) {
      markupKind = explicitKind;
    } else if (hintedMarkup !== undefined) {
      markupKind = hintedMarkup;
    } else {
      throw unopenableError(quick);
    }
  } else if (explicitKind !== undefined) {
    throw new DocumentError(
      "conflict",
      `Declared markup kind "${explicitKind}" conflicts with detected format "${quick.format}"`,
      "",
      -1,
      "open",
    );
  }

  let doc: OfficeDocumentSession;
  let importedSource: ImportedSourceIdentity | undefined;
  if (markupKind !== undefined) {
    if (localPath !== undefined && beforeStat !== undefined) {
      const realPath = await realpath(localPath);
      const realStat = await stat(realPath);
      if (
        realStat.dev !== beforeStat.dev ||
        realStat.ino !== beforeStat.ino ||
        realStat.mtimeMs !== beforeStat.mtimeMs ||
        realStat.size !== beforeStat.size
      ) {
        throw new DocumentError(
          "conflict",
          `Source file changed between inspect and open: ${localPath}`,
          "",
          -1,
          "open",
          { resource: localPath },
        );
      }
      importedSource = {
        path: localPath,
        realPath,
        dev: beforeStat.dev,
        ino: beforeStat.ino,
      };
    } else if (isFileHandle(input)) {
      const handleStat = await input.stat();
      importedSource = {
        path: "",
        realPath: "",
        dev: handleStat.dev,
        ino: handleStat.ino,
      };
    }
    const maxBytes =
      options?.maxBytes !== undefined
        ? assertValidByteBudget(options.maxBytes, "maxBytes")
        : maxNodeByteBudget;
    const bytes = await readMarkupBytes(
      effectiveInput,
      maxBytes,
      options?.signal,
    );
    const importOpts: DocxImportMarkupOptions = {
      kind: markupKind,
      ...(filename !== undefined ? { filename } : {}),
      ...(options?.maxBytes !== undefined
        ? { maxBytes: options.maxBytes }
        : {}),
      ...(options?.maxChars !== undefined
        ? { maxChars: options.maxChars }
        : {}),
      ...(options?.maxDepth !== undefined
        ? { maxDepth: options.maxDepth }
        : {}),
      ...(options?.maxNodes !== undefined
        ? { maxNodes: options.maxNodes }
        : {}),
      ...(options?.maxParagraphs !== undefined
        ? { maxParagraphs: options.maxParagraphs }
        : {}),
      ...(options?.maxImages !== undefined
        ? { maxImages: options.maxImages }
        : {}),
      ...(options?.maxImageBytes !== undefined
        ? { maxImageBytes: options.maxImageBytes }
        : {}),
      ...(options?.fonts !== undefined ? { fonts: options.fonts } : {}),
      ...(options?.profile !== undefined ? { profile: options.profile } : {}),
      ...(options?.signal !== undefined ? { signal: options.signal } : {}),
      ...(options?.plugins !== undefined ? { plugins: options.plugins } : {}),
    };
    doc = await Docx.importMarkup(bytes, importOpts);
    if (importedSource !== undefined) {
      attachSessionImportedSourceIdentity(doc, importedSource);
    }
  } else {
    if (
      !canOpenQuickReport(quick, options?.password) ||
      !isNativeOfficeFormat(quick.format)
    ) {
      throw unopenableError(quick);
    }
    doc = await openByFormat(
      quick.format,
      effectiveInput,
      buildOpenOptions(options),
    );
  }

  attachSessionQuickReport(doc, quick);
  if (readerSnapshot && isRandomAccessReader(input)) {
    try {
      assertReaderVersionSnapshot(input, readerSnapshot);
    } catch (error) {
      await doc.close().catch(() => undefined);
      throw error;
    }
  }
  if (localPath !== undefined && beforeStat !== undefined) {
    const postStat = await stat(localPath).catch(() => undefined);
    const postRealPath =
      importedSource !== undefined
        ? await realpath(localPath).catch(() => undefined)
        : undefined;
    if (
      !postStat ||
      postStat.dev !== beforeStat.dev ||
      postStat.ino !== beforeStat.ino ||
      postStat.mtimeMs !== beforeStat.mtimeMs ||
      postStat.size !== beforeStat.size ||
      (importedSource !== undefined && postRealPath !== importedSource.realPath)
    ) {
      await doc.close().catch(() => undefined);
      throw new DocumentError(
        "conflict",
        `Source file changed during open: ${localPath}`,
        "",
        -1,
        "open",
        { resource: localPath },
      );
    }
  }
  return doc;
}

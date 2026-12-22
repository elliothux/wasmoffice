import { stat } from "node:fs/promises";
import { basename } from "node:path";
import {
  DocumentError,
  inspectBytes,
  inspectRangeSource,
  type InspectBudget,
  type InspectCapability,
  type InspectCapabilityAction,
  type InspectCapabilityStatus,
  type InspectDiagnostic,
  type InspectMetadata,
  type InspectMetadataField,
  type InspectMode,
  type InspectOptions,
  type InspectReport,
  type InspectRisk,
  type InspectStatus,
} from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import { loadNodeInspectHandle } from "./assets.js";
import { Docx } from "./docx.js";
import {
  assertValidByteBudget,
  checkAborted,
  maxNodeByteBudget,
  prepareOpenInput,
  resolveLocalPath,
  type NodeCallOptions,
  type NodeFontSource,
  type NodeOpenInput,
  type NodeOpenOptions,
} from "./io.js";
import { Pdf } from "./pdf.js";
import type { NodeSessionHandle } from "./pool.js";
import { Pptx } from "./pptx.js";
import { Xlsx } from "./xlsx.js";

export type OfficeDocumentSession = Docx | Xlsx | Pptx | Pdf;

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
}

const defaultQuickBudget: Required<InspectBudget> = {
  maxReadBytes: 1_048_576,
  maxRangeRequests: 32,
  maxMetadataInflateBytes: 262_144,
};

const quickRangeThresholdBytes = 262_144;

const capabilityActionSet = new Set<InspectCapabilityAction>([
  "view",
  "edit",
  "save",
  "extract",
  "render",
  "export",
]);

function asRecord(value: unknown): Record<string, unknown> | undefined {
  return typeof value === "object" && value !== null && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : undefined;
}

function nonEmptyString(value: unknown): string | undefined {
  return typeof value === "string" && value.length > 0 ? value : undefined;
}

function mapCapabilityStatus(raw: unknown): InspectCapabilityStatus {
  switch (raw) {
    case "supported":
      return "supported";
    case "limited":
    case "restricted":
      return "limited";
    case "denied":
      return "denied";
    default:
      return "unknown";
  }
}

function normalizeFullCapabilities(raw: unknown): readonly InspectCapability[] {
  if (!Array.isArray(raw)) return [];
  const out: InspectCapability[] = [];
  for (const item of raw) {
    const obj = asRecord(item);
    if (!obj || typeof obj.action !== "string") continue;
    if (!capabilityActionSet.has(obj.action as InspectCapabilityAction))
      continue;
    const action = obj.action as InspectCapabilityAction;
    const status = mapCapabilityStatus(obj.status);
    const reason = nonEmptyString(obj.reason);
    const scope = nonEmptyString(obj.scope);
    const req = Array.isArray(obj.requiredResources)
      ? obj.requiredResources.filter((r): r is string => typeof r === "string")
      : [];
    out.push({
      action,
      status,
      ...(reason !== undefined ? { reason } : {}),
      ...(scope !== undefined ? { scope } : {}),
      requiredResources: req,
    });
  }
  return out;
}

function normalizePptxRiskKind(category: string): string {
  switch (category) {
    case "fontSubstitution":
      return "font-substitution";
    case "preservedOriginal":
      return "preserved-original";
    case "displayDegradation":
      return "display-degradation";
    case "writeBackForbidden":
      return "write-blocked";
    default:
      return category;
  }
}

function normalizeFullRisks(
  format: OfficeFormat,
  rawObj: Record<string, unknown>,
): readonly InspectRisk[] {
  const list =
    format === "xlsx" || format === "pdf" ? rawObj.fidelityRisks : rawObj.risks;
  if (!Array.isArray(list)) return [];
  const out: InspectRisk[] = [];
  for (const entry of list) {
    const obj = asRecord(entry);
    if (!obj) continue;
    if (format === "pptx") {
      const category =
        typeof obj.category === "string"
          ? normalizePptxRiskKind(obj.category)
          : "unknown";
      const slides = Array.isArray(obj.slides)
        ? obj.slides.filter((s): s is string => typeof s === "string")
        : [];
      const part =
        slides[0] ??
        (typeof obj.feature === "string" ? obj.feature : "presentation");
      const message = typeof obj.reason === "string" ? obj.reason : "";
      out.push({ kind: category, part, message });
      continue;
    }
    const kind = typeof obj.kind === "string" ? obj.kind : "unknown";
    const part =
      typeof obj.part === "string"
        ? obj.part
        : typeof obj.scope === "string"
          ? obj.scope
          : "";
    const message =
      typeof obj.message === "string"
        ? obj.message
        : typeof obj.reason === "string"
          ? obj.reason
          : "";
    const severity = nonEmptyString(obj.severity);
    out.push({
      kind,
      part,
      message,
      ...(severity !== undefined ? { severity } : {}),
    });
  }
  return out;
}

function normalizeFullDiagnostics(raw: unknown): readonly InspectDiagnostic[] {
  if (!Array.isArray(raw)) return [];
  const out: InspectDiagnostic[] = [];
  for (const entry of raw) {
    const obj = asRecord(entry);
    if (!obj) continue;
    const code = typeof obj.code === "string" ? obj.code : "diagnostic";
    const part = typeof obj.part === "string" ? obj.part : "";
    const message = typeof obj.message === "string" ? obj.message : "";
    const action =
      typeof obj.action === "string"
        ? obj.action
        : typeof obj.suggestedAction === "string"
          ? obj.suggestedAction
          : "review";
    const severity =
      typeof obj.severity === "string"
        ? obj.severity
        : obj.approximation === true
          ? "info"
          : "warning";
    out.push({ code, severity, part, message, action });
  }
  return out;
}

function mergeFullMetadata(
  format: OfficeFormat,
  rawObj: Record<string, unknown>,
  quickMeta?: InspectMetadata,
): InspectMetadata {
  const out: {
    -readonly [K in keyof InspectMetadata]?: InspectMetadataField;
  } = { ...quickMeta };

  const meta = asRecord(rawObj.metadata);
  if (format === "docx" && meta) {
    const sources = Array.isArray(meta.sources)
      ? meta.sources.filter((s): s is string => typeof s === "string")
      : [];
    const source = sources.join(", ") || "docProps";
    const setField = (target: keyof InspectMetadata, key: string): void => {
      const val = nonEmptyString(meta[key]);
      if (val !== undefined) out[target] = { value: val, source };
    };
    setField("title", "title");
    setField("author", "author");
    setField("subject", "subject");
    setField("creator", "author");
    setField("created", "created");
    setField("modified", "modified");
    setField("application", "application");
    const pageCount = asRecord(rawObj.pageCount);
    if (pageCount && typeof pageCount.value === "number") {
      out.reportedPages = {
        value: String(pageCount.value),
        source: nonEmptyString(pageCount.source) ?? "measured",
      };
    }
  } else if (format === "pdf") {
    if (meta) {
      const mapKey = (target: keyof InspectMetadata, key: string): void => {
        const val = nonEmptyString(meta[key]);
        if (val !== undefined) {
          out[target] = {
            value: val,
            source: quickMeta?.[target]?.source ?? "pdf-info",
          };
        }
      };
      mapKey("title", "Title");
      mapKey("author", "Author");
      mapKey("subject", "Subject");
      mapKey("creator", "Creator");
      mapKey("application", "Producer");
      mapKey("created", "CreationDate");
      mapKey("modified", "ModDate");
    }
    const pageCount = asRecord(rawObj.pageCount);
    if (pageCount && typeof pageCount.value === "number") {
      out.reportedPages = {
        value: String(pageCount.value),
        source: nonEmptyString(pageCount.source) ?? "measured",
      };
    }
  } else if (format === "pptx") {
    if (typeof rawObj.slideCount === "number") {
      out.reportedSlides = {
        value: String(rawObj.slideCount),
        source: nonEmptyString(rawObj.countSource) ?? "measured",
      };
    }
  }
  return out;
}

function resolveEncryptedFlag(
  format: OfficeFormat,
  rawObj: Record<string, unknown>,
  quick?: InspectReport,
): boolean | undefined {
  if (format === "docx") {
    const prot = asRecord(rawObj.protection);
    if (prot && typeof prot.encrypted === "boolean") return prot.encrypted;
  } else if (format === "pdf") {
    const perms = asRecord(rawObj.permissions);
    if (perms && typeof perms.encrypted === "boolean") return perms.encrypted;
  }
  return quick?.encrypted;
}

function mergeFullReport(
  format: OfficeFormat,
  raw: unknown,
  quick?: InspectReport,
): InspectReport {
  const rawObj = asRecord(raw) ?? {};
  const encrypted = resolveEncryptedFlag(format, rawObj, quick);
  const status: InspectStatus = quick?.status ?? "ok";
  const capabilities = normalizeFullCapabilities(rawObj.capabilities);
  const risks = normalizeFullRisks(format, rawObj);
  const diagnostics = normalizeFullDiagnostics(rawObj.diagnostics);
  return {
    mode: "full",
    format,
    status,
    ...(encrypted !== undefined ? { encrypted } : {}),
    container: quick?.container ?? (format === "pdf" ? "pdf" : "ooxml"),
    metadata: mergeFullMetadata(format, rawObj, quick?.metadata),
    capabilities,
    risks,
    diagnostics,
    diagnosticsTruncated: rawObj.diagnosticsTruncated === true,
    missing: quick?.missing ?? [],
    metrics: quick?.metrics ?? {
      bytesRead: 0,
      rangeRequests: 0,
      metadataInflatedBytes: 0,
      sourceSize: 0,
    },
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

  const baseThreshold =
    options?.rangedThresholdBytes !== undefined
      ? Math.min(options.rangedThresholdBytes, budget.maxReadBytes ?? 1_048_576)
      : quickRangeThresholdBytes;
  const threshold =
    baseThreshold > 0 ? Math.min(baseThreshold, maxBytes) : baseThreshold;
  const prepared = await prepareOpenInput(input, {
    rangedThresholdBytes: threshold,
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
): Record<string, unknown> {
  switch (format) {
    case "docx":
      return {
        operation: "inspectDocxFull",
        ...(profile !== undefined ? { profile } : {}),
      };
    case "xlsx":
      return { operation: "inspectXlsxFull" };
    case "pptx":
      return { operation: "inspectPptxFull" };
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
  const command = buildInspectCommand(handle.format, options?.profile);
  const raw = await handle.executeRaw<unknown>(command, {
    ...(options?.signal !== undefined ? { signal: options.signal } : {}),
    ensureBundledFonts:
      handle.format === "docx" && options?.profile !== undefined,
  });
  return mergeFullReport(handle.format, raw, quickBaseline);
}

function buildOpenOptions(
  options?: NodeInspectOptions | NodeOpenOptions,
): NodeOpenOptions {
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
  };
}

async function openByFormat(
  format: OfficeFormat,
  input: NodeOpenInput,
  options: NodeOpenOptions,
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
  const quick = await runQuickInspect(input, options);
  if (mode === "quick") {
    return quick;
  }
  const canUnlockEncrypted =
    options?.password !== undefined &&
    quick.status === "encrypted" &&
    (quick.format === "docx" || quick.format === "pdf");
  if (
    (quick.status !== "ok" && !canUnlockEncrypted) ||
    quick.format === "unknown"
  ) {
    return quick;
  }

  const doc = await openByFormat(
    quick.format,
    input,
    buildOpenOptions(options),
  );
  try {
    const full = await doc.inspect({
      mode: "full",
      ...(options?.profile !== undefined ? { profile: options.profile } : {}),
      ...(options?.signal !== undefined ? { signal: options.signal } : {}),
    });
    const mergedMeta: InspectMetadata = {
      ...quick.metadata,
      ...full.metadata,
    };
    const encrypted = full.encrypted ?? quick.encrypted;
    return {
      ...full,
      ...(encrypted !== undefined ? { encrypted } : {}),
      container: quick.container,
      metadata: mergedMeta,
      missing: quick.missing.length > 0 ? quick.missing : full.missing,
      metrics: quick.metrics,
    };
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
 */
export async function openDocument(
  input: NodeOpenInput,
  options?: NodeOpenOptions,
): Promise<OfficeDocumentSession> {
  checkAborted(options?.signal);
  const localPath =
    typeof input === "string" || input instanceof URL
      ? resolveLocalPath(input)
      : undefined;
  const beforeStat =
    localPath !== undefined ? await stat(localPath) : undefined;

  const quick = await runQuickInspect(input, {
    ...(options?.signal !== undefined ? { signal: options.signal } : {}),
    ...(options?.rangedThresholdBytes !== undefined
      ? { rangedThresholdBytes: options.rangedThresholdBytes }
      : {}),
    ...(options?.maxBytes !== undefined ? { maxBytes: options.maxBytes } : {}),
  });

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

  const canUnlockEncrypted =
    options?.password !== undefined &&
    quick.status === "encrypted" &&
    (quick.format === "docx" || quick.format === "pdf");
  if (
    (quick.status !== "ok" && !canUnlockEncrypted) ||
    quick.format === "unknown"
  ) {
    throw unopenableError(quick);
  }

  const doc = await openByFormat(
    quick.format,
    input,
    buildOpenOptions(options),
  );
  if (localPath !== undefined && beforeStat !== undefined) {
    const postStat = await stat(localPath).catch(() => undefined);
    if (
      !postStat ||
      postStat.dev !== beforeStat.dev ||
      postStat.ino !== beforeStat.ino ||
      postStat.mtimeMs !== beforeStat.mtimeMs ||
      postStat.size !== beforeStat.size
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

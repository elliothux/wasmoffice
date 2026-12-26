import { attachmentBudget, ByteTransport } from "./abi/byte-transport.js";
import { checkByteInput, DocumentError } from "./abi/session.js";
import { hasFields, record } from "./abi/validation.js";
import {
  instantiateInspect,
  type EngineHandle,
  type InspectExports,
} from "./loader.js";
import type { OfficeFormat } from "./assets.js";
import type { ImporterFamily } from "./importers.js";
import type { RuntimeProbeReport } from "./probe-runtime.js";
import { readSourceRanges, type RangeSource } from "./range-source.js";

const maxInspectInputBytes = 256 * 1024 * 1024;

export type InspectMode = "quick" | "full";
export type InspectFormat =
  | "docx"
  | "xlsx"
  | "pptx"
  | "pdf"
  | "markdown"
  | "html"
  | "odt"
  | "ott"
  | "ods"
  | "ots"
  | "odp"
  | "otp"
  | "hwpx"
  | "vsdx"
  | "epub"
  | "mhtml"
  | "eml"
  | "doc"
  | "xls"
  | "xlsb"
  | "ppt"
  | "rtf"
  | "word2003xml"
  | "excel2003xml"
  | "hwp"
  | "msg"
  | "pages"
  | "numbers"
  | "keynote"
  | "unknown";
export type InspectStatus =
  "ok" | "incomplete" | "encrypted" | "corrupt" | "conflict" | "unsupported";
export type InspectCapabilityAction =
  | "view"
  | "edit"
  | "save"
  | "extract"
  | "render"
  | "export"
  | "identify"
  | "embedded-preview"
  | "semantic-import"
  | "save-as-target";
export type InspectCapabilityStatus =
  "supported" | "limited" | "denied" | "unknown";
export type RevealStatus =
  "revealed" | "stale" | "forbidden" | "unsupported" | "not-found";

export interface InspectBudget {
  readonly maxReadBytes?: number;
  readonly maxRangeRequests?: number;
  readonly maxMetadataInflateBytes?: number;
}

export interface InspectHint {
  readonly filename?: string;
  readonly mime?: string;
}

export interface InspectOptions {
  readonly budget?: InspectBudget;
  readonly hint?: InspectHint;
  readonly signal?: AbortSignal;
}

export interface InspectMetadataField {
  readonly value: string;
  readonly source: string;
}

export interface InspectMetadata {
  readonly title?: InspectMetadataField;
  readonly author?: InspectMetadataField;
  readonly subject?: InspectMetadataField;
  readonly creator?: InspectMetadataField;
  readonly created?: InspectMetadataField;
  readonly modified?: InspectMetadataField;
  readonly reportedPages?: InspectMetadataField;
  readonly reportedSlides?: InspectMetadataField;
  readonly application?: InspectMetadataField;
}

export interface InspectCapability {
  readonly action: InspectCapabilityAction;
  readonly status: InspectCapabilityStatus;
  readonly reason?: string;
  readonly scope?: string;
  readonly requiredResources: readonly string[];
}

export interface InspectRisk {
  readonly kind: string;
  readonly part: string;
  readonly message: string;
  readonly severity?: string;
}

export interface InspectDiagnostic {
  readonly code: string;
  readonly severity: string;
  readonly part: string;
  readonly message: string;
  readonly action: string;
}

export interface InspectMetrics {
  readonly bytesRead: number;
  readonly rangeRequests: number;
  readonly metadataInflatedBytes: number;
  readonly sourceSize: number;
}

export interface InspectDocxPageCountDetail {
  readonly value: number | null;
  readonly state: string;
  readonly source: string;
  readonly fontProfile?: Readonly<Record<string, string>>;
  readonly reason?: string;
}

export interface InspectDocxDetails {
  readonly format: "docx";
  readonly pageCount?: InspectDocxPageCountDetail;
  readonly counts?: Readonly<Record<string, unknown>>;
  readonly protection?: Readonly<Record<string, unknown>>;
}

export interface InspectXlsxSheetDetail {
  readonly id: string;
  readonly name: string;
  readonly visibility: string;
  readonly protected: boolean;
  readonly protectionKnown?: boolean;
  readonly kind: string;
  readonly deferred: boolean;
  readonly sparse: boolean;
  readonly materialized: boolean;
}

export interface InspectXlsxDetails {
  readonly format: "xlsx";
  readonly sheets: readonly InspectXlsxSheetDetail[];
  readonly workbookProtection?: Readonly<Record<string, unknown>>;
  readonly sparseState?: Readonly<Record<string, unknown>>;
  readonly date1904?: boolean;
  readonly normalFont?: string;
}

export interface InspectPptxSlideDetail {
  readonly index: number;
  readonly part: string;
  readonly hidden: boolean;
  readonly hasNotes?: boolean;
  readonly readOnly?: boolean;
  readonly readOnlyReason?: string;
}

export interface InspectPptxDetails {
  readonly format: "pptx";
  readonly slides: readonly InspectPptxSlideDetail[];
  readonly slideCount?: number;
  readonly visibleSlideCount?: number;
  readonly width?: number;
  readonly height?: number;
  readonly protection?: Readonly<Record<string, unknown>>;
}

export interface InspectPdfDetails {
  readonly format: "pdf";
  readonly pageCount: number;
  readonly pages?: readonly Readonly<Record<string, unknown>>[];
  readonly permissions?: Readonly<Record<string, unknown>>;
  readonly linearized?: boolean;
  readonly rangeBacked?: boolean;
  readonly modified?: boolean;
}

export type InspectDetails =
  | InspectDocxDetails
  | InspectXlsxDetails
  | InspectPptxDetails
  | InspectPdfDetails;

export interface InspectReport {
  readonly mode: InspectMode;
  readonly format: InspectFormat;
  readonly status: InspectStatus;
  readonly encrypted?: boolean;
  readonly container: string;
  readonly importerFamily?: ImporterFamily;
  readonly targetFormat?: OfficeFormat;
  readonly metadata: InspectMetadata;
  readonly capabilities: readonly InspectCapability[];
  readonly risks: readonly InspectRisk[];
  readonly diagnostics: readonly InspectDiagnostic[];
  readonly diagnosticsTruncated: boolean;
  readonly missing: readonly string[];
  readonly metrics: InspectMetrics;
  readonly details?: InspectDetails;
}

export interface DocumentViewPolicy {
  readonly includeHidden?: boolean;
  readonly includeNotes?: boolean;
  readonly includeMaster?: boolean;
  readonly includeHeadersFooters?: boolean;
  readonly includeFootnotes?: boolean;
  readonly includeComments?: boolean;
  readonly includeDeleted?: boolean;
}

export interface DocxAnchor {
  readonly kind?: "docx";
  readonly part: string;
  readonly path: readonly number[];
  readonly startUtf16: number;
  readonly endUtf16: number;
}

export interface XlsxAnchor {
  readonly sheetId: string;
  readonly row: number;
  readonly col?: number;
  readonly a1?: string;
  readonly startCol?: number;
  readonly endCol?: number;
  readonly range?: string;
  readonly matchField?: string;
  readonly matchStart?: number;
  readonly matchEnd?: number;
}

export interface PptxAnchor {
  readonly kind?: string;
  readonly slidePart: string;
  readonly slideIndex: number;
  readonly objectPath: string;
  readonly startUtf16?: number;
  readonly endUtf16?: number;
}

export interface PdfAnchor {
  readonly part?: string;
  readonly page: number;
  readonly pageId: string;
  readonly blockId?: string;
  readonly blockIndex?: number;
  readonly startUtf16?: number;
  readonly endUtf16?: number;
}

interface DocumentLocationBase {
  readonly protocolVersion: 1;
  readonly scope: "document" | "session";
  readonly contentVersion?: string;
  readonly sessionId?: string;
  readonly revision?: number;
  readonly viewPolicy: DocumentViewPolicy;
}

export interface DocxDocumentLocation extends DocumentLocationBase {
  readonly format: "docx";
  readonly anchor: DocxAnchor;
}

export interface XlsxDocumentLocation extends DocumentLocationBase {
  readonly format: "xlsx";
  readonly anchor: XlsxAnchor;
}

export interface PptxDocumentLocation extends DocumentLocationBase {
  readonly format: "pptx";
  readonly anchor: PptxAnchor;
}

export interface PdfDocumentLocation extends DocumentLocationBase {
  readonly format: "pdf";
  readonly anchor: PdfAnchor;
}

export type DocumentLocation =
  | DocxDocumentLocation
  | XlsxDocumentLocation
  | PptxDocumentLocation
  | PdfDocumentLocation;

export interface RevealResult {
  readonly status: RevealStatus;
  readonly reason?: string;
  readonly location?: DocumentLocation;
}

const formatMap: Readonly<Record<string, InspectFormat>> = {
  Docx: "docx",
  docx: "docx",
  Xlsx: "xlsx",
  xlsx: "xlsx",
  Pptx: "pptx",
  pptx: "pptx",
  Pdf: "pdf",
  pdf: "pdf",
  Markdown: "markdown",
  markdown: "markdown",
  Html: "html",
  html: "html",
  Odt: "odt",
  odt: "odt",
  Ott: "ott",
  ott: "ott",
  Ods: "ods",
  ods: "ods",
  Ots: "ots",
  ots: "ots",
  Odp: "odp",
  odp: "odp",
  Otp: "otp",
  otp: "otp",
  Hwpx: "hwpx",
  hwpx: "hwpx",
  Vsdx: "vsdx",
  vsdx: "vsdx",
  Epub: "epub",
  epub: "epub",
  Mhtml: "mhtml",
  mhtml: "mhtml",
  Eml: "eml",
  eml: "eml",
  Doc: "doc",
  doc: "doc",
  Xls: "xls",
  xls: "xls",
  Xlsb: "xlsb",
  xlsb: "xlsb",
  Ppt: "ppt",
  ppt: "ppt",
  Rtf: "rtf",
  rtf: "rtf",
  Word2003Xml: "word2003xml",
  word2003xml: "word2003xml",
  Excel2003Xml: "excel2003xml",
  excel2003xml: "excel2003xml",
  Hwp: "hwp",
  hwp: "hwp",
  Msg: "msg",
  msg: "msg",
  Pages: "pages",
  pages: "pages",
  Numbers: "numbers",
  numbers: "numbers",
  Keynote: "keynote",
  keynote: "keynote",
  Unknown: "unknown",
  unknown: "unknown",
};

const statusMap: Readonly<Record<string, InspectStatus>> = {
  Ok: "ok",
  ok: "ok",
  Incomplete: "incomplete",
  incomplete: "incomplete",
  Encrypted: "encrypted",
  encrypted: "encrypted",
  Corrupt: "corrupt",
  corrupt: "corrupt",
  Conflict: "conflict",
  conflict: "conflict",
  Unsupported: "unsupported",
  unsupported: "unsupported",
};

const capabilityActions: readonly InspectCapabilityAction[] = [
  "view",
  "edit",
  "save",
  "extract",
  "render",
  "export",
  "identify",
  "embedded-preview",
  "semantic-import",
  "save-as-target",
];
const validImporterFamilies = new Set<ImporterFamily>([
  "odf",
  "xml-packages",
  "publication",
  "legacy",
  "iwork",
]);
const validTargetFormats = new Set<OfficeFormat>([
  "docx",
  "xlsx",
  "pptx",
  "pdf",
]);
const capabilityStatuses: readonly InspectCapabilityStatus[] = [
  "supported",
  "limited",
  "denied",
  "unknown",
];

function asString(value: unknown, label: string): string {
  if (typeof value !== "string")
    throw new Error(`Invalid inspect field: ${label}`);
  return value;
}

function asInt(value: unknown, label: string): number {
  if (typeof value === "number" && Number.isSafeInteger(value)) return value;
  if (typeof value === "string" && /^\d+$/.test(value)) {
    const parsed = Number(value);
    if (Number.isSafeInteger(parsed)) return parsed;
  }
  throw new Error(`Invalid inspect integer: ${label}`);
}

function asStringArray(value: unknown, label: string): readonly string[] {
  if (!Array.isArray(value)) throw new Error(`Invalid inspect array: ${label}`);
  return value.map((item, idx) => asString(item, `${label}[${idx}]`));
}

function normalizeMetadataField(
  raw: unknown,
  label: string,
): InspectMetadataField | undefined {
  if (raw === undefined || raw === null) return undefined;
  const obj = record(raw);
  return {
    value: asString(obj.value, `${label}.value`),
    source: asString(obj.source, `${label}.source`),
  };
}

function normalizeMetadata(raw: unknown): InspectMetadata {
  const obj = record(raw);
  const f = (key: string, alt?: string) =>
    normalizeMetadataField(
      obj[key] ?? (alt ? obj[alt] : undefined),
      `metadata.${alt ?? key}`,
    );
  const out: { -readonly [K in keyof InspectMetadata]?: InspectMetadataField } =
    {};
  const pairs: readonly [
    keyof InspectMetadata,
    InspectMetadataField | undefined,
  ][] = [
    ["title", f("title")],
    ["author", f("author")],
    ["subject", f("subject")],
    ["creator", f("creator")],
    ["created", f("created")],
    ["modified", f("modified")],
    ["reportedPages", f("reported_pages", "reportedPages")],
    ["reportedSlides", f("reported_slides", "reportedSlides")],
    ["application", f("application")],
  ];
  for (const [key, val] of pairs) if (val !== undefined) out[key] = val;
  return out;
}

function normalizeCapabilities(raw: unknown): readonly InspectCapability[] {
  if (!Array.isArray(raw)) throw new Error("Invalid inspect capabilities");
  return raw.map((entry, index) => {
    const obj = record(entry);
    const action = capabilityActions.find((item) => item === obj.action);
    const status = capabilityStatuses.find((item) => item === obj.status);
    if (!action)
      throw new Error(`Invalid capability action: ${String(obj.action)}`);
    if (!status)
      throw new Error(`Invalid capability status: ${String(obj.status)}`);
    const reason =
      typeof obj.reason === "string" && obj.reason.length > 0
        ? obj.reason
        : undefined;
    const scope =
      typeof obj.scope === "string" && obj.scope.length > 0
        ? obj.scope
        : undefined;
    return {
      action,
      status,
      ...(reason !== undefined ? { reason } : {}),
      ...(scope !== undefined ? { scope } : {}),
      requiredResources: asStringArray(
        obj.required_resources ?? obj.requiredResources ?? [],
        `capabilities[${index}].requiredResources`,
      ),
    };
  });
}

function normalizeReport(raw: unknown): InspectReport {
  const obj = record(raw);
  const metricsObj = record(obj.metrics);
  const format =
    typeof obj.format === "string" ? formatMap[obj.format] : undefined;
  const status =
    typeof obj.status === "string" ? statusMap[obj.status] : undefined;
  if (!format) throw new Error(`Invalid inspect format: ${String(obj.format)}`);
  if (!status) throw new Error(`Invalid inspect status: ${String(obj.status)}`);
  if (obj.mode !== "quick" && obj.mode !== "full")
    throw new Error(`Invalid inspect mode: ${String(obj.mode)}`);
  if (!Array.isArray(obj.risks)) throw new Error("Invalid inspect risks");
  if (!Array.isArray(obj.diagnostics))
    throw new Error("Invalid inspect diagnostics");
  const truncated =
    typeof obj.diagnostics_truncated === "boolean"
      ? obj.diagnostics_truncated
      : typeof obj.diagnosticsTruncated === "boolean"
        ? obj.diagnosticsTruncated
        : false;
  const rawFamily = obj.importer_family ?? obj.importerFamily;
  let importerFamily: ImporterFamily | undefined;
  if (rawFamily !== undefined && rawFamily !== null) {
    if (typeof rawFamily === "string") {
      const found = Array.from(validImporterFamilies).find(
        (item) => item === rawFamily,
      );
      if (found) importerFamily = found;
      else throw new Error(`Invalid inspect importerFamily: ${rawFamily}`);
    } else {
      throw new Error(`Invalid inspect importerFamily: ${String(rawFamily)}`);
    }
  }
  const rawTarget = obj.target_format ?? obj.targetFormat;
  let targetFormat: OfficeFormat | undefined;
  if (rawTarget !== undefined && rawTarget !== null) {
    if (typeof rawTarget === "string") {
      const found = Array.from(validTargetFormats).find(
        (item) => item === rawTarget,
      );
      if (found) targetFormat = found;
      else throw new Error(`Invalid inspect targetFormat: ${rawTarget}`);
    } else {
      throw new Error(`Invalid inspect targetFormat: ${String(rawTarget)}`);
    }
  }
  return {
    mode: obj.mode,
    format,
    status,
    ...(typeof obj.encrypted === "boolean" ? { encrypted: obj.encrypted } : {}),
    container: asString(obj.container, "container"),
    ...(importerFamily !== undefined ? { importerFamily } : {}),
    ...(targetFormat !== undefined ? { targetFormat } : {}),
    metadata: normalizeMetadata(obj.metadata),
    capabilities: normalizeCapabilities(obj.capabilities),
    risks: obj.risks.map((entry, idx) => {
      const r = record(entry);
      return {
        kind: asString(r.kind, `risks[${idx}].kind`),
        part: asString(r.part, `risks[${idx}].part`),
        message: asString(r.message, `risks[${idx}].message`),
        ...(typeof r.severity === "string" ? { severity: r.severity } : {}),
      };
    }),
    diagnostics: obj.diagnostics.map((entry, idx) => {
      const d = record(entry);
      return {
        code: asString(d.code, `diagnostics[${idx}].code`),
        severity: asString(d.severity, `diagnostics[${idx}].severity`),
        part: asString(d.part, `diagnostics[${idx}].part`),
        message: asString(d.message, `diagnostics[${idx}].message`),
        action: asString(d.action, `diagnostics[${idx}].action`),
      };
    }),
    diagnosticsTruncated: truncated,
    missing: asStringArray(obj.missing, "missing"),
    metrics: {
      bytesRead: asInt(
        metricsObj.bytes_read ?? metricsObj.bytesRead,
        "metrics.bytesRead",
      ),
      rangeRequests: asInt(
        metricsObj.range_requests ?? metricsObj.rangeRequests,
        "metrics.rangeRequests",
      ),
      metadataInflatedBytes: asInt(
        metricsObj.metadata_inflated_bytes ?? metricsObj.metadataInflatedBytes,
        "metrics.metadataInflatedBytes",
      ),
      sourceSize: asInt(
        metricsObj.source_size ?? metricsObj.sourceSize,
        "metrics.sourceSize",
      ),
    },
  };
}

function serializeOptions(options?: InspectOptions): Record<string, unknown> {
  return {
    ...(options?.budget?.maxReadBytes !== undefined
      ? { maxReadBytes: options.budget.maxReadBytes }
      : {}),
    ...(options?.budget?.maxRangeRequests !== undefined
      ? { maxRangeRequests: options.budget.maxRangeRequests }
      : {}),
    ...(options?.budget?.maxMetadataInflateBytes !== undefined
      ? { maxMetadataInflateBytes: options.budget.maxMetadataInflateBytes }
      : {}),
    ...(options?.hint?.filename !== undefined
      ? { filename: options.hint.filename }
      : {}),
    ...(options?.hint?.mime !== undefined ? { mime: options.hint.mime } : {}),
  };
}

export class InspectSession {
  private closed = false;
  private readonly transport: ByteTransport;

  constructor(
    private readonly exports: InspectExports,
    private readonly context: unknown,
  ) {
    this.transport = new ByteTransport(exports);
  }

  private checkOpen(): void {
    if (this.closed)
      throw new DocumentError("closed-session", "Session is closed", "", -1);
  }

  private call(request: object): unknown {
    this.checkOpen();
    const attachments: Uint8Array[] = [];
    let byteLength = 0;
    const input = JSON.stringify(
      request,
      function (this: object, key, value: unknown) {
        const bytes: unknown =
          value !== null &&
          typeof value === "object" &&
          !(value instanceof Uint8Array)
            ? Object.getOwnPropertyDescriptor(this, key)?.value
            : value;
        if (!(bytes instanceof Uint8Array)) return value;
        byteLength += bytes.byteLength;
        if (!attachmentBudget(byteLength))
          throw new DocumentError(
            "limit-exceeded",
            "ABI input exceeds budget",
            "",
            -1,
          );
        const index = attachments.length;
        attachments.push(bytes);
        return index;
      },
    );
    const raw = this.exports.inspect_call(
      this.context,
      input,
      this.transport.attachments(attachments),
    );
    if (typeof raw !== "string")
      throw new Error("Invalid Wasm inspect response");
    const result = record(JSON.parse(raw));
    if (result.ok === true) return result.value;
    const error = record(result.error);
    if (
      result.ok !== false ||
      !hasFields(error, ["code", "message", "part"], ["offset"])
    ) {
      throw new Error("Invalid Wasm error");
    }
    if (
      typeof error.code === "string" &&
      typeof error.message === "string" &&
      typeof error.part === "string" &&
      typeof error.offset === "number"
    ) {
      throw new DocumentError(
        error.code,
        error.message,
        error.part,
        error.offset,
      );
    }
    throw new Error("Invalid Wasm error");
  }

  inspectBytes(bytes: Uint8Array, options?: InspectOptions): InspectReport {
    checkByteInput(bytes, maxInspectInputBytes);
    return normalizeReport(
      this.call({
        operation: "inspectBytes",
        bytes,
        ...serializeOptions(options),
      }),
    );
  }

  startReader(size: number, options?: InspectOptions): void {
    if (!Number.isSafeInteger(size) || size < 0) {
      throw new DocumentError(
        "invalid-source",
        "Source size must be a non-negative safe integer",
        "",
        -1,
      );
    }
    this.call({
      operation: "startInspectReader",
      size,
      ...serializeOptions(options),
    });
  }

  stepReader(): InspectReport {
    return normalizeReport(this.call({ operation: "stepInspectReader" }));
  }

  supplyRange(bytes: Uint8Array, offset?: number): void {
    checkByteInput(bytes, maxInspectInputBytes);
    this.call({
      operation: "supplyInspectRange",
      ...(offset !== undefined ? { offset } : {}),
      bytes,
    });
  }

  cancelReader(): void {
    this.call({ operation: "cancelInspectReader" });
  }

  outputBytes(slot: number): Uint8Array<ArrayBuffer> {
    this.checkOpen();
    if (!Number.isSafeInteger(slot) || slot < 0 || slot > 2147483647) {
      throw new Error("Invalid Wasm byte output slot");
    }
    return this.transport.output(
      this.exports.inspect_output(this.context, slot),
    );
  }

  close(): void {
    if (this.closed) return;
    this.exports.inspect_close(this.context);
    this.closed = true;
  }
}

export function openInspect(handle: EngineHandle): InspectSession {
  const exports = instantiateInspect(handle);
  return new InspectSession(exports, exports.inspect_new());
}

export async function inspectBytes(
  handle: EngineHandle,
  bytes: Uint8Array,
  options?: InspectOptions,
): Promise<InspectReport> {
  options?.signal?.throwIfAborted();
  checkByteInput(bytes, maxInspectInputBytes);
  const session = openInspect(handle);
  try {
    return session.inspectBytes(bytes, options);
  } finally {
    session.close();
  }
}

export async function inspectRangeSource(
  handle: EngineHandle,
  source: RangeSource,
  options?: InspectOptions,
): Promise<InspectReport> {
  options?.signal?.throwIfAborted();
  const session = openInspect(handle);
  try {
    session.startReader(source.size, options);
    try {
      return await readSourceRanges(
        source,
        () => session.stepReader(),
        (bytes) => session.supplyRange(bytes),
        options?.signal,
      );
    } catch (error) {
      try {
        session.cancelReader();
      } catch {
        // Reader may already have cleared on failure.
      }
      throw error;
    }
  } finally {
    session.close();
  }
}

function runtimeFlagForAction(
  runtime: RuntimeProbeReport,
  action: InspectCapabilityAction,
): boolean {
  switch (action) {
    case "view":
      return runtime.canView;
    case "edit":
      return runtime.canEdit;
    case "save":
      return runtime.canSave;
    case "render":
      return runtime.canRender;
    case "extract":
      return runtime.canExtract;
    case "export":
      return runtime.canSave && runtime.canRender;
    case "identify":
      return true;
    case "embedded-preview":
      return runtime.canView;
    case "semantic-import":
      return runtime.canExtract;
    case "save-as-target":
      return runtime.canSave;
  }
}

function combineCapabilityPair(
  runtimeCap: InspectCapability | undefined,
  docCap: InspectCapability | undefined,
): InspectCapability {
  const action = docCap?.action ?? runtimeCap?.action ?? "view";
  const rStatus = runtimeCap?.status ?? "supported";
  const dStatus = docCap?.status ?? "supported";
  const requiredResources = Array.from(
    new Set([
      ...(runtimeCap?.requiredResources ?? []),
      ...(docCap?.requiredResources ?? []),
    ]),
  );
  let status: InspectCapabilityStatus = "supported";
  let primary: InspectCapability | undefined = docCap ?? runtimeCap;
  if (rStatus === "denied" || dStatus === "denied") {
    status = "denied";
    primary = rStatus === "denied" ? runtimeCap : docCap;
  } else if (rStatus === "unknown" || dStatus === "unknown") {
    status = "unknown";
    primary = dStatus === "unknown" ? docCap : runtimeCap;
  } else if (rStatus === "limited" || dStatus === "limited") {
    status = "limited";
    primary = dStatus === "limited" ? docCap : runtimeCap;
  }
  const reason = primary?.reason ?? runtimeCap?.reason ?? docCap?.reason;
  const scope = primary?.scope ?? runtimeCap?.scope ?? docCap?.scope;
  return {
    action,
    status,
    ...(reason !== undefined ? { reason } : {}),
    ...(scope !== undefined ? { scope } : {}),
    requiredResources,
  };
}

export function intersectCapabilities(
  runtime: RuntimeProbeReport,
  document: InspectReport,
): readonly InspectCapability[] {
  const runtimeMap = new Map<InspectCapabilityAction, InspectCapability>(
    runtime.capabilities.map((cap) => [cap.action, cap]),
  );
  const resolveRuntimeCap = (
    action: InspectCapabilityAction,
  ): InspectCapability | undefined => {
    const listed = runtimeMap.get(action);
    if (
      !runtimeFlagForAction(runtime, action) &&
      (!listed || listed.status === "supported")
    ) {
      return {
        action,
        status: "denied",
        reason: listed?.reason ?? `runtime-${action}-unavailable`,
        scope: listed?.scope ?? "runtime",
        requiredResources: listed?.requiredResources ?? [],
      };
    }
    return listed;
  };
  const seen = new Set<InspectCapabilityAction>();
  const result: InspectCapability[] = [];
  for (const docCap of document.capabilities) {
    seen.add(docCap.action);
    result.push(
      combineCapabilityPair(resolveRuntimeCap(docCap.action), docCap),
    );
  }
  for (const runtimeCap of runtime.capabilities) {
    if (!seen.has(runtimeCap.action)) {
      seen.add(runtimeCap.action);
      result.push(
        combineCapabilityPair(resolveRuntimeCap(runtimeCap.action), undefined),
      );
    }
  }
  return result;
}

import type {
  InspectCapability,
  InspectCapabilityAction,
  InspectCapabilityStatus,
  InspectDetails,
  InspectDiagnostic,
  InspectDocxPageCountDetail,
  InspectFormat,
  InspectMetadata,
  InspectMetadataField,
  InspectPptxSlideDetail,
  InspectReport,
  InspectRisk,
  InspectStatus,
  InspectXlsxSheetDetail,
} from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";

const maxInspectDiagnostics = 256;

const capabilityActionSet = new Set<InspectCapabilityAction>([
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
]);

export function isNativeOfficeFormat(
  format: InspectFormat,
): format is OfficeFormat {
  return (
    format === "docx" ||
    format === "xlsx" ||
    format === "pptx" ||
    format === "pdf"
  );
}

export function asRecord(value: unknown): Record<string, unknown> | undefined {
  return typeof value === "object" && value !== null && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : undefined;
}

function nonEmptyString(value: unknown): string | undefined {
  return typeof value === "string" && value.length > 0 ? value : undefined;
}

export function parseInspectStatus(raw: unknown): InspectStatus {
  switch (raw) {
    case "ok":
    case "incomplete":
    case "encrypted":
    case "corrupt":
    case "conflict":
    case "unsupported":
      return raw;
    default:
      return "ok";
  }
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

export function normalizeFullCapabilities(
  raw: unknown,
): readonly InspectCapability[] {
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

export function normalizeFullRisks(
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

export function normalizeFullDiagnostics(
  raw: unknown,
): readonly InspectDiagnostic[] {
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

export function mergeDiagnostics(
  quickDiags: readonly InspectDiagnostic[],
  fullDiags: readonly InspectDiagnostic[],
  quickTruncated: boolean,
  fullTruncated: boolean,
): {
  readonly diagnostics: readonly InspectDiagnostic[];
  readonly diagnosticsTruncated: boolean;
} {
  const seen = new Set<string>();
  const out: InspectDiagnostic[] = [];
  let truncated = quickTruncated || fullTruncated;
  const push = (diag: InspectDiagnostic) => {
    const key = `${diag.code}\0${diag.severity}\0${diag.part}\0${diag.message}`;
    if (seen.has(key)) return;
    seen.add(key);
    if (out.length >= maxInspectDiagnostics) {
      truncated = true;
      return;
    }
    out.push(diag);
  };
  for (const diag of quickDiags) push(diag);
  for (const diag of fullDiags) push(diag);
  return { diagnostics: out, diagnosticsTruncated: truncated };
}

function normalizePartKey(part: string): string {
  return part.replace(/^\/+/, "").toLowerCase();
}

export function pruneResolvedQuickMissing(
  quickMissing: readonly string[],
  rawObj: Record<string, unknown>,
  fullMissing: readonly string[],
  fullStatus: InspectStatus | undefined,
  fullDiags: readonly InspectDiagnostic[],
): readonly string[] {
  if (quickMissing.length === 0) return [];
  const meta = asRecord(rawObj.metadata);
  const sources = new Set<string>(
    meta && Array.isArray(meta.sources)
      ? meta.sources
          .filter((s): s is string => typeof s === "string")
          .map(normalizePartKey)
      : [],
  );
  const fullMissingKeys = new Set<string>(fullMissing.map(normalizePartKey));
  const fullDiagParts = new Set<string>(
    fullDiags
      .map((d) => d.part)
      .filter((p) => p.length > 0)
      .map(normalizePartKey),
  );
  const hasFullMissingList = Array.isArray(rawObj.missing);
  const hasPopulatedMetadata =
    meta !== undefined &&
    Object.entries(meta).some(
      ([k, v]) => k !== "sources" && typeof v === "string" && v.length > 0,
    );
  const docPropsAuthoritative =
    hasFullMissingList ||
    fullStatus === "ok" ||
    sources.size > 0 ||
    hasPopulatedMetadata;
  return quickMissing.filter((part) => {
    const key = normalizePartKey(part);
    if (fullMissingKeys.has(key)) return false;
    if (sources.has(key)) return false;
    if (
      docPropsAuthoritative &&
      key.startsWith("docprops/") &&
      (hasFullMissingList || !fullDiagParts.has(key))
    ) {
      return false;
    }
    if (
      key === "metadata" &&
      (fullStatus === "ok" || hasPopulatedMetadata || sources.size > 0) &&
      !fullDiagParts.has("metadata")
    ) {
      return false;
    }
    return true;
  });
}

export function mergeMissing(
  quickMissing: readonly string[],
  fullMissing: readonly string[],
): readonly string[] {
  if (quickMissing.length === 0) return fullMissing;
  if (fullMissing.length === 0) return quickMissing;
  return Array.from(new Set([...quickMissing, ...fullMissing]));
}

function applyOoxmlDocProps(
  out: { -readonly [K in keyof InspectMetadata]?: InspectMetadataField },
  meta: Record<string, unknown>,
): void {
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
}

export function mergeFullMetadata(
  format: OfficeFormat,
  rawObj: Record<string, unknown>,
  quickMeta?: InspectMetadata,
): InspectMetadata {
  const out: {
    -readonly [K in keyof InspectMetadata]?: InspectMetadataField;
  } = { ...quickMeta };

  const meta = asRecord(rawObj.metadata);
  if (format === "docx" && meta) {
    applyOoxmlDocProps(out, meta);
    const pageCount = asRecord(rawObj.pageCount);
    if (pageCount && typeof pageCount.value === "number") {
      out.reportedPages = {
        value: String(pageCount.value),
        source: nonEmptyString(pageCount.source) ?? "measured",
      };
    }
  } else if (format === "xlsx" && meta) {
    applyOoxmlDocProps(out, meta);
  } else if (format === "pptx") {
    if (meta) {
      applyOoxmlDocProps(out, meta);
    }
    if (typeof rawObj.slideCount === "number") {
      out.reportedSlides = {
        value: String(rawObj.slideCount),
        source: nonEmptyString(rawObj.countSource) ?? "measured",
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
  }
  return out;
}

function readStringMap(
  raw: unknown,
): Readonly<Record<string, string>> | undefined {
  const obj = asRecord(raw);
  if (!obj) return undefined;
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(obj)) {
    if (typeof v === "string") out[k] = v;
  }
  return out;
}

export function extractFullDetails(
  format: OfficeFormat,
  rawObj: Record<string, unknown>,
): InspectDetails | undefined {
  if (format === "docx") {
    const pc = asRecord(rawObj.pageCount);
    let pageCount: InspectDocxPageCountDetail | undefined;
    if (pc) {
      const value = typeof pc.value === "number" ? pc.value : null;
      const state =
        nonEmptyString(pc.state) ??
        (value !== null ? "computed" : "uncomputed");
      const source = nonEmptyString(pc.source) ?? "uncomputed";
      const fontProfile = readStringMap(pc.profile ?? pc.fontProfile);
      const reason = nonEmptyString(pc.reason);
      pageCount = {
        value,
        state,
        source,
        ...(fontProfile !== undefined ? { fontProfile } : {}),
        ...(reason !== undefined ? { reason } : {}),
      };
    }
    const counts = asRecord(rawObj.counts);
    const protection = asRecord(rawObj.protection);
    return {
      format: "docx",
      ...(pageCount !== undefined ? { pageCount } : {}),
      ...(counts !== undefined ? { counts } : {}),
      ...(protection !== undefined ? { protection } : {}),
    };
  }
  if (format === "xlsx") {
    const rawSheets = Array.isArray(rawObj.sheets) ? rawObj.sheets : [];
    const sheets: InspectXlsxSheetDetail[] = [];
    for (const item of rawSheets) {
      const s = asRecord(item);
      if (!s || typeof s.id !== "string" || typeof s.name !== "string") {
        continue;
      }
      sheets.push({
        id: s.id,
        name: s.name,
        visibility: typeof s.visibility === "string" ? s.visibility : "visible",
        protected: s.protected === true,
        ...(typeof s.protectionKnown === "boolean"
          ? { protectionKnown: s.protectionKnown }
          : {}),
        kind: typeof s.kind === "string" ? s.kind : "worksheet",
        deferred: s.deferred === true,
        sparse: s.sparse === true,
        materialized: s.materialized === true,
      });
    }
    const workbookProtection = asRecord(rawObj.workbookProtection);
    const sparseState = asRecord(rawObj.sparseState);
    return {
      format: "xlsx",
      sheets,
      ...(workbookProtection !== undefined ? { workbookProtection } : {}),
      ...(sparseState !== undefined ? { sparseState } : {}),
      ...(typeof rawObj.date1904 === "boolean"
        ? { date1904: rawObj.date1904 }
        : {}),
      ...(typeof rawObj.normalFont === "string"
        ? { normalFont: rawObj.normalFont }
        : {}),
    };
  }
  if (format === "pptx") {
    const rawSlides = Array.isArray(rawObj.slides) ? rawObj.slides : [];
    const slides: InspectPptxSlideDetail[] = [];
    for (const item of rawSlides) {
      const s = asRecord(item);
      if (!s || typeof s.index !== "number" || typeof s.part !== "string") {
        continue;
      }
      slides.push({
        index: s.index,
        part: s.part,
        hidden: s.hidden === true,
        ...(typeof s.hasNotes === "boolean" ? { hasNotes: s.hasNotes } : {}),
        ...(typeof s.readOnly === "boolean" ? { readOnly: s.readOnly } : {}),
        ...(typeof s.readOnlyReason === "string"
          ? { readOnlyReason: s.readOnlyReason }
          : {}),
      });
    }
    const protection = asRecord(rawObj.protection);
    return {
      format: "pptx",
      slides,
      ...(typeof rawObj.slideCount === "number"
        ? { slideCount: rawObj.slideCount }
        : {}),
      ...(typeof rawObj.visibleSlideCount === "number"
        ? { visibleSlideCount: rawObj.visibleSlideCount }
        : {}),
      ...(typeof rawObj.width === "number" ? { width: rawObj.width } : {}),
      ...(typeof rawObj.height === "number" ? { height: rawObj.height } : {}),
      ...(protection !== undefined ? { protection } : {}),
    };
  }
  const pc = asRecord(rawObj.pageCount);
  const rawPages = Array.isArray(rawObj.pages) ? rawObj.pages : undefined;
  const pages = rawPages
    ?.map((entry) => asRecord(entry))
    .filter((entry): entry is Record<string, unknown> => entry !== undefined);
  const permissions = asRecord(rawObj.permissions);
  const pageCount =
    pc && typeof pc.value === "number" ? pc.value : (pages?.length ?? 0);
  return {
    format: "pdf",
    pageCount,
    ...(pages !== undefined ? { pages } : {}),
    ...(permissions !== undefined ? { permissions } : {}),
    ...(typeof rawObj.linearized === "boolean"
      ? { linearized: rawObj.linearized }
      : {}),
    ...(typeof rawObj.rangeBacked === "boolean"
      ? { rangeBacked: rawObj.rangeBacked }
      : {}),
    ...(typeof rawObj.modified === "boolean"
      ? { modified: rawObj.modified }
      : {}),
  };
}

export function isMetadataBudgetIncomplete(report: InspectReport): boolean {
  if (
    report.status !== "incomplete" ||
    report.format === "unknown" ||
    report.format === "pdf" ||
    report.missing.length === 0
  ) {
    return false;
  }
  const allMetadataMissing = report.missing.every((part) =>
    part.toLowerCase().startsWith("docprops/"),
  );
  return (
    allMetadataMissing &&
    report.diagnostics.every(
      (d) => d.code === "probe-budget-exceeded" || d.severity !== "error",
    )
  );
}

export function canOpenQuickReport(
  report: InspectReport,
  password: string | undefined,
): boolean {
  if (report.format === "unknown") return false;
  if (report.status === "ok") return true;
  if (
    password !== undefined &&
    report.status === "encrypted" &&
    (report.format === "docx" || report.format === "pdf")
  ) {
    return true;
  }
  return isMetadataBudgetIncomplete(report);
}

export function resolveEncryptedFlag(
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

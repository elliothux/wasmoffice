import type { TransactionFormat } from "@wasmoffice/web-core/transaction";
import type { RedactionVault } from "./redaction.js";
import type {
  AiCommandPreviewView,
  AiDiffItemView,
} from "./controller-types.js";

const MAX_VALUE_CHARS = 240;
const MAX_LOCATION_CHARS = 160;
const MAX_COMMAND_PREVIEW_ITEMS = 20;

/** Batch operations not yet represented as items in engine candidate diffs. */
const UNCOVERED_DIFF_OPS: Readonly<
  Record<TransactionFormat, ReadonlySet<string>>
> = {
  docx: new Set(),
  xlsx: new Set(),
  pptx: new Set(),
  pdf: new Set(),
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function truncateText(text: string, maxChars: number): string {
  if (text.length <= maxChars) return text;
  return `${text.slice(0, maxChars)}…`;
}

function formatValue(
  value: unknown,
  vault: RedactionVault,
): string | undefined {
  if (value === undefined) return undefined;
  if (value === null) return "null";
  let raw: string;
  if (typeof value === "string") {
    raw = value;
  } else if (typeof value === "number" || typeof value === "boolean") {
    raw = String(value);
  } else if (
    isRecord(value) &&
    typeof value["kind"] === "string" &&
    Object.keys(value).length <= 2 &&
    (value["kind"] === "empty" ||
      ("value" in value &&
        (typeof value["value"] === "string" ||
          typeof value["value"] === "number" ||
          typeof value["value"] === "boolean")))
  ) {
    raw = value["kind"] === "empty" ? "" : String(value["value"]);
  } else {
    try {
      raw = JSON.stringify(value);
    } catch {
      raw = String(value);
    }
  }
  return truncateText(vault.sanitizeDiagnostic(raw), MAX_VALUE_CHARS);
}

function formatAnchor(
  anchor: unknown,
  fallbackId: string,
  vault: RedactionVault,
): string {
  if (isRecord(anchor)) {
    const sheet =
      typeof anchor["sheetName"] === "string"
        ? anchor["sheetName"]
        : typeof anchor["sheet"] === "string"
          ? anchor["sheet"]
          : undefined;
    const range =
      typeof anchor["range"] === "string"
        ? anchor["range"]
        : typeof anchor["ref"] === "string"
          ? anchor["ref"]
          : typeof anchor["address"] === "string"
            ? anchor["address"]
            : undefined;
    if (sheet && range) {
      return truncateText(
        vault.sanitizeDiagnostic(`${sheet}!${range}`),
        MAX_LOCATION_CHARS,
      );
    }
    if (sheet) {
      return truncateText(vault.sanitizeDiagnostic(sheet), MAX_LOCATION_CHARS);
    }
    const slide =
      typeof anchor["slide"] === "string"
        ? anchor["slide"]
        : typeof anchor["slideIndex"] === "number"
          ? `Slide ${anchor["slideIndex"] + 1}`
          : undefined;
    const objectId =
      typeof anchor["objectId"] === "string"
        ? anchor["objectId"]
        : typeof anchor["object"] === "string"
          ? anchor["object"]
          : undefined;
    if (slide && objectId) {
      return truncateText(
        vault.sanitizeDiagnostic(`${slide} · ${objectId}`),
        MAX_LOCATION_CHARS,
      );
    }
    if (objectId) {
      return truncateText(
        vault.sanitizeDiagnostic(objectId),
        MAX_LOCATION_CHARS,
      );
    }
    const part =
      typeof anchor["part"] === "string" ? anchor["part"] : undefined;
    const paragraph =
      typeof anchor["paragraph"] === "number"
        ? `p${anchor["paragraph"]}`
        : undefined;
    if (part && paragraph) {
      return truncateText(
        vault.sanitizeDiagnostic(`${part} #${paragraph}`),
        MAX_LOCATION_CHARS,
      );
    }
    if (part) {
      return truncateText(vault.sanitizeDiagnostic(part), MAX_LOCATION_CHARS);
    }
  }
  return truncateText(vault.sanitizeDiagnostic(fallbackId), MAX_LOCATION_CHARS);
}

function extractBeforeAfter(
  kind: string,
  details: unknown,
  vault: RedactionVault,
): { before?: string; after?: string } {
  if (!isRecord(details)) return {};
  const hasFormula = "leftFormula" in details || "rightFormula" in details;
  const leftFormula = hasFormula
    ? formatValue(details["leftFormula"], vault)
    : undefined;
  const rightFormula = hasFormula
    ? formatValue(details["rightFormula"], vault)
    : undefined;
  if (hasFormula && (kind === "formula" || leftFormula !== rightFormula)) {
    const hasValue = "leftValue" in details || "rightValue" in details;
    const leftValue = hasValue
      ? formatValue(details["leftValue"], vault)
      : undefined;
    const rightValue = hasValue
      ? formatValue(details["rightValue"], vault)
      : undefined;
    const valueChanged =
      hasValue &&
      (details["valueChanged"] === true ||
        (details["valueChanged"] !== false && leftValue !== rightValue));
    const before =
      valueChanged && leftValue !== undefined
        ? `${leftFormula ?? "∅"} (${leftValue})`
        : leftFormula;
    const after =
      valueChanged && rightValue !== undefined
        ? `${rightFormula ?? "∅"} (${rightValue})`
        : rightFormula;
    return {
      ...(before !== undefined ? { before } : {}),
      ...(after !== undefined ? { after } : {}),
    };
  }
  const pairs: readonly [string, string][] = [
    ["before", "after"],
    ["leftText", "rightText"],
    ["leftFormula", "rightFormula"],
    ["leftValue", "rightValue"],
    ["leftFormat", "rightFormat"],
    ["leftWidth", "rightWidth"],
    ["leftHeight", "rightHeight"],
    ["leftKind", "rightKind"],
  ];
  for (const [bKey, aKey] of pairs) {
    if (bKey in details || aKey in details) {
      const before = formatValue(details[bKey], vault);
      const after = formatValue(details[aKey], vault);
      return {
        ...(before !== undefined ? { before } : {}),
        ...(after !== undefined ? { after } : {}),
      };
    }
  }
  return {};
}

export function parseDiffItems(
  rawItems: readonly unknown[],
  vault: RedactionVault,
): readonly AiDiffItemView[] {
  const out: AiDiffItemView[] = [];
  for (const entry of rawItems) {
    if (!isRecord(entry)) continue;
    const id = typeof entry["id"] === "string" ? entry["id"] : "";
    const kind = typeof entry["kind"] === "string" ? entry["kind"] : "change";
    const summary =
      typeof entry["summary"] === "string"
        ? truncateText(
            vault.sanitizeDiagnostic(entry["summary"]),
            MAX_VALUE_CHARS,
          )
        : "";
    const location = formatAnchor(
      entry["leftAnchor"] ?? entry["rightAnchor"],
      id || kind,
      vault,
    );
    const { before, after } = extractBeforeAfter(kind, entry["details"], vault);
    out.push(
      Object.freeze({
        id,
        kind,
        location,
        summary,
        ...(before !== undefined ? { before } : {}),
        ...(after !== undefined ? { after } : {}),
      }),
    );
  }
  return Object.freeze(out);
}

export function buildCommandPreviews(
  format: TransactionFormat,
  commands: readonly Readonly<Record<string, unknown>>[],
  vault: RedactionVault,
): {
  readonly items: readonly AiCommandPreviewView[];
  readonly truncated: boolean;
  readonly uncoveredOperations: readonly string[];
} {
  const uncoveredSet = new Set<string>();
  const opKey = format === "docx" ? "op" : "operation";
  const items: AiCommandPreviewView[] = [];
  const uncovered = UNCOVERED_DIFF_OPS[format];
  for (const cmd of commands) {
    const rawOp = cmd[opKey] ?? cmd["operation"] ?? cmd["op"];
    const operation = typeof rawOp === "string" ? rawOp : "unknown";
    if (uncovered?.has(operation)) {
      uncoveredSet.add(operation);
    }
    if (items.length < MAX_COMMAND_PREVIEW_ITEMS) {
      const sanitized = formatValue(cmd, vault) ?? "{}";
      items.push(
        Object.freeze({
          operation: vault.sanitizeDiagnostic(operation),
          detail: sanitized,
        }),
      );
    }
  }
  return {
    items: Object.freeze(items),
    truncated: commands.length > MAX_COMMAND_PREVIEW_ITEMS,
    uncoveredOperations: Object.freeze([...uncoveredSet].sort()),
  };
}

/** Deterministically serializes query parameters for cache binding. */
export function stableParamsKey(value: unknown): string {
  if (value === null || typeof value !== "object") {
    return JSON.stringify(value) ?? "undefined";
  }
  if (Array.isArray(value)) {
    return `[${value.map((v) => stableParamsKey(v)).join(",")}]`;
  }
  const rec = value as Record<string, unknown>;
  const keys = Object.keys(rec).sort();
  return `{${keys
    .filter((k) => rec[k] !== undefined)
    .map((k) => `${JSON.stringify(k)}:${stableParamsKey(rec[k])}`)
    .join(",")}}`;
}

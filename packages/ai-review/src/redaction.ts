import { DocumentError } from "@wasmoffice/wasm";
import type {
  BatchCommand,
  TransactionFormat,
} from "@wasmoffice/web-core/transaction";
import type { AiPolicy } from "./policy.js";

const TOKEN_PREFIX = "<<WO_REDACT:";
const TOKEN_SUFFIX = ">>";
const TOKEN_PATTERN = /<<WO_REDACT:[0-9a-f]{16}:[0-9]+>>/g;
const LOOSE_TOKEN_PATTERN = /<<WO_REDACT:[^>]*>>/g;

export interface EgressSummary {
  readonly enabled: boolean;
  readonly bytes: number;
  readonly itemCount: number;
  readonly redactedCount: number;
  readonly disabledMediaCount: number;
  readonly taintedCount: number;
  readonly omittedFormulaCount: number;
  readonly omittedNoteCount: number;
  readonly scopes: readonly string[];
}

interface RedactionEntry {
  readonly token: string;
  readonly secret: string;
  readonly reason: string;
}

function randomHex16(): string {
  const bytes = new Uint8Array(8);
  globalThis.crypto.getRandomValues(bytes);
  let out = "";
  for (const byte of bytes) {
    out += byte.toString(16).padStart(2, "0");
  }
  return out;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

interface CellRect {
  readonly c0: number;
  readonly c1: number;
  readonly r0: number;
  readonly r1: number;
}

function parseCellCoord(raw: string): { col: number; row: number } | undefined {
  const cleaned = raw.replaceAll("$", "").trim().toUpperCase();
  const match = /^([A-Z]+)([1-9][0-9]*)$/.exec(cleaned);
  if (!match) return undefined;
  const colLetters = match[1] ?? "";
  const rowStr = match[2] ?? "";
  let col = 0;
  for (let i = 0; i < colLetters.length; i++) {
    col = col * 26 + (colLetters.charCodeAt(i) - 64);
  }
  return { col, row: Number.parseInt(rowStr, 10) };
}

function parseCellRect(raw: string): CellRect | undefined {
  const parts = raw.split(":");
  const start = parseCellCoord(parts[0] ?? "");
  const end = parseCellCoord(parts[1] ?? parts[0] ?? "");
  if (!start || !end) return undefined;
  return {
    c0: Math.min(start.col, end.col),
    c1: Math.max(start.col, end.col),
    r0: Math.min(start.row, end.row),
    r1: Math.max(start.row, end.row),
  };
}

function rectsOverlap(a: CellRect, b: CellRect): boolean {
  return a.c0 <= b.c1 && a.c1 >= b.c0 && a.r0 <= b.r1 && a.r1 >= b.r0;
}

/** Per-session redaction vault that mints unforgeable placeholder tokens for hidden or sensitive content. */
export class RedactionVault {
  private readonly nonce = randomHex16();
  private seq = 0;
  private readonly bySecret = new Map<string, RedactionEntry>();
  private readonly byToken = new Map<string, RedactionEntry>();
  private readonly hiddenObjects = new Set<string>();
  private readonly hiddenSheets = new Set<string>();
  private readonly hiddenTargets = new Set<string>();

  /** Registers a sensitive substring and returns its unforgeable placeholder token. */
  registerSecret(secret: string, reason = "hidden"): string {
    const existing = this.bySecret.get(secret);
    if (existing) return existing.token;
    const token = `${TOKEN_PREFIX}${this.nonce}:${++this.seq}${TOKEN_SUFFIX}`;
    const entry: RedactionEntry = { token, secret, reason };
    this.bySecret.set(secret, entry);
    this.byToken.set(token, entry);
    return token;
  }

  /** Marks an object ID as hidden so proposed commands cannot mutate, move, or copy it. */
  markHiddenObject(objectId: string): void {
    if (objectId) this.hiddenObjects.add(objectId);
  }

  /** Marks a sheet name as hidden so proposed commands cannot target it. */
  markHiddenSheet(sheetName: string): void {
    if (sheetName) this.hiddenSheets.add(sheetName);
  }

  /** Marks a cell/target reference (e.g. "Sheet1!A1" or "A1") as hidden. */
  markHiddenTarget(target: string): void {
    if (target) this.hiddenTargets.add(target);
  }

  isHiddenObject(objectId: string): boolean {
    return this.hiddenObjects.has(objectId);
  }

  isHiddenSheet(sheetName: string): boolean {
    return this.hiddenSheets.has(sheetName);
  }

  isHiddenTarget(target: string): boolean {
    if (this.hiddenTargets.has(target)) return true;
    const bang = target.indexOf("!");
    const targetSheet = bang >= 0 ? target.slice(0, bang) : undefined;
    const targetRef = bang >= 0 ? target.slice(bang + 1) : target;
    const rect = parseCellRect(targetRef);
    if (!rect) return false;
    for (const hidden of this.hiddenTargets) {
      const hBang = hidden.indexOf("!");
      const hSheet = hBang >= 0 ? hidden.slice(0, hBang) : undefined;
      if (
        targetSheet !== undefined &&
        hSheet !== undefined &&
        hSheet !== targetSheet
      ) {
        continue;
      }
      const hRef = hBang >= 0 ? hidden.slice(hBang + 1) : hidden;
      const hRect = parseCellRect(hRef);
      if (hRect && rectsOverlap(rect, hRect)) return true;
    }
    return false;
  }

  /** Returns true when `token` was issued by this vault session. */
  isIssuedToken(token: string): boolean {
    return this.byToken.has(token);
  }

  /** Returns true if `text` contains any placeholder marker (forged or malformed). */
  containsAnyToken(text: string): boolean {
    TOKEN_PATTERN.lastIndex = 0;
    LOOSE_TOKEN_PATTERN.lastIndex = 0;
    return TOKEN_PATTERN.test(text) || LOOSE_TOKEN_PATTERN.test(text);
  }

  /** Returns true if `text` contains a placeholder token not minted by this vault. */
  containsForgedToken(text: string): boolean {
    LOOSE_TOKEN_PATTERN.lastIndex = 0;
    const matches = text.match(LOOSE_TOKEN_PATTERN);
    if (!matches) return false;
    return matches.some((token) => !this.byToken.has(token));
  }

  /** Replaces all registered secrets inside `text` with their vault tokens. */
  redactText(text: string): { value: string; count: number } {
    if (this.bySecret.size === 0 || !text) return { value: text, count: 0 };
    let value = text;
    let count = 0;
    // Replace longest secrets first so shorter substrings do not split longer matches.
    const sorted = [...this.bySecret.values()].sort(
      (a, b) => b.secret.length - a.secret.length,
    );
    for (const entry of sorted) {
      if (!entry.secret || !value.includes(entry.secret)) continue;
      const parts = value.split(entry.secret);
      count += parts.length - 1;
      value = parts.join(entry.token);
    }
    return { value, count };
  }

  /** Replaces a whole sensitive value unconditionally with a fresh placeholder token. */
  opaquePlaceholder(label: string, reason = "redacted"): string {
    return this.registerSecret(`__opaque__:${label}:${this.seq + 1}`, reason);
  }

  /** Redacts any registered secrets from diagnostic, error, or log strings. */
  sanitizeDiagnostic(text: string): string {
    return this.redactText(text).value;
  }

  /** Returns true if `text` leaks any registered non-opaque secret. */
  leaksSecret(text: string): boolean {
    for (const secret of this.bySecret.keys()) {
      if (secret.startsWith("__opaque__:")) continue;
      if (secret && text.includes(secret)) return true;
    }
    return false;
  }
}

interface SanitizeCounters {
  redactedCount: number;
  disabledMediaCount: number;
  taintedCount: number;
  omittedFormulaCount: number;
  omittedNoteCount: number;
  itemCount: number;
}

function registerStringsIn(
  value: unknown,
  vault: RedactionVault,
  reason: string,
): void {
  if (typeof value === "string" && value.length > 0) {
    vault.registerSecret(value, reason);
    return;
  }
  if (Array.isArray(value)) {
    for (const item of value) registerStringsIn(item, vault, reason);
    return;
  }
  if (!isRecord(value)) return;
  for (const [key, entry] of Object.entries(value)) {
    if (
      key === "objectId" ||
      key === "location" ||
      key === "unit" ||
      key === "kind" ||
      key === "sheet" ||
      key === "slide" ||
      key === "cell" ||
      key === "id" ||
      key === "code" ||
      key === "severity" ||
      key === "classification"
    ) {
      continue;
    }
    registerStringsIn(entry, vault, reason);
  }
}

function sanitizeMediaItem(
  media: unknown,
  policy: AiPolicy,
  vault: RedactionVault,
  parentHiddenOrTainted: boolean,
  counters: SanitizeCounters,
): Record<string, unknown> {
  const kind =
    isRecord(media) && typeof media["kind"] === "string"
      ? media["kind"]
      : "media";
  const hidden =
    parentHiddenOrTainted ||
    (isRecord(media) && media["hidden"] === true) ||
    (isRecord(media) && media["safeToCrop"] !== true);
  if (!policy.egress.allowMedia || hidden) {
    counters.disabledMediaCount++;
    counters.redactedCount++;
    if (isRecord(media)) registerStringsIn(media, vault, "redacted-media");
    return {
      kind,
      disabled: true,
      reason: "redacted-media-disabled",
    };
  }
  const safe = sanitizeValue(media, policy, vault, false, counters);
  return isRecord(safe)
    ? safe
    : { kind, disabled: true, reason: "redacted-media-disabled" };
}

function sanitizeValue(
  value: unknown,
  policy: AiPolicy,
  vault: RedactionVault,
  tainted: boolean,
  counters: SanitizeCounters,
): unknown {
  if (typeof value === "string") {
    if (tainted) {
      counters.redactedCount++;
      return vault.registerSecret(value, "tainted");
    }
    const res = vault.redactText(value);
    counters.redactedCount += res.count;
    return res.value;
  }
  if (value === null || typeof value !== "object") return value;
  if (Array.isArray(value)) {
    return value.map((item) =>
      sanitizeValue(item, policy, vault, tainted, counters),
    );
  }
  const out: Record<string, unknown> = {};
  for (const [key, entry] of Object.entries(value)) {
    if (key === "formula") {
      if (tainted || !policy.egress.allowFormulas) {
        counters.omittedFormulaCount++;
        counters.redactedCount++;
        if (typeof entry === "string" && entry) {
          out[key] = vault.registerSecret(entry, "formula-redacted");
        } else {
          out[key] = "[redacted-formula]";
        }
        continue;
      }
    }
    if (
      (key === "value" || key === "displayValue" || key === "cachedValue") &&
      (tainted || !policy.egress.allowDerivedValues)
    ) {
      counters.redactedCount++;
      out[key] =
        typeof entry === "string"
          ? vault.registerSecret(entry, "derived-redacted")
          : vault.opaquePlaceholder(key, "derived-redacted");
      continue;
    }
    if ((key === "text" || key === "content") && !policy.egress.allowText) {
      counters.redactedCount++;
      out[key] = vault.opaquePlaceholder(key, "text-disabled");
      continue;
    }
    out[key] = sanitizeValue(entry, policy, vault, tainted, counters);
  }
  return out;
}

function recordHiddenMarkers(
  item: Record<string, unknown>,
  vault: RedactionVault,
): void {
  if (typeof item["objectId"] === "string")
    vault.markHiddenObject(item["objectId"]);
  const loc = item["location"];
  if (isRecord(loc)) {
    const sheets = [loc["sheetId"], loc["sheetName"], loc["sheet"]].filter(
      (s): s is string => typeof s === "string" && s.length > 0,
    );
    const refs = [loc["range"], loc["cell"]].filter(
      (r): r is string => typeof r === "string" && r.length > 0,
    );
    for (const ref of refs) {
      if (sheets.length > 0) {
        for (const sheet of sheets) {
          vault.markHiddenTarget(`${sheet}!${ref}`);
        }
      } else {
        vault.markHiddenTarget(ref);
      }
    }
    if (typeof loc["objectId"] === "string") {
      vault.markHiddenObject(loc["objectId"]);
    }
  }
  if (item["kind"] === "sheet" && typeof item["objectId"] === "string") {
    vault.markHiddenSheet(item["objectId"]);
  }
}

export interface SanitizedEgressResult {
  readonly outline: unknown;
  readonly scopeItems: readonly Record<string, unknown>[];
  readonly findings: readonly Record<string, unknown>[];
  readonly summary: EgressSummary;
}

/** Filters outline, scope items, and audit findings through one unified policy and redaction vault. */
export function sanitizeForEgress(
  input: {
    readonly outline?: unknown;
    readonly scopeItems?: readonly unknown[];
    readonly findings?: readonly unknown[];
  },
  policy: AiPolicy,
  vault: RedactionVault,
): SanitizedEgressResult {
  const counters: SanitizeCounters = {
    redactedCount: 0,
    disabledMediaCount: 0,
    taintedCount: 0,
    omittedFormulaCount: 0,
    omittedNoteCount: 0,
    itemCount: 0,
  };
  const scopes = new Set<string>();
  const rawScopeItems = input.scopeItems ?? [];
  const rawFindings = input.findings ?? [];

  // Pass 1: register every hidden sheet, item, and secret across ALL surfaces before sanitizing any surface.
  if (isRecord(input.outline)) {
    const entries = input.outline["entries"];
    if (Array.isArray(entries)) {
      for (const entry of entries) {
        if (!isRecord(entry)) continue;
        if (entry["kind"] === "sheet" && entry["hidden"] === true) {
          if (typeof entry["id"] === "string")
            vault.markHiddenSheet(entry["id"]);
          if (typeof entry["name"] === "string") {
            vault.markHiddenSheet(entry["name"]);
          }
        }
      }
    }
    const hiddenSummary = input.outline["hiddenSummary"];
    if (
      isRecord(hiddenSummary) &&
      Array.isArray(hiddenSummary["hiddenSheets"])
    ) {
      for (const name of hiddenSummary["hiddenSheets"]) {
        if (typeof name === "string") vault.markHiddenSheet(name);
      }
    }
  }
  for (const raw of rawScopeItems) {
    if (!isRecord(raw)) continue;
    const hidden = raw["hidden"] === true;
    const tainted = hidden || raw["hiddenTainted"] === true;
    if (hidden) recordHiddenMarkers(raw, vault);
    if (tainted) {
      counters.taintedCount++;
      registerStringsIn(raw["content"], vault, "hidden-content");
      registerStringsIn(raw["notes"], vault, "hidden-note");
      registerStringsIn(raw["media"], vault, "hidden-media");
    }
  }
  for (const raw of rawFindings) {
    if (!isRecord(raw)) continue;
    if (raw["hiddenTainted"] === true) {
      counters.taintedCount++;
      registerStringsIn(raw["evidence"], vault, "tainted-evidence");
    }
  }

  // Pass 2: sanitize up to maxItems budget.
  const scopeItems: Record<string, unknown>[] = [];
  for (const raw of rawScopeItems) {
    if (scopeItems.length >= policy.egress.maxItems) break;
    if (!isRecord(raw)) continue;
    const hidden = raw["hidden"] === true;
    const tainted = hidden || raw["hiddenTainted"] === true;
    if (typeof raw["objectId"] === "string") scopes.add(raw["objectId"]);
    const rawNotes = Array.isArray(raw["notes"]) ? raw["notes"] : [];
    const notes =
      !policy.egress.allowNotes || tainted
        ? rawNotes.map(() => {
            counters.omittedNoteCount++;
            counters.redactedCount++;
            return { redacted: true, reason: "redacted-note" };
          })
        : rawNotes.map((n) => sanitizeValue(n, policy, vault, false, counters));
    const rawMedia = Array.isArray(raw["media"]) ? raw["media"] : [];
    const media = rawMedia.map((m) =>
      sanitizeMediaItem(m, policy, vault, tainted, counters),
    );
    const content = hidden
      ? vault.opaquePlaceholder(
          typeof raw["objectId"] === "string" ? raw["objectId"] : "item",
          "hidden",
        )
      : sanitizeValue(raw["content"], policy, vault, tainted, counters);
    if (hidden) counters.redactedCount++;
    scopeItems.push({
      objectId: raw["objectId"],
      kind: raw["kind"],
      location: raw["location"],
      unit: raw["unit"],
      hidden,
      hiddenTainted: tainted,
      taintedSources: raw["taintedSources"] ?? [],
      effectiveStyles: raw["effectiveStyles"] ?? [],
      content,
      notes,
      media,
    });
    counters.itemCount++;
  }

  const findings: Record<string, unknown>[] = [];
  for (const raw of rawFindings) {
    if (findings.length >= policy.egress.maxItems) break;
    if (!isRecord(raw)) continue;
    const tainted = raw["hiddenTainted"] === true;
    const evidence =
      !policy.egress.allowAuditEvidence || tainted
        ? { redacted: true, reason: "redacted-evidence" }
        : sanitizeValue(raw["evidence"], policy, vault, false, counters);
    if (!policy.egress.allowAuditEvidence || tainted) counters.redactedCount++;
    const reason =
      typeof raw["reason"] === "string"
        ? vault.sanitizeDiagnostic(raw["reason"])
        : "";
    findings.push({
      id: raw["id"],
      code: raw["code"],
      severity: raw["severity"],
      classification: raw["classification"],
      objectId: raw["objectId"],
      location: raw["location"],
      unit: raw["unit"],
      reason,
      evidence,
      hiddenTainted: tainted,
      taintedSources: raw["taintedSources"] ?? [],
      suggestedBatch: raw["suggestedBatch"] ?? null,
    });
    counters.itemCount++;
  }

  const outline = sanitizeValue(
    input.outline ?? null,
    policy,
    vault,
    false,
    counters,
  );
  const bytes = new TextEncoder().encode(
    JSON.stringify({ outline, scopeItems, findings }),
  ).byteLength;

  return {
    outline,
    scopeItems,
    findings,
    summary: Object.freeze({
      enabled: policy.egress.enabled,
      bytes,
      itemCount: counters.itemCount,
      redactedCount: counters.redactedCount,
      disabledMediaCount: counters.disabledMediaCount,
      taintedCount: counters.taintedCount,
      omittedFormulaCount: counters.omittedFormulaCount,
      omittedNoteCount: counters.omittedNoteCount,
      scopes: Object.freeze([...scopes]),
    }),
  };
}

function inspectMutationValue(
  value: unknown,
  vault: RedactionVault,
  path: string,
  sheetContext?: string | undefined,
): void {
  if (typeof value === "string") {
    if (vault.containsForgedToken(value)) {
      throw new DocumentError(
        "forbidden-operation",
        "Proposed batch contains a forged redaction placeholder token",
        path,
        -1,
      );
    }
    if (vault.containsAnyToken(value)) {
      throw new DocumentError(
        "forbidden-operation",
        "Proposed batch cannot replace, move, or copy redacted hidden content",
        path,
        -1,
      );
    }
    return;
  }
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i++) {
      inspectMutationValue(value[i], vault, `${path}[${i}]`, sheetContext);
    }
    return;
  }
  if (!isRecord(value)) return;
  for (const [key, entry] of Object.entries(value)) {
    if (typeof entry === "string") {
      if (
        (key === "objectId" || key === "targetId" || key === "sourceId") &&
        vault.isHiddenObject(entry)
      ) {
        throw new DocumentError(
          "forbidden-operation",
          `Proposed batch cannot mutate hidden object "${entry}"`,
          `${path}.${key}`,
          -1,
        );
      }
      if (key === "sheet" && vault.isHiddenSheet(entry)) {
        throw new DocumentError(
          "forbidden-operation",
          `Proposed batch cannot mutate hidden sheet "${entry}"`,
          `${path}.${key}`,
          -1,
        );
      }
      if (
        (key === "address" || key === "cell" || key === "range") &&
        vault.isHiddenTarget(sheetContext ? `${sheetContext}!${entry}` : entry)
      ) {
        throw new DocumentError(
          "forbidden-operation",
          `Proposed batch cannot mutate hidden target "${entry}"`,
          `${path}.${key}`,
          -1,
        );
      }
    }
    if (key === "objectIds" && Array.isArray(entry)) {
      for (const id of entry) {
        if (typeof id === "string" && vault.isHiddenObject(id)) {
          throw new DocumentError(
            "forbidden-operation",
            `Proposed batch cannot mutate hidden object "${id}"`,
            `${path}.${key}`,
            -1,
          );
        }
      }
    }
    inspectMutationValue(entry, vault, `${path}.${key}`, sheetContext);
  }
}

/** Rejects the entire batch if any step uses a forged/redacted placeholder or targets hidden content. */
export function assertNoForgedOrHiddenMutation(
  format: TransactionFormat,
  commands: readonly BatchCommand[],
  vault: RedactionVault,
): void {
  for (let i = 0; i < commands.length; i++) {
    const cmd = commands[i];
    if (!cmd) continue;
    const sheet = typeof cmd["sheet"] === "string" ? cmd["sheet"] : undefined;
    if (
      format === "xlsx" &&
      sheet !== undefined &&
      vault.isHiddenSheet(sheet)
    ) {
      throw new DocumentError(
        "forbidden-operation",
        `Proposed batch cannot mutate hidden sheet "${sheet}"`,
        `commands[${i}].sheet`,
        i,
      );
    }
    if (format === "xlsx" && sheet !== undefined) {
      for (const field of ["address", "cell", "range"] as const) {
        const ref = cmd[field];
        if (
          typeof ref === "string" &&
          vault.isHiddenTarget(`${sheet}!${ref}`)
        ) {
          throw new DocumentError(
            "forbidden-operation",
            `Proposed batch cannot mutate hidden target "${sheet}!${ref}"`,
            `commands[${i}].${field}`,
            i,
          );
        }
      }
    }
    inspectMutationValue(
      cmd,
      vault,
      `commands[${i}]`,
      format === "xlsx" ? sheet : undefined,
    );
  }
}

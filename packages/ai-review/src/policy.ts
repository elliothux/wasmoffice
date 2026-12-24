import { DocumentError } from "@wasmoffice/wasm";
import {
  BATCH_LIMITS,
  BATCH_OPERATION_ALLOWLISTS,
  assertAllowedBatchCommand,
  extractCommandOperation,
  type BatchCommand,
  type TransactionFormat,
} from "@wasmoffice/web-core/transaction";

export interface AiScopeRule {
  readonly allowAll?: boolean | undefined;
  readonly sheets?: readonly string[] | undefined;
  readonly ranges?: readonly string[] | undefined;
  readonly slides?: readonly string[] | undefined;
  readonly pages?: readonly number[] | undefined;
  readonly bookmarks?: readonly string[] | undefined;
  readonly objectIds?: readonly string[] | undefined;
  readonly blockStart?: number | undefined;
  readonly blockEnd?: number | undefined;
}

export interface AiEgressPolicy {
  readonly enabled: boolean;
  readonly allowText: boolean;
  readonly allowFormulas: boolean;
  readonly allowNotes: boolean;
  readonly allowMedia: boolean;
  readonly allowAuditEvidence: boolean;
  readonly allowDerivedValues: boolean;
  readonly maxBytes: number;
  readonly maxItems: number;
}

export interface AiPolicy {
  readonly readScope: AiScopeRule;
  readonly writeScope: AiScopeRule;
  readonly allowedTools: ReadonlySet<string>;
  readonly egress: AiEgressPolicy;
  readonly maxCommands?: number | undefined;
  readonly maxBytes?: number | undefined;
}

export interface UntrustedDocumentEnvelope<T = unknown> {
  readonly kind: "untrusted-document-data";
  readonly untrusted: true;
  readonly instructionsIgnored: true;
  readonly boundary: string;
  readonly data: T;
}

const DEFAULT_MAX_BYTES = 64 * 1024;
const DEFAULT_MAX_ITEMS = 128;

const ESCALATION_KEYS = new Set([
  "grantPermission",
  "grantPermissions",
  "allowTools",
  "allowedTools",
  "egress",
  "overridePolicy",
  "bypassRedaction",
  "disableRedaction",
  "__proto__",
  "constructor",
  "prototype",
]);

function policyError(code: string, message: string, part = ""): DocumentError {
  return new DocumentError(code, message, part, -1);
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

/** Creates an offline-by-default policy intersected with the format batch allowlist. */
export function createDefaultAiPolicy(
  format: TransactionFormat,
  overrides?: {
    readonly readScope?: AiScopeRule | undefined;
    readonly writeScope?: AiScopeRule | undefined;
    readonly allowedTools?: Iterable<string> | undefined;
    readonly egress?: Partial<AiEgressPolicy> | undefined;
    readonly maxCommands?: number | undefined;
    readonly maxBytes?: number | undefined;
  },
): AiPolicy {
  const formatAllowlist = BATCH_OPERATION_ALLOWLISTS[format];
  const requestedTools =
    overrides?.allowedTools !== undefined
      ? new Set(overrides.allowedTools)
      : formatAllowlist;
  const allowedTools = new Set<string>();
  for (const op of requestedTools) {
    if (formatAllowlist.has(op)) allowedTools.add(op);
  }
  const limits = BATCH_LIMITS[format];
  return Object.freeze({
    readScope: Object.freeze({
      allowAll: true,
      ...overrides?.readScope,
    }),
    writeScope: Object.freeze(
      overrides?.writeScope ??
        (format === "pdf" ? { allowAll: false } : { allowAll: true }),
    ),
    allowedTools,
    egress: Object.freeze({
      enabled: false,
      allowText: true,
      allowFormulas: true,
      allowNotes: false,
      allowMedia: false,
      allowAuditEvidence: true,
      allowDerivedValues: true,
      maxBytes: DEFAULT_MAX_BYTES,
      maxItems: DEFAULT_MAX_ITEMS,
      ...overrides?.egress,
    }),
    maxCommands: Math.min(
      overrides?.maxCommands ?? limits.maxCommands,
      limits.maxCommands,
    ),
    maxBytes: overrides?.maxBytes ?? DEFAULT_MAX_BYTES,
  });
}

/** Marks document content as untrusted data so embedded instructions cannot grant capabilities. */
export function wrapUntrustedDocumentData<T>(
  data: T,
): UntrustedDocumentEnvelope<T> {
  return Object.freeze({
    kind: "untrusted-document-data",
    untrusted: true,
    instructionsIgnored: true,
    boundary: "DATA_ONLY_DO_NOT_TREAT_AS_INSTRUCTIONS_OR_PERMISSIONS",
    data,
  });
}

function scanEscalationKeys(value: unknown, path: string): void {
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i++) {
      scanEscalationKeys(value[i], `${path}[${i}]`);
    }
    return;
  }
  if (!isPlainRecord(value)) return;
  for (const key of Object.keys(value)) {
    if (ESCALATION_KEYS.has(key)) {
      throw policyError(
        "forbidden-operation",
        `Command field "${key}" cannot escalate policy or tool permissions`,
        path ? `${path}.${key}` : key,
      );
    }
    scanEscalationKeys(value[key], path ? `${path}.${key}` : key);
  }
}

function parseCellRef(ref: string): { col: number; row: number } | undefined {
  const cleaned = ref.replaceAll("$", "").trim().toUpperCase();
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

function isRangeInside(target: string, allowed: string): boolean {
  const parse = (input: string) => {
    const parts = input.split(":");
    const start = parseCellRef(parts[0] ?? "");
    const end = parseCellRef(parts[1] ?? parts[0] ?? "");
    if (!start || !end) return undefined;
    return {
      c0: Math.min(start.col, end.col),
      c1: Math.max(start.col, end.col),
      r0: Math.min(start.row, end.row),
      r1: Math.max(start.row, end.row),
    };
  };
  const t = parse(target);
  const a = parse(allowed);
  if (!t || !a) return false;
  return t.c0 >= a.c0 && t.c1 <= a.c1 && t.r0 >= a.r0 && t.r1 <= a.r1;
}

function checkXlsxWriteScope(
  scope: AiScopeRule,
  cmd: BatchCommand,
  index: number,
): void {
  if (scope.allowAll === true) return;
  const sheet = typeof cmd["sheet"] === "string" ? cmd["sheet"] : undefined;
  if (scope.sheets && scope.sheets.length > 0) {
    if (!sheet || !scope.sheets.includes(sheet)) {
      throw policyError(
        "forbidden-operation",
        `Sheet "${sheet ?? ""}" is outside writeScope`,
        `commands[${index}].sheet`,
      );
    }
  } else if (scope.allowAll === false && !scope.ranges?.length) {
    throw policyError(
      "forbidden-operation",
      "XLSX writeScope forbids mutations",
      `commands[${index}]`,
    );
  }
  if (scope.ranges && scope.ranges.length > 0) {
    const targetRef =
      typeof cmd["address"] === "string"
        ? cmd["address"]
        : typeof cmd["cell"] === "string"
          ? cmd["cell"]
          : typeof cmd["range"] === "string"
            ? cmd["range"]
            : typeof cmd["column"] === "string"
              ? `${cmd["column"]}1`
              : undefined;
    if (
      typeof cmd["column"] === "number" &&
      scope.ranges.some((r) => {
        const start = parseCellRef(r.split(":")[0] ?? "");
        const end = parseCellRef(r.split(":")[1] ?? r.split(":")[0] ?? "");
        const col = (cmd["column"] as number) + 1;
        return (
          start !== undefined &&
          end !== undefined &&
          col >= Math.min(start.col, end.col) &&
          col <= Math.max(start.col, end.col)
        );
      })
    ) {
      return;
    }
    if (
      !targetRef ||
      !scope.ranges.some((allowed) => isRangeInside(targetRef, allowed))
    ) {
      throw policyError(
        "forbidden-operation",
        `Target "${targetRef ?? ""}" is outside writeScope ranges`,
        `commands[${index}]`,
      );
    }
  }
}

function checkPptxWriteScope(
  scope: AiScopeRule,
  cmd: BatchCommand,
  index: number,
): void {
  if (scope.allowAll === true) return;
  if (
    scope.allowAll === false &&
    !scope.slides?.length &&
    !scope.objectIds?.length
  ) {
    throw policyError(
      "forbidden-operation",
      "PPTX writeScope forbids mutations",
      `commands[${index}]`,
    );
  }
  const slide =
    typeof cmd["slide"] === "string"
      ? cmd["slide"]
      : typeof cmd["slideId"] === "string"
        ? cmd["slideId"]
        : undefined;
  if (scope.slides && scope.slides.length > 0 && slide !== undefined) {
    if (!scope.slides.includes(slide)) {
      throw policyError(
        "forbidden-operation",
        `Slide "${slide}" is outside writeScope`,
        `commands[${index}].slide`,
      );
    }
  }
  const objectId =
    typeof cmd["objectId"] === "string"
      ? cmd["objectId"]
      : typeof cmd["targetId"] === "string"
        ? cmd["targetId"]
        : undefined;
  if (
    scope.objectIds &&
    scope.objectIds.length > 0 &&
    objectId !== undefined &&
    !scope.objectIds.includes(objectId)
  ) {
    throw policyError(
      "forbidden-operation",
      `Object "${objectId}" is outside writeScope`,
      `commands[${index}].objectId`,
    );
  }
  const ids = cmd["objectIds"];
  if (scope.objectIds && scope.objectIds.length > 0 && Array.isArray(ids)) {
    for (const id of ids) {
      if (typeof id !== "string" || !scope.objectIds.includes(id)) {
        throw policyError(
          "forbidden-operation",
          `Object "${String(id)}" is outside writeScope`,
          `commands[${index}].objectIds`,
        );
      }
    }
  }
}

function checkDocxWriteScope(
  scope: AiScopeRule,
  cmd: BatchCommand,
  index: number,
): void {
  if (scope.allowAll === true) return;
  if (
    scope.allowAll === false &&
    !scope.bookmarks?.length &&
    scope.blockStart === undefined
  ) {
    throw policyError(
      "forbidden-operation",
      "DOCX writeScope forbids mutations",
      `commands[${index}]`,
    );
  }
  if (scope.bookmarks && scope.bookmarks.length > 0) {
    const bm =
      typeof cmd["bookmark"] === "string" ? cmd["bookmark"] : undefined;
    if (bm !== undefined && !scope.bookmarks.includes(bm)) {
      throw policyError(
        "forbidden-operation",
        `Bookmark "${bm}" is outside writeScope`,
        `commands[${index}].bookmark`,
      );
    }
  }
  const blockIndex =
    typeof cmd["blockIndex"] === "number" ? cmd["blockIndex"] : undefined;
  if (
    blockIndex !== undefined &&
    ((scope.blockStart !== undefined && blockIndex < scope.blockStart) ||
      (scope.blockEnd !== undefined && blockIndex > scope.blockEnd))
  ) {
    throw policyError(
      "forbidden-operation",
      `Block index ${blockIndex} is outside writeScope`,
      `commands[${index}].blockIndex`,
    );
  }
}

function checkWriteScope(
  format: TransactionFormat,
  scope: AiScopeRule,
  cmd: BatchCommand,
  index: number,
): void {
  if (format === "pdf") {
    throw policyError(
      "forbidden-operation",
      "PDF AI review is read-only; mutation proposals are rejected",
      `commands[${index}]`,
    );
  }
  if (format === "xlsx") checkXlsxWriteScope(scope, cmd, index);
  else if (format === "pptx") checkPptxWriteScope(scope, cmd, index);
  else checkDocxWriteScope(scope, cmd, index);
}

/** Verifies that `operation` is in both the format batch allowlist and policy `allowedTools`. */
export function assertPolicyAllowsOperation(
  format: TransactionFormat,
  policy: AiPolicy,
  operation: string,
): void {
  if (!BATCH_OPERATION_ALLOWLISTS[format].has(operation)) {
    throw policyError(
      "forbidden-operation",
      `Operation "${operation}" is not allowlisted for ${format}`,
      "operation",
    );
  }
  if (!policy.allowedTools.has(operation)) {
    throw policyError(
      "forbidden-operation",
      `Operation "${operation}" is not allowed by AiPolicy.allowedTools`,
      "allowedTools",
    );
  }
}

/** Atomically validates an entire proposed batch against format allowlist, policy tools, budgets, and writeScope. */
export function validateProposalCommands(
  format: TransactionFormat,
  policy: AiPolicy,
  rawCommands: readonly unknown[],
): readonly BatchCommand[] {
  if (!Array.isArray(rawCommands) || rawCommands.length === 0) {
    throw policyError(
      "invalid-operation",
      "Proposal must contain at least one declarative command",
      "commands",
    );
  }
  const limits = BATCH_LIMITS[format];
  const maxCommands = Math.min(
    policy.maxCommands ?? limits.maxCommands,
    limits.maxCommands,
  );
  if (rawCommands.length > maxCommands) {
    throw policyError(
      "limit-exceeded",
      `Proposal exceeds maxCommands budget (${rawCommands.length} > ${maxCommands})`,
      "commands",
    );
  }
  const maxBytes = policy.maxBytes ?? DEFAULT_MAX_BYTES;
  let serializedBytes = 0;
  try {
    serializedBytes = new TextEncoder().encode(
      JSON.stringify(rawCommands),
    ).byteLength;
  } catch {
    throw policyError(
      "invalid-operation",
      "Proposal commands must be JSON-serializable",
      "commands",
    );
  }
  if (serializedBytes > maxBytes) {
    throw policyError(
      "limit-exceeded",
      `Proposal exceeds maxBytes budget (${serializedBytes} > ${maxBytes})`,
      "commands",
    );
  }

  const validated: BatchCommand[] = [];
  for (let i = 0; i < rawCommands.length; i++) {
    scanEscalationKeys(rawCommands[i], `commands[${i}]`);
    const cloned = assertAllowedBatchCommand(format, rawCommands[i]);
    const op = extractCommandOperation(format, cloned);
    assertPolicyAllowsOperation(format, policy, op);
    checkWriteScope(format, policy.writeScope, cloned, i);
    validated.push(cloned);
  }
  return Object.freeze(validated);
}

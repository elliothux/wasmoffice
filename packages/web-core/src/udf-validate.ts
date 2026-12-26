import { DocumentError } from "@wasmoffice/wasm/abi/session";

/** Core XLSX UDF budget and identifier limits matching modules/formats/src/xlsx/udf.mbt. */
export const UDF_LIMITS = Object.freeze({
  hardMaxFunctions: 256,
  defaultMaxFunctions: 128,
  hardMaxCallsPerRound: 1024,
  defaultMaxCallsPerRound: 512,
  hardMaxInputCells: 65_536,
  defaultMaxInputCells: 16_384,
  hardMaxResultMatrixCells: 65_536,
  defaultMaxResultMatrixCells: 16_384,
  hardMaxPendingBytes: 8_388_608,
  defaultMaxPendingBytes: 4_194_304,
  hardMaxReplayInputs: 2048,
  maxIdentifierUnits: 128,
  maxVersionUnits: 64,
  maxDescriptionUnits: 1024,
  maxScopeUnits: 256,
  maxParams: 64,
  maxRounds: 64,
  worksheetRows: 1_048_576,
  worksheetColumns: 16_384,
  cellTextUnits: 32_767,
});

export const UDF_ERROR_CODES = Object.freeze([
  "#REF!",
  "#DIV/0!",
  "#VALUE!",
  "#N/A",
  "#NAME?",
  "#NUM!",
  "#NULL!",
  "#SPILL!",
  "#CALC!",
] as const);

export type UdfErrorCode = (typeof UDF_ERROR_CODES)[number];
export type UdfReturnKind = "scalar" | "matrix" | "any";
export type UdfCacheState = "valid-cache" | "stale-cache" | "uncalculated";
export type UdfRuntimeStatus =
  "idle" | "evaluating" | "suspended" | "cancelled" | "error";

export type UdfCellValue =
  | { readonly kind: "blank"; readonly value: null }
  | { readonly kind: "text"; readonly value: string }
  | { readonly kind: "number"; readonly value: number }
  | { readonly kind: "boolean"; readonly value: boolean }
  | { readonly kind: "error"; readonly value: UdfErrorCode };

export type UdfArg =
  | { readonly kind: "scalar"; readonly value: UdfCellValue }
  | {
      readonly kind: "matrix";
      readonly rows: readonly (readonly UdfCellValue[])[];
    };

export type UdfResult =
  | { readonly kind: "scalar"; readonly value: UdfCellValue }
  | {
      readonly kind: "matrix";
      readonly rows: readonly (readonly UdfCellValue[])[];
    };

export interface UdfBudgets {
  readonly maxFunctions: number;
  readonly maxCallsPerRound: number;
  readonly maxInputCells: number;
  readonly maxResultMatrixCells: number;
  readonly maxPendingBytes: number;
}

export interface UdfParamSpec {
  readonly name: string;
  readonly description?: string | undefined;
  readonly optional?: boolean | undefined;
  readonly acceptRange?: boolean | undefined;
}

export interface UdfFunctionSpec {
  readonly format?: "xlsx" | undefined;
  readonly namespace: string;
  readonly name: string;
  readonly version: string;
  readonly minArgs: number;
  readonly maxArgs: number;
  readonly variadic?: boolean | undefined;
  readonly acceptRanges?: boolean | undefined;
  readonly returnKind: UdfReturnKind;
  readonly volatile?: boolean | undefined;
  readonly allowPersistentCache?: boolean | undefined;
  readonly hasImplementation?: boolean | undefined;
  readonly description?: string | undefined;
  readonly params?: readonly UdfParamSpec[] | undefined;
}

export interface UdfPendingCall {
  readonly callId: string;
  readonly namespace: string;
  readonly name: string;
  readonly version: string;
  readonly originCell: string;
  readonly sheetId: string;
  readonly args: readonly UdfArg[];
  readonly volatile: boolean;
  readonly cacheKey: string;
}

export interface UdfCallResult {
  readonly callId: string;
  readonly result: UdfResult;
}

export interface UdfReplayInput {
  readonly callId?: string | undefined;
  readonly cacheKey?: string | undefined;
  readonly result: UdfResult;
}

export interface UdfCalculationSuspend {
  readonly status: "udf-required";
  readonly sessionId: string;
  readonly revision: number;
  readonly generation: number;
  readonly round: number;
  readonly calls: readonly UdfPendingCall[];
}

export interface UdfEvaluationContext {
  readonly sessionId: string;
  readonly revision: number;
  readonly generation: number;
  readonly round: number;
  readonly signal: AbortSignal;
}

export interface UdfHandler {
  readonly spec: UdfFunctionSpec;
  readonly evaluate?: (
    call: UdfPendingCall,
    ctx: UdfEvaluationContext,
  ) => UdfResult | Promise<UdfResult>;
  readonly evaluateBatch?: (
    calls: readonly UdfPendingCall[],
    ctx: UdfEvaluationContext,
  ) => readonly UdfCallResult[] | Promise<readonly UdfCallResult[]>;
}

export interface UdfPlugin {
  readonly id: string;
  readonly namespace: string;
  readonly version: string;
  readonly functions: readonly UdfHandler[];
  readonly allowPersistentCache?: boolean | undefined;
}

export interface UdfCachePolicyUpdate {
  readonly allowPersistentCache?: boolean | undefined;
  readonly modelConfigHash?: string | undefined;
  readonly permissionScope?: string | undefined;
  readonly budgets?: Partial<UdfBudgets> | undefined;
  readonly revision?: number | undefined;
}

export interface UdfSessionTransport {
  registerFunctions(
    functions: readonly UdfFunctionSpec[],
    revision?: number,
  ): Promise<unknown>;
  unregisterFunctions(request: {
    readonly namespace?: string | undefined;
    readonly names?: readonly string[] | undefined;
    readonly all?: boolean | undefined;
    readonly revision?: number | undefined;
  }): Promise<unknown>;
  listFunctions(request?: {
    readonly namespace?: string | undefined;
    readonly revision?: number | undefined;
  }): Promise<unknown>;
  setCachePolicy(policy: UdfCachePolicyUpdate): Promise<unknown>;
  resumeCalculation(request: {
    readonly revision: number;
    readonly generation: number;
    readonly sessionId: string;
    readonly results: readonly UdfCallResult[];
    readonly replayUdfInputs?: readonly UdfReplayInput[] | undefined;
  }): Promise<unknown>;
  cancelCalculation(request: {
    readonly revision: number;
    readonly generation: number;
    readonly sessionId: string;
  }): Promise<unknown>;
}

export interface UdfRuntimeOptions {
  readonly transport: UdfSessionTransport;
  readonly budgets?: Partial<UdfBudgets> | undefined;
  readonly allowPersistentCache?: boolean | undefined;
  readonly modelConfigHash?: string | undefined;
  readonly permissionScope?: string | undefined;
  readonly isReplaying?: (() => boolean) | undefined;
}

export interface UdfDriveOptions {
  readonly signal?: AbortSignal | undefined;
  readonly replay?: boolean | undefined;
  readonly maxRounds?: number | undefined;
}

export interface UdfDriveResult<TQuery = unknown> {
  readonly query: TQuery;
  readonly replayUdfInputs: readonly UdfReplayInput[];
  readonly rounds: number;
  readonly evaluatedCalls: number;
}

export interface UdfRuntimeSnapshot {
  readonly status: UdfRuntimeStatus;
  readonly sessionId: string | null;
  readonly revision: number | null;
  readonly generation: number | null;
  readonly currentRound: number;
  readonly pendingCallCount: number;
  readonly completedRounds: number;
  readonly evaluatedCallCount: number;
  readonly cacheState: UdfCacheState;
  readonly allowPersistentCache: boolean;
  readonly modelConfigHash: string;
  readonly permissionScope: string;
  readonly lastError: string | null;
}

const errorCodeSet = new Set<string>(UDF_ERROR_CODES);
const reservedNames = new Set(["R", "C", "TRUE", "FALSE"]);
const a1CellPattern = /^[A-Z]{1,3}[1-9][0-9]{0,6}$/;

export function defaultUdfBudgets(): UdfBudgets {
  return {
    maxFunctions: UDF_LIMITS.defaultMaxFunctions,
    maxCallsPerRound: UDF_LIMITS.defaultMaxCallsPerRound,
    maxInputCells: UDF_LIMITS.defaultMaxInputCells,
    maxResultMatrixCells: UDF_LIMITS.defaultMaxResultMatrixCells,
    maxPendingBytes: UDF_LIMITS.defaultMaxPendingBytes,
  };
}

export const udfBlank = (): UdfCellValue => ({ kind: "blank", value: null });
export const udfText = (value: string): UdfCellValue => ({
  kind: "text",
  value,
});
export const udfBoolean = (value: boolean): UdfCellValue => ({
  kind: "boolean",
  value,
});
export const udfErrorValue = (code: UdfErrorCode): UdfCellValue => ({
  kind: "error",
  value: code,
});
export const udfScalar = (value: UdfCellValue): UdfResult => ({
  kind: "scalar",
  value,
});
export const udfMatrix = (
  rows: readonly (readonly UdfCellValue[])[],
): UdfResult => ({ kind: "matrix", rows });
export function udfNumber(value: number): UdfCellValue {
  if (!Number.isFinite(value))
    throw udfError("invalid-operation", "UDF numeric value must be finite");
  return { kind: "number", value: Object.is(value, -0) ? 0 : value };
}

export function udfError(
  code: "invalid-operation" | "limit-exceeded" | "revision-conflict",
  message: string,
): DocumentError {
  return new DocumentError(code, message, "", -1);
}

export const isPlainRecord = (
  value: unknown,
): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

export function hasControlChar(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code < 0x20 || code === 0x7f) return true;
  }
  return false;
}

export function isValidXmlText(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (
      (code < 0x20 && code !== 0x09 && code !== 0x0a && code !== 0x0d) ||
      code === 0xfffe ||
      code === 0xffff
    ) {
      return false;
    }
    if (code >= 0xd800 && code <= 0xdbff) {
      const next = text.charCodeAt(i + 1);
      if (Number.isNaN(next) || next < 0xdc00 || next > 0xdfff) return false;
      i++;
    } else if (code >= 0xdc00 && code <= 0xdfff) {
      return false;
    }
  }
  return true;
}

export function isValidDottedIdentifier(text: string): boolean {
  if (!text.length || text.length > UDF_LIMITS.maxIdentifierUnits) return false;
  let segmentStart = true;
  let lastDot = false;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code === 46) {
      if (segmentStart) return false;
      segmentStart = true;
      lastDot = true;
      continue;
    }
    lastDot = false;
    const isStart =
      (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code === 95;
    if (segmentStart) {
      if (!isStart) return false;
      segmentStart = false;
    } else if (!isStart && (code < 48 || code > 57)) {
      return false;
    }
  }
  return !lastDot;
}

export function isValidUdfName(name: string): boolean {
  if (!isValidDottedIdentifier(name)) return false;
  const upper = name.toUpperCase();
  if (
    reservedNames.has(upper) ||
    upper.startsWith("_XLFN.") ||
    upper.startsWith("_XLPM.")
  )
    return false;
  return !a1CellPattern.test(upper);
}

export function checkBudgetRange(
  value: number,
  max: number,
  label: string,
): void {
  if (!Number.isSafeInteger(value) || value < 1 || value > max) {
    throw udfError("limit-exceeded", `UDF ${label} must be within 1..${max}`);
  }
}

export function resolveBudgets(input?: Partial<UdfBudgets>): UdfBudgets {
  const d = defaultUdfBudgets();
  const b: UdfBudgets = {
    maxFunctions: input?.maxFunctions ?? d.maxFunctions,
    maxCallsPerRound: input?.maxCallsPerRound ?? d.maxCallsPerRound,
    maxInputCells: input?.maxInputCells ?? d.maxInputCells,
    maxResultMatrixCells: input?.maxResultMatrixCells ?? d.maxResultMatrixCells,
    maxPendingBytes: input?.maxPendingBytes ?? d.maxPendingBytes,
  };
  checkBudgetRange(b.maxFunctions, UDF_LIMITS.hardMaxFunctions, "maxFunctions");
  checkBudgetRange(
    b.maxCallsPerRound,
    UDF_LIMITS.hardMaxCallsPerRound,
    "maxCallsPerRound",
  );
  checkBudgetRange(
    b.maxInputCells,
    UDF_LIMITS.hardMaxInputCells,
    "maxInputCells",
  );
  checkBudgetRange(
    b.maxResultMatrixCells,
    UDF_LIMITS.hardMaxResultMatrixCells,
    "maxResultMatrixCells",
  );
  checkBudgetRange(
    b.maxPendingBytes,
    UDF_LIMITS.hardMaxPendingBytes,
    "maxPendingBytes",
  );
  return b;
}

export const qualifiedUdfKey = (namespace: string, name: string): string =>
  `${namespace.toUpperCase()}.${name.toUpperCase()}`;

export function estimateUdfValueBytes(value: UdfCellValue): number {
  switch (value.kind) {
    case "blank":
      return 16;
    case "boolean":
      return 24;
    case "number":
      return 32;
    case "text":
    case "error":
      return 24 + value.value.length * 2;
  }
}

export function estimateUdfResultBytes(result: UdfResult): number {
  if (result.kind === "scalar") return estimateUdfValueBytes(result.value);
  let total = 16;
  for (const row of result.rows) {
    for (const cell of row) total += estimateUdfValueBytes(cell);
  }
  return total;
}

export function validateUdfCellValue(raw: unknown): UdfCellValue {
  if (!isPlainRecord(raw))
    throw udfError("invalid-operation", "UDF cell value must be an object");
  if (Object.keys(raw).length !== 2 || !("kind" in raw) || !("value" in raw)) {
    throw udfError(
      "invalid-operation",
      "UDF cell value requires exact kind and value fields",
    );
  }
  const { kind, value } = raw;
  switch (kind) {
    case "blank":
      if (value !== null)
        throw udfError("invalid-operation", "Blank UDF value must be null");
      return udfBlank();
    case "boolean":
      if (typeof value !== "boolean")
        throw udfError(
          "invalid-operation",
          "Boolean UDF value must be a boolean",
        );
      return udfBoolean(value);
    case "number":
      if (typeof value !== "number" || !Number.isFinite(value)) {
        throw udfError("invalid-operation", "UDF numeric value must be finite");
      }
      return udfNumber(value);
    case "text":
      if (
        typeof value !== "string" ||
        value.length > UDF_LIMITS.cellTextUnits ||
        !isValidXmlText(value)
      ) {
        throw udfError(
          "limit-exceeded",
          "UDF text value is invalid or exceeds cell limit",
        );
      }
      return udfText(value);
    case "error":
      if (typeof value !== "string" || !errorCodeSet.has(value)) {
        throw udfError(
          "invalid-operation",
          `UDF error code is unsupported: ${String(value)}`,
        );
      }
      return { kind: "error", value: value as UdfErrorCode };
    default:
      throw udfError(
        "invalid-operation",
        `Unsupported UDF cell value kind: ${String(kind)}`,
      );
  }
}

export function validateUdfResult(
  raw: unknown,
  budgetsInput?: Partial<UdfBudgets>,
  returnKind?: UdfReturnKind,
): {
  readonly result: UdfResult;
  readonly cellCount: number;
  readonly byteSize: number;
} {
  const budgets = resolveBudgets(budgetsInput);
  if (!isPlainRecord(raw) || typeof raw["kind"] !== "string") {
    throw udfError("invalid-operation", "UDF result must be an object");
  }
  if (raw["kind"] === "scalar") {
    if (!("value" in raw) || raw["rows"] !== undefined) {
      throw udfError(
        "invalid-operation",
        "Scalar UDF result requires value and omits rows",
      );
    }
    const value = validateUdfCellValue(raw["value"]);
    if (returnKind === "matrix" && value.kind !== "error") {
      throw udfError(
        "invalid-operation",
        "UDF declared matrix returnKind; expected matrix result",
      );
    }
    const byteSize = estimateUdfValueBytes(value);
    if (byteSize > budgets.maxPendingBytes) {
      throw udfError(
        "limit-exceeded",
        "UDF result exceeds maxPendingBytes budget",
      );
    }
    return { result: { kind: "scalar", value }, cellCount: 1, byteSize };
  }
  if (raw["kind"] === "matrix") {
    if (!Array.isArray(raw["rows"]) || raw["value"] !== undefined) {
      throw udfError(
        "invalid-operation",
        "Matrix UDF result requires rows and omits value",
      );
    }
    const rawRows: unknown[] = raw["rows"];
    if (!rawRows.length || !Array.isArray(rawRows[0]) || !rawRows[0].length) {
      throw udfError(
        "invalid-operation",
        "UDF matrix result must be non-empty",
      );
    }
    const height = rawRows.length;
    const width = rawRows[0].length;
    if (
      height > UDF_LIMITS.worksheetRows ||
      width > UDF_LIMITS.worksheetColumns
    ) {
      throw udfError(
        "limit-exceeded",
        "UDF matrix dimensions exceed worksheet bounds",
      );
    }
    const cellCount = height * width;
    if (cellCount > budgets.maxResultMatrixCells) {
      throw udfError(
        "limit-exceeded",
        "UDF result matrix exceeds maxResultMatrixCells budget",
      );
    }
    if (returnKind === "scalar" && cellCount > 1) {
      throw udfError(
        "invalid-operation",
        "UDF declared scalar returnKind; received multi-cell matrix",
      );
    }
    const rows: UdfCellValue[][] = [];
    let byteSize = 16;
    for (const rawRow of rawRows) {
      if (!Array.isArray(rawRow) || rawRow.length !== width) {
        throw udfError(
          "invalid-operation",
          "UDF matrix result rows must all have equal length",
        );
      }
      const row: UdfCellValue[] = [];
      for (const rawCell of rawRow) {
        const cell = validateUdfCellValue(rawCell);
        byteSize += estimateUdfValueBytes(cell);
        if (byteSize > budgets.maxPendingBytes) {
          throw udfError(
            "limit-exceeded",
            "UDF result exceeds maxPendingBytes budget",
          );
        }
        row.push(cell);
      }
      rows.push(row);
    }
    return { result: { kind: "matrix", rows }, cellCount, byteSize };
  }
  throw udfError(
    "invalid-operation",
    "UDF result kind must be scalar or matrix",
  );
}

export function validateUdfFunctionSpec(spec: UdfFunctionSpec): void {
  const format = spec.format ?? "xlsx";
  if (format !== "xlsx")
    throw udfError("invalid-operation", `Unsupported UDF format: ${format}`);
  if (spec.hasImplementation === false) {
    throw udfError(
      "invalid-operation",
      `UDF missing implementation: ${spec.namespace}.${spec.name}`,
    );
  }
  if (!isValidDottedIdentifier(spec.namespace)) {
    throw udfError(
      "invalid-operation",
      `Invalid UDF namespace: ${spec.namespace}`,
    );
  }
  if (!isValidUdfName(spec.name))
    throw udfError("invalid-operation", `Invalid UDF name: ${spec.name}`);
  if (
    !spec.version.length ||
    spec.version.length > UDF_LIMITS.maxVersionUnits ||
    hasControlChar(spec.version)
  ) {
    throw udfError("invalid-operation", `Invalid UDF version: ${spec.version}`);
  }
  if (
    spec.description !== undefined &&
    (spec.description.length > UDF_LIMITS.maxDescriptionUnits ||
      hasControlChar(spec.description))
  ) {
    throw udfError(
      "limit-exceeded",
      "UDF description exceeds limit or contains control characters",
    );
  }
  if (
    !Number.isSafeInteger(spec.minArgs) ||
    !Number.isSafeInteger(spec.maxArgs) ||
    spec.minArgs < 0 ||
    spec.maxArgs < spec.minArgs ||
    spec.maxArgs > 255
  ) {
    throw udfError(
      "invalid-operation",
      `Invalid UDF argument bounds for ${spec.namespace}.${spec.name}`,
    );
  }
  if (spec.variadic && spec.maxArgs < 1) {
    throw udfError(
      "invalid-operation",
      `Variadic UDF must allow at least one argument: ${spec.namespace}.${spec.name}`,
    );
  }
  if (spec.params && spec.params.length > UDF_LIMITS.maxParams) {
    throw udfError("limit-exceeded", "UDF param metadata exceeds budget");
  }
}

export function validateReplayUdfInputs(
  entries: unknown,
  budgetsInput?: Partial<UdfBudgets>,
): readonly UdfReplayInput[] {
  const budgets = resolveBudgets(budgetsInput);
  if (!Array.isArray(entries))
    throw udfError("invalid-operation", "replayUdfInputs must be an array");
  if (entries.length > UDF_LIMITS.hardMaxReplayInputs) {
    throw udfError(
      "limit-exceeded",
      "UDF replayUdfInputs exceeds maximum entry count",
    );
  }
  const seenCalls = new Set<string>();
  const seenKeys = new Set<string>();
  let totalBytes = 0;
  const out: UdfReplayInput[] = [];
  for (const item of entries) {
    if (!isPlainRecord(item))
      throw udfError(
        "invalid-operation",
        "UDF replay entry must be a plain object",
      );
    const callId = item["callId"];
    const cacheKey = item["cacheKey"];
    const hasCall = typeof callId === "string" && callId.length > 0;
    const hasKey = typeof cacheKey === "string" && cacheKey.length > 0;
    if (
      (callId !== undefined && typeof callId !== "string") ||
      (cacheKey !== undefined && typeof cacheKey !== "string") ||
      (!hasCall && !hasKey)
    ) {
      throw udfError(
        "invalid-operation",
        "UDF replay entry requires non-empty callId or cacheKey",
      );
    }
    if (hasCall) {
      if (seenCalls.has(callId))
        throw udfError(
          "invalid-operation",
          `Duplicate callId in replayUdfInputs: ${callId}`,
        );
      seenCalls.add(callId);
    }
    if (hasKey) {
      if (seenKeys.has(cacheKey))
        throw udfError(
          "invalid-operation",
          `Duplicate cacheKey in replayUdfInputs: ${cacheKey}`,
        );
      seenKeys.add(cacheKey);
    }
    const validated = validateUdfResult(item["result"], budgets);
    totalBytes += validated.byteSize;
    if (totalBytes > budgets.maxPendingBytes) {
      throw udfError(
        "limit-exceeded",
        "UDF replayUdfInputs exceeds maxPendingBytes budget",
      );
    }
    out.push({
      ...(hasCall ? { callId } : {}),
      ...(hasKey ? { cacheKey } : {}),
      result: validated.result,
    });
  }
  return out;
}

export function parseUdfArg(raw: unknown): UdfArg {
  if (!isPlainRecord(raw) || typeof raw["kind"] !== "string") {
    throw udfError("invalid-operation", "UDF call arg must be an object");
  }
  if (raw["kind"] === "scalar")
    return { kind: "scalar", value: validateUdfCellValue(raw["value"]) };
  if (raw["kind"] === "matrix" && Array.isArray(raw["rows"])) {
    return {
      kind: "matrix",
      rows: raw["rows"].map((row) => {
        if (!Array.isArray(row))
          throw udfError(
            "invalid-operation",
            "UDF matrix arg row must be array",
          );
        return row.map((cell) => validateUdfCellValue(cell));
      }),
    };
  }
  throw udfError("invalid-operation", "UDF arg kind must be scalar or matrix");
}

export function requireString(
  record: Record<string, unknown>,
  field: string,
): string {
  const value = record[field];
  if (typeof value !== "string" || !value.length) {
    throw udfError(
      "invalid-operation",
      `UDF suspension field ${field} must be a non-empty string`,
    );
  }
  return value;
}

export function requireNonNegativeInt(
  record: Record<string, unknown>,
  field: string,
): number {
  const value = record[field];
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value < 0) {
    throw udfError(
      "invalid-operation",
      `UDF suspension field ${field} must be a non-negative integer`,
    );
  }
  return value;
}

export const isUdfSuspendedResponse = (
  value: unknown,
): value is Record<string, unknown> =>
  isPlainRecord(value) && value["status"] === "udf-required";

export const isUdfOkResponse = (
  value: unknown,
): value is Record<string, unknown> =>
  isPlainRecord(value) && value["status"] === "ok";

export const unwrapUdfQuery = <TQuery = unknown>(response: unknown): TQuery =>
  (isUdfOkResponse(response) && "query" in response
    ? response["query"]
    : response) as TQuery;

export function parseUdfSuspension(
  raw: unknown,
  budgetsInput?: Partial<UdfBudgets>,
): UdfCalculationSuspend {
  const budgets = resolveBudgets(budgetsInput);
  if (!isUdfSuspendedResponse(raw))
    throw udfError("invalid-operation", "Response is not a UDF suspension");
  const sessionId = requireString(raw, "sessionId");
  const revision = requireNonNegativeInt(raw, "revision");
  const generation = requireNonNegativeInt(raw, "generation");
  const round = requireNonNegativeInt(raw, "round");
  const rawCalls = raw["calls"];
  if (!Array.isArray(rawCalls) || rawCalls.length === 0) {
    throw udfError(
      "invalid-operation",
      "UDF suspension requires a non-empty calls array",
    );
  }
  if (rawCalls.length > budgets.maxCallsPerRound) {
    throw udfError(
      "limit-exceeded",
      "UDF pending round exceeds maxCallsPerRound budget",
    );
  }
  const seen = new Set<string>();
  const calls: UdfPendingCall[] = [];
  for (const item of rawCalls) {
    if (!isPlainRecord(item))
      throw udfError("invalid-operation", "UDF pending call must be an object");
    const callId = requireString(item, "callId");
    if (seen.has(callId))
      throw udfError(
        "invalid-operation",
        `Duplicate pending UDF callId: ${callId}`,
      );
    seen.add(callId);
    if (!Array.isArray(item["args"])) {
      throw udfError(
        "invalid-operation",
        `UDF pending call ${callId} requires args array`,
      );
    }
    if (typeof item["volatile"] !== "boolean") {
      throw udfError(
        "invalid-operation",
        `UDF pending call ${callId} requires boolean volatile`,
      );
    }
    calls.push({
      callId,
      namespace: requireString(item, "namespace"),
      name: requireString(item, "name"),
      version: requireString(item, "version"),
      originCell: requireString(item, "originCell"),
      sheetId: requireString(item, "sheetId"),
      args: item["args"].map((arg) => parseUdfArg(arg)),
      volatile: item["volatile"],
      cacheKey: requireString(item, "cacheKey"),
    });
  }
  return {
    status: "udf-required",
    sessionId,
    revision,
    generation,
    round,
    calls,
  };
}

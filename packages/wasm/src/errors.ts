import {
  ERROR_CODES,
  type ErrorCode,
  type WireEnvelope,
} from "./protocol.generated.js";

const ERROR_CODE_SET: ReadonlySet<string> = new Set<string>(ERROR_CODES);

export function isErrorCode(value: string): value is ErrorCode {
  return ERROR_CODE_SET.has(value);
}

export class WasmOfficeError extends Error {
  readonly code: ErrorCode;
  readonly details: unknown;

  constructor(code: ErrorCode, message: string, details?: unknown) {
    super(message);
    this.name = "WasmOfficeError";
    this.code = code;
    this.details = details;
  }
}

export function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function parseEnvelope(rawJson: string): WireEnvelope<unknown> {
  let parsed: unknown;
  try {
    parsed = JSON.parse(rawJson);
  } catch (err) {
    const detail = err instanceof Error ? err.message : String(err);
    throw new WasmOfficeError(
      "Corruption",
      `Failed to parse Wasm JSON envelope: ${detail}`,
    );
  }
  if (!isRecord(parsed) || typeof parsed["ok"] !== "boolean") {
    throw new WasmOfficeError("Corruption", "Malformed Wasm JSON envelope");
  }
  if (parsed["ok"]) {
    return { ok: true, value: parsed["value"] };
  }
  const errObj = parsed["error"];
  if (!isRecord(errObj)) {
    throw new WasmOfficeError("Corruption", "Malformed Wasm error payload");
  }
  const rawCode = errObj["code"];
  const code: ErrorCode =
    typeof rawCode === "string" && isErrorCode(rawCode)
      ? rawCode
      : "UnsupportedConstruct";
  const message =
    typeof errObj["message"] === "string"
      ? errObj["message"]
      : `Wasm error: ${code}`;
  return {
    ok: false,
    error:
      "details" in errObj
        ? { code, message, details: errObj["details"] }
        : { code, message },
  };
}

export function unwrapEnvelope(rawJson: string): unknown {
  const envelope = parseEnvelope(rawJson);
  if (!envelope.ok) {
    throw new WasmOfficeError(
      envelope.error.code,
      envelope.error.message,
      envelope.error.details,
    );
  }
  return envelope.value;
}

export function expectRecord(
  value: unknown,
  label: string,
): Record<string, unknown> {
  if (!isRecord(value)) {
    throw new WasmOfficeError("Corruption", `Expected object for ${label}`);
  }
  return value;
}

export function expectString(
  obj: Record<string, unknown>,
  key: string,
): string {
  const value = obj[key];
  if (typeof value !== "string") {
    throw new WasmOfficeError("Corruption", `Expected string field '${key}'`);
  }
  return value;
}

export function expectNullableString(
  obj: Record<string, unknown>,
  key: string,
): string | null {
  const value = obj[key];
  if (value === null || value === undefined) {
    return null;
  }
  if (typeof value !== "string") {
    throw new WasmOfficeError(
      "Corruption",
      `Expected nullable string field '${key}'`,
    );
  }
  return value;
}

export function expectNumber(
  obj: Record<string, unknown>,
  key: string,
): number {
  const value = obj[key];
  if (typeof value !== "number" || !Number.isFinite(value)) {
    throw new WasmOfficeError(
      "Corruption",
      `Expected finite number field '${key}'`,
    );
  }
  return value;
}

export function expectNullableNumber(
  obj: Record<string, unknown>,
  key: string,
): number | null {
  const value = obj[key];
  if (value === null || value === undefined) {
    return null;
  }
  if (typeof value !== "number" || !Number.isFinite(value)) {
    throw new WasmOfficeError(
      "Corruption",
      `Expected nullable finite number field '${key}'`,
    );
  }
  return value;
}

export function expectBoolean(
  obj: Record<string, unknown>,
  key: string,
): boolean {
  const value = obj[key];
  if (typeof value !== "boolean") {
    throw new WasmOfficeError("Corruption", `Expected boolean field '${key}'`);
  }
  return value;
}

export function expectStringArray(
  obj: Record<string, unknown>,
  key: string,
): string[] {
  const value = obj[key];
  if (!Array.isArray(value)) {
    throw new WasmOfficeError("Corruption", `Expected array field '${key}'`);
  }
  const out: string[] = [];
  for (const item of value) {
    if (typeof item !== "string") {
      throw new WasmOfficeError(
        "Corruption",
        `Expected string elements in '${key}'`,
      );
    }
    out.push(item);
  }
  return out;
}

export function toWireUint64(value: bigint | string | number): string {
  if (typeof value === "bigint") {
    if (value < 0n) {
      throw new WasmOfficeError(
        "InvalidTarget",
        "uint64 value must be non-negative",
      );
    }
    return value.toString();
  }
  if (typeof value === "number") {
    if (!Number.isSafeInteger(value) || value < 0) {
      throw new WasmOfficeError(
        "InvalidTarget",
        "numeric uint64 value must be a non-negative safe integer",
      );
    }
    return String(value);
  }
  if (!/^[0-9]+$/.test(value)) {
    throw new WasmOfficeError(
      "InvalidTarget",
      `invalid decimal uint64 string: '${value}'`,
    );
  }
  return value;
}

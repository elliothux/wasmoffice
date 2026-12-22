export const DEFAULT_HOST_BRIDGE_MAX_PAYLOAD_BYTES = 1_048_576;
const DEFAULT_MAX_CALL_ID_LENGTH = 128;
const MAX_PAYLOAD_DEPTH = 64;
const MAX_PAYLOAD_KEYS = 10_000;
const MAX_STRING_LENGTH = 524_288;

const utf8Encoder = new TextEncoder();

const disallowedOriginProtocols = new Set([
  "file:",
  "javascript:",
  "data:",
  "blob:",
  "about:",
  "vbscript:",
]);

const forbiddenKeys = new Set(["__proto__", "constructor", "prototype"]);

const unsafePayloadPatterns: readonly RegExp[] = [
  /file:\/\//i,
  /\/etc\//i,
  /\/users\//i,
  /\/home\//i,
  /[a-z]:\\/i,
  /(?:^|[\\/:])\.\.(?:[\\/]|$)/,
  /javascript:/i,
  /<script/i,
];

export interface HostBridgeErrorInfo {
  readonly callId: string;
  readonly kind: string;
  readonly origin: string;
}

/**
 * Configuration for the transport-envelope {@link HostBridge}.
 *
 * `HostBridge` enforces origin, session, receipt version, size/depth/key limits,
 * prototype-pollution guards, and unsafe-string checks. Hosts should pin
 * `allowedKinds` and `validatePayload` to enforce command-level schemas.
 */
export interface HostBridgeConfig {
  readonly allowedOrigins: readonly string[];
  readonly sessionId: string;
  readonly receiptVersion?: number | undefined;
  readonly allowedKinds?: readonly string[] | undefined;
  readonly validatePayload?:
    ((kind: string, payload: unknown) => boolean) | undefined;
  readonly maxPayloadBytes?: number | undefined;
  readonly maxCallIdLength?: number | undefined;
  readonly maxStringLength?: number | undefined;
  readonly maxKeys?: number | undefined;
  readonly target?: EventTarget | undefined;
  readonly signal?: AbortSignal | undefined;
  readonly onRejected?: ((reason: string, origin: string) => void) | undefined;
  readonly onError?:
    ((error: unknown, info: HostBridgeErrorInfo) => void) | undefined;
}

export interface HostBridgeMessage {
  readonly sessionId: string;
  readonly callId: string;
  readonly receiptVersion: number;
  readonly kind: string;
  readonly payload?: unknown;
  readonly [key: string]: unknown;
}

export type HostBridgeValidationResult =
  | { readonly ok: true; readonly message: HostBridgeMessage }
  | { readonly ok: false; readonly reason: string };

export type HostBridgeHandler = (
  message: HostBridgeMessage,
  event?: MessageEvent,
) => void | Promise<void>;

export interface HostBridge {
  readonly disposed: boolean;
  dispose(): void;
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return false;
  }
  const proto: unknown = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

function hasUnsafeString(value: string): boolean {
  for (const pattern of unsafePayloadPatterns) {
    if (pattern.test(value)) return true;
  }
  return false;
}

function hasControlCharacter(value: string): boolean {
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code <= 0x1f || code === 0x7f) return true;
  }
  return false;
}

function isValidExplicitOrigin(origin: string): boolean {
  if (
    typeof origin !== "string" ||
    origin.length === 0 ||
    origin === "*" ||
    origin === "null"
  ) {
    return false;
  }
  let parsed: URL;
  try {
    parsed = new URL(origin);
  } catch {
    return false;
  }
  if (disallowedOriginProtocols.has(parsed.protocol)) {
    return false;
  }
  if (parsed.origin === "null" || parsed.origin !== origin) {
    return false;
  }
  return /^[a-z][a-z0-9+.-]*:$/.test(parsed.protocol);
}

function isAllowedOrigin(
  origin: string,
  allowedOrigins: readonly string[],
): boolean {
  if (!isValidExplicitOrigin(origin)) {
    return false;
  }
  return allowedOrigins.some(
    (allowed) => isValidExplicitOrigin(allowed) && allowed === origin,
  );
}

interface TraversalBudget {
  bytes: number;
  keys: number;
  readonly maxBytes: number;
  readonly maxKeys: number;
  readonly maxStringLength: number;
}

function consumeBytes(budget: TraversalBudget, amount: number): boolean {
  budget.bytes += amount;
  return budget.bytes <= budget.maxBytes;
}

function cloneAndValidateValue(
  value: unknown,
  depth: number,
  budget: TraversalBudget,
  ancestors: Set<object>,
):
  | { readonly ok: true; readonly value: unknown }
  | { readonly ok: false; readonly reason: string } {
  if (depth > MAX_PAYLOAD_DEPTH) {
    return { ok: false, reason: "Payload exceeds maximum nesting depth" };
  }
  if (value === null) {
    return consumeBytes(budget, 4)
      ? { ok: true, value: null }
      : { ok: false, reason: "Payload exceeds maxPayloadBytes" };
  }
  if (typeof value === "boolean") {
    return consumeBytes(budget, value ? 4 : 5)
      ? { ok: true, value }
      : { ok: false, reason: "Payload exceeds maxPayloadBytes" };
  }
  if (typeof value === "number") {
    if (!Number.isFinite(value)) {
      return { ok: false, reason: "Payload contains non-finite number" };
    }
    return consumeBytes(budget, String(value).length)
      ? { ok: true, value }
      : { ok: false, reason: "Payload exceeds maxPayloadBytes" };
  }
  if (typeof value === "string") {
    if (
      value.length > budget.maxStringLength ||
      value.length > budget.maxBytes
    ) {
      return { ok: false, reason: "Payload string exceeds length limit" };
    }
    const byteLength = utf8Encoder.encode(value).byteLength + 2;
    if (!consumeBytes(budget, byteLength)) {
      return { ok: false, reason: "Payload exceeds maxPayloadBytes" };
    }
    if (hasUnsafeString(value)) {
      return {
        ok: false,
        reason: "Payload contains disallowed filesystem path or script content",
      };
    }
    return { ok: true, value };
  }
  if (typeof value !== "object") {
    return { ok: false, reason: "Payload contains unsupported value" };
  }
  if (ancestors.has(value)) {
    return { ok: false, reason: "Payload contains circular reference" };
  }
  if (Array.isArray(value)) {
    if (!consumeBytes(budget, 2)) {
      return { ok: false, reason: "Payload exceeds maxPayloadBytes" };
    }
    ancestors.add(value);
    const out: unknown[] = [];
    for (let i = 0; i < value.length; i++) {
      budget.keys += 1;
      if (budget.keys > budget.maxKeys) {
        ancestors.delete(value);
        return { ok: false, reason: "Payload exceeds maximum key count" };
      }
      if (i > 0 && !consumeBytes(budget, 1)) {
        ancestors.delete(value);
        return { ok: false, reason: "Payload exceeds maxPayloadBytes" };
      }
      const desc = Object.getOwnPropertyDescriptor(value, i);
      if (desc && (desc.get !== undefined || desc.set !== undefined)) {
        ancestors.delete(value);
        return { ok: false, reason: "Payload contains unsupported accessor" };
      }
      const entry = desc ? desc.value : undefined;
      if (entry === undefined) {
        if (!consumeBytes(budget, 4)) {
          ancestors.delete(value);
          return { ok: false, reason: "Payload exceeds maxPayloadBytes" };
        }
        out.push(null);
        continue;
      }
      const cloned = cloneAndValidateValue(entry, depth + 1, budget, ancestors);
      if (!cloned.ok) {
        ancestors.delete(value);
        return cloned;
      }
      out.push(cloned.value);
    }
    ancestors.delete(value);
    return { ok: true, value: out };
  }
  if (!isPlainRecord(value)) {
    return { ok: false, reason: "Payload contains unsupported object value" };
  }
  if (!consumeBytes(budget, 2)) {
    return { ok: false, reason: "Payload exceeds maxPayloadBytes" };
  }
  ancestors.add(value);
  const out: Record<string, unknown> = Object.create(null);
  const keys = Object.keys(value);
  let emitted = 0;
  for (const key of keys) {
    budget.keys += 1;
    if (budget.keys > budget.maxKeys) {
      ancestors.delete(value);
      return { ok: false, reason: "Payload exceeds maximum key count" };
    }
    if (forbiddenKeys.has(key)) {
      ancestors.delete(value);
      return { ok: false, reason: "Payload contains disallowed key" };
    }
    if (key.length > budget.maxStringLength || key.length > budget.maxBytes) {
      ancestors.delete(value);
      return { ok: false, reason: "Payload key exceeds length limit" };
    }
    if (hasUnsafeString(key)) {
      ancestors.delete(value);
      return {
        ok: false,
        reason: "Payload contains disallowed filesystem path or script content",
      };
    }
    const desc = Object.getOwnPropertyDescriptor(value, key);
    if (!desc || desc.get !== undefined || desc.set !== undefined) {
      ancestors.delete(value);
      return { ok: false, reason: "Payload contains unsupported accessor" };
    }
    if (desc.value === undefined) continue;
    const keyBytes =
      utf8Encoder.encode(key).byteLength + 3 + (emitted > 0 ? 1 : 0);
    if (!consumeBytes(budget, keyBytes)) {
      ancestors.delete(value);
      return { ok: false, reason: "Payload exceeds maxPayloadBytes" };
    }
    const cloned = cloneAndValidateValue(
      desc.value,
      depth + 1,
      budget,
      ancestors,
    );
    if (!cloned.ok) {
      ancestors.delete(value);
      return cloned;
    }
    out[key] = cloned.value;
    emitted += 1;
  }
  ancestors.delete(value);
  return { ok: true, value: out };
}

export function validateHostMessage(
  origin: string,
  raw: unknown,
  config: HostBridgeConfig,
): HostBridgeValidationResult {
  if (!isAllowedOrigin(origin, config.allowedOrigins)) {
    return { ok: false, reason: "Origin is not allowed" };
  }
  if (typeof config.sessionId !== "string" || config.sessionId.length === 0) {
    return { ok: false, reason: "Invalid host bridge session configuration" };
  }
  const expectedReceiptVersion = config.receiptVersion ?? 1;
  if (
    !Number.isSafeInteger(expectedReceiptVersion) ||
    expectedReceiptVersion < 1
  ) {
    return { ok: false, reason: "Invalid receiptVersion configuration" };
  }
  const maxPayloadBytes =
    config.maxPayloadBytes ?? DEFAULT_HOST_BRIDGE_MAX_PAYLOAD_BYTES;
  if (!Number.isSafeInteger(maxPayloadBytes) || maxPayloadBytes <= 0) {
    return { ok: false, reason: "Invalid maxPayloadBytes configuration" };
  }
  const maxCallIdLength = config.maxCallIdLength ?? DEFAULT_MAX_CALL_ID_LENGTH;
  if (!Number.isSafeInteger(maxCallIdLength) || maxCallIdLength <= 0) {
    return { ok: false, reason: "Invalid maxCallIdLength configuration" };
  }
  const maxStringLength = config.maxStringLength ?? MAX_STRING_LENGTH;
  if (!Number.isSafeInteger(maxStringLength) || maxStringLength <= 0) {
    return { ok: false, reason: "Invalid maxStringLength configuration" };
  }
  const maxKeys = config.maxKeys ?? MAX_PAYLOAD_KEYS;
  if (!Number.isSafeInteger(maxKeys) || maxKeys <= 0) {
    return { ok: false, reason: "Invalid maxKeys configuration" };
  }

  let candidate: unknown;
  if (typeof raw === "string") {
    if (
      raw.length > maxPayloadBytes ||
      utf8Encoder.encode(raw).byteLength > maxPayloadBytes
    ) {
      return { ok: false, reason: "Payload exceeds maxPayloadBytes" };
    }
    try {
      candidate = JSON.parse(raw);
    } catch {
      return { ok: false, reason: "Payload is not valid JSON" };
    }
  } else if (isPlainRecord(raw)) {
    candidate = raw;
  } else {
    return { ok: false, reason: "Payload must be a JSON object" };
  }

  if (!isPlainRecord(candidate)) {
    return { ok: false, reason: "Payload must be a JSON object" };
  }

  const budget: TraversalBudget = {
    bytes: 0,
    keys: 0,
    maxBytes: maxPayloadBytes,
    maxKeys,
    maxStringLength,
  };
  const validated = cloneAndValidateValue(candidate, 0, budget, new Set());
  if (!validated.ok) {
    return validated;
  }
  if (!isPlainRecord(validated.value)) {
    return { ok: false, reason: "Payload must be a JSON object" };
  }
  const clean = validated.value;

  const sessionId = clean.sessionId;
  if (
    typeof sessionId !== "string" ||
    sessionId.length === 0 ||
    sessionId !== config.sessionId
  ) {
    return { ok: false, reason: "Session ID does not match active session" };
  }

  const callId = clean.callId;
  if (
    typeof callId !== "string" ||
    callId.length === 0 ||
    callId.trim().length === 0 ||
    callId.length > maxCallIdLength ||
    hasControlCharacter(callId)
  ) {
    return { ok: false, reason: "Invalid or out-of-bounds callId" };
  }

  const receiptVersion = clean.receiptVersion;
  if (
    typeof receiptVersion !== "number" ||
    !Number.isSafeInteger(receiptVersion) ||
    receiptVersion !== expectedReceiptVersion
  ) {
    return { ok: false, reason: "Unsupported receiptVersion" };
  }

  const kind = clean.kind;
  if (
    typeof kind !== "string" ||
    kind.length === 0 ||
    kind.trim().length === 0 ||
    kind.length > maxCallIdLength ||
    hasControlCharacter(kind)
  ) {
    return { ok: false, reason: "Invalid or missing message kind" };
  }
  if (
    config.allowedKinds !== undefined &&
    !config.allowedKinds.includes(kind)
  ) {
    return { ok: false, reason: "Message kind is not allowed" };
  }
  if (config.validatePayload !== undefined) {
    let valid = false;
    try {
      valid = config.validatePayload(kind, clean.payload);
    } catch {
      return { ok: false, reason: "Payload validation failed" };
    }
    if (!valid) {
      return { ok: false, reason: "Payload does not match expected schema" };
    }
  }

  const message: HostBridgeMessage = {
    ...clean,
    sessionId,
    callId,
    receiptVersion,
    kind,
  };
  return { ok: true, message };
}

function reportHandlerError(
  error: unknown,
  message: HostBridgeMessage,
  origin: string,
  event: Event,
  config: HostBridgeConfig,
): void {
  const info: HostBridgeErrorInfo = {
    callId: message.callId,
    kind: message.kind,
    origin,
  };
  if (config.onError) {
    try {
      config.onError(error, info);
    } catch {
      /* Error observer must not break the message listener. */
    }
    return;
  }
  const errorName = error instanceof Error ? error.name : "HandlerError";
  if (
    event instanceof MessageEvent &&
    event.source !== null &&
    typeof event.source === "object" &&
    "postMessage" in event.source &&
    typeof event.source.postMessage === "function"
  ) {
    try {
      event.source.postMessage(
        {
          sessionId: message.sessionId,
          callId: message.callId,
          receiptVersion: message.receiptVersion,
          kind: "error",
          ok: false,
          error: errorName,
        },
        { targetOrigin: origin },
      );
      return;
    } catch {
      /* Fall back to sanitized diagnostic log. */
    }
  }
  console.error("[wasmoffice/host-bridge] handler failed", info, errorName);
}

/**
 * Creates a transport-envelope bridge that validates incoming `message` events
 * before invoking `handler`. Pin `allowedKinds` and `validatePayload` on
 * `config` to enforce application-level command schemas.
 */
export function createHostBridge(
  config: HostBridgeConfig,
  handler: HostBridgeHandler,
): HostBridge {
  let disposed = config.signal?.aborted ?? false;
  const target: EventTarget =
    config.target ?? (typeof window !== "undefined" ? window : globalThis);

  const onMessage = (event: Event): void => {
    if (disposed) return;
    if (
      typeof event !== "object" ||
      event === null ||
      !("origin" in event) ||
      !("data" in event) ||
      typeof event.origin !== "string"
    ) {
      return;
    }
    const result = validateHostMessage(event.origin, event.data, config);
    if (!result.ok) {
      config.onRejected?.(result.reason, event.origin);
      return;
    }
    const { message } = result;
    const origin = event.origin;
    try {
      const maybePromise =
        event instanceof MessageEvent
          ? handler(message, event)
          : handler(message);
      if (
        maybePromise !== null &&
        typeof maybePromise === "object" &&
        "then" in maybePromise &&
        typeof maybePromise.then === "function"
      ) {
        void Promise.resolve(maybePromise).catch((error: unknown) => {
          reportHandlerError(error, message, origin, event, config);
        });
      }
    } catch (error: unknown) {
      reportHandlerError(error, message, origin, event, config);
    }
  };

  const dispose = (): void => {
    if (disposed) return;
    disposed = true;
    target.removeEventListener("message", onMessage);
    config.signal?.removeEventListener("abort", dispose);
  };

  if (!disposed) {
    target.addEventListener("message", onMessage);
    config.signal?.addEventListener("abort", dispose, { once: true });
  }

  return {
    get disposed() {
      return disposed;
    },
    dispose,
  };
}

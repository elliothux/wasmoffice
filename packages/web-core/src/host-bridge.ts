export const DEFAULT_HOST_BRIDGE_MAX_PAYLOAD_BYTES = 1_048_576;
const DEFAULT_MAX_CALL_ID_LENGTH = 128;
const MAX_PAYLOAD_DEPTH = 64;

const utf8Encoder = new TextEncoder();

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

export interface HostBridgeConfig {
  readonly allowedOrigins: readonly string[];
  readonly sessionId: string;
  readonly receiptVersion?: number | undefined;
  readonly maxPayloadBytes?: number | undefined;
  readonly maxCallIdLength?: number | undefined;
  readonly target?: EventTarget | undefined;
  readonly signal?: AbortSignal | undefined;
  readonly onRejected?: ((reason: string, origin: string) => void) | undefined;
}

export interface HostBridgeMessage {
  readonly sessionId: string;
  readonly callId: string;
  readonly receiptVersion: number;
  readonly kind?: string;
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

function findUnsafeContent(root: unknown): string | null {
  const stack: { value: unknown; depth: number }[] = [
    { value: root, depth: 0 },
  ];
  while (stack.length > 0) {
    const current = stack.pop();
    if (!current) continue;
    const { value, depth } = current;
    if (depth > MAX_PAYLOAD_DEPTH) {
      return "Payload exceeds maximum nesting depth";
    }
    if (typeof value === "string") {
      if (hasUnsafeString(value)) {
        return "Payload contains disallowed filesystem path or script content";
      }
      continue;
    }
    if (Array.isArray(value)) {
      for (let i = value.length - 1; i >= 0; i--) {
        stack.push({ value: value[i], depth: depth + 1 });
      }
      continue;
    }
    if (typeof value === "object" && value !== null) {
      if (!isPlainRecord(value)) {
        return "Payload contains unsupported object value";
      }
      for (const [key, entry] of Object.entries(value)) {
        if (hasUnsafeString(key)) {
          return "Payload contains disallowed filesystem path or script content";
        }
        stack.push({ value: entry, depth: depth + 1 });
      }
    }
  }
  return null;
}

function isAllowedOrigin(
  origin: string,
  allowedOrigins: readonly string[],
): boolean {
  if (typeof origin !== "string" || origin.length === 0 || origin === "*") {
    return false;
  }
  return allowedOrigins.some(
    (allowed) =>
      typeof allowed === "string" &&
      allowed.length > 0 &&
      allowed !== "*" &&
      allowed === origin,
  );
}

function hasControlCharacter(value: string): boolean {
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code <= 0x1f || code === 0x7f) return true;
  }
  return false;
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

  let parsed: unknown;
  if (typeof raw === "string") {
    if (utf8Encoder.encode(raw).byteLength > maxPayloadBytes) {
      return { ok: false, reason: "Payload exceeds maxPayloadBytes" };
    }
    try {
      parsed = JSON.parse(raw);
    } catch {
      return { ok: false, reason: "Payload is not valid JSON" };
    }
  } else if (isPlainRecord(raw)) {
    let serialized: string;
    try {
      serialized = JSON.stringify(raw);
    } catch {
      return { ok: false, reason: "Payload is not JSON-serializable" };
    }
    if (utf8Encoder.encode(serialized).byteLength > maxPayloadBytes) {
      return { ok: false, reason: "Payload exceeds maxPayloadBytes" };
    }
    parsed = raw;
  } else {
    return { ok: false, reason: "Payload must be a JSON object" };
  }

  if (!isPlainRecord(parsed)) {
    return { ok: false, reason: "Payload must be a JSON object" };
  }

  const sessionId = parsed.sessionId;
  if (
    typeof sessionId !== "string" ||
    sessionId.length === 0 ||
    sessionId !== config.sessionId
  ) {
    return { ok: false, reason: "Session ID does not match active session" };
  }

  const callId = parsed.callId;
  if (
    typeof callId !== "string" ||
    callId.length === 0 ||
    callId.trim().length === 0 ||
    callId.length > maxCallIdLength ||
    hasControlCharacter(callId)
  ) {
    return { ok: false, reason: "Invalid or out-of-bounds callId" };
  }

  const receiptVersion = parsed.receiptVersion;
  if (
    typeof receiptVersion !== "number" ||
    !Number.isSafeInteger(receiptVersion) ||
    receiptVersion !== expectedReceiptVersion
  ) {
    return { ok: false, reason: "Unsupported receiptVersion" };
  }

  const unsafeReason = findUnsafeContent(parsed);
  if (unsafeReason !== null) {
    return { ok: false, reason: unsafeReason };
  }

  return {
    ok: true,
    message: {
      ...parsed,
      sessionId,
      callId,
      receiptVersion,
    },
  };
}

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
    try {
      const maybePromise =
        event instanceof MessageEvent
          ? handler(result.message, event)
          : handler(result.message);
      if (
        maybePromise !== null &&
        typeof maybePromise === "object" &&
        "then" in maybePromise &&
        typeof maybePromise.then === "function"
      ) {
        void Promise.resolve(maybePromise).catch(() => {});
      }
    } catch {
      // Host handler errors must not break the message listener.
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

/**
 * Strictly typed runtime adapters over globalThis so @wasmoffice/collaboration
 * stays zero-DOM, zero-React, and zero-Node-only under lib: ["ES2024"].
 */

export interface AbortSignalLike {
  readonly aborted: boolean;
  readonly reason?: unknown;
  addEventListener(
    type: "abort",
    listener: () => void,
    options?: { once?: boolean },
  ): void;
  removeEventListener(type: "abort", listener: () => void): void;
}

export interface TimerHandle {
  readonly id: unknown;
}

export interface WebSocketCloseEventLike {
  readonly code: number;
  readonly reason: string;
  readonly wasClean?: boolean;
}

export interface WebSocketMessageEventLike {
  readonly data: unknown;
}

export interface RuntimeWebSocket {
  binaryType: "blob" | "arraybuffer";
  readonly readyState: number;
  readonly bufferedAmount: number;
  onopen: ((event: unknown) => void) | null;
  onmessage: ((event: WebSocketMessageEventLike) => void) | null;
  onerror: ((event: unknown) => void) | null;
  onclose: ((event: WebSocketCloseEventLike) => void) | null;
  send(data: Uint8Array | ArrayBuffer | string): void;
  close(code?: number, reason?: string): void;
}

interface RuntimeWebSocketConstructor {
  new (url: string, protocols?: string | string[]): RuntimeWebSocket;
  readonly CONNECTING: number;
  readonly OPEN: number;
  readonly CLOSING: number;
  readonly CLOSED: number;
}

interface RuntimeTextEncoder {
  encode(input: string): Uint8Array;
}

interface RuntimeTextDecoder {
  decode(input: Uint8Array): string;
}

interface RuntimeCrypto {
  randomUUID?: () => string;
  getRandomValues?: <T extends ArrayBufferView>(array: T) => T;
}

interface RuntimePerformance {
  now(): number;
}

declare const WebSocket: RuntimeWebSocketConstructor | undefined;
declare const TextEncoder: (new () => RuntimeTextEncoder) | undefined;
declare const TextDecoder:
  | (new (label?: string, options?: { fatal?: boolean }) => RuntimeTextDecoder)
  | undefined;
declare const crypto: RuntimeCrypto | undefined;
declare const performance: RuntimePerformance | undefined;
declare const setTimeout:
  ((callback: () => void, delayMs: number) => unknown) | undefined;
declare const clearTimeout: ((id: unknown) => void) | undefined;

let cachedEncoder: RuntimeTextEncoder | null = null;
let cachedFatalDecoder: RuntimeTextDecoder | null = null;

function utf8EncodeFallback(input: string): Uint8Array {
  const bytes: number[] = [];
  for (let i = 0; i < input.length; i += 1) {
    let code = input.charCodeAt(i);
    if (code < 0x80) {
      bytes.push(code);
    } else if (code < 0x800) {
      bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < input.length) {
      const next = input.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        code = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00);
        i += 1;
        bytes.push(
          0xf0 | (code >> 18),
          0x80 | ((code >> 12) & 0x3f),
          0x80 | ((code >> 6) & 0x3f),
          0x80 | (code & 0x3f),
        );
      } else {
        throw new RangeError("Invalid UTF-16 surrogate pair");
      }
    } else if (code >= 0xd800 && code <= 0xdfff) {
      throw new RangeError("Invalid lone UTF-16 surrogate");
    } else {
      bytes.push(
        0xe0 | (code >> 12),
        0x80 | ((code >> 6) & 0x3f),
        0x80 | (code & 0x3f),
      );
    }
  }
  return Uint8Array.from(bytes);
}

function utf8DecodeFallbackFatal(bytes: Uint8Array): string {
  let out = "";
  let i = 0;
  while (i < bytes.length) {
    const b0 = bytes[i];
    if (b0 === undefined) {
      break;
    }
    if (b0 < 0x80) {
      out += String.fromCharCode(b0);
      i += 1;
      continue;
    }
    if ((b0 & 0xe0) === 0xc0) {
      const b1 = bytes[i + 1];
      if (b1 === undefined || (b1 & 0xc0) !== 0x80) {
        throw new RangeError("Invalid UTF-8 2-byte sequence");
      }
      const cp = ((b0 & 0x1f) << 6) | (b1 & 0x3f);
      if (cp < 0x80) {
        throw new RangeError("Overlong UTF-8 sequence");
      }
      out += String.fromCharCode(cp);
      i += 2;
      continue;
    }
    if ((b0 & 0xf0) === 0xe0) {
      const b1 = bytes[i + 1];
      const b2 = bytes[i + 2];
      if (
        b1 === undefined ||
        b2 === undefined ||
        (b1 & 0xc0) !== 0x80 ||
        (b2 & 0xc0) !== 0x80
      ) {
        throw new RangeError("Invalid UTF-8 3-byte sequence");
      }
      const cp = ((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f);
      if (cp < 0x800 || (cp >= 0xd800 && cp <= 0xdfff)) {
        throw new RangeError("Invalid UTF-8 code point");
      }
      out += String.fromCharCode(cp);
      i += 3;
      continue;
    }
    if ((b0 & 0xf8) === 0xf0) {
      const b1 = bytes[i + 1];
      const b2 = bytes[i + 2];
      const b3 = bytes[i + 3];
      if (
        b1 === undefined ||
        b2 === undefined ||
        b3 === undefined ||
        (b1 & 0xc0) !== 0x80 ||
        (b2 & 0xc0) !== 0x80 ||
        (b3 & 0xc0) !== 0x80
      ) {
        throw new RangeError("Invalid UTF-8 4-byte sequence");
      }
      const cp =
        ((b0 & 0x07) << 18) |
        ((b1 & 0x3f) << 12) |
        ((b2 & 0x3f) << 6) |
        (b3 & 0x3f);
      if (cp < 0x10000 || cp > 0x10ffff) {
        throw new RangeError("Out-of-range UTF-8 code point");
      }
      const adj = cp - 0x10000;
      out += String.fromCharCode(0xd800 + (adj >> 10), 0xdc00 + (adj & 0x3ff));
      i += 4;
      continue;
    }
    throw new RangeError("Invalid UTF-8 lead byte");
  }
  return out;
}

export function encodeUtf8(input: string): Uint8Array {
  if (typeof TextEncoder !== "undefined") {
    if (cachedEncoder === null) {
      cachedEncoder = new TextEncoder();
    }
    return cachedEncoder.encode(input);
  }
  return utf8EncodeFallback(input);
}

export function decodeUtf8Fatal(bytes: Uint8Array): string {
  if (typeof TextDecoder !== "undefined") {
    if (cachedFatalDecoder === null) {
      cachedFatalDecoder = new TextDecoder("utf-8", { fatal: true });
    }
    return cachedFatalDecoder.decode(bytes);
  }
  return utf8DecodeFallbackFatal(bytes);
}

export function monotonicNow(): number {
  if (typeof performance !== "undefined") {
    return performance.now();
  }
  return Date.now();
}

export function scheduleTimeout(
  callback: () => void,
  delayMs: number,
): TimerHandle {
  if (typeof setTimeout === "undefined") {
    throw new Error("Global setTimeout is unavailable in this runtime");
  }
  return { id: setTimeout(callback, Math.max(0, delayMs)) };
}

export function cancelTimeout(handle: TimerHandle | null): void {
  if (handle === null) {
    return;
  }
  if (typeof clearTimeout !== "undefined") {
    clearTimeout(handle.id);
  }
}

let fallbackCounter = 0;

export function createRandomId(prefix = "id"): string {
  if (typeof crypto !== "undefined" && crypto.randomUUID !== undefined) {
    return `${prefix}-${crypto.randomUUID()}`;
  }
  if (typeof crypto !== "undefined" && crypto.getRandomValues !== undefined) {
    const buf = new Uint8Array(12);
    crypto.getRandomValues(buf);
    let hex = "";
    for (let i = 0; i < buf.length; i += 1) {
      hex += (buf[i] ?? 0).toString(16).padStart(2, "0");
    }
    return `${prefix}-${hex}`;
  }
  fallbackCounter += 1;
  const rand = Math.floor(Math.random() * 0xffffffff)
    .toString(16)
    .padStart(8, "0");
  return `${prefix}-${Date.now().toString(16)}-${fallbackCounter.toString(16)}-${rand}`;
}

export function createWebSocketClient(
  url: string,
  protocols?: readonly string[],
): RuntimeWebSocket {
  if (typeof WebSocket === "undefined") {
    throw new Error(
      "globalThis.WebSocket is unavailable; pass a custom provider instead",
    );
  }
  return protocols !== undefined && protocols.length > 0
    ? new WebSocket(url, [...protocols])
    : new WebSocket(url);
}

export const WS_OPEN_STATE = 1;
export const WS_CONNECTING_STATE = 0;

export function toAbortError(signal: AbortSignalLike): Error {
  const reason = signal.reason;
  if (reason instanceof Error) {
    return reason;
  }
  const err = new Error(
    typeof reason === "string" && reason.length > 0
      ? reason
      : "Operation aborted",
  );
  err.name = "AbortError";
  return err;
}

export function throwIfAborted(signal: AbortSignalLike | undefined): void {
  if (signal !== undefined && signal.aborted) {
    throw toAbortError(signal);
  }
}

export function raceWithAbort<T>(
  promise: Promise<T>,
  signal: AbortSignalLike | undefined,
): Promise<T> {
  if (signal === undefined) {
    return promise;
  }
  if (signal.aborted) {
    return Promise.reject(toAbortError(signal));
  }
  return new Promise<T>((resolve, reject) => {
    const onAbort = (): void => {
      reject(toAbortError(signal));
    };
    signal.addEventListener("abort", onAbort, { once: true });
    promise.then(
      (value) => {
        signal.removeEventListener("abort", onAbort);
        resolve(value);
      },
      (error: unknown) => {
        signal.removeEventListener("abort", onAbort);
        reject(error);
      },
    );
  });
}

export function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

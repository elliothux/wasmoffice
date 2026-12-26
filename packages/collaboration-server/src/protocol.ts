import { createHash } from "node:crypto";

export const WOCB_MAGIC_0 = 0x57; // 'W'
export const WOCB_MAGIC_1 = 0x4f; // 'O'
export const WOCB_MAGIC_2 = 0x43; // 'C'
export const WOCB_MAGIC_3 = 0x42; // 'B'
export const WOCB_MAJOR_VERSION = 1;
export const WOCB_HEADER_SIZE = 16;

export const REQUIRED_FLAG_MASK = 0x00ff;
export const OPTIONAL_FLAG_MASK = 0xff00;
export const FLAG_HAS_EXTENSIONS = 0x0100;

export const DEFAULT_MAX_FRAME_BYTES = 1_048_576;
export const MAX_PRESENCE_FRAME_BYTES = 4_096;
export const DEFAULT_MAX_BATCH_STEPS = 256;
export const DEFAULT_MAX_PENDING_BATCHES = 128;
export const DEFAULT_MAX_PENDING_BYTES = 8 * 1024 * 1024;
export const DEFAULT_GAP_WAIT_MS = 10_000;

export const MessageType = {
  HELLO: 1,
  WELCOME: 2,
  SYNC: 3,
  TX: 4,
  ACK: 5,
  GAP: 6,
  REJECT: 7,
  PRESENCE: 8,
  CHUNK: 9,
} as const;

export type MessageTypeValue = (typeof MessageType)[keyof typeof MessageType];

export type CollaborationErrorCode =
  | "wrong-generation"
  | "missing-dependency"
  | "forbidden"
  | "limit-exceeded"
  | "conflict"
  | "storage-unavailable"
  | "unsupported";

export interface CollaborationErrorOptions {
  retryable?: boolean;
  txId?: string;
  target?: string;
  recovery?: string;
  cause?: unknown;
}

export class CollaborationError extends Error {
  readonly code: CollaborationErrorCode;
  readonly retryable: boolean;
  readonly txId: string | undefined;
  readonly target: string | undefined;
  readonly recovery: string | undefined;

  constructor(
    code: CollaborationErrorCode,
    message: string,
    options: CollaborationErrorOptions = {},
  ) {
    super(
      message,
      options.cause !== undefined ? { cause: options.cause } : undefined,
    );
    this.name = "CollaborationError";
    this.code = code;
    this.retryable =
      options.retryable ??
      (code === "storage-unavailable" || code === "missing-dependency");
    this.txId = options.txId;
    this.target = options.target;
    this.recovery = options.recovery;
  }
}

export function isCollaborationError(
  error: unknown,
): error is CollaborationError {
  return error instanceof CollaborationError;
}

export type JsonPrimitive = string | number | boolean | null;
export type JsonValue = JsonPrimitive | JsonObject | JsonArray;
export interface JsonObject {
  readonly [key: string]: JsonValue;
}
export type JsonArray = readonly JsonValue[];

export interface FrameExtension {
  readonly tag: number;
  readonly data: Uint8Array;
}

export interface EncodeFrameInput {
  readonly msgType: MessageTypeValue;
  readonly flags?: number;
  readonly metadata: JsonObject;
  readonly extensions?: readonly FrameExtension[];
  readonly body?: Uint8Array;
  readonly maxFrameBytes?: number;
}

export interface DecodedFrame {
  readonly version: number;
  readonly msgType: MessageTypeValue;
  readonly flags: number;
  readonly metadata: JsonObject;
  readonly extensions: readonly FrameExtension[];
  readonly body: Uint8Array;
}

export interface DecodeFrameOptions {
  readonly maxFrameBytes?: number;
  readonly knownRequiredFlags?: number;
}

const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder("utf-8", { fatal: true });
const canonicalDecimalPattern = /^(?:0|[1-9][0-9]*)$/;

export function isMessageType(value: number): value is MessageTypeValue {
  return (
    Number.isInteger(value) &&
    value >= MessageType.HELLO &&
    value <= MessageType.CHUNK
  );
}

export function formatBigIntDecimal(value: bigint): string {
  if (value < 0n) {
    throw new CollaborationError(
      "unsupported",
      "Unsigned 64-bit value must not be negative",
    );
  }
  return value.toString(10);
}

export function parseBigIntDecimal(value: unknown, fieldName: string): bigint {
  if (typeof value !== "string" || !canonicalDecimalPattern.test(value)) {
    throw new CollaborationError(
      "unsupported",
      `Expected canonical unsigned decimal string for ${fieldName}`,
    );
  }
  const parsed = BigInt(value);
  if (parsed > 0xffff_ffff_ffff_ffffn) {
    throw new CollaborationError(
      "limit-exceeded",
      `Field ${fieldName} exceeds unsigned 64-bit integer range`,
    );
  }
  return parsed;
}

export function computeSha256Hex(bytes: Uint8Array): string {
  return createHash("sha256").update(bytes).digest("hex");
}

function canonicalizeValue(value: JsonValue): JsonValue {
  if (value === null || typeof value !== "object") {
    if (typeof value === "number" && !Number.isFinite(value)) {
      throw new CollaborationError(
        "unsupported",
        "Non-finite number in frame metadata",
      );
    }
    return value;
  }
  if (Array.isArray(value)) {
    return value.map((item) => canonicalizeValue(item));
  }
  const record = value as JsonObject;
  const sorted: Record<string, JsonValue> = {};
  const keys = Object.keys(record).sort();
  for (const key of keys) {
    const entry = record[key];
    if (entry !== undefined) {
      sorted[key] = canonicalizeValue(entry);
    }
  }
  return sorted;
}

export function canonicalizeJsonString(value: JsonObject): string {
  return JSON.stringify(canonicalizeValue(value));
}

function isPlainJsonObject(value: unknown): value is JsonObject {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function frameLimitForType(
  msgType: MessageTypeValue,
  maxFrameBytes: number,
): number {
  if (msgType === MessageType.PRESENCE) {
    return Math.min(maxFrameBytes, MAX_PRESENCE_FRAME_BYTES);
  }
  return maxFrameBytes;
}

export function encodeFrame(input: EncodeFrameInput): Uint8Array {
  if (!isMessageType(input.msgType)) {
    throw new CollaborationError(
      "unsupported",
      `Invalid message type: ${String(input.msgType)}`,
    );
  }

  const maxFrameBytes = input.maxFrameBytes ?? DEFAULT_MAX_FRAME_BYTES;
  const limit = frameLimitForType(input.msgType, maxFrameBytes);
  const extensions = input.extensions ?? [];
  const hasExtensions =
    extensions.length > 0 || ((input.flags ?? 0) & FLAG_HAS_EXTENSIONS) !== 0;

  let flags = input.flags ?? 0;
  if (!Number.isInteger(flags) || flags < 0 || flags > 0xffff) {
    throw new CollaborationError(
      "unsupported",
      `Invalid frame flags: ${String(flags)}`,
    );
  }
  if (hasExtensions) {
    flags |= FLAG_HAS_EXTENSIONS;
  }

  const metaBytes = textEncoder.encode(canonicalizeJsonString(input.metadata));
  const body = input.body ?? new Uint8Array(0);

  let headerPayload: Uint8Array;
  if (!hasExtensions) {
    headerPayload = metaBytes;
  } else {
    if (extensions.length > 0xffff) {
      throw new CollaborationError(
        "limit-exceeded",
        "Too many frame extensions",
      );
    }
    let extBytesLength = 0;
    for (const ext of extensions) {
      if (!Number.isInteger(ext.tag) || ext.tag < 0 || ext.tag > 0xffff) {
        throw new CollaborationError(
          "unsupported",
          `Invalid extension tag: ${String(ext.tag)}`,
        );
      }
      extBytesLength += 6 + ext.data.byteLength;
      if (extBytesLength > maxFrameBytes) {
        throw new CollaborationError(
          "limit-exceeded",
          "Frame extensions exceed maximum size",
        );
      }
    }
    const headerLen = 4 + metaBytes.byteLength + 2 + extBytesLength;
    headerPayload = new Uint8Array(headerLen);
    const hv = new DataView(
      headerPayload.buffer,
      headerPayload.byteOffset,
      headerPayload.byteLength,
    );
    let offset = 0;
    hv.setUint32(offset, metaBytes.byteLength, true);
    offset += 4;
    headerPayload.set(metaBytes, offset);
    offset += metaBytes.byteLength;
    hv.setUint16(offset, extensions.length, true);
    offset += 2;
    for (const ext of extensions) {
      hv.setUint16(offset, ext.tag, true);
      offset += 2;
      hv.setUint32(offset, ext.data.byteLength, true);
      offset += 4;
      headerPayload.set(ext.data, offset);
      offset += ext.data.byteLength;
    }
  }

  const totalBytes =
    WOCB_HEADER_SIZE + headerPayload.byteLength + body.byteLength;
  if (totalBytes > limit) {
    throw new CollaborationError(
      "limit-exceeded",
      `Frame size ${totalBytes} exceeds limit ${limit}`,
    );
  }
  if (headerPayload.byteLength > 0xffff_ffff || body.byteLength > 0xffff_ffff) {
    throw new CollaborationError(
      "limit-exceeded",
      "Frame header or body exceeds uint32 range",
    );
  }

  const frame = new Uint8Array(totalBytes);
  const view = new DataView(frame.buffer, frame.byteOffset, frame.byteLength);
  frame[0] = WOCB_MAGIC_0;
  frame[1] = WOCB_MAGIC_1;
  frame[2] = WOCB_MAGIC_2;
  frame[3] = WOCB_MAGIC_3;
  frame[4] = WOCB_MAJOR_VERSION;
  frame[5] = input.msgType;
  view.setUint16(6, flags, true);
  view.setUint32(8, headerPayload.byteLength, true);
  view.setUint32(12, body.byteLength, true);
  frame.set(headerPayload, WOCB_HEADER_SIZE);
  frame.set(body, WOCB_HEADER_SIZE + headerPayload.byteLength);
  return frame;
}

export function decodeFrame(
  bytes: Uint8Array,
  options: DecodeFrameOptions = {},
): DecodedFrame {
  const maxFrameBytes = options.maxFrameBytes ?? DEFAULT_MAX_FRAME_BYTES;
  const knownRequiredFlags = options.knownRequiredFlags ?? 0;

  if (bytes.byteLength < WOCB_HEADER_SIZE) {
    throw new CollaborationError(
      "unsupported",
      "Frame is truncated before 16-byte header",
    );
  }
  if (bytes.byteLength > maxFrameBytes) {
    throw new CollaborationError(
      "limit-exceeded",
      `Frame size ${bytes.byteLength} exceeds maxFrameBytes ${maxFrameBytes}`,
    );
  }
  if (
    bytes[0] !== WOCB_MAGIC_0 ||
    bytes[1] !== WOCB_MAGIC_1 ||
    bytes[2] !== WOCB_MAGIC_2 ||
    bytes[3] !== WOCB_MAGIC_3
  ) {
    throw new CollaborationError("unsupported", "Invalid WOCB frame magic");
  }

  const version = bytes[4];
  if (version !== WOCB_MAJOR_VERSION) {
    throw new CollaborationError(
      "unsupported",
      `Unsupported WOCB major version: ${String(version)}`,
    );
  }

  const rawMsgType = bytes[5];
  if (rawMsgType === undefined || !isMessageType(rawMsgType)) {
    throw new CollaborationError(
      "unsupported",
      `Unknown WOCB message type: ${String(rawMsgType)}`,
    );
  }

  const limit = frameLimitForType(rawMsgType, maxFrameBytes);
  if (bytes.byteLength > limit) {
    throw new CollaborationError(
      "limit-exceeded",
      `Frame size ${bytes.byteLength} exceeds limit ${limit} for message type ${rawMsgType}`,
    );
  }

  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const flags = view.getUint16(6, true);
  const requiredFlags = flags & REQUIRED_FLAG_MASK;
  const unknownRequired = requiredFlags & ~knownRequiredFlags;
  if (unknownRequired !== 0) {
    throw new CollaborationError(
      "unsupported",
      `Unknown required frame flag bits: 0x${unknownRequired.toString(16)}`,
    );
  }

  const headerLen = view.getUint32(8, true);
  const bodyLen = view.getUint32(12, true);
  // Compute remaining bytes without uint32 overflow.
  const remainingAfterHeader = bytes.byteLength - WOCB_HEADER_SIZE;
  if (headerLen > remainingAfterHeader) {
    throw new CollaborationError(
      "unsupported",
      "Frame headerLen exceeds available bytes",
    );
  }
  if (bodyLen !== remainingAfterHeader - headerLen) {
    throw new CollaborationError(
      "unsupported",
      "Frame total length does not equal 16 + headerLen + bodyLen",
    );
  }

  const headerStart = WOCB_HEADER_SIZE;
  const headerEnd = headerStart + headerLen;
  const hasExtensions = (flags & FLAG_HAS_EXTENSIONS) !== 0;

  let metaBytes: Uint8Array;
  const extensions: FrameExtension[] = [];

  if (!hasExtensions) {
    metaBytes = bytes.subarray(headerStart, headerEnd);
  } else {
    let offset = headerStart;
    if (headerEnd - offset < 4) {
      throw new CollaborationError(
        "unsupported",
        "Truncated metadata length in extended header",
      );
    }
    const metaJsonLen = view.getUint32(offset, true);
    offset += 4;
    if (metaJsonLen > headerEnd - offset) {
      throw new CollaborationError(
        "unsupported",
        "Extended header metaJsonLen out of bounds",
      );
    }
    metaBytes = bytes.subarray(offset, offset + metaJsonLen);
    offset += metaJsonLen;

    if (headerEnd - offset < 2) {
      throw new CollaborationError(
        "unsupported",
        "Truncated extension count in extended header",
      );
    }
    const extCount = view.getUint16(offset, true);
    offset += 2;
    for (let i = 0; i < extCount; i += 1) {
      if (headerEnd - offset < 6) {
        throw new CollaborationError(
          "unsupported",
          "Truncated extension TLV header",
        );
      }
      const tag = view.getUint16(offset, true);
      const len = view.getUint32(offset + 2, true);
      offset += 6;
      if (len > headerEnd - offset) {
        throw new CollaborationError(
          "unsupported",
          "Extension TLV length exceeds header bounds",
        );
      }
      extensions.push({
        tag,
        data: bytes.slice(offset, offset + len),
      });
      offset += len;
    }
    if (offset !== headerEnd) {
      throw new CollaborationError(
        "unsupported",
        "Trailing bytes inside extended header",
      );
    }
  }

  let metadataText: string;
  try {
    metadataText = textDecoder.decode(metaBytes);
  } catch (cause) {
    throw new CollaborationError(
      "unsupported",
      "Frame metadata is not valid UTF-8",
      { cause },
    );
  }

  let parsedMeta: unknown;
  try {
    parsedMeta = JSON.parse(metadataText);
  } catch (cause) {
    throw new CollaborationError(
      "unsupported",
      "Frame metadata is not valid JSON",
      { cause },
    );
  }
  if (!isPlainJsonObject(parsedMeta)) {
    throw new CollaborationError(
      "unsupported",
      "Frame metadata must be a JSON object",
    );
  }

  const body = bytes.slice(headerEnd, headerEnd + bodyLen);
  return {
    version,
    msgType: rawMsgType,
    flags,
    metadata: parsedMeta,
    extensions,
    body,
  };
}

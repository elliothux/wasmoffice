import { sha256Hex } from "./digest.js";
import { decodeUtf8Fatal, encodeUtf8, isRecord } from "./runtime.js";
import {
  DEFAULT_COLLABORATION_BUDGET,
  type CollaborationErrorCode,
} from "./types.js";

export const WOCB_MAGIC_0 = 0x57; // 'W'
export const WOCB_MAGIC_1 = 0x4f; // 'O'
export const WOCB_MAGIC_2 = 0x43; // 'C'
export const WOCB_MAGIC_3 = 0x42; // 'B'
export const WOCB_MAJOR_VERSION = 1;
export const WOCB_HEADER_SIZE = 16;

export const REQUIRED_FLAGS_MASK = 0x00ff;
export const OPTIONAL_FLAGS_MASK = 0xff00;
export const KNOWN_REQUIRED_FLAGS = 0x0000;
export const FLAG_HAS_EXTENSIONS = 0x0100;

export const MAX_U16 = 0xffff;
export const MAX_U32 = 0xffff_ffff;
export const MAX_U64 = 18_446_744_073_709_551_615n;

export const MessageType = Object.freeze({
  HELLO: 1,
  WELCOME: 2,
  SYNC: 3,
  TX: 4,
  ACK: 5,
  GAP: 6,
  REJECT: 7,
  PRESENCE: 8,
  CHUNK: 9,
} as const);

export type MessageTypeCode = (typeof MessageType)[keyof typeof MessageType];

const VALID_ERROR_CODES = new Set<CollaborationErrorCode>([
  "wrong-generation",
  "missing-dependency",
  "forbidden",
  "limit-exceeded",
  "conflict",
  "storage-unavailable",
  "unsupported",
]);

export function isCollaborationErrorCode(
  value: unknown,
): value is CollaborationErrorCode {
  return (
    typeof value === "string" &&
    VALID_ERROR_CODES.has(value as CollaborationErrorCode)
  );
}

export function isValidMessageType(value: number): value is MessageTypeCode {
  return (
    Number.isInteger(value) &&
    value >= MessageType.HELLO &&
    value <= MessageType.CHUNK
  );
}

export class CollaborationError extends Error {
  readonly code: CollaborationErrorCode;
  readonly retryable: boolean;
  readonly txId?: string | undefined;
  readonly detail?: string | undefined;

  constructor(
    code: CollaborationErrorCode,
    message: string,
    options?: {
      readonly retryable?: boolean | undefined;
      readonly txId?: string | undefined;
      readonly detail?: string | undefined;
      readonly cause?: unknown;
    },
  ) {
    super(
      message,
      options?.cause !== undefined ? { cause: options.cause } : undefined,
    );
    this.name = "CollaborationError";
    this.code = code;
    this.retryable =
      options?.retryable ??
      (code === "storage-unavailable" || code === "missing-dependency");
    this.txId = options?.txId;
    this.detail = options?.detail;
  }
}

export function isCollaborationError(
  value: unknown,
): value is CollaborationError {
  return value instanceof CollaborationError;
}

export interface FrameExtension {
  readonly tag: number;
  readonly data: Uint8Array;
}

export type CanonicalJsonValue =
  | string
  | number
  | boolean
  | null
  | readonly CanonicalJsonValue[]
  | { readonly [key: string]: CanonicalJsonValue | undefined };

export type FrameMetadata = {
  readonly [key: string]: CanonicalJsonValue | undefined;
};

export interface EncodeFrameInput {
  readonly msgType: MessageTypeCode;
  readonly metadata: FrameMetadata;
  readonly body?: Uint8Array | undefined;
  readonly flags?: number | undefined;
  readonly extensions?: readonly FrameExtension[] | undefined;
}

export interface DecodedFrame {
  readonly majorVersion: number;
  readonly msgType: MessageTypeCode;
  readonly flags: number;
  readonly metadata: Record<string, unknown>;
  readonly body: Uint8Array;
  readonly extensions: readonly FrameExtension[];
  readonly totalBytes: number;
}

export interface FrameCodecOptions {
  readonly maxFrameBytes?: number | undefined;
  readonly maxPresenceBytes?: number | undefined;
  readonly knownRequiredFlags?: number | undefined;
}

const CANONICAL_U64_PATTERN = /^(?:0|[1-9][0-9]*)$/;

export function formatSeq(value: bigint): string {
  if (value < 0n || value > MAX_U64) {
    throw new CollaborationError(
      "limit-exceeded",
      `Sequence value out of u64 range: ${value}`,
    );
  }
  return value.toString(10);
}

export function parseSeq(value: unknown, field = "seq"): bigint {
  if (typeof value !== "string" || !CANONICAL_U64_PATTERN.test(value)) {
    throw new CollaborationError(
      "unsupported",
      `Field "${field}" must be a canonical unsigned decimal string`,
    );
  }
  const parsed = BigInt(value);
  if (parsed < 0n || parsed > MAX_U64) {
    throw new CollaborationError(
      "limit-exceeded",
      `Field "${field}" exceeds u64 range`,
    );
  }
  return parsed;
}

function serializeCanonicalValue(value: CanonicalJsonValue): string {
  if (value === null) {
    return "null";
  }
  if (typeof value === "boolean") {
    return value ? "true" : "false";
  }
  if (typeof value === "string") {
    return JSON.stringify(value);
  }
  if (typeof value === "number") {
    if (!Number.isFinite(value)) {
      throw new CollaborationError(
        "unsupported",
        "Non-finite number in frame metadata",
      );
    }
    return Object.is(value, -0) ? "0" : JSON.stringify(value);
  }
  if (Array.isArray(value)) {
    let out = "[";
    for (let i = 0; i < value.length; i += 1) {
      if (i > 0) {
        out += ",";
      }
      const item = value[i];
      if (item === undefined) {
        throw new CollaborationError(
          "unsupported",
          "Undefined array element in frame metadata",
        );
      }
      out += serializeCanonicalValue(item);
    }
    out += "]";
    return out;
  }
  const keys = Object.keys(value).sort();
  let out = "{";
  let first = true;
  for (const key of keys) {
    const prop = (value as Record<string, CanonicalJsonValue | undefined>)[key];
    if (prop === undefined) {
      continue;
    }
    if (!first) {
      out += ",";
    }
    first = false;
    out += `${JSON.stringify(key)}:${serializeCanonicalValue(prop)}`;
  }
  out += "}";
  return out;
}

export function canonicalJsonStringify(metadata: FrameMetadata): string {
  return serializeCanonicalValue(metadata);
}

function resolveFrameBudget(
  msgType: MessageTypeCode,
  options?: FrameCodecOptions,
): number {
  const maxFrame =
    options?.maxFrameBytes ?? DEFAULT_COLLABORATION_BUDGET.maxFrameBytes;
  if (msgType === MessageType.PRESENCE) {
    const maxPresence =
      options?.maxPresenceBytes ??
      DEFAULT_COLLABORATION_BUDGET.maxPresenceBytes;
    return Math.min(maxFrame, maxPresence);
  }
  return maxFrame;
}

export function encodeFrame(
  input: EncodeFrameInput,
  options?: FrameCodecOptions,
): Uint8Array {
  if (!isValidMessageType(input.msgType)) {
    throw new CollaborationError(
      "unsupported",
      `Unknown message type: ${String(input.msgType)}`,
    );
  }

  const baseFlags = input.flags ?? 0;
  if (!Number.isInteger(baseFlags) || baseFlags < 0 || baseFlags > MAX_U16) {
    throw new CollaborationError(
      "unsupported",
      `Invalid frame flags: ${String(baseFlags)}`,
    );
  }
  const knownRequired = options?.knownRequiredFlags ?? KNOWN_REQUIRED_FLAGS;
  if ((baseFlags & REQUIRED_FLAGS_MASK & ~knownRequired) !== 0) {
    throw new CollaborationError(
      "unsupported",
      `Unknown required frame flag bits: 0x${(baseFlags & REQUIRED_FLAGS_MASK).toString(16)}`,
    );
  }

  const extensions = input.extensions ?? [];
  if (extensions.length > MAX_U16) {
    throw new CollaborationError(
      "limit-exceeded",
      "Too many TLV extensions in frame header",
    );
  }
  const hasExtensions =
    extensions.length > 0 || (baseFlags & FLAG_HAS_EXTENSIONS) !== 0;
  const flags = hasExtensions ? baseFlags | FLAG_HAS_EXTENSIONS : baseFlags;

  const metaJsonBytes = encodeUtf8(canonicalJsonStringify(input.metadata));
  const body = input.body ?? new Uint8Array(0);

  let headerLen: number;
  if (hasExtensions) {
    headerLen = 4 + metaJsonBytes.byteLength + 2;
    for (const ext of extensions) {
      if (!Number.isInteger(ext.tag) || ext.tag < 0 || ext.tag > MAX_U16) {
        throw new CollaborationError(
          "unsupported",
          `Invalid TLV tag: ${String(ext.tag)}`,
        );
      }
      if (ext.data.byteLength > MAX_U32) {
        throw new CollaborationError(
          "limit-exceeded",
          "TLV extension payload exceeds u32",
        );
      }
      headerLen += 6 + ext.data.byteLength;
    }
  } else {
    headerLen = metaJsonBytes.byteLength;
  }

  const bodyLen = body.byteLength;
  if (headerLen > MAX_U32 || bodyLen > MAX_U32) {
    throw new CollaborationError(
      "limit-exceeded",
      "Frame section exceeds u32 limit",
    );
  }

  const maxAllowed = resolveFrameBudget(input.msgType, options);
  const totalBytes = WOCB_HEADER_SIZE + headerLen + bodyLen;
  if (totalBytes > maxAllowed) {
    throw new CollaborationError(
      "limit-exceeded",
      `Encoded frame size ${totalBytes} exceeds limit ${maxAllowed}`,
    );
  }

  const out = new Uint8Array(totalBytes);
  const view = new DataView(out.buffer, out.byteOffset, out.byteLength);

  out[0] = WOCB_MAGIC_0;
  out[1] = WOCB_MAGIC_1;
  out[2] = WOCB_MAGIC_2;
  out[3] = WOCB_MAGIC_3;
  out[4] = WOCB_MAJOR_VERSION;
  out[5] = input.msgType;
  view.setUint16(6, flags, true);
  view.setUint32(8, headerLen, true);
  view.setUint32(12, bodyLen, true);

  let pos = WOCB_HEADER_SIZE;
  if (hasExtensions) {
    view.setUint32(pos, metaJsonBytes.byteLength, true);
    pos += 4;
    out.set(metaJsonBytes, pos);
    pos += metaJsonBytes.byteLength;
    view.setUint16(pos, extensions.length, true);
    pos += 2;
    for (const ext of extensions) {
      view.setUint16(pos, ext.tag, true);
      pos += 2;
      view.setUint32(pos, ext.data.byteLength, true);
      pos += 4;
      out.set(ext.data, pos);
      pos += ext.data.byteLength;
    }
  } else {
    out.set(metaJsonBytes, pos);
    pos += metaJsonBytes.byteLength;
  }

  if (bodyLen > 0) {
    out.set(body, pos);
  }
  return out;
}

function parseMetadataJson(bytes: Uint8Array): Record<string, unknown> {
  let text: string;
  try {
    text = decodeUtf8Fatal(bytes);
  } catch (error) {
    throw new CollaborationError(
      "unsupported",
      "Invalid UTF-8 in frame header metadata",
      {
        cause: error,
      },
    );
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch (error) {
    throw new CollaborationError(
      "unsupported",
      "Malformed JSON in frame header metadata",
      {
        cause: error,
      },
    );
  }
  if (!isRecord(parsed)) {
    throw new CollaborationError(
      "unsupported",
      "Frame header metadata must be a JSON object",
    );
  }
  return parsed;
}

export function decodeFrame(
  bytes: Uint8Array,
  options?: FrameCodecOptions,
): DecodedFrame {
  const totalBytes = bytes.byteLength;
  if (totalBytes < WOCB_HEADER_SIZE) {
    throw new CollaborationError(
      "unsupported",
      `Truncated WOCB frame: expected at least ${WOCB_HEADER_SIZE} bytes, got ${totalBytes}`,
    );
  }

  const maxFrame =
    options?.maxFrameBytes ?? DEFAULT_COLLABORATION_BUDGET.maxFrameBytes;
  if (totalBytes > maxFrame) {
    throw new CollaborationError(
      "limit-exceeded",
      `Frame size ${totalBytes} exceeds maxFrameBytes ${maxFrame}`,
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

  const majorVersion = bytes[4] ?? 0;
  if (majorVersion !== WOCB_MAJOR_VERSION) {
    throw new CollaborationError(
      "unsupported",
      `Unsupported WOCB major version: ${majorVersion}`,
    );
  }

  const msgTypeRaw = bytes[5] ?? 0;
  if (!isValidMessageType(msgTypeRaw)) {
    throw new CollaborationError(
      "unsupported",
      `Unknown WOCB message type: ${msgTypeRaw}`,
    );
  }
  const msgType = msgTypeRaw;

  const maxAllowed = resolveFrameBudget(msgType, options);
  if (totalBytes > maxAllowed) {
    throw new CollaborationError(
      "limit-exceeded",
      `Frame size ${totalBytes} exceeds limit ${maxAllowed} for message type ${msgType}`,
    );
  }

  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const flags = view.getUint16(6, true);
  const knownRequired = options?.knownRequiredFlags ?? KNOWN_REQUIRED_FLAGS;
  const unknownRequired = flags & REQUIRED_FLAGS_MASK & ~knownRequired;
  if (unknownRequired !== 0) {
    throw new CollaborationError(
      "unsupported",
      `Unknown required WOCB flag bits: 0x${unknownRequired.toString(16)}`,
    );
  }

  const headerLen = view.getUint32(8, true);
  const bodyLen = view.getUint32(12, true);
  const remaining = totalBytes - WOCB_HEADER_SIZE;
  if (headerLen > remaining || bodyLen !== remaining - headerLen) {
    throw new CollaborationError(
      "unsupported",
      `WOCB frame length mismatch: headerLen=${headerLen}, bodyLen=${bodyLen}, remaining=${remaining}`,
    );
  }

  const headerStart = WOCB_HEADER_SIZE;
  const headerEnd = headerStart + headerLen;
  const hasExtensions = (flags & FLAG_HAS_EXTENSIONS) !== 0;

  let metadata: Record<string, unknown>;
  const extensions: FrameExtension[] = [];

  if (!hasExtensions) {
    if (headerLen === 0) {
      throw new CollaborationError(
        "unsupported",
        "WOCB header payload cannot be empty",
      );
    }
    metadata = parseMetadataJson(bytes.subarray(headerStart, headerEnd));
  } else {
    if (headerLen < 6) {
      throw new CollaborationError(
        "unsupported",
        "Truncated WOCB extended header",
      );
    }
    const metaJsonLen = view.getUint32(headerStart, true);
    if (metaJsonLen > headerLen - 6) {
      throw new CollaborationError(
        "unsupported",
        "WOCB extended metadata length overflows header",
      );
    }
    const metaStart = headerStart + 4;
    const metaEnd = metaStart + metaJsonLen;
    metadata = parseMetadataJson(bytes.subarray(metaStart, metaEnd));

    const extCount = view.getUint16(metaEnd, true);
    let pos = metaEnd + 2;
    for (let i = 0; i < extCount; i += 1) {
      if (headerEnd - pos < 6) {
        throw new CollaborationError(
          "unsupported",
          "Truncated WOCB TLV entry header",
        );
      }
      const tag = view.getUint16(pos, true);
      const len = view.getUint32(pos + 2, true);
      pos += 6;
      if (len > headerEnd - pos) {
        throw new CollaborationError(
          "unsupported",
          "WOCB TLV entry overflows header bounds",
        );
      }
      const data = bytes.slice(pos, pos + len);
      extensions.push({ tag, data });
      pos += len;
    }
    if (pos !== headerEnd) {
      throw new CollaborationError(
        "unsupported",
        "Trailing bytes inside WOCB extended header",
      );
    }
  }

  const body =
    bodyLen > 0
      ? bytes.slice(headerEnd, headerEnd + bodyLen)
      : new Uint8Array(0);
  return {
    majorVersion,
    msgType,
    flags,
    metadata,
    body,
    extensions,
    totalBytes,
  };
}

export interface SplitIntoChunksOptions {
  readonly transferId: string;
  readonly generation: string;
  readonly payload: Uint8Array;
  readonly maxChunkPayloadBytes?: number | undefined;
  readonly maxFrameBytes?: number | undefined;
  readonly kind?: "frame" | "snapshot" | "asset" | undefined;
}

export function splitIntoChunks(options: SplitIntoChunksOptions): Uint8Array[] {
  const maxFrame =
    options.maxFrameBytes ?? DEFAULT_COLLABORATION_BUDGET.maxFrameBytes;
  const maxPayload = Math.max(
    1,
    Math.min(
      options.maxChunkPayloadBytes ?? maxFrame - 2_048,
      maxFrame - 1_024,
    ),
  );
  const totalLength = options.payload.byteLength;
  const digest = sha256Hex(options.payload);
  const totalChunks = Math.max(1, Math.ceil(totalLength / maxPayload));
  const kind = options.kind ?? "frame";

  const frames: Uint8Array[] = [];
  for (let i = 0; i < totalChunks; i += 1) {
    const start = i * maxPayload;
    const end = Math.min(totalLength, start + maxPayload);
    const slice = options.payload.subarray(start, end);
    frames.push(
      encodeFrame(
        {
          msgType: MessageType.CHUNK,
          metadata: {
            transferId: options.transferId,
            generation: options.generation,
            kind,
            chunkIndex: i,
            totalChunks,
            totalLength: formatSeq(BigInt(totalLength)),
            digest,
          },
          body: slice,
        },
        { maxFrameBytes: maxFrame },
      ),
    );
  }
  return frames;
}

export interface AssembledTransfer {
  readonly transferId: string;
  readonly generation: string;
  readonly kind: string;
  readonly digest: string;
  readonly payload: Uint8Array;
}

interface PendingAssembly {
  readonly transferId: string;
  readonly generation: string;
  readonly kind: string;
  readonly totalChunks: number;
  readonly totalLength: number;
  readonly digest: string;
  readonly chunks: Map<number, Uint8Array>;
  receivedBytes: number;
}

export interface ChunkAssemblerOptions {
  readonly maxTotalBytes?: number | undefined;
  readonly maxConcurrentTransfers?: number | undefined;
  readonly maxChunksPerTransfer?: number | undefined;
}

export class ChunkAssembler {
  readonly #maxTotalBytes: number;
  readonly #maxConcurrentTransfers: number;
  readonly #maxChunksPerTransfer: number;
  readonly #transfers = new Map<string, PendingAssembly>();

  constructor(options?: ChunkAssemblerOptions) {
    this.#maxTotalBytes = options?.maxTotalBytes ?? 64 * 1024 * 1024;
    this.#maxConcurrentTransfers = options?.maxConcurrentTransfers ?? 16;
    this.#maxChunksPerTransfer = options?.maxChunksPerTransfer ?? 4_096;
  }

  add(frame: DecodedFrame): AssembledTransfer | null {
    if (frame.msgType !== MessageType.CHUNK) {
      throw new CollaborationError(
        "unsupported",
        "ChunkAssembler expects CHUNK frame",
      );
    }
    const meta = frame.metadata;
    const transferId =
      typeof meta["transferId"] === "string" ? meta["transferId"] : "";
    const generation =
      typeof meta["generation"] === "string" ? meta["generation"] : "";
    const kind = typeof meta["kind"] === "string" ? meta["kind"] : "frame";
    const digest = typeof meta["digest"] === "string" ? meta["digest"] : "";
    const chunkIndex = meta["chunkIndex"];
    const totalChunks = meta["totalChunks"];
    const totalLengthBig = parseSeq(meta["totalLength"], "totalLength");

    if (
      transferId.length === 0 ||
      generation.length === 0 ||
      digest.length !== 64
    ) {
      throw new CollaborationError("unsupported", "Malformed CHUNK metadata");
    }
    if (
      typeof chunkIndex !== "number" ||
      !Number.isInteger(chunkIndex) ||
      typeof totalChunks !== "number" ||
      !Number.isInteger(totalChunks) ||
      totalChunks < 1 ||
      totalChunks > this.#maxChunksPerTransfer ||
      chunkIndex < 0 ||
      chunkIndex >= totalChunks
    ) {
      throw new CollaborationError(
        "limit-exceeded",
        "Invalid CHUNK index or totalChunks",
      );
    }
    if (totalLengthBig > BigInt(this.#maxTotalBytes)) {
      throw new CollaborationError(
        "limit-exceeded",
        `CHUNK totalLength ${totalLengthBig} exceeds budget ${this.#maxTotalBytes}`,
      );
    }
    const totalLength = Number(totalLengthBig);
    const key = `${generation}\0${transferId}`;

    let state = this.#transfers.get(key);
    if (state === undefined) {
      if (this.#transfers.size >= this.#maxConcurrentTransfers) {
        throw new CollaborationError(
          "limit-exceeded",
          "Too many concurrent chunk transfers",
        );
      }
      state = {
        transferId,
        generation,
        kind,
        totalChunks,
        totalLength,
        digest,
        chunks: new Map(),
        receivedBytes: 0,
      };
      this.#transfers.set(key, state);
    } else if (
      state.totalChunks !== totalChunks ||
      state.totalLength !== totalLength ||
      state.digest !== digest ||
      state.kind !== kind
    ) {
      this.#transfers.delete(key);
      throw new CollaborationError(
        "conflict",
        `Conflicting CHUNK header for ${transferId}`,
      );
    }

    const existing = state.chunks.get(chunkIndex);
    if (existing !== undefined) {
      if (existing.byteLength !== frame.body.byteLength) {
        this.#transfers.delete(key);
        throw new CollaborationError(
          "conflict",
          `Duplicate CHUNK ${chunkIndex} size mismatch`,
        );
      }
      for (let i = 0; i < existing.byteLength; i += 1) {
        if (existing[i] !== frame.body[i]) {
          this.#transfers.delete(key);
          throw new CollaborationError(
            "conflict",
            `Duplicate CHUNK ${chunkIndex} byte mismatch`,
          );
        }
      }
      return null;
    }

    if (state.receivedBytes + frame.body.byteLength > state.totalLength) {
      this.#transfers.delete(key);
      throw new CollaborationError(
        "limit-exceeded",
        `CHUNK bytes exceed declared totalLength`,
      );
    }

    state.chunks.set(chunkIndex, frame.body);
    state.receivedBytes += frame.body.byteLength;

    if (state.chunks.size < state.totalChunks) {
      return null;
    }

    this.#transfers.delete(key);
    if (state.receivedBytes !== state.totalLength) {
      throw new CollaborationError(
        "unsupported",
        "Assembled CHUNK byte length mismatch",
      );
    }

    const assembled = new Uint8Array(state.totalLength);
    let offset = 0;
    for (let i = 0; i < state.totalChunks; i += 1) {
      const part = state.chunks.get(i);
      if (part === undefined) {
        throw new CollaborationError(
          "missing-dependency",
          `Missing CHUNK ${i}`,
        );
      }
      assembled.set(part, offset);
      offset += part.byteLength;
    }

    const actualDigest = sha256Hex(assembled);
    if (actualDigest !== state.digest) {
      throw new CollaborationError(
        "conflict",
        `Assembled CHUNK digest mismatch: expected ${state.digest}, got ${actualDigest}`,
      );
    }

    return {
      transferId: state.transferId,
      generation: state.generation,
      kind: state.kind,
      digest: state.digest,
      payload: assembled,
    };
  }

  clear(generation?: string): void {
    if (generation === undefined) {
      this.#transfers.clear();
      return;
    }
    const prefix = `${generation}\0`;
    for (const key of this.#transfers.keys()) {
      if (key.startsWith(prefix)) {
        this.#transfers.delete(key);
      }
    }
  }
}

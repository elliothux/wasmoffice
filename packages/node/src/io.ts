import { constants as fsConstants } from "node:fs";
import { open as fsOpen, type FileHandle } from "node:fs/promises";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import type {
  FontBudgetConfig,
  FontSource,
  Woff2Decoder,
} from "@wasmoffice/fonts";
import type { SystemFontsOptions } from "@wasmoffice/fonts/node";
import { DocumentError, type FontPolicyControlRequest } from "@wasmoffice/wasm";

export interface RandomAccessReader {
  readonly size: number;
  /** Optional immutable version identifier used to verify content stability across ranged reads. */
  readonly contentVersion?: string | undefined;
  /** @deprecated Prefer `contentVersion`; checked identically if provided. */
  readonly version?: string | undefined;
  read(
    offset: number,
    length: number,
    signal?: AbortSignal,
  ): Promise<Uint8Array>;
}

export interface ReaderVersionSnapshot {
  readonly size: number;
  readonly contentVersion: string | undefined;
  readonly legacyVersion: string | undefined;
  readonly resolvedVersion: string | undefined;
}

export function snapshotReaderVersion(
  reader: RandomAccessReader,
): ReaderVersionSnapshot {
  const contentVersion = reader.contentVersion;
  const legacyVersion = reader.version;
  return {
    size: reader.size,
    contentVersion,
    legacyVersion,
    resolvedVersion: resolveReaderContentVersion({
      contentVersion,
      legacyVersion,
    }),
  };
}

export function assertReaderVersionSnapshot(
  reader: RandomAccessReader,
  expected: ReaderVersionSnapshot,
): void {
  if (
    reader.contentVersion !== expected.contentVersion ||
    reader.version !== expected.legacyVersion
  ) {
    throw staleSessionError(
      "RandomAccessReader contentVersion changed during open session",
    );
  }
  if (reader.size !== expected.size) {
    throw staleSessionError(
      "RandomAccessReader size changed during open session",
    );
  }
}

export function wrapVersionedReader(
  reader: RandomAccessReader,
  expected: ReaderVersionSnapshot,
): RandomAccessReader {
  return {
    get size(): number {
      assertReaderVersionSnapshot(reader, expected);
      return expected.size;
    },
    get contentVersion(): string | undefined {
      assertReaderVersionSnapshot(reader, expected);
      return expected.contentVersion;
    },
    get version(): string | undefined {
      assertReaderVersionSnapshot(reader, expected);
      return expected.legacyVersion;
    },
    async read(
      offset: number,
      length: number,
      signal?: AbortSignal,
    ): Promise<Uint8Array> {
      assertReaderVersionSnapshot(reader, expected);
      const bytes = await reader.read(offset, length, signal);
      assertReaderVersionSnapshot(reader, expected);
      return bytes;
    },
  };
}

export function resolveReaderContentVersion(entry: {
  readonly contentVersion: string | undefined;
  readonly legacyVersion: string | undefined;
}): string | undefined {
  const version = entry.contentVersion ?? entry.legacyVersion;
  return typeof version === "string" && version.length > 0
    ? version
    : undefined;
}

export function staleSessionError(message: string): DocumentError {
  return new DocumentError("stale-session", message, "", -1, "input");
}

export type NodeOpenInput =
  string | URL | Uint8Array | FileHandle | RandomAccessReader;

export interface NodeFontSource {
  readonly identity: string;
  readonly bytes: Uint8Array;
}

export interface NodeOpenOptions {
  readonly fonts?: readonly NodeFontSource[];
  readonly fontSources?: readonly FontSource[];
  readonly fontPolicy?: FontPolicyControlRequest;
  readonly systemFonts?: boolean | SystemFontsOptions;
  readonly fontBudget?: Partial<FontBudgetConfig>;
  readonly woff2Decoder?: Woff2Decoder;
  readonly password?: string;
  readonly date?: string;
  readonly signal?: AbortSignal;
  /** Files above this threshold open via ranged reads instead of loading whole bytes into memory. */
  readonly rangedThresholdBytes?: number;
  /** Hard byte ceiling for non-ranged reads (for example password-protected opens). */
  readonly maxBytes?: number;
}

export interface NodeCreateOptions {
  readonly fonts?: readonly NodeFontSource[];
  readonly fontSources?: readonly FontSource[];
  readonly fontPolicy?: FontPolicyControlRequest;
  readonly systemFonts?: boolean | SystemFontsOptions;
  readonly fontBudget?: Partial<FontBudgetConfig>;
  readonly woff2Decoder?: Woff2Decoder;
  readonly date?: string;
  readonly width?: number;
  readonly height?: number;
  readonly signal?: AbortSignal;
}

export interface NodeSaveOptions {
  readonly overwrite?: boolean;
  readonly signal?: AbortSignal;
}

export interface NodeSaveBytesOptions {
  readonly maxBytes?: number;
  readonly signal?: AbortSignal;
}

export interface NodeStreamSaveOptions {
  readonly signal?: AbortSignal;
}

export interface NodeCallOptions {
  readonly signal?: AbortSignal;
}

export type NodeSaveTarget = NodeJS.WritableStream | WritableStream<Uint8Array>;

export interface SourceFileIdentity {
  readonly path: string;
  readonly dev: number;
  readonly ino: number;
  readonly mtimeMs: number;
  readonly size: number;
}

export interface ImportedSourceIdentity {
  readonly path: string;
  readonly realPath: string;
  readonly dev: number;
  readonly ino: number;
}

export interface StatSnapshot {
  readonly dev: number;
  readonly ino: number;
  readonly mtimeMs: number;
  readonly size: number;
}

export interface SaveDestinationSnapshot {
  readonly destPath: string;
  readonly existing: StatSnapshot | null;
}

export const maxNodeByteBudget = 256 * 1024 * 1024;
export const maxNodePptxReplaceImageBytes = 32 * 1024 * 1024;
const defaultRangedThreshold = 8 * 1024 * 1024;
const schemePattern = /^[a-zA-Z][a-zA-Z0-9+.-]*:/;
const uncPathPattern = /^(\\\\|\/\/)/;
const windowsDevicePattern = /^\\\\[?.]\\/;

export function abortedError(): DocumentError {
  return new DocumentError("aborted", "Operation was aborted", "", -1, "input");
}

export function checkAborted(signal?: AbortSignal): void {
  if (signal?.aborted) {
    throw abortedError();
  }
}

export function assertValidByteBudget(
  value: unknown,
  name: string,
  max = maxNodeByteBudget,
): number {
  if (
    typeof value !== "number" ||
    !Number.isSafeInteger(value) ||
    value <= 0 ||
    value > max
  ) {
    throw new DocumentError(
      "invalid-budget",
      `${name} must be a positive safe integer <= ${max}`,
      "",
      -1,
      "input",
    );
  }
  return value;
}

export function cloneSlice(bytes: Uint8Array): Uint8Array {
  if (bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength) {
    return bytes;
  }
  return bytes.slice();
}

export function sanitizeUrlForError(raw: string): string {
  try {
    const parsed = new URL(raw);
    if (
      parsed.protocol !== "http:" &&
      parsed.protocol !== "https:" &&
      parsed.protocol !== "file:"
    ) {
      return `${parsed.protocol}[redacted]`;
    }
    parsed.username = "";
    parsed.password = "";
    parsed.search = "";
    parsed.hash = "";
    return parsed.href;
  } catch {
    const scheme = raw.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:)/)?.[1];
    if (scheme) {
      return `${scheme.toLowerCase()}[redacted]`;
    }
    return raw.replace(/[?#].*$/, "");
  }
}

export function resolveLocalPath(input: string | URL): string {
  if (input instanceof URL) {
    if (input.protocol !== "file:") {
      const safe = sanitizeUrlForError(input.href);
      throw new DocumentError(
        "invalid-source",
        `Unsupported URL protocol "${input.protocol}"; only local file: URLs are accepted`,
        "",
        -1,
        "open",
        { resource: safe },
      );
    }
    if (input.username !== "" || input.password !== "") {
      throw new DocumentError(
        "invalid-source",
        "file: URLs with credentials are rejected",
        "",
        -1,
        "open",
      );
    }
    if (input.hostname !== "" && input.hostname !== "localhost") {
      throw new DocumentError(
        "invalid-source",
        `Remote file: host "${input.hostname}" is rejected`,
        "",
        -1,
        "open",
      );
    }
    const local = fileURLToPath(input);
    if (
      local.includes("\0") ||
      uncPathPattern.test(local) ||
      windowsDevicePattern.test(local)
    ) {
      throw new DocumentError(
        "invalid-source",
        "UNC, device, or NUL-containing file paths are rejected",
        "",
        -1,
        "open",
      );
    }
    return local;
  }
  if (typeof input !== "string" || input.length === 0) {
    throw new DocumentError(
      "invalid-source",
      "File path must be a non-empty string",
      "",
      -1,
      "open",
    );
  }
  if (input.includes("\0")) {
    throw new DocumentError(
      "invalid-source",
      "File path must not contain NUL bytes",
      "",
      -1,
      "open",
    );
  }
  if (windowsDevicePattern.test(input) || uncPathPattern.test(input)) {
    throw new DocumentError(
      "invalid-source",
      "UNC and Windows device paths are rejected; pass a local file path or file: URL",
      "",
      -1,
      "open",
    );
  }
  // Reject any URI scheme (http:, https:, file:, data:, etc.) in string paths.
  // Allow Windows drive letters like C:\ only if 1 letter followed by :\ or :/.
  if (schemePattern.test(input) && !/^[a-zA-Z]:[\\/]/.test(input)) {
    const safe = sanitizeUrlForError(input);
    throw new DocumentError(
      "invalid-source",
      `Remote or URI path "${safe}" is rejected; pass a local file path or file: URL`,
      "",
      -1,
      "open",
      { resource: safe },
    );
  }
  return resolve(input);
}

export function isFileHandle(value: unknown): value is FileHandle {
  return (
    typeof value === "object" &&
    value !== null &&
    "fd" in value &&
    typeof (value as FileHandle).read === "function" &&
    typeof (value as FileHandle).stat === "function"
  );
}

export function isRandomAccessReader(
  value: unknown,
): value is RandomAccessReader {
  return (
    typeof value === "object" &&
    value !== null &&
    "size" in value &&
    typeof (value as RandomAccessReader).size === "number" &&
    typeof (value as RandomAccessReader).read === "function"
  );
}

export interface PreparedInput {
  readonly kind: "bytes" | "ranged";
  readonly bytes?: Uint8Array;
  readonly reader?: RandomAccessReader;
  readonly sourceIdentity?: SourceFileIdentity;
  readonly cleanup?: () => Promise<void>;
}

function fileHandleReader(
  handle: FileHandle,
  size: number,
): RandomAccessReader {
  return {
    size,
    async read(offset, length, signal) {
      checkAborted(signal);
      if (
        offset < 0 ||
        length < 0 ||
        !Number.isInteger(offset) ||
        !Number.isInteger(length)
      ) {
        throw new DocumentError(
          "invalid-source",
          "Invalid byte range request",
          "",
          -1,
          "open",
        );
      }
      const clamped = Math.min(length, Math.max(0, size - offset));
      const buffer = new Uint8Array(clamped);
      let readTotal = 0;
      while (readTotal < clamped) {
        checkAborted(signal);
        const { bytesRead } = await handle.read(
          buffer,
          readTotal,
          clamped - readTotal,
          offset + readTotal,
        );
        if (bytesRead === 0) break;
        readTotal += bytesRead;
      }
      return readTotal === clamped ? buffer : buffer.subarray(0, readTotal);
    },
  };
}

export async function prepareOpenInput(
  input: NodeOpenInput,
  options?: NodeOpenOptions & { forceBytes?: boolean; forceRanged?: boolean },
): Promise<PreparedInput> {
  checkAborted(options?.signal);
  const maxBytes =
    options?.maxBytes !== undefined
      ? assertValidByteBudget(options.maxBytes, "maxBytes")
      : maxNodeByteBudget;
  const threshold = options?.forceRanged
    ? 0
    : options?.rangedThresholdBytes !== undefined
      ? assertValidByteBudget(
          options.rangedThresholdBytes,
          "rangedThresholdBytes",
          maxBytes,
        )
      : defaultRangedThreshold;

  if (input instanceof Uint8Array) {
    if (input.byteLength > maxBytes) {
      throw new DocumentError(
        "limit-exceeded",
        `Input exceeds maxBytes limit (${maxBytes} bytes)`,
        "",
        -1,
        "open",
      );
    }
    // Copy caller bytes once so subsequent caller mutation cannot affect the session.
    return { kind: "bytes", bytes: Uint8Array.from(input) };
  }
  if (isFileHandle(input)) {
    const info = await input.stat();
    if (!info.isFile()) {
      throw new DocumentError(
        "invalid-source",
        "FileHandle does not refer to a regular file",
        "",
        -1,
        "open",
      );
    }
    const sourceIdentity: SourceFileIdentity = {
      path: "",
      dev: info.dev,
      ino: info.ino,
      mtimeMs: info.mtimeMs,
      size: info.size,
    };
    const reader = fileHandleReader(input, info.size);
    if (
      !options?.forceBytes &&
      (options?.forceRanged || info.size > threshold)
    ) {
      return { kind: "ranged", reader, sourceIdentity };
    }
    if (info.size > maxBytes) {
      throw new DocumentError(
        "limit-exceeded",
        `Input exceeds maxBytes limit (${maxBytes} bytes)`,
        "",
        -1,
        "open",
      );
    }
    const bytes = await reader.read(0, info.size, options?.signal);
    return { kind: "bytes", bytes, sourceIdentity };
  }
  if (isRandomAccessReader(input)) {
    if (!Number.isSafeInteger(input.size) || input.size < 0) {
      throw new DocumentError(
        "invalid-source",
        "RandomAccessReader.size must be a non-negative safe integer",
        "",
        -1,
        "open",
      );
    }
    return { kind: "ranged", reader: input };
  }
  const filePath = resolveLocalPath(input);
  // Open non-blocking so POSIX FIFOs fail at the fd stat check instead of hanging.
  const openFlags = fsConstants.O_RDONLY | (fsConstants.O_NONBLOCK ?? 0);
  const handle = await fsOpen(filePath, openFlags);
  let info;
  try {
    info = await handle.stat();
    if (!info.isFile()) {
      throw new DocumentError(
        "invalid-source",
        `Path is not a regular file: ${filePath}`,
        "",
        -1,
        "open",
        { resource: filePath },
      );
    }
  } catch (error) {
    await handle.close().catch(() => undefined);
    throw error;
  }
  const sourceIdentity: SourceFileIdentity = {
    path: filePath,
    dev: info.dev,
    ino: info.ino,
    mtimeMs: info.mtimeMs,
    size: info.size,
  };
  if (!options?.forceBytes && (options?.forceRanged || info.size > threshold)) {
    return {
      kind: "ranged",
      reader: fileHandleReader(handle, info.size),
      sourceIdentity,
      cleanup: () => handle.close().catch(() => undefined),
    };
  }
  try {
    if (info.size > maxBytes) {
      throw new DocumentError(
        "limit-exceeded",
        `Input exceeds maxBytes limit (${maxBytes} bytes)`,
        "",
        -1,
        "open",
        { resource: filePath },
      );
    }
    const reader = fileHandleReader(handle, info.size);
    const bytes = await reader.read(0, info.size, options?.signal);
    return { kind: "bytes", bytes, sourceIdentity };
  } finally {
    await handle.close().catch(() => undefined);
  }
}

export {
  assertValidStreamChunk,
  saveChunksAtomically,
  validateSaveDestination,
  writeChunksToTarget,
  type NodeStreamChunk,
  type SaveCommitResult,
} from "./io-save.js";

import {
  DEFAULT_NODE_FONT_BUDGET,
  type FontAxisRange,
  type FontColorKind,
  type FontCoverageBlocks,
  type FontFileFormat,
  type FontGenericFamily,
  type FontManifestFace,
  type FontManifestFile,
  type FontManifestV1,
  type Woff2Decoder,
} from "./types.js";

const SHA256_HEX_PATTERN = /^[0-9a-f]{64}$/;
const MAX_STRING_LEN = 1024;
const MAX_PATH_LEN = 512;
const MAX_ARRAY_LEN = 256;
const MAX_AXES_COUNT = 64;
const MAX_COVERAGE_BYTES = 1024;
const MAX_COVERAGE_B64_LEN = 2048;

const FILE_FORMATS: ReadonlySet<string> = new Set<FontFileFormat>([
  "ttf",
  "otf",
  "ttc",
  "otc",
  "woff2",
]);

const GENERIC_FAMILIES: ReadonlySet<string> = new Set<FontGenericFamily>([
  "sans-serif",
  "serif",
  "monospace",
  "cjk",
  "math",
  "emoji",
  "symbol",
  "unknown",
]);

const COLOR_KINDS: ReadonlySet<string> = new Set<FontColorKind>([
  "none",
  "colr-v0",
  "colr-v1",
  "sbix",
  "cbdt",
]);

export function isPlainObject(
  value: unknown,
): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function isSha256Hex(value: unknown): value is string {
  return typeof value === "string" && SHA256_HEX_PATTERN.test(value);
}

function hasUrlScheme(path: string): boolean {
  if (path.includes("://")) return true;
  if (path.length === 0) return false;
  const first = path.charCodeAt(0);
  if (!((first >= 0x41 && first <= 0x5a) || (first >= 0x61 && first <= 0x7a))) {
    return false;
  }
  for (let i = 1; i < path.length; i += 1) {
    const ch = path.charCodeAt(i);
    if (ch === 0x3a) return true;
    if (ch === 0x2f) return false;
    const isAlphaNum =
      (ch >= 0x41 && ch <= 0x5a) ||
      (ch >= 0x61 && ch <= 0x7a) ||
      (ch >= 0x30 && ch <= 0x39);
    if (!isAlphaNum && ch !== 0x2b && ch !== 0x2d && ch !== 0x2e) {
      return false;
    }
  }
  return false;
}

/**
 * Validate and normalize a relative font pack path matching the MoonBit core contract.
 * Rejects absolute paths, URL schemes, backslashes, queries, fragments, control chars,
 * encoded traversal/separators, and empty/dot/dot-dot segments.
 */
export function validateRelativeFontPath(raw: string, field = "file"): string {
  if (
    typeof raw !== "string" ||
    raw.length === 0 ||
    raw.length > MAX_PATH_LEN
  ) {
    throw new Error(`Invalid font path length for ${field}`);
  }
  if (raw.startsWith("/") || raw.startsWith("\\")) {
    throw new Error(`Absolute font path is forbidden for ${field}`);
  }
  if (hasUrlScheme(raw)) {
    throw new Error(`URL scheme is forbidden in font path for ${field}`);
  }
  for (let i = 0; i < raw.length; i += 1) {
    const ch = raw.charCodeAt(i);
    if (ch < 0x20 || ch === 0x7f || ch === 0x5c || ch === 0x3f || ch === 0x23) {
      throw new Error(`Forbidden character in font path for ${field}`);
    }
  }
  const lowered = raw.toLowerCase();
  if (
    lowered.includes("%2e") ||
    lowered.includes("%2f") ||
    lowered.includes("%5c") ||
    lowered.includes("%00")
  ) {
    throw new Error(
      `Encoded path traversal or separator forbidden for ${field}`,
    );
  }
  const segments = raw.split("/");
  for (const seg of segments) {
    if (seg.length === 0 || seg === "." || seg === "..") {
      throw new Error(`Invalid path segment in font path for ${field}`);
    }
  }
  return segments.join("/");
}

/**
 * Resolve a manifest-relative file path against a base directory URL while ensuring
 * it cannot escape the origin or directory prefix.
 */
export function resolveManifestUrl(base: string | URL, file: string): URL {
  const normalized = validateRelativeFontPath(file);
  const baseUrl = base instanceof URL ? new URL(base.href) : new URL(base);
  if (!baseUrl.pathname.endsWith("/")) {
    baseUrl.pathname = `${baseUrl.pathname}/`;
  }
  baseUrl.search = "";
  baseUrl.hash = "";
  const resolved = new URL(normalized, baseUrl);
  if (
    resolved.origin !== baseUrl.origin ||
    !resolved.pathname.startsWith(baseUrl.pathname) ||
    resolved.search !== "" ||
    resolved.hash !== "" ||
    resolved.username !== "" ||
    resolved.password !== ""
  ) {
    throw new Error(`Font manifest path escaped base directory: ${file}`);
  }
  return resolved;
}

/** Compute lowercase hex SHA-256 using standard Web Crypto. */
export async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const subtle = globalThis.crypto?.subtle;
  if (!subtle) {
    throw new Error("Web Crypto SubtleCrypto SHA-256 is unavailable");
  }
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  const digest = await subtle.digest("SHA-256", copy);
  return Array.from(new Uint8Array(digest), (byte) =>
    byte.toString(16).padStart(2, "0"),
  ).join("");
}

function forbidTrustField(obj: Record<string, unknown>, context: string): void {
  if (Object.hasOwn(obj, "trust")) {
    throw new Error(`Self-declared trust field is forbidden in ${context}`);
  }
}

function requireString(
  obj: Record<string, unknown>,
  key: string,
  maxLen = MAX_STRING_LEN,
): string {
  const value = obj[key];
  if (
    typeof value !== "string" ||
    value.length === 0 ||
    value.length > maxLen
  ) {
    throw new Error(`Invalid or missing string field "${key}"`);
  }
  return value;
}

function optionalString(
  obj: Record<string, unknown>,
  key: string,
  maxLen = MAX_STRING_LEN,
): string | undefined {
  const value = obj[key];
  if (value === undefined || value === null) return undefined;
  if (
    typeof value !== "string" ||
    value.length === 0 ||
    value.length > maxLen
  ) {
    throw new Error(`Invalid optional string field "${key}"`);
  }
  return value;
}

function requireSafeInt(obj: Record<string, unknown>, key: string): number {
  const value = obj[key];
  if (typeof value !== "number" || !Number.isSafeInteger(value)) {
    throw new Error(`Invalid or missing integer field "${key}"`);
  }
  return value;
}

function optionalSafeInt(
  obj: Record<string, unknown>,
  key: string,
): number | undefined {
  const value = obj[key];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "number" || !Number.isSafeInteger(value)) {
    throw new Error(`Invalid optional integer field "${key}"`);
  }
  return value;
}

function optionalFiniteNumber(
  obj: Record<string, unknown>,
  key: string,
): number | undefined {
  const value = obj[key];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "number" || !Number.isFinite(value)) {
    throw new Error(`Invalid optional number field "${key}"`);
  }
  return value;
}

function optionalBoolean(
  obj: Record<string, unknown>,
  key: string,
): boolean | undefined {
  const value = obj[key];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "boolean") {
    throw new Error(`Invalid optional boolean field "${key}"`);
  }
  return value;
}

function parseStringArray(
  obj: Record<string, unknown>,
  key: string,
): readonly string[] {
  const value = obj[key];
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value) || value.length > MAX_ARRAY_LEN) {
    throw new Error(`Invalid array field "${key}"`);
  }
  const out: string[] = [];
  for (const item of value) {
    if (
      typeof item !== "string" ||
      item.length === 0 ||
      item.length > MAX_STRING_LEN
    ) {
      throw new Error(`Invalid string entry in "${key}"`);
    }
    out.push(item);
  }
  return out;
}

function parseLocalizedFamilies(
  obj: Record<string, unknown>,
): Readonly<Record<string, string>> | undefined {
  const value = obj.localizedFamilies;
  if (value === undefined || value === null) return undefined;
  if (!isPlainObject(value)) {
    throw new Error("Invalid localizedFamilies object");
  }
  const entries = Object.entries(value);
  if (entries.length > MAX_ARRAY_LEN) {
    throw new Error("localizedFamilies exceeds maximum entry count");
  }
  const out: Record<string, string> = {};
  for (const [locale, name] of entries) {
    if (
      locale.length === 0 ||
      locale.length > 64 ||
      typeof name !== "string" ||
      name.length === 0 ||
      name.length > MAX_STRING_LEN
    ) {
      throw new Error(`Invalid localizedFamilies entry "${locale}"`);
    }
    out[locale] = name;
  }
  return out;
}

function parseAxes(
  obj: Record<string, unknown>,
): Readonly<Record<string, FontAxisRange>> | undefined {
  const value = obj.axes;
  if (value === undefined || value === null) return undefined;
  if (!isPlainObject(value)) {
    throw new Error("Invalid axes object");
  }
  const entries = Object.entries(value);
  if (entries.length > MAX_AXES_COUNT) {
    throw new Error("Too many variation axes in manifest face");
  }
  const out: Record<string, FontAxisRange> = {};
  for (const [tag, range] of entries) {
    if (tag.length !== 4 || !Array.isArray(range) || range.length !== 3) {
      throw new Error(`Invalid variation axis "${tag}"`);
    }
    const min = range[0];
    const def = range[1];
    const max = range[2];
    if (
      typeof min !== "number" ||
      typeof def !== "number" ||
      typeof max !== "number" ||
      !Number.isFinite(min) ||
      !Number.isFinite(def) ||
      !Number.isFinite(max) ||
      !(min <= def && def <= max)
    ) {
      throw new Error(`Invalid variation axis bounds for "${tag}"`);
    }
    out[tag] = [min, def, max];
  }
  return out;
}

function decodeBase64Length(data: string): number {
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(data) || data.length % 4 !== 0) {
    throw new Error("Malformed base64 in coverageBlocks.data");
  }
  const padding = data.endsWith("==") ? 2 : data.endsWith("=") ? 1 : 0;
  return (data.length * 3) / 4 - padding;
}

function parseCoverageBlocks(
  obj: Record<string, unknown>,
): FontCoverageBlocks | undefined {
  const value = obj.coverageBlocks;
  if (value === undefined || value === null) return undefined;
  if (!isPlainObject(value)) {
    throw new Error("Invalid coverageBlocks object");
  }
  const encoding = requireString(value, "encoding");
  if (encoding !== "unicode-blocks-bitset-v1") {
    throw new Error(`Unsupported coverageBlocks encoding: ${encoding}`);
  }
  const bytes = requireSafeInt(value, "bytes");
  if (bytes <= 0 || bytes > MAX_COVERAGE_BYTES) {
    throw new Error("Invalid coverageBlocks byte length");
  }
  const data = requireString(value, "data", MAX_COVERAGE_B64_LEN);
  if (decodeBase64Length(data) !== bytes) {
    throw new Error("coverageBlocks byte length mismatch");
  }
  return { encoding: "unicode-blocks-bitset-v1", bytes, data };
}

export interface ParseFontManifestOptions {
  readonly maxCatalogFaces?: number | undefined;
}

/**
 * Parse and validate a `fonts.manifest.json` v1 document.
 * Rejects self-declared `trust` fields, path traversal, duplicates, and invalid bounds.
 */
export function parseFontManifestV1(
  raw: string | unknown,
  options: ParseFontManifestOptions = {},
): FontManifestV1 {
  const maxFaces =
    options.maxCatalogFaces ?? DEFAULT_NODE_FONT_BUDGET.maxCatalogFaces;
  let parsed: unknown = raw;
  if (typeof raw === "string") {
    parsed = JSON.parse(raw) as unknown;
  }
  if (!isPlainObject(parsed)) {
    throw new Error("Font manifest root must be a JSON object");
  }
  forbidTrustField(parsed, "root");
  const schemaVersion = requireSafeInt(parsed, "schemaVersion");
  if (schemaVersion !== 1) {
    throw new Error(
      `Unsupported font manifest schemaVersion: ${schemaVersion}`,
    );
  }
  const packId = requireString(parsed, "packId");
  const version = requireString(parsed, "version");
  const unicodeVersion = optionalString(parsed, "unicodeVersion", 32);
  const rawNotice = optionalString(parsed, "noticeFile", MAX_PATH_LEN);
  const noticeFile =
    rawNotice !== undefined
      ? validateRelativeFontPath(rawNotice, "noticeFile")
      : undefined;

  if (!Array.isArray(parsed.files) || parsed.files.length > maxFaces) {
    throw new Error("Invalid or oversized font manifest files array");
  }
  const seenFileIds = new Set<string>();
  const seenPaths = new Set<string>();
  const files: FontManifestFile[] = [];
  for (const item of parsed.files) {
    if (!isPlainObject(item)) {
      throw new Error("Font manifest file entry must be an object");
    }
    forbidTrustField(item, "files[]");
    const fileId = requireString(item, "fileId");
    if (seenFileIds.has(fileId)) {
      throw new Error(`Duplicate font manifest fileId: ${fileId}`);
    }
    const file = validateRelativeFontPath(
      requireString(item, "file", MAX_PATH_LEN),
      "file",
    );
    if (seenPaths.has(file)) {
      throw new Error(`Duplicate font manifest file path: ${file}`);
    }
    const bytes = requireSafeInt(item, "bytes");
    if (bytes <= 0) {
      throw new Error(`Font file bytes must be > 0 for ${fileId}`);
    }
    const format = requireString(item, "format", 16);
    if (!FILE_FORMATS.has(format)) {
      throw new Error(`Unsupported font file format "${format}" for ${fileId}`);
    }
    const fileSha256 = requireString(item, "fileSha256", 64);
    if (!isSha256Hex(fileSha256)) {
      throw new Error(`Invalid fileSha256 for ${fileId}`);
    }
    const sfntSha256 = optionalString(item, "sfntSha256", 64);
    if (sfntSha256 !== undefined && !isSha256Hex(sfntSha256)) {
      throw new Error(`Invalid sfntSha256 for ${fileId}`);
    }
    const woff2Decoder = optionalString(item, "woff2Decoder", 128);
    const license = optionalString(item, "license", 128);
    const attributionUrl = optionalString(item, "attributionUrl", 512);
    seenFileIds.add(fileId);
    seenPaths.add(file);
    files.push({
      fileId,
      file,
      bytes,
      format: format as FontFileFormat,
      fileSha256,
      ...(sfntSha256 !== undefined ? { sfntSha256 } : {}),
      ...(woff2Decoder !== undefined ? { woff2Decoder } : {}),
      ...(license !== undefined ? { license } : {}),
      ...(attributionUrl !== undefined ? { attributionUrl } : {}),
    });
  }

  if (!Array.isArray(parsed.faces) || parsed.faces.length > maxFaces) {
    throw new Error("Invalid or oversized font manifest faces array");
  }
  const seenFaceIds = new Set<string>();
  const seenPairs = new Set<string>();
  const faces: FontManifestFace[] = [];
  for (const item of parsed.faces) {
    if (!isPlainObject(item)) {
      throw new Error("Font manifest face entry must be an object");
    }
    forbidTrustField(item, "faces[]");
    const faceId = requireString(item, "faceId");
    if (seenFaceIds.has(faceId)) {
      throw new Error(`Duplicate font manifest faceId: ${faceId}`);
    }
    const fileId = requireString(item, "fileId");
    if (!seenFileIds.has(fileId)) {
      throw new Error(`Unknown font manifest fileId "${fileId}" in ${faceId}`);
    }
    const faceIndex = optionalSafeInt(item, "faceIndex") ?? 0;
    if (faceIndex < 0) {
      throw new Error(`Invalid faceIndex for ${faceId}`);
    }
    const pairKey = `${fileId}\0${faceIndex}`;
    if (seenPairs.has(pairKey)) {
      throw new Error(`Duplicate (fileId, faceIndex) for ${faceId}`);
    }
    const families = parseStringArray(item, "families");
    if (families.length === 0) {
      throw new Error(`families must be non-empty for ${faceId}`);
    }
    const localizedFamilies = parseLocalizedFamilies(item);
    const metricEquivalents = parseStringArray(item, "metricEquivalents");
    const weight = optionalSafeInt(item, "weight");
    if (weight !== undefined && (weight < 1 || weight > 1000)) {
      throw new Error(`weight must be in 1..1000 for ${faceId}`);
    }
    const stretch = optionalFiniteNumber(item, "stretch");
    if (stretch !== undefined && stretch <= 0) {
      throw new Error(`stretch must be > 0 for ${faceId}`);
    }
    const italic = optionalBoolean(item, "italic");
    const obliqueAngle = optionalFiniteNumber(item, "obliqueAngle");
    const axes = parseAxes(item);
    const generic = optionalString(item, "generic", 32);
    if (generic !== undefined && !GENERIC_FAMILIES.has(generic)) {
      throw new Error(`Unsupported generic family "${generic}" for ${faceId}`);
    }
    const colorKind = optionalString(item, "colorKind", 32);
    if (colorKind !== undefined && !COLOR_KINDS.has(colorKind)) {
      throw new Error(`Unsupported colorKind "${colorKind}" for ${faceId}`);
    }
    const scripts = parseStringArray(item, "scripts");
    const coverageBlocks = parseCoverageBlocks(item);
    const os2Version = optionalSafeInt(item, "os2Version");
    const fsTypeRaw = optionalSafeInt(item, "fsTypeRaw");
    const faceUnicode = optionalString(item, "unicodeVersion", 32);
    seenFaceIds.add(faceId);
    seenPairs.add(pairKey);
    faces.push({
      faceId,
      fileId,
      faceIndex,
      families,
      ...(localizedFamilies !== undefined ? { localizedFamilies } : {}),
      ...(metricEquivalents.length > 0 ? { metricEquivalents } : {}),
      ...(weight !== undefined ? { weight } : {}),
      ...(stretch !== undefined ? { stretch } : {}),
      ...(italic !== undefined ? { italic } : {}),
      ...(obliqueAngle !== undefined ? { obliqueAngle } : {}),
      ...(axes !== undefined ? { axes } : {}),
      ...(generic !== undefined
        ? { generic: generic as FontGenericFamily }
        : {}),
      ...(colorKind !== undefined
        ? { colorKind: colorKind as FontColorKind }
        : {}),
      ...(scripts.length > 0 ? { scripts } : {}),
      ...(coverageBlocks !== undefined ? { coverageBlocks } : {}),
      ...(os2Version !== undefined ? { os2Version } : {}),
      ...(fsTypeRaw !== undefined ? { fsTypeRaw } : {}),
      ...(faceUnicode !== undefined ? { unicodeVersion: faceUnicode } : {}),
    });
  }

  return {
    schemaVersion: 1,
    packId,
    version,
    ...(unicodeVersion !== undefined ? { unicodeVersion } : {}),
    ...(noticeFile !== undefined ? { noticeFile } : {}),
    files,
    faces,
  };
}

export interface ValidateFetchedFontBytesOptions {
  readonly woff2Decoder?: Woff2Decoder | undefined;
  readonly maxDecompressedBytes?: number | undefined;
  readonly verifySfntSha256?: boolean | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface ValidatedFontBytes {
  readonly bytes: Uint8Array;
  readonly fileSha256: string;
  readonly sfntSha256?: string | undefined;
}

/**
 * Verify exact transport length, transport SHA-256, and optional bounded WOFF2 decoding.
 * Never trusts WOFF2 header `totalSfntSize`; enforces `maxDecompressedBytes` on actual output.
 */
export async function validateFetchedFontBytes(
  fileEntry: FontManifestFile,
  bytes: Uint8Array,
  options: ValidateFetchedFontBytesOptions = {},
): Promise<ValidatedFontBytes> {
  if (bytes.byteLength !== fileEntry.bytes) {
    throw new Error(
      `Font byte length mismatch for ${fileEntry.fileId}: expected ${fileEntry.bytes}, got ${bytes.byteLength}`,
    );
  }
  const actualSha = await sha256Hex(bytes);
  if (actualSha !== fileEntry.fileSha256) {
    throw new Error(
      `Font SHA-256 mismatch for ${fileEntry.fileId}: expected ${fileEntry.fileSha256}, got ${actualSha}`,
    );
  }
  if (fileEntry.format === "woff2" && options.woff2Decoder !== undefined) {
    const maxDecompressed =
      options.maxDecompressedBytes ??
      DEFAULT_NODE_FONT_BUDGET.maxDecompressedWoff2Bytes;
    if (!Number.isSafeInteger(maxDecompressed) || maxDecompressed <= 0) {
      throw new Error("maxDecompressedBytes must be a positive integer");
    }
    const decoded = await options.woff2Decoder.decode(
      bytes,
      maxDecompressed,
      options.signal,
    );
    if (decoded.byteLength === 0 || decoded.byteLength > maxDecompressed) {
      throw new Error(
        `Decoded WOFF2 output for ${fileEntry.fileId} exceeds ${maxDecompressed}-byte limit (got ${decoded.byteLength})`,
      );
    }
    const decodedSha = await sha256Hex(decoded);
    const shouldCheckSfnt =
      options.verifySfntSha256 === true ||
      (fileEntry.woff2Decoder !== undefined &&
        fileEntry.sfntSha256 !== undefined);
    if (
      shouldCheckSfnt &&
      fileEntry.sfntSha256 !== undefined &&
      decodedSha !== fileEntry.sfntSha256
    ) {
      throw new Error(
        `Decoded SFNT SHA-256 mismatch for ${fileEntry.fileId}: expected ${fileEntry.sfntSha256}, got ${decodedSha}`,
      );
    }
    return {
      bytes: decoded,
      fileSha256: actualSha,
      sfntSha256: decodedSha,
    };
  }
  return {
    bytes,
    fileSha256: actualSha,
    ...(fileEntry.format !== "woff2" ? { sfntSha256: actualSha } : {}),
  };
}

export function abortError(signal: AbortSignal): unknown {
  if (signal.reason !== undefined) return signal.reason;
  const err = new Error("The operation was aborted");
  err.name = "AbortError";
  return err;
}

export function waitWithSignal<T>(
  pending: Promise<T>,
  signal?: AbortSignal,
): Promise<T> {
  if (!signal) return pending;
  if (signal.aborted) return Promise.reject(abortError(signal));
  return new Promise<T>((resolve, reject) => {
    const onAbort = (): void => {
      reject(abortError(signal));
    };
    signal.addEventListener("abort", onAbort, { once: true });
    pending
      .then(resolve, reject)
      .finally(() => signal.removeEventListener("abort", onAbort));
  });
}

/**
 * Stream a Fetch Response body enforcing `maxBytes` before buffering the entire payload.
 */
export async function readBoundedStreamBytes(
  response: Response,
  maxBytes: number,
  label: string,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const headerLength = response.headers.get("content-length");
  if (headerLength !== null) {
    const parsed = Number(headerLength);
    if (Number.isFinite(parsed) && parsed > maxBytes) {
      void response.body?.cancel().catch(() => {});
      throw new Error(
        `${label} exceeds ${maxBytes}-byte limit (content-length: ${headerLength})`,
      );
    }
  }
  const body = response.body;
  if (!body) {
    const buf = new Uint8Array(await response.arrayBuffer());
    if (buf.byteLength > maxBytes) {
      throw new Error(
        `${label} exceeds ${maxBytes}-byte limit (got ${buf.byteLength})`,
      );
    }
    return buf;
  }
  const reader = body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    for (;;) {
      if (signal?.aborted) {
        await reader.cancel().catch(() => {});
        throw abortError(signal);
      }
      const step = await reader.read();
      if (step.done) break;
      const chunk = step.value;
      total += chunk.byteLength;
      if (total > maxBytes) {
        await reader.cancel().catch(() => {});
        throw new Error(
          `${label} exceeds ${maxBytes}-byte limit (stream exceeded ${maxBytes} bytes)`,
        );
      }
      chunks.push(chunk);
    }
  } finally {
    reader.releaseLock();
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return out;
}

import { createHash } from "node:crypto";
import { constants as fsConstants } from "node:fs";
import {
  mkdir,
  open,
  readdir,
  readFile,
  realpath,
  rename,
  stat,
  unlink,
  writeFile,
  type FileHandle,
} from "node:fs/promises";
import path from "node:path";
import {
  isPlainObject,
  parseFontManifestV1,
  validateFetchedFontBytes,
  validateRelativeFontPath,
} from "./manifest.js";
import { inspectSfntHandle, type ParsedSfntFaceHeader } from "./sfnt-header.js";
import { createMemoryFontCache } from "./sources.js";
import {
  DEFAULT_NODE_FONT_BUDGET,
  type FontCache,
  type FontManifestFace,
  type FontManifestFile,
  type FontManifestV1,
  type FontSource,
  type Woff2Decoder,
} from "./types.js";

const DEFAULT_MAX_MANIFEST_BYTES = 4 * 1024 * 1024;
const DEFAULT_MAX_SCAN_DEPTH = 4;
const DEFAULT_MAX_SCAN_FILES = 4096;
const DEFAULT_MAX_TOTAL_SCAN_BYTES = 2 * 1024 * 1024 * 1024;
const DEFAULT_MAX_SINGLE_SYSTEM_FILE_BYTES = 256 * 1024 * 1024;
const DEFAULT_MAX_RANGE_BYTES = 4 * 1024 * 1024;
const HASH_CHUNK_BYTES = 1024 * 1024;

const FONT_EXTS: ReadonlySet<string> = new Set([
  ".ttf",
  ".otf",
  ".ttc",
  ".otc",
]);

function openReadFlags(): number {
  return (
    fsConstants.O_RDONLY |
    (typeof fsConstants.O_NOFOLLOW === "number" ? fsConstants.O_NOFOLLOW : 0)
  );
}

function isWithinRoot(realRoot: string, candidate: string): boolean {
  const prefix = realRoot.endsWith(path.sep)
    ? realRoot
    : `${realRoot}${path.sep}`;
  return candidate === realRoot || candidate.startsWith(prefix);
}

function sha256String(text: string): string {
  return createHash("sha256").update(text).digest("hex");
}

function sha256Buffer(bytes: Uint8Array): string {
  return createHash("sha256").update(bytes).digest("hex");
}

async function hashHandleStreaming(
  handle: FileHandle,
  fileSize: number,
  signal?: AbortSignal,
): Promise<string> {
  const hasher = createHash("sha256");
  const buf = new Uint8Array(Math.min(HASH_CHUNK_BYTES, Math.max(1, fileSize)));
  let pos = 0;
  while (pos < fileSize) {
    signal?.throwIfAborted();
    const toRead = Math.min(buf.byteLength, fileSize - pos);
    const res = await handle.read(buf, 0, toRead, pos);
    if (res.bytesRead === 0) break;
    hasher.update(buf.subarray(0, res.bytesRead));
    pos += res.bytesRead;
  }
  return hasher.digest("hex");
}

async function readHandleExact(
  handle: FileHandle,
  offset: number,
  length: number,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const out = new Uint8Array(length);
  let filled = 0;
  while (filled < length) {
    signal?.throwIfAborted();
    const res = await handle.read(
      out,
      filled,
      length - filled,
      offset + filled,
    );
    if (res.bytesRead === 0) {
      throw new Error(
        `Unexpected EOF reading font bytes at offset ${offset + filled}`,
      );
    }
    filled += res.bytesRead;
  }
  return out;
}

function statVersionToken(info: {
  readonly dev: number;
  readonly ino: number;
  readonly size: number;
  readonly mtimeMs: number;
}): string {
  return `${info.dev}:${info.ino}:${info.size}:${Math.trunc(info.mtimeMs)}`;
}

async function openVerifiedRegularFile(
  rootReal: string,
  candidatePath: string,
): Promise<{
  readonly handle: FileHandle;
  readonly realPath: string;
  readonly info: {
    readonly dev: number;
    readonly ino: number;
    readonly size: number;
    readonly mtimeMs: number;
  };
}> {
  const resolvedReal = await realpath(candidatePath);
  if (!isWithinRoot(rootReal, resolvedReal)) {
    throw new Error(
      `Font path escaped allowed root directory: ${candidatePath}`,
    );
  }
  const handle = await open(resolvedReal, openReadFlags());
  try {
    const info = await handle.stat();
    if (!info.isFile()) {
      throw new Error(`Font path is not a regular file: ${candidatePath}`);
    }
    return {
      handle,
      realPath: resolvedReal,
      info: {
        dev: info.dev,
        ino: info.ino,
        size: info.size,
        mtimeMs: info.mtimeMs,
      },
    };
  } catch (error) {
    await handle.close().catch(() => {});
    throw error;
  }
}

export interface LocalFontPackOptions {
  readonly id?: string | undefined;
  readonly dir: string;
  readonly maxManifestBytes?: number | undefined;
  readonly maxFileBytes?: number | undefined;
  readonly maxRangeBytes?: number | undefined;
  readonly woff2Decoder?: Woff2Decoder | undefined;
}

interface IndexedLocalFile {
  readonly entry: FontManifestFile;
  readonly realPath: string;
  readonly dev: number;
  readonly ino: number;
  readonly size: number;
  readonly mtimeMs: number;
  readonly versionToken: string;
}

/**
 * Offline local directory font pack reading `fonts.manifest.json` and files strictly
 * inside `dir` with realpath confinement, `O_NOFOLLOW`, and SHA-256 verification.
 */
export function localFontPack(options: LocalFontPackOptions): FontSource {
  const id = options.id ?? "local-pack";
  const maxManifestBytes =
    options.maxManifestBytes ?? DEFAULT_MAX_MANIFEST_BYTES;
  const maxFileBytes =
    options.maxFileBytes ?? DEFAULT_NODE_FONT_BUDGET.maxSingleFileBytes;
  const maxRangeBytes = options.maxRangeBytes ?? DEFAULT_MAX_RANGE_BYTES;
  let rootReal: string | undefined;
  const files = new Map<string, IndexedLocalFile>();

  return {
    id,
    kind: "local-pack",
    async loadManifest(signal?: AbortSignal): Promise<string> {
      signal?.throwIfAborted();
      const resolvedRoot = await realpath(options.dir);
      const manifestCandidate = path.join(resolvedRoot, "fonts.manifest.json");
      const opened = await openVerifiedRegularFile(
        resolvedRoot,
        manifestCandidate,
      );
      let text: string;
      try {
        if (opened.info.size > maxManifestBytes) {
          throw new Error(
            `Local fonts.manifest.json exceeds ${maxManifestBytes}-byte limit`,
          );
        }
        const bytes = await readHandleExact(
          opened.handle,
          0,
          opened.info.size,
          signal,
        );
        text = new TextDecoder().decode(bytes);
      } finally {
        await opened.handle.close().catch(() => {});
      }
      const manifest = parseFontManifestV1(text);
      const next = new Map<string, IndexedLocalFile>();
      for (const entry of manifest.files) {
        const rel = validateRelativeFontPath(entry.file, "file");
        const candidate = path.join(resolvedRoot, ...rel.split("/"));
        const fontFile = await openVerifiedRegularFile(resolvedRoot, candidate);
        await fontFile.handle.close().catch(() => {});
        next.set(entry.fileId, {
          entry,
          realPath: fontFile.realPath,
          dev: fontFile.info.dev,
          ino: fontFile.info.ino,
          size: fontFile.info.size,
          mtimeMs: fontFile.info.mtimeMs,
          versionToken: statVersionToken(fontFile.info),
        });
      }
      rootReal = resolvedRoot;
      files.clear();
      for (const [k, v] of next) files.set(k, v);
      return text;
    },
    async fetchFile(fileId: string, signal?: AbortSignal): Promise<Uint8Array> {
      const record = files.get(fileId);
      if (!record || !rootReal) {
        throw new Error(`Unknown local font fileId: ${fileId}`);
      }
      const opened = await openVerifiedRegularFile(rootReal, record.realPath);
      let bytes: Uint8Array;
      try {
        if (opened.info.size > maxFileBytes) {
          throw new Error(
            `Local font "${fileId}" exceeds ${maxFileBytes}-byte limit`,
          );
        }
        if (opened.info.dev !== record.dev || opened.info.ino !== record.ino) {
          throw new Error(`Local font "${fileId}" changed identity since scan`);
        }
        bytes = await readHandleExact(
          opened.handle,
          0,
          opened.info.size,
          signal,
        );
      } finally {
        await opened.handle.close().catch(() => {});
      }
      const verified = await validateFetchedFontBytes(record.entry, bytes, {
        woff2Decoder: options.woff2Decoder,
        signal,
      });
      return verified.bytes;
    },
    async fetchRange(
      fileId: string,
      offset: number,
      length: number,
      etagOrVersion: string,
      signal?: AbortSignal,
    ): Promise<Uint8Array> {
      const record = files.get(fileId);
      if (!record || !rootReal) {
        throw new Error(`Unknown local font fileId: ${fileId}`);
      }
      if (
        etagOrVersion !== record.versionToken &&
        etagOrVersion !== record.entry.fileSha256
      ) {
        throw new Error(`Font version mismatch for local range "${fileId}"`);
      }
      if (
        !Number.isSafeInteger(offset) ||
        offset < 0 ||
        !Number.isSafeInteger(length) ||
        length <= 0 ||
        length > maxRangeBytes ||
        offset + length > record.size
      ) {
        throw new Error(`Invalid range (${offset}, ${length}) for ${fileId}`);
      }
      const opened = await openVerifiedRegularFile(rootReal, record.realPath);
      try {
        if (statVersionToken(opened.info) !== record.versionToken) {
          throw new Error(
            `Local font "${fileId}" changed on disk before range read`,
          );
        }
        return await readHandleExact(opened.handle, offset, length, signal);
      } finally {
        await opened.handle.close().catch(() => {});
      }
    },
  };
}

export interface SystemFontScanLimits {
  readonly maxDepth?: number | undefined;
  readonly maxFiles?: number | undefined;
  readonly maxTotalScanBytes?: number | undefined;
  readonly maxSingleFileBytes?: number | undefined;
  readonly maxRangeBytes?: number | undefined;
  readonly maxFullFetchBytes?: number | undefined;
}

export interface SystemFontsOptions {
  readonly id?: string | undefined;
  readonly dirs?: readonly string[] | undefined;
  readonly cacheDir?: string | undefined;
  readonly limits?: SystemFontScanLimits | undefined;
}

interface ScanHintRecord {
  readonly size: number;
  readonly mtimeMs: number;
  readonly fileSha256: string;
  readonly format: "ttf" | "otf" | "ttc" | "otc";
  readonly faces: readonly ParsedSfntFaceHeader[];
}

function defaultSystemFontDirs(): readonly string[] {
  switch (process.platform) {
    case "darwin":
      return ["/System/Library/Fonts", "/Library/Fonts"];
    case "win32": {
      const windir = process.env.WINDIR ?? "C:\\Windows";
      return [path.join(windir, "Fonts")];
    }
    default:
      return ["/usr/share/fonts", "/usr/local/share/fonts"];
  }
}

const VALID_GENERIC_FAMILIES: ReadonlySet<string> = new Set([
  "sans-serif",
  "serif",
  "monospace",
  "cjk",
  "math",
  "emoji",
  "symbol",
  "unknown",
]);

const VALID_COLOR_KINDS: ReadonlySet<string> = new Set([
  "none",
  "colr-v0",
  "colr-v1",
  "sbix",
  "cbdt",
]);

function isParsedFaceHeader(value: unknown): value is ParsedSfntFaceHeader {
  if (!isPlainObject(value)) return false;
  if (
    typeof value.faceIndex !== "number" ||
    !Number.isSafeInteger(value.faceIndex) ||
    !Array.isArray(value.families) ||
    value.families.length === 0 ||
    !value.families.every((f) => typeof f === "string" && f.length > 0) ||
    !isPlainObject(value.localizedFamilies) ||
    !Object.values(value.localizedFamilies).every(
      (v) => typeof v === "string",
    ) ||
    typeof value.weight !== "number" ||
    typeof value.stretch !== "number" ||
    typeof value.italic !== "boolean" ||
    typeof value.generic !== "string" ||
    !VALID_GENERIC_FAMILIES.has(value.generic) ||
    typeof value.colorKind !== "string" ||
    !VALID_COLOR_KINDS.has(value.colorKind)
  ) {
    return false;
  }
  return true;
}

async function readScanHint(
  cacheDir: string | undefined,
  realPath: string,
  size: number,
  mtimeMs: number,
): Promise<ScanHintRecord | undefined> {
  if (!cacheDir) return undefined;
  try {
    const file = path.join(cacheDir, `${sha256String(realPath)}.json`);
    const raw: unknown = JSON.parse(await readFile(file, "utf8"));
    if (
      !isPlainObject(raw) ||
      raw.size !== size ||
      raw.mtimeMs !== mtimeMs ||
      typeof raw.fileSha256 !== "string" ||
      !/^[0-9a-f]{64}$/.test(raw.fileSha256) ||
      (raw.format !== "ttf" &&
        raw.format !== "otf" &&
        raw.format !== "ttc" &&
        raw.format !== "otc") ||
      !Array.isArray(raw.faces) ||
      !raw.faces.every(isParsedFaceHeader)
    ) {
      return undefined;
    }
    return {
      size,
      mtimeMs,
      fileSha256: raw.fileSha256,
      format: raw.format,
      faces: raw.faces,
    };
  } catch {
    return undefined;
  }
}

async function writeScanHint(
  cacheDir: string | undefined,
  realPath: string,
  record: ScanHintRecord,
): Promise<void> {
  if (!cacheDir) return;
  try {
    await mkdir(cacheDir, { recursive: true });
    const target = path.join(cacheDir, `${sha256String(realPath)}.json`);
    const tmp = `${target}.${process.pid}.${Date.now()}.tmp`;
    await writeFile(tmp, JSON.stringify(record), "utf8");
    await rename(tmp, target);
  } catch {
    /* Incremental scan cache is strictly optional. */
  }
}

/**
 * Read-only OS system font scanner producing a valid v1 `fonts.manifest.json`.
 * Enforces allowlisted directories, anti-symlink-escape (`O_NOFOLLOW` + `realpath`),
 * TOCTOU identity checks, bounded scan limits, and positioned range reads for large TTCs.
 */
export function systemFonts(options: SystemFontsOptions = {}): FontSource {
  const id = options.id ?? "system-fonts";
  const maxDepth = options.limits?.maxDepth ?? DEFAULT_MAX_SCAN_DEPTH;
  const maxFiles = options.limits?.maxFiles ?? DEFAULT_MAX_SCAN_FILES;
  const maxTotalScanBytes =
    options.limits?.maxTotalScanBytes ?? DEFAULT_MAX_TOTAL_SCAN_BYTES;
  const maxSingleFileBytes =
    options.limits?.maxSingleFileBytes ?? DEFAULT_MAX_SINGLE_SYSTEM_FILE_BYTES;
  const maxRangeBytes =
    options.limits?.maxRangeBytes ?? DEFAULT_MAX_RANGE_BYTES;
  const maxFullFetchBytes =
    options.limits?.maxFullFetchBytes ??
    DEFAULT_NODE_FONT_BUDGET.maxSingleFileBytes;

  const indexed = new Map<
    string,
    IndexedLocalFile & { readonly rootReal: string }
  >();

  return {
    id,
    kind: "system",
    async loadManifest(signal?: AbortSignal): Promise<string> {
      const configuredDirs = options.dirs ?? defaultSystemFontDirs();
      const files: FontManifestFile[] = [];
      const faces: FontManifestFace[] = [];
      const next = new Map<
        string,
        IndexedLocalFile & { readonly rootReal: string }
      >();
      let scannedFiles = 0;
      let scannedBytes = 0;

      const walkDir = async (
        rootReal: string,
        rootIdx: number,
        currentDir: string,
        depth: number,
      ): Promise<void> => {
        if (depth > maxDepth || scannedFiles >= maxFiles) return;
        signal?.throwIfAborted();
        let entries;
        try {
          entries = await readdir(currentDir, { withFileTypes: true });
        } catch {
          return;
        }
        entries.sort((a, b) => a.name.localeCompare(b.name));
        for (const dirent of entries) {
          if (scannedFiles >= maxFiles) break;
          signal?.throwIfAborted();
          if (dirent.isSymbolicLink()) continue;
          const full = path.join(currentDir, dirent.name);
          if (dirent.isDirectory()) {
            await walkDir(rootReal, rootIdx, full, depth + 1);
            continue;
          }
          if (!dirent.isFile()) continue;
          const ext = path.extname(dirent.name).toLowerCase();
          if (!FONT_EXTS.has(ext)) continue;

          let opened;
          try {
            opened = await openVerifiedRegularFile(rootReal, full);
          } catch {
            continue;
          }
          try {
            if (
              opened.info.size <= 0 ||
              opened.info.size > maxSingleFileBytes ||
              scannedBytes + opened.info.size > maxTotalScanBytes
            ) {
              continue;
            }
            const fileId = sha256String(opened.realPath).slice(0, 16);
            if (next.has(fileId)) continue;
            const relPosix = path
              .relative(rootReal, opened.realPath)
              .split(path.sep)
              .join("/");
            const safeRel = validateRelativeFontPath(
              `r${rootIdx}/${relPosix}`,
              "file",
            );

            let hint = await readScanHint(
              options.cacheDir,
              opened.realPath,
              opened.info.size,
              opened.info.mtimeMs,
            );
            if (!hint) {
              const parsed = await inspectSfntHandle(
                opened.handle,
                opened.info.size,
              );
              if (!parsed || parsed.faces.length === 0) continue;
              const fileSha256 = await hashHandleStreaming(
                opened.handle,
                opened.info.size,
                signal,
              );
              hint = {
                size: opened.info.size,
                mtimeMs: opened.info.mtimeMs,
                fileSha256,
                format: parsed.format,
                faces: parsed.faces,
              };
              await writeScanHint(options.cacheDir, opened.realPath, hint);
            }
            const entry: FontManifestFile = {
              fileId,
              file: safeRel,
              bytes: opened.info.size,
              format: hint.format,
              fileSha256: hint.fileSha256,
              sfntSha256: hint.fileSha256,
            };
            const versionToken = statVersionToken(opened.info);
            next.set(fileId, {
              entry,
              rootReal,
              realPath: opened.realPath,
              dev: opened.info.dev,
              ino: opened.info.ino,
              size: opened.info.size,
              mtimeMs: opened.info.mtimeMs,
              versionToken,
            });
            files.push(entry);
            for (const face of hint.faces) {
              faces.push({
                faceId: `${fileId}-${face.faceIndex}`,
                fileId,
                faceIndex: face.faceIndex,
                families: face.families,
                ...(Object.keys(face.localizedFamilies).length > 0
                  ? { localizedFamilies: face.localizedFamilies }
                  : {}),
                weight: face.weight,
                stretch: face.stretch,
                italic: face.italic,
                ...(face.axes !== undefined ? { axes: face.axes } : {}),
                generic: face.generic,
                colorKind: face.colorKind,
                ...(face.os2Version !== undefined
                  ? { os2Version: face.os2Version }
                  : {}),
                ...(face.fsTypeRaw !== undefined
                  ? { fsTypeRaw: face.fsTypeRaw }
                  : {}),
              });
            }
            scannedFiles += 1;
            scannedBytes += opened.info.size;
          } finally {
            await opened.handle.close().catch(() => {});
          }
        }
      };

      for (let i = 0; i < configuredDirs.length; i += 1) {
        const dir = configuredDirs[i];
        if (!dir) continue;
        let rootReal: string;
        try {
          rootReal = await realpath(dir);
        } catch {
          continue;
        }
        await walkDir(rootReal, i, rootReal, 0);
      }

      indexed.clear();
      for (const [k, v] of next) indexed.set(k, v);
      const manifest: FontManifestV1 = {
        schemaVersion: 1,
        packId: id,
        version: "1",
        files,
        faces,
      };
      return JSON.stringify(manifest);
    },
    async fetchFile(fileId: string, signal?: AbortSignal): Promise<Uint8Array> {
      const record = indexed.get(fileId);
      if (!record) {
        throw new Error(`Unknown system font fileId: ${fileId}`);
      }
      const opened = await openVerifiedRegularFile(
        record.rootReal,
        record.realPath,
      );
      let bytes: Uint8Array;
      try {
        if (opened.info.dev !== record.dev || opened.info.ino !== record.ino) {
          throw new Error(
            `System font "${fileId}" changed identity since scan`,
          );
        }
        if (opened.info.size > maxFullFetchBytes) {
          throw new Error(
            `System font "${fileId}" (${opened.info.size} bytes) exceeds full fetch limit (${maxFullFetchBytes}); use fetchRange`,
          );
        }
        bytes = await readHandleExact(
          opened.handle,
          0,
          opened.info.size,
          signal,
        );
      } finally {
        await opened.handle.close().catch(() => {});
      }
      const actualSha = sha256Buffer(bytes);
      if (actualSha !== record.entry.fileSha256) {
        throw new Error(
          `System font SHA-256 mismatch for "${fileId}": expected ${record.entry.fileSha256}, got ${actualSha}`,
        );
      }
      return bytes;
    },
    async fetchRange(
      fileId: string,
      offset: number,
      length: number,
      etagOrVersion: string,
      signal?: AbortSignal,
    ): Promise<Uint8Array> {
      const record = indexed.get(fileId);
      if (!record) {
        throw new Error(`Unknown system font fileId: ${fileId}`);
      }
      if (
        etagOrVersion !== record.versionToken &&
        etagOrVersion !== record.entry.fileSha256
      ) {
        throw new Error(`System font version mismatch for "${fileId}"`);
      }
      if (
        !Number.isSafeInteger(offset) ||
        offset < 0 ||
        !Number.isSafeInteger(length) ||
        length <= 0 ||
        length > maxRangeBytes ||
        offset + length > record.size
      ) {
        throw new Error(
          `Invalid system font range (${offset}, ${length}) for ${fileId}`,
        );
      }
      const opened = await openVerifiedRegularFile(
        record.rootReal,
        record.realPath,
      );
      try {
        if (statVersionToken(opened.info) !== record.versionToken) {
          throw new Error(`System font "${fileId}" modified since scan`);
        }
        return await readHandleExact(opened.handle, offset, length, signal);
      } finally {
        await opened.handle.close().catch(() => {});
      }
    },
  };
}

export interface NodeFontCacheOptions {
  readonly dir: string;
  readonly maxBytes?: number | undefined;
}

/**
 * Atomic disk cache keyed by SHA-256 digests with bounded eviction and clean
 * fallback to an in-memory LRU cache on read-only or unavailable filesystems.
 */
export function createNodeFontCache(options: NodeFontCacheOptions): FontCache {
  const maxBytes = options.maxBytes ?? 256 * 1024 * 1024;
  const fallback = createMemoryFontCache(Math.min(maxBytes, 32 * 1024 * 1024));
  let writeSeq = 0;
  let disabled = false;

  const entryPath = (key: string): string =>
    path.join(options.dir, sha256String(key));

  const prune = async (incomingBytes: number): Promise<void> => {
    const names = await readdir(options.dir);
    const entries: { path: string; size: number; mtimeMs: number }[] = [];
    let total = 0;
    for (const name of names) {
      if (!/^[0-9a-f]{64}$/.test(name)) continue;
      const full = path.join(options.dir, name);
      try {
        const info = await stat(full);
        if (!info.isFile()) continue;
        total += info.size;
        entries.push({ path: full, size: info.size, mtimeMs: info.mtimeMs });
      } catch {
        continue;
      }
    }
    if (total + incomingBytes <= maxBytes) return;
    entries.sort((a, b) => a.mtimeMs - b.mtimeMs);
    for (const item of entries) {
      if (total + incomingBytes <= maxBytes) break;
      await unlink(item.path).catch(() => {});
      total -= item.size;
    }
  };

  return {
    async get(key: string): Promise<Uint8Array | undefined> {
      if (!disabled) {
        try {
          const data = await readFile(entryPath(key));
          return new Uint8Array(data);
        } catch {
          /* Fall through to memory fallback on miss or read error. */
        }
      }
      return fallback.get(key);
    },
    async put(key: string, bytes: Uint8Array): Promise<void> {
      if (maxBytes <= 0 || bytes.byteLength > maxBytes) return;
      if (!disabled) {
        const target = entryPath(key);
        const tmp = `${target}.${process.pid}.${++writeSeq}.tmp`;
        try {
          await mkdir(options.dir, { recursive: true });
          await prune(bytes.byteLength);
          await writeFile(tmp, bytes);
          await rename(tmp, target);
          return;
        } catch {
          await unlink(tmp).catch(() => {});
          disabled = true;
        }
      }
      await fallback.put(key, bytes);
    },
    async delete(key: string): Promise<void> {
      if (!disabled) {
        await unlink(entryPath(key)).catch(() => {});
      }
      await fallback.delete?.(key);
    },
  };
}

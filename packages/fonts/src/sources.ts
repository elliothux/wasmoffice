import {
  parseFontManifestV1,
  readBoundedStreamBytes,
  resolveManifestUrl,
  sha256Hex,
  validateFetchedFontBytes,
} from "./manifest.js";
import { resolveBuiltinOfficialDigest } from "./official-catalog.js";
import {
  DEFAULT_BROWSER_FONT_BUDGET,
  type FontCache,
  type FontCacheMeta,
  type FontManifestFace,
  type FontManifestFile,
  type FontManifestV1,
  type FontSource,
  type Woff2Decoder,
} from "./types.js";

const DEFAULT_MAX_MANIFEST_BYTES = 2 * 1024 * 1024;
const DEFAULT_MAX_MEMORY_CACHE_BYTES = 32 * 1024 * 1024;
const DEFAULT_CACHE_NAME = "wasmoffice-fonts-v1";
const CACHE_URL_PREFIX = "https://wasmoffice-font-cache.invalid/";

function isLoopbackHost(hostname: string): boolean {
  const lower = hostname.toLowerCase();
  return (
    lower === "localhost" ||
    lower === "127.0.0.1" ||
    lower === "::1" ||
    lower === "[::1]"
  );
}

function normalizeBaseUrl(raw: string | URL): URL {
  if (raw instanceof URL) {
    const copy = new URL(raw.href);
    if (!copy.pathname.endsWith("/")) copy.pathname = `${copy.pathname}/`;
    return copy;
  }
  const normalized = raw.endsWith("/") ? raw : `${raw}/`;
  if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(normalized)) {
    return new URL(normalized);
  }
  const href = globalThis.location?.href;
  if (!href) {
    throw new Error(
      `Cannot resolve relative URL "${raw}" without baseUrl or location.href`,
    );
  }
  return new URL(normalized, href);
}

function resolveDocumentUrl(raw: string | URL, baseUrl?: string | URL): URL {
  if (raw instanceof URL) return new URL(raw.href);
  if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(raw)) return new URL(raw);
  if (baseUrl !== undefined) {
    return new URL(raw, normalizeBaseUrl(baseUrl));
  }
  const href = globalThis.location?.href;
  if (!href) {
    throw new Error(
      `Cannot resolve relative font manifest URL "${raw}" without baseUrl or location.href`,
    );
  }
  return new URL(raw, href);
}

function assertSafeRemoteUrl(
  url: URL,
  allowOrigins: readonly string[] | undefined,
  allowInsecureLocalhost: boolean,
): void {
  if (url.username !== "" || url.password !== "") {
    throw new Error("Font source URL must not embed credentials");
  }
  const isHttps = url.protocol === "https:";
  const isLoopbackHttp =
    url.protocol === "http:" &&
    allowInsecureLocalhost &&
    isLoopbackHost(url.hostname);
  if (!isHttps && !isLoopbackHttp) {
    throw new Error(
      `Insecure font URL rejected (${url.protocol}//${url.host}); HTTPS is required`,
    );
  }
  if (allowOrigins !== undefined && allowOrigins.length > 0) {
    if (!allowOrigins.includes(url.origin)) {
      throw new Error(`Font URL origin "${url.origin}" is not in allowOrigins`);
    }
  }
}

function formatStrongIfMatch(etag: string): string {
  const trimmed = etag.trim();
  if (trimmed.length === 0 || trimmed.startsWith("W/")) {
    throw new Error("Font range requests require a strong ETag");
  }
  if (trimmed.startsWith('"') && trimmed.endsWith('"') && trimmed.length >= 2) {
    return trimmed;
  }
  if (
    trimmed.includes('"') ||
    trimmed.includes("\r") ||
    trimmed.includes("\n")
  ) {
    throw new Error("Invalid ETag characters for font range request");
  }
  return `"${trimmed}"`;
}

interface RemoteRangeOptions {
  readonly sourceId: string;
  readonly fileId: string;
  readonly url: URL;
  readonly entry: FontManifestFile;
  readonly offset: number;
  readonly length: number;
  readonly etagOrVersion: string;
  readonly maxRangeBytes: number;
  readonly requireStrongEtag: boolean;
  readonly baseHeaders?: HeadersInit | undefined;
  readonly signal?: AbortSignal | undefined;
}

async function fetchRemoteFontRange(
  options: RemoteRangeOptions,
): Promise<Uint8Array> {
  const {
    sourceId,
    fileId,
    url,
    entry,
    offset,
    length,
    etagOrVersion,
    maxRangeBytes,
    requireStrongEtag,
    baseHeaders,
    signal,
  } = options;
  if (
    !Number.isSafeInteger(offset) ||
    offset < 0 ||
    !Number.isSafeInteger(length) ||
    length <= 0 ||
    length > maxRangeBytes ||
    offset + length > entry.bytes
  ) {
    throw new Error(
      `Invalid range request (${offset}, ${length}) for ${fileId}`,
    );
  }
  const headers = new Headers(baseHeaders);
  headers.set("Range", `bytes=${offset}-${offset + length - 1}`);
  const trimmedVersion = etagOrVersion.trim();
  if (requireStrongEtag) {
    headers.set("If-Match", formatStrongIfMatch(trimmedVersion));
  } else if (
    trimmedVersion.length > 0 &&
    !trimmedVersion.startsWith("W/") &&
    trimmedVersion !== entry.fileSha256
  ) {
    headers.set("If-Match", formatStrongIfMatch(trimmedVersion));
  }
  const response = await fetch(url, {
    headers,
    ...(signal ? { signal } : {}),
    redirect: "error",
  });
  if (response.status !== 206) {
    void response.body?.cancel().catch(() => {});
    throw new Error(
      `Expected 206 Partial Content for font range "${fileId}" in "${sourceId}", got ${response.status}`,
    );
  }
  const contentEncoding = (response.headers.get("content-encoding") ?? "")
    .trim()
    .toLowerCase();
  if (contentEncoding.length > 0 && contentEncoding !== "identity") {
    void response.body?.cancel().catch(() => {});
    throw new Error(
      `Unexpected Content-Encoding "${contentEncoding}" for font range "${fileId}"`,
    );
  }
  const expectedRange = `bytes ${offset}-${offset + length - 1}/${entry.bytes}`;
  const contentRange = response.headers.get("content-range")?.trim() ?? "";
  if (contentRange !== expectedRange) {
    void response.body?.cancel().catch(() => {});
    throw new Error(
      `Unexpected Content-Range "${contentRange}" for font range "${fileId}" (expected "${expectedRange}")`,
    );
  }
  const bytes = await readBoundedStreamBytes(
    response,
    length,
    `HTTP font range ${fileId}`,
    signal,
  );
  if (bytes.byteLength !== length) {
    throw new Error(
      `Short range read for font "${fileId}": expected ${length}, got ${bytes.byteLength}`,
    );
  }
  return bytes;
}

function directoryOfUrl(url: URL): URL {
  const dir = new URL(url.href);
  dir.search = "";
  dir.hash = "";
  const lastSlash = dir.pathname.lastIndexOf("/");
  dir.pathname = lastSlash >= 0 ? dir.pathname.slice(0, lastSlash + 1) : "/";
  return dir;
}

/**
 * Simple bounded LRU in-memory font cache returning defensive byte copies.
 */
export function createMemoryFontCache(
  maxBytes = DEFAULT_MAX_MEMORY_CACHE_BYTES,
): FontCache {
  const entries = new Map<string, Uint8Array>();
  let totalBytes = 0;

  return {
    async get(key: string): Promise<Uint8Array | undefined> {
      const hit = entries.get(key);
      if (hit === undefined) return undefined;
      entries.delete(key);
      entries.set(key, hit);
      return hit.slice();
    },
    async put(key: string, bytes: Uint8Array): Promise<void> {
      if (maxBytes <= 0 || bytes.byteLength > maxBytes) return;
      const existing = entries.get(key);
      if (existing !== undefined) {
        totalBytes -= existing.byteLength;
        entries.delete(key);
      }
      while (totalBytes + bytes.byteLength > maxBytes && entries.size > 0) {
        const oldestKey = entries.keys().next().value;
        if (oldestKey === undefined) break;
        const oldest = entries.get(oldestKey);
        entries.delete(oldestKey);
        if (oldest !== undefined) totalBytes -= oldest.byteLength;
      }
      entries.set(key, bytes.slice());
      totalBytes += bytes.byteLength;
    },
    async delete(key: string): Promise<void> {
      const existing = entries.get(key);
      if (existing !== undefined) {
        totalBytes -= existing.byteLength;
        entries.delete(key);
      }
    },
  };
}

/**
 * Browser Cache API wrapper that degrades cleanly to a bounded in-memory LRU cache
 * when Cache API is missing, blocked by privacy settings, or over quota.
 */
export function createBrowserFontCache(
  cacheName = DEFAULT_CACHE_NAME,
  maxFallbackBytes = DEFAULT_MAX_MEMORY_CACHE_BYTES,
): FontCache {
  const fallback = createMemoryFontCache(maxFallbackBytes);
  let disabled = false;

  const openCache = async (): Promise<Cache | undefined> => {
    if (disabled || !globalThis.caches?.open) return undefined;
    try {
      return await globalThis.caches.open(cacheName);
    } catch {
      disabled = true;
      return undefined;
    }
  };

  const cacheRequest = (key: string): string =>
    `${CACHE_URL_PREFIX}${encodeURIComponent(key)}`;

  return {
    async get(key: string): Promise<Uint8Array | undefined> {
      const cache = await openCache();
      if (cache) {
        try {
          const matched = await cache.match(cacheRequest(key));
          if (matched) {
            return new Uint8Array(await matched.arrayBuffer());
          }
        } catch {
          disabled = true;
        }
      }
      return fallback.get(key);
    },
    async put(
      key: string,
      bytes: Uint8Array,
      meta?: FontCacheMeta,
    ): Promise<void> {
      const cache = await openCache();
      if (cache) {
        try {
          const headers = new Headers();
          headers.set(
            "content-type",
            meta?.contentType ?? "application/octet-stream",
          );
          if (meta?.sha256) headers.set("x-wasmoffice-sha256", meta.sha256);
          if (meta?.etag) headers.set("etag", meta.etag);
          const copy = new Uint8Array(bytes.byteLength);
          copy.set(bytes);
          await cache.put(cacheRequest(key), new Response(copy, { headers }));
          return;
        } catch {
          disabled = true;
        }
      }
      await fallback.put(key, bytes, meta);
    },
    async delete(key: string): Promise<void> {
      const cache = await openCache();
      if (cache) {
        try {
          await cache.delete(cacheRequest(key));
        } catch {
          disabled = true;
        }
      }
      await fallback.delete?.(key);
    },
  };
}

export interface BundledCoreFontsOptions {
  readonly id?: string | undefined;
  readonly manifestUrl?: string | URL | undefined;
  readonly baseUrl?: string | URL | undefined;
  readonly trustedManifestSha256?: string | undefined;
  readonly cache?: FontCache | undefined;
  readonly maxManifestBytes?: number | undefined;
  readonly maxFileBytes?: number | undefined;
  readonly woff2Decoder?: Woff2Decoder | undefined;
}

/**
 * Offline fallback font source reading static bundled `fonts.manifest.json`.
 * Never contacts external remote hosts.
 */
export function bundledCoreFonts(
  options: BundledCoreFontsOptions = {},
): FontSource {
  const id = options.id ?? "bundled-core";
  const maxManifestBytes =
    options.maxManifestBytes ?? DEFAULT_MAX_MANIFEST_BYTES;
  const maxFileBytes =
    options.maxFileBytes ?? DEFAULT_BROWSER_FONT_BUDGET.maxSingleFileBytes;
  const files = new Map<
    string,
    { readonly entry: FontManifestFile; readonly url: URL }
  >();
  let manifestDir: URL | undefined;

  return {
    id,
    kind: "embedded",
    async loadManifest(signal?: AbortSignal): Promise<string> {
      const manifestUrl = resolveDocumentUrl(
        options.manifestUrl ?? "fonts/fonts.manifest.json",
        options.baseUrl,
      );
      if (
        options.baseUrl === undefined &&
        globalThis.location?.origin &&
        globalThis.location.origin !== "null" &&
        manifestUrl.origin !== globalThis.location.origin
      ) {
        throw new Error(
          `bundledCoreFonts refuses cross-origin manifest URL without explicit baseUrl: ${manifestUrl.origin}`,
        );
      }
      const response = await fetch(manifestUrl, {
        ...(signal ? { signal } : {}),
        cache: "default",
        redirect: "error",
      });
      if (!response.ok) {
        throw new Error(
          `Failed to load bundled fonts manifest (${response.status}): ${manifestUrl.pathname}`,
        );
      }
      const bytes = await readBoundedStreamBytes(
        response,
        maxManifestBytes,
        "Bundled fonts manifest",
        signal,
      );
      if (options.trustedManifestSha256 !== undefined) {
        const actual = await sha256Hex(bytes);
        if (actual !== options.trustedManifestSha256) {
          throw new Error(
            `Bundled fonts manifest SHA-256 mismatch: expected ${options.trustedManifestSha256}, got ${actual}`,
          );
        }
      }
      const text = new TextDecoder().decode(bytes);
      const manifest = parseFontManifestV1(text);
      manifestDir = directoryOfUrl(manifestUrl);
      files.clear();
      for (const entry of manifest.files) {
        files.set(entry.fileId, {
          entry,
          url: resolveManifestUrl(manifestDir, entry.file),
        });
      }
      return text;
    },
    async fetchFile(fileId: string, signal?: AbortSignal): Promise<Uint8Array> {
      const target = files.get(fileId);
      if (!target) {
        throw new Error(`Unknown bundled font fileId: ${fileId}`);
      }
      const response = await fetch(target.url, {
        ...(signal ? { signal } : {}),
        cache: "default",
        redirect: "error",
      });
      if (!response.ok) {
        throw new Error(
          `Failed to load bundled font "${fileId}" (${response.status})`,
        );
      }
      const bytes = await readBoundedStreamBytes(
        response,
        Math.min(maxFileBytes, target.entry.bytes),
        `Bundled font ${fileId}`,
        signal,
      );
      const verified = await validateFetchedFontBytes(target.entry, bytes, {
        woff2Decoder: options.woff2Decoder,
        signal,
      });
      return verified.bytes;
    },
  };
}

export interface HttpFontPackOptions {
  readonly id?: string | undefined;
  readonly manifestUrl: string | URL;
  readonly headers?: Readonly<Record<string, string>> | undefined;
  readonly allowOrigins?: readonly string[] | undefined;
  readonly allowInsecureLocalhost?: boolean | undefined;
  readonly cache?: FontCache | undefined;
  readonly maxManifestBytes?: number | undefined;
  readonly maxFileBytes?: number | undefined;
  readonly maxRangeBytes?: number | undefined;
  readonly woff2Decoder?: Woff2Decoder | undefined;
  readonly trustedManifestSha256?: string | undefined;
}

/**
 * Remote HTTP(S) font pack adapter with HTTPS enforcement, `redirect: "error"`,
 * streaming byte caps, SHA-256 verification, and strong-ETag `fetchRange`.
 */
export function httpFontPack(options: HttpFontPackOptions): FontSource {
  const id = options.id ?? "http-pack";
  const allowInsecureLocalhost = options.allowInsecureLocalhost === true;
  const maxManifestBytes =
    options.maxManifestBytes ?? DEFAULT_MAX_MANIFEST_BYTES;
  const maxFileBytes =
    options.maxFileBytes ?? DEFAULT_BROWSER_FONT_BUDGET.maxSingleFileBytes;
  const maxRangeBytes = options.maxRangeBytes ?? 4 * 1024 * 1024;
  const manifestUrl = resolveDocumentUrl(options.manifestUrl);
  assertSafeRemoteUrl(
    manifestUrl,
    options.allowOrigins,
    allowInsecureLocalhost,
  );
  const files = new Map<
    string,
    { readonly entry: FontManifestFile; readonly url: URL }
  >();

  return {
    id,
    kind: "http-pack",
    async loadManifest(signal?: AbortSignal): Promise<string> {
      const response = await fetch(manifestUrl, {
        ...(signal ? { signal } : {}),
        ...(options.headers ? { headers: new Headers(options.headers) } : {}),
        redirect: "error",
      });
      if (!response.ok) {
        throw new Error(
          `Failed to load font pack manifest (${response.status}): ${manifestUrl.origin}${manifestUrl.pathname}`,
        );
      }
      const bytes = await readBoundedStreamBytes(
        response,
        maxManifestBytes,
        "HTTP font pack manifest",
        signal,
      );
      if (options.trustedManifestSha256 !== undefined) {
        const actual = await sha256Hex(bytes);
        if (actual !== options.trustedManifestSha256) {
          throw new Error(
            `HTTP font pack manifest SHA-256 mismatch: expected ${options.trustedManifestSha256}, got ${actual}`,
          );
        }
      }
      const text = new TextDecoder().decode(bytes);
      const manifest = parseFontManifestV1(text);
      const baseDir = directoryOfUrl(manifestUrl);
      files.clear();
      for (const entry of manifest.files) {
        const url = resolveManifestUrl(baseDir, entry.file);
        assertSafeRemoteUrl(url, options.allowOrigins, allowInsecureLocalhost);
        files.set(entry.fileId, { entry, url });
      }
      return text;
    },
    async fetchFile(fileId: string, signal?: AbortSignal): Promise<Uint8Array> {
      const target = files.get(fileId);
      if (!target) {
        throw new Error(`Unknown font fileId "${fileId}" in source "${id}"`);
      }
      const cacheKey = `http-pack:${id}:${target.entry.fileSha256}`;
      if (options.cache) {
        try {
          const cached = await options.cache.get(cacheKey);
          if (cached !== undefined) {
            const verified = await validateFetchedFontBytes(
              target.entry,
              cached,
              {
                woff2Decoder: options.woff2Decoder,
                signal,
              },
            );
            return verified.bytes;
          }
        } catch {
          /* Ignore unreadable cache entry and refetch from origin. */
        }
      }
      const response = await fetch(target.url, {
        ...(signal ? { signal } : {}),
        ...(options.headers ? { headers: new Headers(options.headers) } : {}),
        redirect: "error",
      });
      if (!response.ok) {
        throw new Error(
          `Failed to fetch font "${fileId}" (${response.status})`,
        );
      }
      const bytes = await readBoundedStreamBytes(
        response,
        Math.min(maxFileBytes, target.entry.bytes),
        `HTTP font ${fileId}`,
        signal,
      );
      const verified = await validateFetchedFontBytes(target.entry, bytes, {
        woff2Decoder: options.woff2Decoder,
        signal,
      });
      if (options.cache) {
        try {
          await options.cache.put(cacheKey, bytes, {
            sha256: verified.fileSha256,
            sourceKind: "http-pack",
          });
        } catch {
          /* Degrade cleanly on quota/security errors. */
        }
      }
      return verified.bytes;
    },
    async fetchRange(
      fileId: string,
      offset: number,
      length: number,
      etagOrVersion: string,
      signal?: AbortSignal,
    ): Promise<Uint8Array> {
      const target = files.get(fileId);
      if (!target) {
        throw new Error(`Unknown font fileId "${fileId}" in source "${id}"`);
      }
      return fetchRemoteFontRange({
        sourceId: id,
        fileId,
        url: target.url,
        entry: target.entry,
        offset,
        length,
        etagOrVersion,
        maxRangeBytes,
        requireStrongEtag: true,
        baseHeaders: options.headers,
        signal,
      });
    },
  };
}

export interface OfficialFontPacksOptions {
  readonly id?: string | undefined;
  readonly packs: readonly string[];
  readonly origin?: string | URL | undefined;
  readonly version?: string | undefined;
  readonly manifestUrls?: Readonly<Record<string, string | URL>> | undefined;
  readonly trustedDigests?: Readonly<Record<string, string>> | undefined;
  readonly allowInsecureLocalhost?: boolean | undefined;
  readonly cache?: FontCache | undefined;
  readonly maxManifestBytes?: number | undefined;
  readonly maxFileBytes?: number | undefined;
  readonly maxRangeBytes?: number | undefined;
  readonly woff2Decoder?: Woff2Decoder | undefined;
}

function buildOfficialManifestUrl(
  packId: string,
  options: OfficialFontPacksOptions,
): URL {
  const explicit = options.manifestUrls?.[packId];
  if (explicit !== undefined) {
    return resolveDocumentUrl(explicit);
  }
  if (options.origin === undefined || options.version === undefined) {
    throw new Error(
      `officialFontPacks is offline by default; provide origin+version or explicit manifestUrls for pack "${packId}"`,
    );
  }
  const base = normalizeBaseUrl(options.origin);
  return resolveManifestUrl(
    base,
    `${encodeURIComponent(options.version)}/${encodeURIComponent(packId)}/fonts.manifest.json`,
  );
}

/**
 * Official WasmOffice font pack source.
 * Strictly offline unless `origin` + `version` (or explicit `manifestUrls`) are provided.
 */
export function officialFontPacks(
  options: OfficialFontPacksOptions,
): FontSource {
  const id = options.id ?? "official-packs";
  const allowInsecureLocalhost = options.allowInsecureLocalhost === true;
  const maxManifestBytes =
    options.maxManifestBytes ?? DEFAULT_MAX_MANIFEST_BYTES;
  const maxFileBytes =
    options.maxFileBytes ?? DEFAULT_BROWSER_FONT_BUDGET.maxSingleFileBytes;
  const maxRangeBytes =
    options.maxRangeBytes ?? DEFAULT_BROWSER_FONT_BUDGET.maxBitmapBatchBytes;
  const files = new Map<
    string,
    {
      readonly packId: string;
      readonly entry: FontManifestFile;
      readonly url: URL;
      readonly digestVerified: boolean;
    }
  >();

  return {
    id,
    kind: "official-pack",
    async loadManifest(signal?: AbortSignal): Promise<string> {
      if (options.packs.length === 0) {
        const empty: FontManifestV1 = {
          schemaVersion: 1,
          packId: id,
          version: options.version ?? "0",
          files: [],
          faces: [],
        };
        return JSON.stringify(empty);
      }
      const namespace = options.packs.length > 1;
      const mergedFiles: FontManifestFile[] = [];
      const mergedFaces: FontManifestFace[] = [];
      const nextMap = new Map<
        string,
        {
          readonly packId: string;
          readonly entry: FontManifestFile;
          readonly url: URL;
          readonly digestVerified: boolean;
        }
      >();
      let singleText: string | undefined;

      for (const packId of options.packs) {
        const manifestUrl = buildOfficialManifestUrl(packId, options);
        assertSafeRemoteUrl(manifestUrl, undefined, allowInsecureLocalhost);
        const response = await fetch(manifestUrl, {
          ...(signal ? { signal } : {}),
          redirect: "error",
        });
        if (!response.ok) {
          throw new Error(
            `Failed to load official font pack "${packId}" (${response.status})`,
          );
        }
        const bytes = await readBoundedStreamBytes(
          response,
          maxManifestBytes,
          `Official font pack manifest ${packId}`,
          signal,
        );
        const trustedDigest =
          options.trustedDigests?.[packId] ??
          (options.manifestUrls?.[packId] === undefined
            ? resolveBuiltinOfficialDigest(
                options.origin,
                options.version,
                packId,
              )
            : undefined);
        if (trustedDigest !== undefined) {
          const actual = await sha256Hex(bytes);
          if (actual !== trustedDigest) {
            throw new Error(
              `Official font pack "${packId}" manifest SHA-256 mismatch: expected ${trustedDigest}, got ${actual}`,
            );
          }
        }
        const text = new TextDecoder().decode(bytes);
        const manifest = parseFontManifestV1(text);
        const baseDir = directoryOfUrl(manifestUrl);
        if (!namespace) singleText = text;
        for (const file of manifest.files) {
          const fileUrl = resolveManifestUrl(baseDir, file.file);
          assertSafeRemoteUrl(fileUrl, undefined, allowInsecureLocalhost);
          const mergedId = namespace ? `${packId}/${file.fileId}` : file.fileId;
          const mergedPath = namespace ? `${packId}/${file.file}` : file.file;
          const mergedEntry: FontManifestFile = {
            ...file,
            fileId: mergedId,
            file: mergedPath,
          };
          nextMap.set(mergedId, {
            packId,
            entry: mergedEntry,
            url: fileUrl,
            digestVerified: trustedDigest !== undefined,
          });
          mergedFiles.push(mergedEntry);
        }
        for (const face of manifest.faces) {
          mergedFaces.push({
            ...face,
            faceId: namespace ? `${packId}/${face.faceId}` : face.faceId,
            fileId: namespace ? `${packId}/${face.fileId}` : face.fileId,
          });
        }
      }
      files.clear();
      for (const [k, v] of nextMap) files.set(k, v);
      if (!namespace && singleText !== undefined) {
        return singleText;
      }
      const merged: FontManifestV1 = {
        schemaVersion: 1,
        packId: id,
        version: options.version ?? "1",
        files: mergedFiles,
        faces: mergedFaces,
      };
      return JSON.stringify(merged);
    },
    async fetchFile(fileId: string, signal?: AbortSignal): Promise<Uint8Array> {
      const target = files.get(fileId);
      if (!target) {
        throw new Error(`Unknown official font fileId: ${fileId}`);
      }
      const cacheKey = `official-pack:${target.packId}:${target.entry.fileSha256}`;
      if (options.cache) {
        try {
          const cached = await options.cache.get(cacheKey);
          if (cached !== undefined) {
            const verified = await validateFetchedFontBytes(
              target.entry,
              cached,
              {
                woff2Decoder: options.woff2Decoder,
                signal,
              },
            );
            return verified.bytes;
          }
        } catch {
          /* Ignore unreadable cache entry and refetch. */
        }
      }
      const response = await fetch(target.url, {
        ...(signal ? { signal } : {}),
        redirect: "error",
      });
      if (!response.ok) {
        throw new Error(
          `Failed to fetch official font "${fileId}" (${response.status})`,
        );
      }
      const bytes = await readBoundedStreamBytes(
        response,
        Math.min(maxFileBytes, target.entry.bytes),
        `Official font ${fileId}`,
        signal,
      );
      const verified = await validateFetchedFontBytes(target.entry, bytes, {
        woff2Decoder: options.woff2Decoder,
        signal,
      });
      if (options.cache) {
        try {
          await options.cache.put(cacheKey, bytes, {
            sha256: verified.fileSha256,
            sourceKind: "official-pack",
          });
        } catch {
          /* Degrade cleanly on cache failure. */
        }
      }
      return verified.bytes;
    },
    async fetchRange(
      fileId: string,
      offset: number,
      length: number,
      etagOrVersion: string,
      signal?: AbortSignal,
    ): Promise<Uint8Array> {
      const target = files.get(fileId);
      if (!target) {
        throw new Error(`Unknown official font fileId: ${fileId}`);
      }
      return fetchRemoteFontRange({
        sourceId: id,
        fileId,
        url: target.url,
        entry: target.entry,
        offset,
        length,
        etagOrVersion,
        maxRangeBytes,
        requireStrongEtag: !target.digestVerified,
        signal,
      });
    },
  };
}

interface LocalFontDataLike {
  readonly family: string;
  readonly fullName: string;
  readonly postscriptName: string;
  readonly style: string;
  blob(): Promise<Blob>;
}

type QueryLocalFontsFn = () => Promise<readonly LocalFontDataLike[]>;

function getQueryLocalFonts(): QueryLocalFontsFn | undefined {
  const candidate = (globalThis as { queryLocalFonts?: unknown })
    .queryLocalFonts;
  return typeof candidate === "function"
    ? (candidate as QueryLocalFontsFn)
    : undefined;
}

export interface BrowserLocalFontsOptions {
  readonly id?: string | undefined;
  readonly filter?:
    | ((font: {
        readonly family: string;
        readonly fullName: string;
        readonly postscriptName: string;
        readonly style: string;
      }) => boolean)
    | undefined;
}

/**
 * Chromium `queryLocalFonts()` adapter. Never prompts on import; only calls the
 * browser API when `loadManifest()` is explicitly invoked (typically from a user gesture).
 */
export function browserLocalFonts(
  options: BrowserLocalFontsOptions = {},
): FontSource {
  const id = options.id ?? "browser-local";
  const handles = new Map<string, LocalFontDataLike>();

  return {
    id,
    kind: "browser-local",
    async loadManifest(signal?: AbortSignal): Promise<string> {
      signal?.throwIfAborted();
      const query = getQueryLocalFonts();
      if (!query) {
        const empty: FontManifestV1 = {
          schemaVersion: 1,
          packId: id,
          version: "1",
          files: [],
          faces: [],
        };
        return JSON.stringify(empty);
      }
      const list = await query.call(globalThis);
      signal?.throwIfAborted();
      handles.clear();
      const files: FontManifestFile[] = [];
      const faces: FontManifestFace[] = [];
      for (let i = 0; i < list.length; i += 1) {
        const item = list[i];
        if (!item) continue;
        if (options.filter && !options.filter(item)) continue;
        const blob = await item.blob();
        const bytes = new Uint8Array(await blob.arrayBuffer());
        const fileSha256 = await sha256Hex(bytes);
        const fileId = `local-${i}-${item.postscriptName.replace(/[^a-zA-Z0-9_-]/g, "_")}`;
        handles.set(fileId, item);
        files.push({
          fileId,
          file: `${fileId}.ttf`,
          bytes: bytes.byteLength,
          format: "ttf",
          fileSha256,
        });
        const styleLower = item.style.toLowerCase();
        const italic =
          styleLower.includes("italic") || styleLower.includes("oblique");
        const weight = styleLower.includes("bold")
          ? 700
          : styleLower.includes("light")
            ? 300
            : 400;
        faces.push({
          faceId: fileId,
          fileId,
          faceIndex: 0,
          families: [item.family],
          weight,
          stretch: 100,
          italic,
        });
      }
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
      signal?.throwIfAborted();
      const handle = handles.get(fileId);
      if (!handle) {
        throw new Error(`Unknown browser-local font fileId: ${fileId}`);
      }
      const blob = await handle.blob();
      signal?.throwIfAborted();
      return new Uint8Array(await blob.arrayBuffer());
    },
  };
}

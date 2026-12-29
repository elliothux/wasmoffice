import {
  parseFontManifestV1,
  readBoundedStreamBytes,
  validateFetchedFontBytes,
} from "./manifest.js";
import {
  DEFAULT_NODE_FONT_BUDGET,
  type FontCache,
  type FontManifestFile,
  type FontSource,
  type Woff2Decoder,
} from "./types.js";

const DEFAULT_MAX_MANIFEST_BYTES = 4 * 1024 * 1024;
const DEFAULT_MAX_RANGE_BYTES = 4 * 1024 * 1024;

function isLoopbackHost(hostname: string): boolean {
  const lower = hostname.toLowerCase();
  return (
    lower === "localhost" ||
    lower === "127.0.0.1" ||
    lower === "::1" ||
    lower === "[::1]"
  );
}

function normalizeApiBase(raw: string | URL): string {
  const str = raw instanceof URL ? raw.href : raw;
  const trimmed = str.replace(/\/+$/, "");
  if (trimmed.startsWith("/")) {
    if (
      trimmed.includes("..") ||
      trimmed.includes("\\") ||
      trimmed.includes("?")
    ) {
      throw new Error(`Invalid relative DSH apiBase: ${trimmed}`);
    }
    return trimmed;
  }
  const parsed = new URL(trimmed);
  if (parsed.username !== "" || parsed.password !== "") {
    throw new Error("DSH apiBase must not embed credentials");
  }
  if (
    parsed.protocol !== "https:" &&
    !(parsed.protocol === "http:" && isLoopbackHost(parsed.hostname))
  ) {
    throw new Error(
      `DSH font apiBase requires HTTPS or loopback HTTP, got ${parsed.protocol}//${parsed.host}`,
    );
  }
  return `${parsed.origin}${parsed.pathname.replace(/\/+$/, "")}`;
}

export interface DshHostFontsOptions {
  readonly id?: string | undefined;
  readonly apiBase: string | URL;
  readonly sessionId?: string | undefined;
  readonly headers?: Readonly<Record<string, string>> | undefined;
  /** Accepted for API symmetry; DSH host fonts are never persisted to public caches. */
  readonly cache?: FontCache | undefined;
  readonly maxManifestBytes?: number | undefined;
  readonly maxFileBytes?: number | undefined;
  readonly maxRangeBytes?: number | undefined;
  readonly woff2Decoder?: Woff2Decoder | undefined;
}

/**
 * Client adapter for owner-only DSH host font endpoints under `apiBase/fonts/*`.
 * Sends `redirect: "error"` and `cache: "no-store"`, enforces streaming byte caps,
 * and never persists host fonts into a public persistent cache.
 */
export function dshHostFonts(options: DshHostFontsOptions): FontSource {
  const id = options.id ?? "dsh-host";
  const base = normalizeApiBase(options.apiBase);
  const maxManifestBytes =
    options.maxManifestBytes ?? DEFAULT_MAX_MANIFEST_BYTES;
  const maxFileBytes =
    options.maxFileBytes ?? DEFAULT_NODE_FONT_BUDGET.maxSingleFileBytes;
  const maxRangeBytes = options.maxRangeBytes ?? DEFAULT_MAX_RANGE_BYTES;
  const files = new Map<string, FontManifestFile>();

  const appendSessionParam = (params: URLSearchParams): void => {
    if (options.sessionId !== undefined && options.sessionId.length > 0) {
      params.set("sessionId", options.sessionId);
    }
  };

  return {
    id,
    kind: "dsh-host",
    async loadManifest(signal?: AbortSignal): Promise<string> {
      const params = new URLSearchParams();
      appendSessionParam(params);
      const query = params.toString();
      const url = `${base}/fonts/catalog${query ? `?${query}` : ""}`;
      const response = await fetch(url, {
        ...(signal ? { signal } : {}),
        ...(options.headers ? { headers: new Headers(options.headers) } : {}),
        cache: "no-store",
        redirect: "error",
      });
      if (!response.ok) {
        throw new Error(
          `Failed to load DSH host font catalog (${response.status})`,
        );
      }
      const bytes = await readBoundedStreamBytes(
        response,
        maxManifestBytes,
        "DSH font catalog",
        signal,
      );
      const text = new TextDecoder().decode(bytes);
      const manifest = parseFontManifestV1(text);
      files.clear();
      for (const entry of manifest.files) {
        files.set(entry.fileId, entry);
      }
      return text;
    },
    async fetchFile(fileId: string, signal?: AbortSignal): Promise<Uint8Array> {
      const entry = files.get(fileId);
      if (!entry) {
        throw new Error(`Unknown DSH host font fileId: ${fileId}`);
      }
      const params = new URLSearchParams();
      appendSessionParam(params);
      const query = params.toString();
      const url = `${base}/fonts/file/${encodeURIComponent(fileId)}${query ? `?${query}` : ""}`;
      const response = await fetch(url, {
        ...(signal ? { signal } : {}),
        ...(options.headers ? { headers: new Headers(options.headers) } : {}),
        cache: "no-store",
        redirect: "error",
      });
      if (!response.ok) {
        throw new Error(
          `Failed to fetch DSH host font "${fileId}" (${response.status})`,
        );
      }
      const bytes = await readBoundedStreamBytes(
        response,
        Math.min(maxFileBytes, entry.bytes),
        `DSH host font ${fileId}`,
        signal,
      );
      const verified = await validateFetchedFontBytes(entry, bytes, {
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
      const entry = files.get(fileId);
      if (!entry) {
        throw new Error(`Unknown DSH host font fileId: ${fileId}`);
      }
      if (
        !Number.isSafeInteger(offset) ||
        offset < 0 ||
        !Number.isSafeInteger(length) ||
        length <= 0 ||
        length > maxRangeBytes ||
        offset + length > entry.bytes
      ) {
        throw new Error(
          `Invalid DSH font range (${offset}, ${length}) for ${fileId}`,
        );
      }
      const params = new URLSearchParams();
      appendSessionParam(params);
      params.set("fileKey", fileId);
      params.set("offset", String(offset));
      params.set("length", String(length));
      params.set("ver", etagOrVersion);
      const url = `${base}/fonts/range?${params.toString()}`;
      const response = await fetch(url, {
        ...(signal ? { signal } : {}),
        ...(options.headers ? { headers: new Headers(options.headers) } : {}),
        cache: "no-store",
        redirect: "error",
      });
      if (!response.ok) {
        throw new Error(
          `Failed to fetch DSH host font range "${fileId}" (${response.status})`,
        );
      }
      const bytes = await readBoundedStreamBytes(
        response,
        length,
        `DSH host font range ${fileId}`,
        signal,
      );
      if (bytes.byteLength !== length) {
        throw new Error(
          `Short DSH font range read for "${fileId}": expected ${length}, got ${bytes.byteLength}`,
        );
      }
      return bytes;
    },
  };
}

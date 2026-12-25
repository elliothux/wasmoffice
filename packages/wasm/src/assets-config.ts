import { sdkVersion } from "@wasmoffice/wasm/engine-source";
import { DocumentError } from "./abi/session.js";
import type { EngineHandle } from "./loader.js";

export const maxFontBytes = 32 * 1024 * 1024;
export const maxFontCount = 64;
export const maxTotalFontBytes = 64 * 1024 * 1024;

export interface BrowserEditorResources {
  readonly engine: EngineHandle;
  readonly workerUrl: URL;
  readonly fonts: readonly {
    readonly identity: string;
    readonly bytes: Uint8Array;
  }[];
  readonly profile: Readonly<Record<string, string>>;
}

export interface StaticAssetsOptions {
  readonly directory: string | URL;
  readonly fonts?: BrowserEditorResources["fonts"];
  readonly fontIdentities?: readonly string[];
  readonly profile?: Readonly<Record<string, string>>;
}

export interface CdnAssetsOptions {
  readonly origin: string | URL;
  readonly version: string;
  readonly pathPrefix?: string;
  /** Optional same-origin Worker script URL when loading engines/fonts from a cross-origin CDN. */
  readonly workerUrl?: string | URL;
  readonly fonts?: BrowserEditorResources["fonts"];
  readonly fontIdentities?: readonly string[];
  readonly profile?: Readonly<Record<string, string>>;
}

export interface StaticAssetsConfig {
  readonly kind: "static";
  readonly directory: string | URL;
  readonly fonts?: BrowserEditorResources["fonts"];
  readonly fontIdentities?: readonly string[];
  readonly profile?: Readonly<Record<string, string>>;
}

export interface CdnAssetsConfig {
  readonly kind: "cdn";
  readonly origin: URL;
  readonly version: string;
  readonly pathPrefix: string;
  readonly directory: URL;
  /** Optional validated same-origin Worker script URL override for cross-origin CDN setups. */
  readonly workerUrl?: URL;
  readonly fonts?: BrowserEditorResources["fonts"];
  readonly fontIdentities?: readonly string[];
  readonly profile?: Readonly<Record<string, string>>;
}

export type EditorResourceInput =
  | BrowserEditorResources
  | StaticAssetsConfig
  | CdnAssetsConfig
  | { readonly directory: string | URL };

export type InspectResourceInput =
  | EditorResourceInput
  | {
      readonly directory?: string | URL;
      readonly origin?: string | URL;
      readonly version?: string;
      readonly pathPrefix?: string;
      readonly workerUrl?: string | URL;
    };

export function isPlainObject(
  value: unknown,
): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function sanitizeResourceUrl(url: URL): string {
  const clean = new URL(url.href);
  clean.username = "";
  clean.password = "";
  clean.search = "";
  clean.hash = "";
  return clean.href;
}

export function currentPageOrigin(): string | undefined {
  const origin = globalThis.location?.origin;
  return typeof origin === "string" && origin.length > 0 && origin !== "null"
    ? origin
    : undefined;
}

export function validateSameOriginWorkerUrl(
  raw: string | URL,
  label: string,
): URL {
  let url: URL;
  try {
    if (raw instanceof URL) {
      url = new URL(raw.href);
    } else if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(raw)) {
      url = new URL(raw);
    } else if (globalThis.location?.href) {
      url = new URL(raw, globalThis.location.href);
    } else {
      throw new Error("Relative workerUrl requires location.href");
    }
  } catch (cause) {
    throw new DocumentError(
      "engine-load",
      `Invalid ${label}: ${String(raw)}`,
      "worker",
      -1,
      "worker",
      { cause },
    );
  }
  const safeHref = sanitizeResourceUrl(url);
  if (
    (url.protocol !== "https:" && url.protocol !== "http:") ||
    url.username !== "" ||
    url.password !== "" ||
    url.search !== "" ||
    url.hash !== ""
  ) {
    throw new DocumentError(
      "engine-load",
      `Unsafe ${label}: ${safeHref}`,
      "worker",
      -1,
      "worker",
      { resource: safeHref },
    );
  }
  const pageOrigin = currentPageOrigin();
  if (pageOrigin !== undefined && url.origin !== pageOrigin) {
    throw new DocumentError(
      "engine-load",
      `Cross-origin ${label} (${safeHref}) violates browser same-origin Worker policy (expected origin ${pageOrigin}).`,
      "worker",
      -1,
      "worker",
      { resource: safeHref },
    );
  }
  return url;
}

export function validateOverrideFonts(
  fonts: BrowserEditorResources["fonts"] | undefined,
): void {
  if (fonts === undefined) return;
  if (!Array.isArray(fonts) || fonts.length > maxFontCount) {
    throw new DocumentError(
      "engine-load",
      `Font override exceeds ${maxFontCount}-font limit.`,
      "font",
      -1,
      "font",
    );
  }
  let totalBytes = 0;
  for (const font of fonts) {
    if (
      typeof font.identity !== "string" ||
      font.identity.length === 0 ||
      !(font.bytes instanceof Uint8Array) ||
      font.bytes.byteLength > maxFontBytes
    ) {
      throw new DocumentError(
        "engine-load",
        "Invalid font override entry.",
        "font",
        -1,
        "font",
      );
    }
    totalBytes += font.bytes.byteLength;
    if (totalBytes > maxTotalFontBytes) {
      throw new DocumentError(
        "engine-load",
        `Font overrides exceed ${maxTotalFontBytes}-byte total limit.`,
        "font",
        -1,
        "font",
      );
    }
  }
}

export function validateOverrideProfile(
  profile: Readonly<Record<string, string>> | undefined,
): void {
  if (profile === undefined) return;
  if (!isPlainObject(profile)) {
    throw new DocumentError(
      "engine-load",
      "Invalid font profile override: expected object.",
      "font",
      -1,
      "font",
    );
  }
  for (const [key, value] of Object.entries(profile)) {
    if (typeof value !== "string" || value.length === 0) {
      throw new DocumentError(
        "engine-load",
        `Invalid font profile override entry "${key}".`,
        "font",
        -1,
        "font",
      );
    }
  }
}

export function validateFontIdentities(
  identities: readonly string[] | undefined,
): readonly string[] | undefined {
  if (identities === undefined) return undefined;
  if (
    !Array.isArray(identities) ||
    identities.length === 0 ||
    identities.length > maxFontCount
  ) {
    throw new DocumentError(
      "engine-load",
      `fontIdentities must be a non-empty array with at most ${maxFontCount} entries.`,
      "font",
      -1,
      "font",
    );
  }
  const seen = new Set<string>();
  const copy: string[] = [];
  for (const identity of identities) {
    if (typeof identity !== "string" || identity.length === 0) {
      throw new DocumentError(
        "engine-load",
        "fontIdentities entries must be non-empty strings.",
        "font",
        -1,
        "font",
      );
    }
    if (seen.has(identity)) {
      throw new DocumentError(
        "engine-load",
        `Duplicate font identity "${identity}" in fontIdentities.`,
        "font",
        -1,
        "font",
      );
    }
    seen.add(identity);
    copy.push(identity);
  }
  return Object.freeze(copy);
}

/** Configure explicit local/same-origin static SDK assets without contacting any remote CDN. */
export function staticAssets(options: StaticAssetsOptions): StaticAssetsConfig {
  const dir = options.directory;
  if (!(dir instanceof URL) && (typeof dir !== "string" || dir.trim() === "")) {
    throw new DocumentError(
      "engine-load",
      "staticAssets requires a non-empty directory string or URL.",
      "",
      -1,
      "engine",
    );
  }
  if (options.fonts !== undefined && options.fontIdentities !== undefined) {
    throw new DocumentError(
      "engine-load",
      "Cannot specify both fonts and fontIdentities.",
      "font",
      -1,
      "font",
    );
  }
  validateOverrideFonts(options.fonts);
  const fontIdentities = validateFontIdentities(options.fontIdentities);
  validateOverrideProfile(options.profile);
  return Object.freeze({
    kind: "static",
    directory: dir,
    ...(options.fonts !== undefined ? { fonts: options.fonts } : {}),
    ...(fontIdentities !== undefined ? { fontIdentities } : {}),
    ...(options.profile !== undefined ? { profile: options.profile } : {}),
  });
}

function normalizeCdnPrefix(pathPrefix: string | undefined): string {
  const raw = pathPrefix ?? "/wasmoffice";
  if (
    typeof raw !== "string" ||
    raw.includes("\\") ||
    raw.includes("\0") ||
    raw.includes("?") ||
    raw.includes("#") ||
    /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(raw)
  ) {
    throw new DocumentError(
      "engine-load",
      `Invalid CDN asset pathPrefix: ${String(raw)}`,
      "",
      -1,
      "engine",
    );
  }
  const trimmed = raw.replace(/^\/+|\/+$/g, "");
  if (trimmed === "") return "";
  const segments = trimmed.split("/");
  if (segments.some((seg) => seg === "" || seg === "." || seg === "..")) {
    throw new DocumentError(
      "engine-load",
      `Unsafe CDN asset pathPrefix: ${raw}`,
      "",
      -1,
      "engine",
    );
  }
  return `/${segments.join("/")}`;
}

/**
 * Configure explicit version-pinned remote CDN SDK assets.
 * Rejects missing or mismatched versions before any network call.
 * Note: browsers forbid constructing `new Worker(url)` cross-origin; pass a
 * same-origin `workerUrl` when using a cross-origin CDN in browser environments.
 */
export function cdnAssets(options: CdnAssetsOptions): CdnAssetsConfig {
  if (typeof options.version !== "string" || options.version !== sdkVersion) {
    throw new DocumentError(
      "engine-load",
      `Incompatible CDN asset version "${String(options.version)}"; expected ${sdkVersion}.`,
      "",
      -1,
      "engine",
    );
  }
  let originUrl: URL;
  try {
    originUrl =
      options.origin instanceof URL
        ? new URL(options.origin.href)
        : new URL(options.origin);
  } catch (cause) {
    throw new DocumentError(
      "engine-load",
      `Invalid CDN origin URL: ${String(options.origin)}`,
      "",
      -1,
      "engine",
      { cause },
    );
  }
  if (
    (originUrl.protocol !== "https:" && originUrl.protocol !== "http:") ||
    originUrl.username !== "" ||
    originUrl.password !== "" ||
    originUrl.search !== "" ||
    originUrl.hash !== ""
  ) {
    throw new DocumentError(
      "engine-load",
      `Unsafe CDN origin URL: ${sanitizeResourceUrl(originUrl)}`,
      "",
      -1,
      "engine",
      { resource: sanitizeResourceUrl(originUrl) },
    );
  }
  const prefix = normalizeCdnPrefix(options.pathPrefix);
  const directory = new URL(
    `${prefix}/${encodeURIComponent(options.version)}/`,
    originUrl.origin,
  );
  const workerUrl =
    options.workerUrl !== undefined
      ? validateSameOriginWorkerUrl(options.workerUrl, "CDN workerUrl")
      : undefined;
  if (options.fonts !== undefined && options.fontIdentities !== undefined) {
    throw new DocumentError(
      "engine-load",
      "Cannot specify both fonts and fontIdentities.",
      "font",
      -1,
      "font",
    );
  }
  validateOverrideFonts(options.fonts);
  const fontIdentities = validateFontIdentities(options.fontIdentities);
  validateOverrideProfile(options.profile);
  return Object.freeze({
    kind: "cdn",
    origin: new URL(originUrl.origin),
    version: options.version,
    pathPrefix: prefix,
    directory,
    ...(workerUrl !== undefined ? { workerUrl } : {}),
    ...(options.fonts !== undefined ? { fonts: options.fonts } : {}),
    ...(fontIdentities !== undefined ? { fontIdentities } : {}),
    ...(options.profile !== undefined ? { profile: options.profile } : {}),
  });
}

import {
  engineBuildIds,
  inspectBuildId,
  sdkAbi,
  sdkVersion,
} from "@wasmoffice/wasm/engine-source";
import { assetManifest } from "@wasmoffice/wasm/asset-manifest";
import { DocumentError } from "./abi/session.js";
import {
  evictCachedEngine,
  loadEngine,
  readBoundedResponseBytes,
  type EngineHandle,
  type EngineSource,
} from "./loader.js";

const sha256Pattern = /^[0-9a-f]{64}$/;
const maxManifestBytes = 256 * 1024;
const maxWorkerBytes = 8 * 1024 * 1024;
const maxFontBytes = 32 * 1024 * 1024;
const maxFontCount = 64;
const maxTotalFontBytes = 64 * 1024 * 1024;
const maxFontConcurrency = 4;

export type OfficeFormat = keyof typeof engineBuildIds;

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
  readonly profile?: Readonly<Record<string, string>>;
}

export interface CdnAssetsOptions {
  readonly origin: string | URL;
  readonly version: string;
  readonly pathPrefix?: string;
  readonly fonts?: BrowserEditorResources["fonts"];
  readonly profile?: Readonly<Record<string, string>>;
}

export interface StaticAssetsConfig {
  readonly kind: "static";
  readonly directory: string | URL;
  readonly fonts?: BrowserEditorResources["fonts"];
  readonly profile?: Readonly<Record<string, string>>;
}

export interface CdnAssetsConfig {
  readonly kind: "cdn";
  readonly origin: URL;
  readonly version: string;
  readonly pathPrefix: string;
  readonly directory: URL;
  readonly fonts?: BrowserEditorResources["fonts"];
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
    };

interface StaticManifest {
  readonly version?: string;
  readonly abi: number;
  readonly engines: Record<
    string,
    { readonly file: string; readonly sha256: string }
  >;
  readonly inspect?: { readonly file: string; readonly sha256: string };
  readonly workers: Record<
    string,
    { readonly file: string; readonly sha256: string }
  >;
  readonly fonts: readonly {
    readonly file: string;
    readonly identity: string;
    readonly sha256?: string;
  }[];
  readonly defaultProfile?: Readonly<Record<string, string>>;
  readonly profile?: Readonly<Record<string, string>>;
}

function sanitizeResourceUrl(url: URL): string {
  const clean = new URL(url.href);
  clean.username = "";
  clean.password = "";
  clean.search = "";
  clean.hash = "";
  return clean.href;
}

function directoryUrl(input: string | URL): URL {
  if (input instanceof URL) {
    return input.pathname.endsWith("/")
      ? input
      : new URL(`${input.pathname}/`, input);
  }
  const normalized = input.endsWith("/") ? input : `${input}/`;
  if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(normalized)) {
    return new URL(normalized);
  }
  if (!globalThis.location?.href) {
    throw new DocumentError(
      "engine-load",
      `Cannot resolve relative SDK asset directory "${input}" without location.href.`,
      "",
      -1,
      "engine",
    );
  }
  return new URL(normalized, globalThis.location.href);
}

function validateOverrideFonts(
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

function validateOverrideProfile(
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
  validateOverrideFonts(options.fonts);
  validateOverrideProfile(options.profile);
  return Object.freeze({
    kind: "static",
    directory: dir,
    ...(options.fonts !== undefined ? { fonts: options.fonts } : {}),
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
  validateOverrideFonts(options.fonts);
  validateOverrideProfile(options.profile);
  return Object.freeze({
    kind: "cdn",
    origin: new URL(originUrl.origin),
    version: options.version,
    pathPrefix: prefix,
    directory,
    ...(options.fonts !== undefined ? { fonts: options.fonts } : {}),
    ...(options.profile !== undefined ? { profile: options.profile } : {}),
  });
}

function resolveSafeAssetUrl(file: string, base: URL, part: string): URL {
  if (
    typeof file !== "string" ||
    file.length === 0 ||
    file.startsWith("/") ||
    file.includes("\\") ||
    file.includes("\0") ||
    /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(file)
  ) {
    throw new DocumentError(
      "engine-load",
      `Invalid SDK asset path: ${String(file)}`,
      part,
      -1,
      "engine",
    );
  }
  const segments = file.split("/");
  if (segments.some((seg) => seg === "" || seg === "." || seg === "..")) {
    throw new DocumentError(
      "engine-load",
      `Unsafe SDK asset path: ${file}`,
      part,
      -1,
      "engine",
    );
  }
  const resolved = new URL(file, base);
  if (
    resolved.origin !== base.origin ||
    !resolved.pathname.startsWith(base.pathname)
  ) {
    throw new DocumentError(
      "engine-load",
      `SDK asset escaped directory bounds: ${sanitizeResourceUrl(resolved)}`,
      part,
      -1,
      "engine",
      { resource: sanitizeResourceUrl(resolved) },
    );
  }
  return resolved;
}

async function sha256Hex(bytes: Uint8Array, resource: string): Promise<string> {
  if (!globalThis.crypto?.subtle) {
    throw new DocumentError(
      "engine-load",
      `Web Crypto SHA-256 unavailable to verify ${resource}.`,
      "",
      -1,
      "engine",
      { resource },
    );
  }
  const copy = new Uint8Array(bytes);
  const digest = await crypto.subtle.digest("SHA-256", copy);
  return Array.from(new Uint8Array(digest), (byte) =>
    byte.toString(16).padStart(2, "0"),
  ).join("");
}

async function fetchBoundedVerified(
  url: URL,
  expectedSha256: string,
  maxBytes: number,
  label: string,
  part: "engine" | "worker" | "font",
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const safeHref = sanitizeResourceUrl(url);
  if (
    typeof expectedSha256 !== "string" ||
    !sha256Pattern.test(expectedSha256)
  ) {
    throw new DocumentError(
      "engine-load",
      `Missing or invalid SHA-256 integrity hash for ${label}: ${safeHref}.`,
      "",
      -1,
      part,
      { resource: safeHref },
    );
  }
  const response = await fetch(url, {
    ...(signal ? { signal } : {}),
    cache: "no-store",
    redirect: "error",
  });
  if (!response.ok) {
    throw new DocumentError(
      "engine-load",
      `Missing ${label} asset (${response.status}): ${safeHref}.`,
      "",
      -1,
      part,
      { resource: safeHref },
    );
  }
  const bytes = await readBoundedResponseBytes(
    response,
    maxBytes,
    `${label} asset`,
    part,
    safeHref,
  );
  signal?.throwIfAborted();
  const actual = await sha256Hex(bytes, safeHref);
  if (actual !== expectedSha256) {
    throw new DocumentError(
      "engine-load",
      `Asset integrity mismatch for ${label} (${safeHref}): expected SHA-256 ${expectedSha256}, got ${actual}.`,
      "",
      -1,
      part,
      { resource: safeHref },
    );
  }
  return bytes;
}

/** Resolve the files in a same-build SDK asset directory. */
export function documentAssets(
  format: OfficeFormat,
  directory: URL,
): { engineSource: EngineSource; workerUrl: URL } {
  if (!directory.pathname.endsWith("/"))
    throw new Error("An SDK asset directory URL must end with a slash");
  return {
    engineSource: {
      url: new URL(`${format}.wasm`, directory),
      build: engineBuildIds[format],
    },
    workerUrl: new URL(`${format}-worker.js`, directory),
  };
}

export async function loadDocumentAssets(
  format: OfficeFormat,
  directory: URL,
  signal?: AbortSignal,
) {
  const { engineSource, workerUrl } = documentAssets(format, directory);
  return { engine: await loadEngine(engineSource, signal), workerUrl };
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function parseStaticManifest(
  raw: unknown,
  safeManifestHref: string,
  format: OfficeFormat,
): StaticManifest {
  if (!isPlainObject(raw)) {
    throw new DocumentError(
      "engine-load",
      `Invalid SDK asset manifest root at ${safeManifestHref}: expected JSON object.`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  const engines = raw.engines;
  const workers = raw.workers;
  if (
    raw.version !== sdkVersion ||
    typeof raw.abi !== "number" ||
    !Number.isSafeInteger(raw.abi) ||
    raw.abi !== sdkAbi ||
    !isPlainObject(engines) ||
    !isPlainObject(workers)
  ) {
    throw new DocumentError(
      "engine-load",
      `Incompatible SDK asset manifest at ${safeManifestHref} for ${format} (expected version ${sdkVersion}, ABI ${sdkAbi}).`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  let inspectEntry:
    { readonly file: string; readonly sha256: string } | undefined;
  if (raw.inspect !== undefined) {
    if (
      !isPlainObject(raw.inspect) ||
      typeof raw.inspect.file !== "string" ||
      typeof raw.inspect.sha256 !== "string" ||
      raw.inspect.sha256 !== assetManifest.inspect.sha256 ||
      raw.inspect.sha256 !== inspectBuildId
    ) {
      throw new DocumentError(
        "engine-load",
        `Incompatible SDK asset manifest inspect entry at ${safeManifestHref}.`,
        "",
        -1,
        "engine",
        { resource: safeManifestHref },
      );
    }
    inspectEntry = { file: raw.inspect.file, sha256: raw.inspect.sha256 };
  }
  const engineEntry = engines[format];
  const workerEntry = workers[format];
  if (
    !isPlainObject(engineEntry) ||
    typeof engineEntry.file !== "string" ||
    typeof engineEntry.sha256 !== "string" ||
    !isPlainObject(workerEntry) ||
    typeof workerEntry.file !== "string" ||
    typeof workerEntry.sha256 !== "string"
  ) {
    throw new DocumentError(
      "engine-load",
      `Incompatible SDK asset manifest at ${safeManifestHref} for ${format} (missing valid engine or worker entry).`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  const rawFonts = raw.fonts === undefined ? [] : raw.fonts;
  if (!Array.isArray(rawFonts) || rawFonts.length > maxFontCount) {
    throw new DocumentError(
      "engine-load",
      `Invalid SDK asset manifest fonts at ${safeManifestHref} (expected array with at most ${maxFontCount} entries).`,
      "font",
      -1,
      "font",
      { resource: safeManifestHref },
    );
  }
  const fonts: { file: string; identity: string; sha256: string }[] = [];
  for (const entry of rawFonts) {
    if (
      !isPlainObject(entry) ||
      typeof entry.file !== "string" ||
      typeof entry.identity !== "string" ||
      typeof entry.sha256 !== "string"
    ) {
      throw new DocumentError(
        "engine-load",
        `Invalid SDK asset manifest font entry at ${safeManifestHref}.`,
        "font",
        -1,
        "font",
        { resource: safeManifestHref },
      );
    }
    fonts.push({
      file: entry.file,
      identity: entry.identity,
      sha256: entry.sha256,
    });
  }
  const trustedIdentities = new Set(
    assetManifest.fonts.map((entry) => entry.identity),
  );
  const hasDefaultProfile = Object.hasOwn(raw, "defaultProfile");
  const hasProfile = Object.hasOwn(raw, "profile");
  const rawProfile = hasDefaultProfile
    ? raw.defaultProfile
    : hasProfile
      ? raw.profile
      : undefined;
  const validatedProfile: Record<string, string> = {};
  if (hasDefaultProfile || hasProfile) {
    if (!isPlainObject(rawProfile)) {
      throw new DocumentError(
        "engine-load",
        `Invalid SDK asset manifest profile at ${safeManifestHref}: expected object.`,
        "font",
        -1,
        "font",
        { resource: safeManifestHref },
      );
    }
    for (const [key, value] of Object.entries(rawProfile)) {
      if (typeof value !== "string" || !trustedIdentities.has(value)) {
        throw new DocumentError(
          "engine-load",
          `Invalid SDK asset manifest profile entry "${key}" at ${safeManifestHref}.`,
          "font",
          -1,
          "font",
          { resource: safeManifestHref },
        );
      }
      validatedProfile[key] = value;
    }
  }
  return {
    version: raw.version,
    abi: raw.abi,
    engines: {
      [format]: { file: engineEntry.file, sha256: engineEntry.sha256 },
    },
    ...(inspectEntry !== undefined ? { inspect: inspectEntry } : {}),
    workers: {
      [format]: { file: workerEntry.file, sha256: workerEntry.sha256 },
    },
    fonts,
    defaultProfile: validatedProfile,
  };
}

async function fetchManifestJson(
  base: URL,
  signal?: AbortSignal,
): Promise<{ readonly raw: unknown; readonly safeManifestHref: string }> {
  const manifestUrl = new URL("asset-manifest.json", base);
  const safeManifestHref = sanitizeResourceUrl(manifestUrl);
  const response = await fetch(manifestUrl, {
    ...(signal ? { signal } : {}),
    cache: "no-cache",
    redirect: "error",
  });
  if (!response.ok) {
    throw new DocumentError(
      "engine-load",
      `Missing SDK asset manifest (${response.status}): ${safeManifestHref}. Copy static assets with \`wasmoffice-assets\`.`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  const manifestBytes = await readBoundedResponseBytes(
    response,
    maxManifestBytes,
    "SDK asset manifest",
    "engine",
    safeManifestHref,
  );
  signal?.throwIfAborted();
  try {
    return {
      raw: JSON.parse(new TextDecoder().decode(manifestBytes)),
      safeManifestHref,
    };
  } catch (cause) {
    throw new DocumentError(
      "engine-load",
      `Invalid SDK asset manifest JSON at ${safeManifestHref}.`,
      "",
      -1,
      "engine",
      { cause, resource: safeManifestHref },
    );
  }
}

function resolveResourceBase(input: InspectResourceInput | undefined): {
  readonly base: URL;
  readonly fonts?: BrowserEditorResources["fonts"];
  readonly profile?: Readonly<Record<string, string>>;
} {
  if (!input) {
    return { base: directoryUrl("/wasmoffice/") };
  }
  if ("engine" in input) {
    return {
      base: new URL("./", input.workerUrl),
      fonts: input.fonts,
      profile: input.profile,
    };
  }
  if ("kind" in input) {
    if (input.kind === "cdn") {
      if (
        input.version !== sdkVersion ||
        (input.origin.protocol !== "https:" &&
          input.origin.protocol !== "http:")
      ) {
        throw new DocumentError(
          "engine-load",
          `Incompatible CDN asset version "${String(input.version)}"; expected ${sdkVersion}.`,
          "",
          -1,
          "engine",
        );
      }
      return {
        base: directoryUrl(input.directory),
        ...(input.fonts !== undefined ? { fonts: input.fonts } : {}),
        ...(input.profile !== undefined ? { profile: input.profile } : {}),
      };
    }
    return {
      base: directoryUrl(input.directory),
      ...(input.fonts !== undefined ? { fonts: input.fonts } : {}),
      ...(input.profile !== undefined ? { profile: input.profile } : {}),
    };
  }
  if ("origin" in input && input.origin !== undefined) {
    const cdn = cdnAssets({
      origin: input.origin,
      version: input.version ?? "",
      ...(input.pathPrefix !== undefined
        ? { pathPrefix: input.pathPrefix }
        : {}),
    });
    return { base: cdn.directory };
  }
  return { base: directoryUrl(input.directory ?? "/wasmoffice/") };
}

/**
 * Load and verify ONLY `inspect.wasm` from the SDK asset manifest.
 * Never downloads format engines, workers, or fonts.
 */
export async function loadInspectWasm(
  input?: InspectResourceInput,
  signal?: AbortSignal,
): Promise<EngineHandle> {
  signal?.throwIfAborted();
  const { base } = resolveResourceBase(input);
  const { raw, safeManifestHref } = await fetchManifestJson(base, signal);
  if (
    !isPlainObject(raw) ||
    raw.version !== sdkVersion ||
    typeof raw.abi !== "number" ||
    !Number.isSafeInteger(raw.abi) ||
    raw.abi !== sdkAbi ||
    !isPlainObject(raw.inspect) ||
    typeof raw.inspect.file !== "string" ||
    typeof raw.inspect.sha256 !== "string"
  ) {
    throw new DocumentError(
      "engine-load",
      `Incompatible SDK asset manifest inspect entry at ${safeManifestHref} (expected version ${sdkVersion}, ABI ${sdkAbi}).`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  if (
    raw.inspect.sha256 !== assetManifest.inspect.sha256 ||
    raw.inspect.sha256 !== inspectBuildId
  ) {
    throw new DocumentError(
      "engine-load",
      `Asset manifest build mismatch for inspect: expected ${inspectBuildId}, got ${raw.inspect.sha256}.`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  const inspectUrl = resolveSafeAssetUrl(raw.inspect.file, base, "engine");
  return loadEngine({ url: inspectUrl, build: raw.inspect.sha256 }, signal);
}

/**
 * Load verified local static SDK assets without falling back to any remote CDN.
 * Worker scripts are preflight-verified against the shipped build digest while keeping
 * `workerUrl` same-origin for CSP `worker-src 'self'`; runtime `new Worker(workerUrl)`
 * therefore assumes an immutable, trusted same-origin deployment.
 */
export async function resolveBrowserResources(
  format: OfficeFormat,
  input?: EditorResourceInput,
  signal?: AbortSignal,
): Promise<BrowserEditorResources> {
  signal?.throwIfAborted();
  if (input && "engine" in input) {
    return input;
  }
  const resolved = resolveResourceBase(input);
  const base = resolved.base;
  const { raw: parsedManifest, safeManifestHref } = await fetchManifestJson(
    base,
    signal,
  );
  const manifest = parseStaticManifest(
    parsedManifest,
    safeManifestHref,
    format,
  );
  const engineEntry = manifest.engines[format]!;
  const workerEntry = manifest.workers[format]!;
  const engineUrl = resolveSafeAssetUrl(engineEntry.file, base, "engine");
  const workerUrl = resolveSafeAssetUrl(workerEntry.file, base, "worker");
  if (engineEntry.sha256 !== engineBuildIds[format]) {
    throw new DocumentError(
      "engine-load",
      `Asset manifest build mismatch for ${format}: expected ${engineBuildIds[format]}, got ${engineEntry.sha256}.`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  const trustedWorker = assetManifest.workers[format];
  if (workerEntry.sha256 !== trustedWorker.sha256) {
    throw new DocumentError(
      "engine-load",
      `Asset manifest worker mismatch for ${format}: expected ${trustedWorker.sha256}, got ${workerEntry.sha256}.`,
      "worker",
      -1,
      "worker",
      { resource: safeManifestHref },
    );
  }
  const manifestFonts = manifest.fonts;
  if (!Array.isArray(manifestFonts) || manifestFonts.length > maxFontCount) {
    throw new DocumentError(
      "engine-load",
      `Asset manifest declares too many fonts (max ${maxFontCount}).`,
      "font",
      -1,
      "font",
      { resource: safeManifestHref },
    );
  }
  const trustedFonts = new Map(
    assetManifest.fonts.map((entry) => [entry.file, entry] as const),
  );
  const resolvedFontUrls: URL[] = [];
  for (const font of manifestFonts) {
    const fontUrl = resolveSafeAssetUrl(font.file, base, "font");
    const expectedFont = trustedFonts.get(font.file);
    if (
      !expectedFont ||
      font.identity !== expectedFont.identity ||
      font.sha256 !== expectedFont.sha256
    ) {
      throw new DocumentError(
        "engine-load",
        `Asset manifest font mismatch for ${String(font.file)} (${String(font.identity)}).`,
        "font",
        -1,
        "font",
        { resource: safeManifestHref },
      );
    }
    resolvedFontUrls.push(fontUrl);
  }
  const engineSource: EngineSource = {
    url: engineUrl,
    build: engineEntry.sha256,
  };
  const engine = await loadEngine(engineSource, signal);
  try {
    // Verify the same-origin Worker script against the trusted build digest while keeping
    // workerUrl same-origin for CSP `worker-src 'self'` (new Worker has no SRI attribute).
    await fetchBoundedVerified(
      workerUrl,
      trustedWorker.sha256,
      maxWorkerBytes,
      `${format} worker`,
      "worker",
      signal,
    );
    let finalFonts: readonly {
      readonly identity: string;
      readonly bytes: Uint8Array;
    }[];
    if (resolved.fonts !== undefined) {
      validateOverrideFonts(resolved.fonts);
      finalFonts = resolved.fonts;
    } else {
      const loadedFonts: (
        { identity: string; bytes: Uint8Array } | undefined
      )[] = Array.from({ length: manifestFonts.length }, () => undefined);
      let totalFontBytes = 0;
      let nextFontIndex = 0;
      const loadNextFont = async (): Promise<void> => {
        while (nextFontIndex < manifestFonts.length) {
          const idx = nextFontIndex++;
          const font = manifestFonts[idx]!;
          const fontUrl = resolvedFontUrls[idx]!;
          const bytes = await fetchBoundedVerified(
            fontUrl,
            font.sha256 ?? "",
            maxFontBytes,
            `bundled font ${font.identity}`,
            "font",
            signal,
          );
          totalFontBytes += bytes.byteLength;
          if (totalFontBytes > maxTotalFontBytes) {
            throw new DocumentError(
              "engine-load",
              `Bundled fonts exceed ${maxTotalFontBytes}-byte total limit.`,
              "font",
              -1,
              "font",
              { resource: safeManifestHref },
            );
          }
          loadedFonts[idx] = { identity: font.identity, bytes };
        }
      };
      const workers = Array.from(
        { length: Math.min(maxFontConcurrency, manifestFonts.length) },
        () => loadNextFont(),
      );
      await Promise.all(workers);
      finalFonts = loadedFonts.filter(
        (entry): entry is { identity: string; bytes: Uint8Array } =>
          entry !== undefined,
      );
    }
    return {
      engine,
      workerUrl,
      fonts: finalFonts,
      profile: {
        ...(manifest.defaultProfile ?? manifest.profile),
        ...resolved.profile,
      },
    };
  } catch (error) {
    evictCachedEngine(engineSource);
    throw error;
  }
}

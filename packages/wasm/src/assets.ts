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

import {
  cdnAssets,
  currentPageOrigin,
  isPlainObject,
  maxFontBytes,
  maxFontCount,
  maxTotalFontBytes,
  sanitizeResourceUrl,
  staticAssets,
  validateFontIdentities,
  validateOverrideFonts,
  validateSameOriginWorkerUrl,
  type BrowserEditorResources,
  type CdnAssetsConfig,
  type CdnAssetsOptions,
  type EditorResourceInput,
  type InspectResourceInput,
  type StaticAssetsConfig,
  type StaticAssetsOptions,
} from "./assets-config.js";

export {
  cdnAssets,
  staticAssets,
  type BrowserEditorResources,
  type CdnAssetsConfig,
  type CdnAssetsOptions,
  type EditorResourceInput,
  type InspectResourceInput,
  type StaticAssetsConfig,
  type StaticAssetsOptions,
};

const sha256Pattern = /^[0-9a-f]{64}$/;
const maxManifestBytes = 256 * 1024;
const maxWorkerBytes = 8 * 1024 * 1024;
const maxFontConcurrency = 4;
const maxVerifiedWorkerCache = 8;
const maxVerifiedManifestCache = 4;

const verifiedWorkers = new Map<string, Promise<void>>();
const verifiedFonts = new Map<string, Promise<Uint8Array>>();
const verifiedManifests = new Map<
  string,
  Promise<{ readonly raw: unknown; readonly safeManifestHref: string }>
>();

function waitWithSignal<T>(
  pending: Promise<T>,
  signal?: AbortSignal,
): Promise<T> {
  if (!signal) return pending;
  return new Promise((resolve, reject) => {
    const abort = () => reject(signal.reason);
    signal.addEventListener("abort", abort, { once: true });
    pending
      .then(resolve, reject)
      .finally(() => signal.removeEventListener("abort", abort));
    if (signal.aborted) abort();
  });
}

function setBoundedCache<T>(
  cache: Map<string, Promise<T>>,
  key: string,
  pending: Promise<T>,
  maxEntries: number,
): void {
  cache.set(key, pending);
  if (cache.size > maxEntries) cache.delete(cache.keys().next().value!);
  void pending.catch(() => {
    if (cache.get(key) === pending) cache.delete(key);
  });
}

export type OfficeFormat = keyof typeof engineBuildIds;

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

async function fetchVerifiedAttempt(
  url: URL,
  cache: RequestCache,
  maxBytes: number,
  label: string,
  part: "engine" | "worker" | "font",
  safeHref: string,
  signal?: AbortSignal,
): Promise<{ readonly bytes: Uint8Array; readonly actual: string }> {
  const response = await fetch(url, {
    ...(signal ? { signal } : {}),
    cache,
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
  return { bytes, actual };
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
  let attempt = await fetchVerifiedAttempt(
    url,
    "default",
    maxBytes,
    label,
    part,
    safeHref,
    signal,
  );
  if (attempt.actual !== expectedSha256) {
    attempt = await fetchVerifiedAttempt(
      url,
      "reload",
      maxBytes,
      label,
      part,
      safeHref,
      signal,
    );
    if (attempt.actual !== expectedSha256) {
      throw new DocumentError(
        "engine-load",
        `Asset integrity mismatch for ${label} (${safeHref}): expected SHA-256 ${expectedSha256}, got ${attempt.actual}.`,
        "",
        -1,
        part,
        { resource: safeHref },
      );
    }
  }
  return attempt.bytes;
}

function verifyCachedWorker(
  workerUrl: URL,
  expectedSha256: string,
  format: OfficeFormat,
  signal?: AbortSignal,
): Promise<void> {
  signal?.throwIfAborted();
  const key = JSON.stringify([workerUrl.href, expectedSha256]);
  let shared = verifiedWorkers.get(key);
  if (!shared) {
    shared = fetchBoundedVerified(
      workerUrl,
      expectedSha256,
      maxWorkerBytes,
      `${format} worker`,
      "worker",
    ).then(() => undefined);
    setBoundedCache(verifiedWorkers, key, shared, maxVerifiedWorkerCache);
  }
  return waitWithSignal(shared, signal);
}

function fetchCachedFont(
  fontUrl: URL,
  identity: string,
  expectedSha256: string,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  signal?.throwIfAborted();
  const key = JSON.stringify([fontUrl.href, expectedSha256]);
  let shared = verifiedFonts.get(key);
  if (!shared) {
    shared = fetchBoundedVerified(
      fontUrl,
      expectedSha256,
      maxFontBytes,
      `bundled font ${identity}`,
      "font",
    );
    setBoundedCache(verifiedFonts, key, shared, maxFontCount);
  }
  return waitWithSignal(shared, signal);
}

async function loadManifestFonts(
  entries: readonly {
    readonly identity: string;
    readonly sha256?: string;
    readonly url: URL;
  }[],
  safeManifestHref: string,
  signal?: AbortSignal,
): Promise<
  readonly { readonly identity: string; readonly bytes: Uint8Array }[]
> {
  const loadedFonts: ({ identity: string; bytes: Uint8Array } | undefined)[] =
    Array.from({ length: entries.length }, () => undefined);
  let totalFontBytes = 0;
  let nextFontIndex = 0;
  const loadNextFont = async (): Promise<void> => {
    while (nextFontIndex < entries.length) {
      const idx = nextFontIndex++;
      const entry = entries[idx]!;
      const bytes = await fetchCachedFont(
        entry.url,
        entry.identity,
        entry.sha256 ?? "",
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
      loadedFonts[idx] = { identity: entry.identity, bytes };
    }
  };
  const workers = Array.from(
    { length: Math.min(maxFontConcurrency, entries.length) },
    () => loadNextFont(),
  );
  await Promise.all(workers);
  return loadedFonts.filter(
    (entry): entry is { identity: string; bytes: Uint8Array } =>
      entry !== undefined,
  );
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

async function loadManifestJsonUncached(
  manifestUrl: URL,
  safeManifestHref: string,
  cache: RequestCache,
  signal?: AbortSignal,
): Promise<{ readonly raw: unknown; readonly safeManifestHref: string }> {
  const response = await fetch(manifestUrl, {
    ...(signal ? { signal } : {}),
    cache,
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

async function fetchManifestJson(
  base: URL,
  signal?: AbortSignal,
): Promise<{ readonly raw: unknown; readonly safeManifestHref: string }> {
  signal?.throwIfAborted();
  const manifestUrl = new URL("asset-manifest.json", base);
  const safeManifestHref = sanitizeResourceUrl(manifestUrl);
  const isVersioned = base.pathname.includes(`/${sdkVersion}/`);
  if (!isVersioned) {
    return loadManifestJsonUncached(
      manifestUrl,
      safeManifestHref,
      "no-cache",
      signal,
    );
  }
  const key = manifestUrl.href;
  let shared = verifiedManifests.get(key);
  if (!shared) {
    shared = loadManifestJsonUncached(manifestUrl, safeManifestHref, "default");
    setBoundedCache(verifiedManifests, key, shared, maxVerifiedManifestCache);
  }
  return waitWithSignal(shared, signal);
}

function resolveResourceBase(input: InspectResourceInput | undefined): {
  readonly base: URL;
  readonly workerUrl?: URL;
  readonly fonts?: BrowserEditorResources["fonts"];
  readonly fontIdentities?: readonly string[];
  readonly profile?: Readonly<Record<string, string>>;
} {
  if (!input) {
    return { base: directoryUrl("/wasmoffice/") };
  }
  if ("engine" in input) {
    return {
      base: new URL("./", input.workerUrl),
      workerUrl: input.workerUrl,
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
        ...(input.workerUrl !== undefined
          ? { workerUrl: input.workerUrl }
          : {}),
        ...(input.fonts !== undefined ? { fonts: input.fonts } : {}),
        ...(input.fontIdentities !== undefined
          ? { fontIdentities: input.fontIdentities }
          : {}),
        ...(input.profile !== undefined ? { profile: input.profile } : {}),
      };
    }
    return {
      base: directoryUrl(input.directory),
      ...(input.fonts !== undefined ? { fonts: input.fonts } : {}),
      ...(input.fontIdentities !== undefined
        ? { fontIdentities: input.fontIdentities }
        : {}),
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
      ...(input.workerUrl !== undefined ? { workerUrl: input.workerUrl } : {}),
    });
    return {
      base: cdn.directory,
      ...(cdn.workerUrl !== undefined ? { workerUrl: cdn.workerUrl } : {}),
    };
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
  const manifestWorkerUrl = resolveSafeAssetUrl(
    workerEntry.file,
    base,
    "worker",
  );
  const workerUrl =
    resolved.workerUrl !== undefined
      ? validateSameOriginWorkerUrl(resolved.workerUrl, "workerUrl")
      : manifestWorkerUrl;
  const pageOrigin = currentPageOrigin();
  if (pageOrigin !== undefined && workerUrl.origin !== pageOrigin) {
    throw new DocumentError(
      "engine-load",
      `Cross-origin Worker URL (${sanitizeResourceUrl(workerUrl)}) violates browser same-origin Worker policy; supply a same-origin workerUrl or serve Worker scripts via staticAssets().`,
      "worker",
      -1,
      "worker",
      { resource: sanitizeResourceUrl(workerUrl) },
    );
  }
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
  const requestedFontIdentities =
    resolved.fonts === undefined
      ? validateFontIdentities(resolved.fontIdentities)
      : undefined;
  const manifestFontEntries = manifestFonts.map((font, idx) => ({
    identity: font.identity,
    ...(font.sha256 !== undefined ? { sha256: font.sha256 } : {}),
    url: resolvedFontUrls[idx]!,
  }));
  let fontsToLoad = manifestFontEntries;
  let loadedIdentitySet: Set<string> | undefined;
  if (requestedFontIdentities !== undefined) {
    const availableIdentities = new Set(
      manifestFontEntries.map((entry) => entry.identity),
    );
    for (const identity of requestedFontIdentities) {
      if (!availableIdentities.has(identity)) {
        throw new DocumentError(
          "engine-load",
          `Requested font identity "${identity}" is missing from asset manifest at ${safeManifestHref}.`,
          "font",
          -1,
          "font",
          { resource: safeManifestHref },
        );
      }
    }
    loadedIdentitySet = new Set(requestedFontIdentities);
    fontsToLoad = manifestFontEntries.filter((entry) =>
      loadedIdentitySet!.has(entry.identity),
    );
  }
  if (resolved.fonts !== undefined) {
    validateOverrideFonts(resolved.fonts);
  }
  const engineSource: EngineSource = {
    url: engineUrl,
    build: engineEntry.sha256,
  };
  try {
    // Verify the same-origin Worker script against the trusted build digest while keeping
    // workerUrl same-origin for CSP `worker-src 'self'` (new Worker has no SRI attribute).
    const [engine, , finalFonts] = await Promise.all([
      loadEngine(engineSource, signal),
      verifyCachedWorker(workerUrl, trustedWorker.sha256, format, signal),
      resolved.fonts !== undefined
        ? Promise.resolve(resolved.fonts)
        : loadManifestFonts(fontsToLoad, safeManifestHref, signal),
    ]);
    const rawProfile = manifest.defaultProfile ?? manifest.profile ?? {};
    const filteredProfile = loadedIdentitySet
      ? Object.fromEntries(
          Object.entries(rawProfile).filter(([, identity]) =>
            loadedIdentitySet!.has(identity),
          ),
        )
      : rawProfile;
    return {
      engine,
      workerUrl,
      fonts: finalFonts,
      profile: {
        ...filteredProfile,
        ...resolved.profile,
      },
    };
  } catch (error) {
    evictCachedEngine(engineSource);
    throw error;
  }
}

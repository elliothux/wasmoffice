import {
  collaborationBuildId,
  engineBuildIds,
  importerBuildIds,
  inspectBuildId,
  sdkAbi,
  sdkVersion,
} from "@wasmoffice/wasm/engine-source";
import { assetsManifest } from "@wasmoffice/wasm/assets.manifest";
import { DocumentError, type FontPolicyControlRequest } from "./abi/session.js";
import type { ImporterFamily } from "./importers.js";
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
  sanitizeResourceUrl,
  staticAssets,
  validateFontSources,
  validateOverrideFonts,
  validateSameOriginWorkerUrl,
  type BrowserEditorResources,
  type CdnAssetsConfig,
  type CdnAssetsOptions,
  type EditorResourceInput,
  type FontSourceKindLike,
  type FontSourceLike,
  type InspectResourceInput,
  type StaticAssetsConfig,
  type StaticAssetsOptions,
} from "./assets-config.js";
import {
  parseAssetsManifestV1,
  resolveRuntimeAssetUrl,
  type AssetsManifestFormat,
} from "./parse-assets-manifest.js";

export {
  cdnAssets,
  staticAssets,
  type BrowserEditorResources,
  type CdnAssetsConfig,
  type CdnAssetsOptions,
  type EditorResourceInput,
  type FontPolicyControlRequest,
  type FontSourceKindLike,
  type FontSourceLike,
  type InspectResourceInput,
  type StaticAssetsConfig,
  type StaticAssetsOptions,
};
export type OfficeFormat = AssetsManifestFormat;

const sha256Pattern = /^[0-9a-f]{64}$/;
const maxManifestBytes = 256 * 1024;
const maxWorkerBytes = 8 * 1024 * 1024;
const maxVerifiedWorkerCache = 8;
const maxVerifiedManifestCache = 4;

const verifiedWorkers = new Map<string, Promise<void>>();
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
  part: "engine" | "worker",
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
  part: "engine" | "worker",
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

/** Resolve the runtime files in a same-build SDK asset directory. */
export function documentAssets(
  format: OfficeFormat,
  directory: URL,
): { engineSource: EngineSource; workerUrl: URL; fontsManifestUrl: URL } {
  if (!directory.pathname.endsWith("/"))
    throw new Error("An SDK asset directory URL must end with a slash");
  return {
    engineSource: {
      url: new URL(`${format}.wasm`, directory),
      build: engineBuildIds[format],
    },
    workerUrl: new URL(`${format}-worker.js`, directory),
    fontsManifestUrl: new URL("fonts/fonts.manifest.json", directory),
  };
}

export async function loadDocumentAssets(
  format: OfficeFormat,
  directory: URL,
  signal?: AbortSignal,
) {
  const { engineSource, workerUrl, fontsManifestUrl } = documentAssets(
    format,
    directory,
  );
  return {
    engine: await loadEngine(engineSource, signal),
    workerUrl,
    fontsManifestUrl,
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
  const manifestUrl = new URL("assets.manifest.json", base);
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
  readonly fontSources?: BrowserEditorResources["fontSources"];
  readonly fontPolicy?: BrowserEditorResources["fontPolicy"];
  readonly fonts?: BrowserEditorResources["fonts"];
} {
  if (!input) {
    return { base: directoryUrl("/wasmoffice/") };
  }
  if ("engine" in input) {
    return {
      base: new URL("./", input.workerUrl),
      workerUrl: input.workerUrl,
      ...(input.fontSources !== undefined
        ? { fontSources: input.fontSources }
        : {}),
      ...(input.fontPolicy !== undefined
        ? { fontPolicy: input.fontPolicy }
        : {}),
      ...(input.fonts !== undefined ? { fonts: input.fonts } : {}),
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
        ...(input.fontSources !== undefined
          ? { fontSources: input.fontSources }
          : {}),
        ...(input.fontPolicy !== undefined
          ? { fontPolicy: input.fontPolicy }
          : {}),
        ...(input.fonts !== undefined ? { fonts: input.fonts } : {}),
      };
    }
    return {
      base: directoryUrl(input.directory),
      ...(input.fontSources !== undefined
        ? { fontSources: input.fontSources }
        : {}),
      ...(input.fontPolicy !== undefined
        ? { fontPolicy: input.fontPolicy }
        : {}),
      ...(input.fonts !== undefined ? { fonts: input.fonts } : {}),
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

export async function resolveImporterAsset(
  family: ImporterFamily,
  input?: InspectResourceInput,
  signal?: AbortSignal,
): Promise<EngineSource> {
  signal?.throwIfAborted();
  if (!Object.hasOwn(importerBuildIds, family)) {
    throw new DocumentError(
      "engine-load",
      `Unsupported importer family: ${String(family)}`,
      "",
      -1,
      "engine",
    );
  }
  const { base } = resolveResourceBase(input);
  const { raw, safeManifestHref } = await fetchManifestJson(base, signal);
  const manifest = parseAssetsManifestV1(raw, base, safeManifestHref);
  const entry = manifest.importers?.[family];
  if (!entry) {
    throw new DocumentError(
      "engine-load",
      `Missing SDK asset manifest importer entry for ${family} at ${safeManifestHref}.`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  return {
    url: resolveRuntimeAssetUrl(entry.file, base, "engine", safeManifestHref),
    build: entry.sha256,
  };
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
  const manifest = parseAssetsManifestV1(raw, base, safeManifestHref);
  if (
    !manifest.inspect ||
    manifest.inspect.sha256 !== assetsManifest.inspect.sha256 ||
    manifest.inspect.sha256 !== inspectBuildId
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
  const inspectUrl = resolveRuntimeAssetUrl(
    manifest.inspect.file,
    base,
    "engine",
    safeManifestHref,
  );
  return loadEngine(
    { url: inspectUrl, build: manifest.inspect.sha256 },
    signal,
  );
}

/**
 * Resolve and verify the standalone `collaboration.wasm` entry from the SDK asset manifest.
 * Never downloads format engines, importers, workers, or fonts.
 */
export async function resolveCollaborationAsset(
  input?: InspectResourceInput,
  signal?: AbortSignal,
): Promise<EngineSource> {
  signal?.throwIfAborted();
  const { base } = resolveResourceBase(input);
  const { raw, safeManifestHref } = await fetchManifestJson(base, signal);
  const manifest = parseAssetsManifestV1(raw, base, safeManifestHref);
  if (
    !manifest.collaboration ||
    manifest.collaboration.sha256 !== assetsManifest.collaboration.sha256 ||
    manifest.collaboration.sha256 !== collaborationBuildId
  ) {
    throw new DocumentError(
      "engine-load",
      `Incompatible SDK asset manifest collaboration entry at ${safeManifestHref} (expected version ${sdkVersion}, ABI ${sdkAbi}).`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  const url = resolveRuntimeAssetUrl(
    manifest.collaboration.file,
    base,
    "engine",
    safeManifestHref,
  );
  return { url, build: manifest.collaboration.sha256 };
}

/**
 * Load verified runtime SDK assets (`engine`, verified same-origin `workerUrl`,
 * and bundled font manifest URL + trust anchor) without eagerly downloading fonts.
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
  const { raw, safeManifestHref } = await fetchManifestJson(base, signal);
  const manifest = parseAssetsManifestV1(raw, base, safeManifestHref);
  const engineEntry = manifest.engines[format];
  const workerEntry = manifest.workers[format];
  const engineUrl = resolveRuntimeAssetUrl(
    engineEntry.file,
    base,
    "engine",
    safeManifestHref,
  );
  const manifestWorkerUrl = resolveRuntimeAssetUrl(
    workerEntry.file,
    base,
    "worker",
    safeManifestHref,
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
  const trustedWorker = assetsManifest.workers[format];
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
  if (
    manifest.bundledFontsManifestSha256 !== undefined &&
    manifest.bundledFontsManifestSha256 !==
      assetsManifest.bundledFontsManifestSha256
  ) {
    throw new DocumentError(
      "engine-load",
      `Bundled font manifest trust anchor mismatch at ${safeManifestHref}: expected ${assetsManifest.bundledFontsManifestSha256}, got ${manifest.bundledFontsManifestSha256}.`,
      "font",
      -1,
      "font",
      { resource: safeManifestHref },
    );
  }
  if (resolved.fontSources !== undefined) {
    validateFontSources(resolved.fontSources);
  }
  if (resolved.fonts !== undefined) {
    validateOverrideFonts(resolved.fonts);
  }
  const engineSource: EngineSource = {
    url: engineUrl,
    build: engineEntry.sha256,
  };
  try {
    const [engine] = await Promise.all([
      loadEngine(engineSource, signal),
      verifyCachedWorker(workerUrl, trustedWorker.sha256, format, signal),
    ]);
    const useBundledFonts =
      resolved.fontSources === undefined &&
      manifest.bundledFontsManifestSha256 !== undefined;
    const fontsManifestUrl = useBundledFonts
      ? new URL("fonts/fonts.manifest.json", base)
      : undefined;
    return {
      engine,
      workerUrl,
      ...(fontsManifestUrl !== undefined ? { fontsManifestUrl } : {}),
      ...(useBundledFonts && manifest.bundledFontsManifestSha256 !== undefined
        ? { bundledFontsManifestSha256: manifest.bundledFontsManifestSha256 }
        : {}),
      ...(resolved.fontSources !== undefined
        ? { fontSources: resolved.fontSources }
        : {}),
      ...(resolved.fontPolicy !== undefined
        ? { fontPolicy: resolved.fontPolicy }
        : {}),
      ...(resolved.fonts !== undefined ? { fonts: resolved.fonts } : {}),
    };
  } catch (error) {
    evictCachedEngine(engineSource);
    throw error;
  }
}

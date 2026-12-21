import {
  engineBuildIds,
  sdkAbi,
  sdkVersion,
} from "@wasmoffice/wasm/engine-source";
import { assetManifest } from "@wasmoffice/wasm/asset-manifest";
import { DocumentError } from "./abi/session.js";
import {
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

export type EditorResourceInput =
  BrowserEditorResources | { readonly directory: string | URL };

interface StaticManifest {
  readonly version?: string;
  readonly abi: number;
  readonly engines: Record<
    string,
    { readonly file: string; readonly sha256: string }
  >;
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
    workers: {
      [format]: { file: workerEntry.file, sha256: workerEntry.sha256 },
    },
    fonts,
    defaultProfile: validatedProfile,
  };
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
  const base = directoryUrl(input?.directory ?? "/wasmoffice/");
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
  let parsedManifest: unknown;
  try {
    parsedManifest = JSON.parse(new TextDecoder().decode(manifestBytes));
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
  const engine = await loadEngine(
    { url: engineUrl, build: engineEntry.sha256 },
    signal,
  );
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
  const fonts: ({ identity: string; bytes: Uint8Array } | undefined)[] =
    Array.from({ length: manifestFonts.length }, () => undefined);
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
      fonts[idx] = { identity: font.identity, bytes };
    }
  };
  const workers = Array.from(
    { length: Math.min(maxFontConcurrency, manifestFonts.length) },
    () => loadNextFont(),
  );
  await Promise.all(workers);
  return {
    engine,
    workerUrl,
    fonts: fonts.filter(
      (entry): entry is { identity: string; bytes: Uint8Array } =>
        entry !== undefined,
    ),
    profile: { ...(manifest.defaultProfile ?? manifest.profile) },
  };
}

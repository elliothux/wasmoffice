import {
  collaborationBuildId,
  type engineBuildIds,
  importerBuildIds,
  inspectBuildId,
  sdkAbi,
  sdkVersion,
} from "@wasmoffice/wasm/engine-source";
import { assetManifest } from "@wasmoffice/wasm/asset-manifest";
import { DocumentError } from "./abi/session.js";
import type { ImporterFamily } from "./importers.js";
import {
  isPlainObject,
  maxFontCount,
  sanitizeResourceUrl,
} from "./assets-config.js";

const sha256Pattern = /^[0-9a-f]{64}$/;
export type OfficeFormat = keyof typeof engineBuildIds;

export interface StaticManifest {
  readonly version?: string;
  readonly abi: number;
  readonly engines: Record<
    string,
    { readonly file: string; readonly sha256: string }
  >;
  readonly inspect?: { readonly file: string; readonly sha256: string };
  readonly collaboration?: { readonly file: string; readonly sha256: string };
  readonly importers?: Readonly<
    Partial<
      Record<ImporterFamily, { readonly file: string; readonly sha256: string }>
    >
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

export function resolveSafeAssetUrl(
  file: string,
  base: URL,
  part: string,
): URL {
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

export function assertManifestHeader(
  raw: unknown,
  safeManifestHref: string,
  label: string,
): Record<string, unknown> {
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
  if (
    raw.version !== sdkVersion ||
    typeof raw.abi !== "number" ||
    !Number.isSafeInteger(raw.abi) ||
    raw.abi !== sdkAbi
  ) {
    throw new DocumentError(
      "engine-load",
      `Incompatible SDK asset manifest at ${safeManifestHref} for ${label} (expected version ${sdkVersion}, ABI ${sdkAbi}).`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  return raw;
}

export function validateImporterEntry(
  family: ImporterFamily,
  entry: unknown,
  base: URL,
  safeManifestHref: string,
): { readonly file: string; readonly sha256: string; readonly url: URL } {
  const expectedBuild = importerBuildIds[family];
  const trusted = assetManifest.importers[family];
  if (
    !isPlainObject(entry) ||
    typeof entry.file !== "string" ||
    typeof entry.sha256 !== "string" ||
    !sha256Pattern.test(entry.sha256) ||
    (entry.size !== undefined &&
      (typeof entry.size !== "number" ||
        !Number.isSafeInteger(entry.size) ||
        entry.size < 0))
  ) {
    throw new DocumentError(
      "engine-load",
      `Invalid SDK asset manifest importer entry for ${family} at ${safeManifestHref}.`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  const url = resolveSafeAssetUrl(entry.file, base, "engine");
  if (entry.sha256 !== expectedBuild || entry.sha256 !== trusted.sha256) {
    throw new DocumentError(
      "engine-load",
      `Asset manifest build mismatch for ${family} importer: expected ${expectedBuild}, got ${entry.sha256}.`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  return { file: entry.file, sha256: entry.sha256, url };
}

const knownImporterFamilies: readonly ImporterFamily[] = [
  "odf",
  "xml-packages",
  "publication",
  "legacy",
  "iwork",
];

function parseManifestImporters(
  rawImporters: unknown,
  base: URL,
  safeManifestHref: string,
): Partial<
  Record<ImporterFamily, { readonly file: string; readonly sha256: string }>
> {
  if (!isPlainObject(rawImporters)) {
    throw new DocumentError(
      "engine-load",
      `Invalid SDK asset manifest importers map at ${safeManifestHref}.`,
      "",
      -1,
      "engine",
      { resource: safeManifestHref },
    );
  }
  const out: Partial<
    Record<ImporterFamily, { readonly file: string; readonly sha256: string }>
  > = {};
  for (const [key, entry] of Object.entries(rawImporters)) {
    const family = knownImporterFamilies.find((item) => item === key);
    if (!family) {
      throw new DocumentError(
        "engine-load",
        `Unknown SDK asset manifest importer "${key}" at ${safeManifestHref}.`,
        "",
        -1,
        "engine",
        { resource: safeManifestHref },
      );
    }
    const validated = validateImporterEntry(
      family,
      entry,
      base,
      safeManifestHref,
    );
    out[family] = { file: validated.file, sha256: validated.sha256 };
  }
  return out;
}

export function parseStaticManifest(
  raw: unknown,
  safeManifestHref: string,
  format: OfficeFormat,
  base: URL,
): StaticManifest {
  const obj = assertManifestHeader(raw, safeManifestHref, format);
  const engines = obj.engines;
  const workers = obj.workers;
  if (!isPlainObject(engines) || !isPlainObject(workers)) {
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
  if (obj.inspect !== undefined) {
    if (
      !isPlainObject(obj.inspect) ||
      typeof obj.inspect.file !== "string" ||
      typeof obj.inspect.sha256 !== "string" ||
      obj.inspect.sha256 !== assetManifest.inspect.sha256 ||
      obj.inspect.sha256 !== inspectBuildId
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
    inspectEntry = { file: obj.inspect.file, sha256: obj.inspect.sha256 };
  }
  let collaborationEntry:
    { readonly file: string; readonly sha256: string } | undefined;
  if (obj.collaboration !== undefined) {
    if (
      !isPlainObject(obj.collaboration) ||
      typeof obj.collaboration.file !== "string" ||
      typeof obj.collaboration.sha256 !== "string" ||
      obj.collaboration.sha256 !== assetManifest.collaboration.sha256 ||
      obj.collaboration.sha256 !== collaborationBuildId
    ) {
      throw new DocumentError(
        "engine-load",
        `Incompatible SDK asset manifest collaboration entry at ${safeManifestHref}.`,
        "",
        -1,
        "engine",
        { resource: safeManifestHref },
      );
    }
    collaborationEntry = {
      file: obj.collaboration.file,
      sha256: obj.collaboration.sha256,
    };
  }
  const importers =
    obj.importers !== undefined
      ? parseManifestImporters(obj.importers, base, safeManifestHref)
      : undefined;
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
  const rawFonts = obj.fonts === undefined ? [] : obj.fonts;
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
  const hasDefaultProfile = Object.hasOwn(obj, "defaultProfile");
  const hasProfile = Object.hasOwn(obj, "profile");
  const rawProfile = hasDefaultProfile
    ? obj.defaultProfile
    : hasProfile
      ? obj.profile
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
    version: sdkVersion,
    abi: sdkAbi,
    engines: {
      [format]: { file: engineEntry.file, sha256: engineEntry.sha256 },
    },
    ...(inspectEntry !== undefined ? { inspect: inspectEntry } : {}),
    ...(collaborationEntry !== undefined
      ? { collaboration: collaborationEntry }
      : {}),
    ...(importers !== undefined ? { importers } : {}),
    workers: {
      [format]: { file: workerEntry.file, sha256: workerEntry.sha256 },
    },
    fonts,
    defaultProfile: validatedProfile,
  };
}

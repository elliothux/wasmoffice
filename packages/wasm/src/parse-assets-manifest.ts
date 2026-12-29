import {
  collaborationBuildId,
  engineBuildIds,
  importerBuildIds,
  inspectBuildId,
  sdkAbi,
  sdkVersion,
} from "@wasmoffice/wasm/engine-source";
import { DocumentError } from "./abi/session.js";
import type { ImporterFamily } from "./importers.js";
import { isPlainObject, sanitizeResourceUrl } from "./assets-config.js";

const SHA256_PATTERN = /^[0-9a-f]{64}$/;
const FORMAT_NAMES = ["docx", "xlsx", "pptx", "pdf"] as const;
const IMPORTER_FAMILIES: readonly ImporterFamily[] = [
  "odf",
  "xml-packages",
  "publication",
  "legacy",
  "iwork",
];
const FORBIDDEN_LEGACY_KEYS = ["fonts", "defaultProfile", "profile"] as const;

export type AssetsManifestFormat = (typeof FORMAT_NAMES)[number];

export interface AssetsManifestFileEntry {
  readonly file: string;
  readonly sha256: string;
  readonly size: number;
}

export interface AssetsManifestV1 {
  readonly version: string;
  readonly abi: number;
  readonly engines: Readonly<
    Record<AssetsManifestFormat, AssetsManifestFileEntry>
  >;
  readonly inspect?: AssetsManifestFileEntry | undefined;
  readonly collaboration?: AssetsManifestFileEntry | undefined;
  readonly importers?:
    | Readonly<Partial<Record<ImporterFamily, AssetsManifestFileEntry>>>
    | undefined;
  readonly workers: Readonly<
    Record<AssetsManifestFormat, AssetsManifestFileEntry>
  >;
  readonly bundledFontsManifestSha256?: string | undefined;
}

function invalidManifest(message: string, safeManifestHref: string): never {
  throw new DocumentError("engine-load", message, "", -1, "engine", {
    resource: safeManifestHref,
  });
}

export interface WorkerPackageEntry extends AssetsManifestFileEntry {
  readonly package: string;
  readonly exportPath: string;
}

export function resolveRuntimeAssetUrl(
  file: string,
  base: URL,
  part: "engine" | "worker",
  safeManifestHref: string,
): URL {
  if (
    file.length === 0 ||
    file.startsWith("/") ||
    file.includes("\\") ||
    file.includes("\0") ||
    file.includes("?") ||
    file.includes("#") ||
    /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(file)
  ) {
    throw new DocumentError(
      "engine-load",
      `Invalid SDK asset path "${file}" at ${safeManifestHref}.`,
      part,
      -1,
      part,
      { resource: safeManifestHref },
    );
  }
  const lowered = file.toLowerCase();
  if (
    lowered.includes("%2e") ||
    lowered.includes("%2f") ||
    lowered.includes("%5c") ||
    lowered.includes("%00")
  ) {
    throw new DocumentError(
      "engine-load",
      `Encoded traversal forbidden in SDK asset path "${file}" at ${safeManifestHref}.`,
      part,
      -1,
      part,
      { resource: safeManifestHref },
    );
  }
  const segments = file.split("/");
  if (segments.some((seg) => seg === "" || seg === "." || seg === "..")) {
    throw new DocumentError(
      "engine-load",
      `Unsafe SDK asset path "${file}" at ${safeManifestHref}.`,
      part,
      -1,
      part,
      { resource: safeManifestHref },
    );
  }
  const baseDir = new URL(base.href);
  if (!baseDir.pathname.endsWith("/"))
    baseDir.pathname = `${baseDir.pathname}/`;
  const resolved = new URL(file, baseDir);
  if (
    resolved.origin !== baseDir.origin ||
    !resolved.pathname.startsWith(baseDir.pathname)
  ) {
    throw new DocumentError(
      "engine-load",
      `SDK asset escaped directory bounds: ${sanitizeResourceUrl(resolved)}`,
      part,
      -1,
      part,
      { resource: sanitizeResourceUrl(resolved) },
    );
  }
  return resolved;
}

function parseFileEntry(
  raw: unknown,
  label: string,
  base: URL,
  part: "engine" | "worker",
  safeManifestHref: string,
  expectedSha256?: string,
): AssetsManifestFileEntry {
  if (
    !isPlainObject(raw) ||
    typeof raw.file !== "string" ||
    typeof raw.sha256 !== "string" ||
    !SHA256_PATTERN.test(raw.sha256) ||
    typeof raw.size !== "number" ||
    !Number.isSafeInteger(raw.size) ||
    raw.size < 0
  ) {
    invalidManifest(
      `Invalid assets manifest entry for ${label} at ${safeManifestHref}.`,
      safeManifestHref,
    );
  }
  resolveRuntimeAssetUrl(raw.file, base, part, safeManifestHref);
  if (expectedSha256 !== undefined && raw.sha256 !== expectedSha256) {
    invalidManifest(
      `Assets manifest build mismatch for ${label}: expected ${expectedSha256}, got ${raw.sha256}.`,
      safeManifestHref,
    );
  }
  return {
    file: raw.file,
    sha256: raw.sha256,
    size: raw.size,
  };
}

/**
 * Parse and validate the v1 runtime-only `assets.manifest.json`.
 * Rejects legacy `fonts`, `defaultProfile`, and `profile` fields so fonts remain
 * strictly decoupled in `fonts.manifest.json`.
 */
export function parseAssetsManifestV1(
  raw: unknown,
  baseUrl: URL,
  safeManifestHref: string,
): AssetsManifestV1 {
  if (!isPlainObject(raw)) {
    invalidManifest(
      `Invalid assets manifest root at ${safeManifestHref}: expected JSON object.`,
      safeManifestHref,
    );
  }
  for (const legacyKey of FORBIDDEN_LEGACY_KEYS) {
    if (Object.hasOwn(raw, legacyKey)) {
      invalidManifest(
        `Legacy field "${legacyKey}" is forbidden in runtime-only assets.manifest.json at ${safeManifestHref}.`,
        safeManifestHref,
      );
    }
  }
  if (
    raw.version !== sdkVersion ||
    typeof raw.abi !== "number" ||
    !Number.isSafeInteger(raw.abi) ||
    raw.abi !== sdkAbi
  ) {
    invalidManifest(
      `Incompatible assets manifest at ${safeManifestHref} (expected version ${sdkVersion}, ABI ${sdkAbi}).`,
      safeManifestHref,
    );
  }
  if (!isPlainObject(raw.engines) || !isPlainObject(raw.workers)) {
    invalidManifest(
      `Assets manifest at ${safeManifestHref} must contain engines and workers objects.`,
      safeManifestHref,
    );
  }

  const engines: Partial<
    Record<AssetsManifestFormat, AssetsManifestFileEntry>
  > = {};
  const workers: Partial<
    Record<AssetsManifestFormat, AssetsManifestFileEntry>
  > = {};
  for (const format of FORMAT_NAMES) {
    engines[format] = parseFileEntry(
      raw.engines[format],
      `engines.${format}`,
      baseUrl,
      "engine",
      safeManifestHref,
      engineBuildIds[format],
    );
    workers[format] = parseFileEntry(
      raw.workers[format],
      `workers.${format}`,
      baseUrl,
      "worker",
      safeManifestHref,
    );
  }

  const inspect =
    raw.inspect !== undefined
      ? parseFileEntry(
          raw.inspect,
          "inspect",
          baseUrl,
          "engine",
          safeManifestHref,
          inspectBuildId,
        )
      : undefined;
  const collaboration =
    raw.collaboration !== undefined
      ? parseFileEntry(
          raw.collaboration,
          "collaboration",
          baseUrl,
          "engine",
          safeManifestHref,
          collaborationBuildId,
        )
      : undefined;

  let importers:
    Partial<Record<ImporterFamily, AssetsManifestFileEntry>> | undefined;
  if (raw.importers !== undefined) {
    if (!isPlainObject(raw.importers)) {
      invalidManifest(
        `Invalid importers map in assets manifest at ${safeManifestHref}.`,
        safeManifestHref,
      );
    }
    const parsedImporters: Partial<
      Record<ImporterFamily, AssetsManifestFileEntry>
    > = {};
    for (const [key, entry] of Object.entries(raw.importers)) {
      const family = IMPORTER_FAMILIES.find((item) => item === key);
      if (!family) {
        invalidManifest(
          `Unknown importer "${key}" in assets manifest at ${safeManifestHref}.`,
          safeManifestHref,
        );
      }
      parsedImporters[family] = parseFileEntry(
        entry,
        `importers.${family}`,
        baseUrl,
        "engine",
        safeManifestHref,
        importerBuildIds[family],
      );
    }
    importers = parsedImporters;
  }

  let bundledFontsManifestSha256: string | undefined;
  if (raw.bundledFontsManifestSha256 !== undefined) {
    if (
      typeof raw.bundledFontsManifestSha256 !== "string" ||
      !SHA256_PATTERN.test(raw.bundledFontsManifestSha256)
    ) {
      invalidManifest(
        `Invalid bundledFontsManifestSha256 in assets manifest at ${safeManifestHref}.`,
        safeManifestHref,
      );
    }
    bundledFontsManifestSha256 = raw.bundledFontsManifestSha256;
  }

  return {
    version: sdkVersion,
    abi: sdkAbi,
    engines: engines as Record<AssetsManifestFormat, AssetsManifestFileEntry>,
    ...(inspect !== undefined ? { inspect } : {}),
    ...(collaboration !== undefined ? { collaboration } : {}),
    ...(importers !== undefined ? { importers } : {}),
    workers: workers as Record<AssetsManifestFormat, AssetsManifestFileEntry>,
    ...(bundledFontsManifestSha256 !== undefined
      ? { bundledFontsManifestSha256 }
      : {}),
  };
}

/** Validate `worker-packages.generated.json` produced by `tools/build-packages.mbtx`. */
export function parseWorkerPackagesManifest(
  raw: unknown,
  label = "worker-packages.generated.json",
): Readonly<Record<AssetsManifestFormat, WorkerPackageEntry>> {
  if (!isPlainObject(raw)) {
    invalidManifest(`Invalid ${label}: expected JSON object.`, label);
  }
  const out: Partial<Record<AssetsManifestFormat, WorkerPackageEntry>> = {};
  for (const format of FORMAT_NAMES) {
    const entry = raw[format];
    if (
      !isPlainObject(entry) ||
      typeof entry.package !== "string" ||
      !entry.package.startsWith("@wasmoffice/") ||
      typeof entry.exportPath !== "string" ||
      !entry.exportPath.startsWith("@wasmoffice/") ||
      typeof entry.file !== "string" ||
      typeof entry.sha256 !== "string" ||
      !SHA256_PATTERN.test(entry.sha256) ||
      typeof entry.size !== "number" ||
      !Number.isSafeInteger(entry.size) ||
      entry.size < 0
    ) {
      invalidManifest(
        `Invalid worker package entry for ${format} in ${label}.`,
        label,
      );
    }
    out[format] = {
      package: entry.package,
      exportPath: entry.exportPath,
      file: entry.file,
      sha256: entry.sha256,
      size: entry.size,
    };
  }
  return out as Record<AssetsManifestFormat, WorkerPackageEntry>;
}

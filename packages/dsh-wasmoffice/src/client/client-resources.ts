import { loadEngine, type EngineHandle } from "@wasmoffice/wasm";
import type { BrowserEditorResources } from "@wasmoffice/wasm/assets";
import type { LiveDocumentFormat } from "../live-protocol.js";
import { resolveApiBase } from "./dsh-client-types.js";

interface AssetManifestShape {
  readonly engines?: Readonly<
    Record<string, { readonly file?: string } | undefined>
  >;
  readonly workers?: Readonly<
    Record<string, { readonly file?: string } | undefined>
  >;
  readonly fonts?: readonly {
    readonly file?: string;
    readonly identity?: string;
  }[];
  readonly defaultProfile?: Readonly<Record<string, string>>;
  readonly profile?: Readonly<Record<string, string>>;
}

interface LoadedFontsResult {
  readonly fonts: BrowserEditorResources["fonts"];
  readonly profile: Readonly<Record<string, string>>;
}

let cachedManifest: Promise<AssetManifestShape> | null = null;
let cachedFonts: Promise<LoadedFontsResult> | null = null;
const cachedEngines = new Map<LiveDocumentFormat, Promise<EngineHandle>>();

function assetUrl(relativePath: string): URL {
  const baseHref = globalThis.location?.href ?? "http://localhost/";
  const apiBase = resolveApiBase();
  const cleanRel = relativePath.replace(/^\/+/, "");
  return new URL(`${apiBase}/assets/${cleanRel}`, baseHref);
}

function loadManifest(signal?: AbortSignal): Promise<AssetManifestShape> {
  if (!cachedManifest) {
    const pending = fetch(assetUrl("asset-manifest.json"), {
      cache: "no-store",
      ...(signal ? { signal } : {}),
    }).then(async (res) => {
      if (!res.ok) {
        throw new Error(
          `Failed to load asset-manifest.json: HTTP ${res.status}`,
        );
      }
      return (await res.json()) as AssetManifestShape;
    });
    cachedManifest = pending;
    void pending.catch(() => {
      if (cachedManifest === pending) cachedManifest = null;
    });
  }
  return cachedManifest;
}

function loadFormatEngine(
  format: LiveDocumentFormat,
  engineFile: string,
  signal?: AbortSignal,
): Promise<EngineHandle> {
  const existing = cachedEngines.get(format);
  if (existing) return existing;
  const pending = fetch(assetUrl(engineFile), {
    cache: "force-cache",
    ...(signal ? { signal } : {}),
  }).then(async (res) => {
    if (!res.ok) {
      throw new Error(`Failed to load ${engineFile}: HTTP ${res.status}`);
    }
    const bytes = new Uint8Array(await res.arrayBuffer());
    return loadEngine(bytes, signal);
  });
  cachedEngines.set(format, pending);
  void pending.catch(() => {
    if (cachedEngines.get(format) === pending) cachedEngines.delete(format);
  });
  return pending;
}

function loadFonts(
  manifest: AssetManifestShape,
  signal?: AbortSignal,
): Promise<LoadedFontsResult> {
  if (cachedFonts) return cachedFonts;
  const entries = (manifest.fonts ?? []).filter(
    (font): font is { readonly file: string; readonly identity: string } =>
      typeof font.file === "string" && typeof font.identity === "string",
  );
  const pending = Promise.all(
    entries.map(async (entry) => {
      const res = await fetch(assetUrl(entry.file), {
        cache: "force-cache",
        ...(signal ? { signal } : {}),
      });
      if (!res.ok) {
        throw new Error(
          `Failed to load font ${entry.file}: HTTP ${res.status}`,
        );
      }
      return {
        identity: entry.identity,
        bytes: new Uint8Array(await res.arrayBuffer()),
      };
    }),
  ).then((fonts) => ({
    fonts,
    profile: { ...(manifest.defaultProfile ?? manifest.profile) },
  }));
  cachedFonts = pending;
  void pending.catch(() => {
    if (cachedFonts === pending) cachedFonts = null;
  });
  return pending;
}

/**
 * Load engine, fonts, and worker URL from `/wasmoffice-api/assets/` over any
 * standard secure scheme (`http:`, `https:`, and Electron `dsh-app:`).
 */
export async function resolveClientResources(
  format: LiveDocumentFormat,
  signal?: AbortSignal,
): Promise<BrowserEditorResources> {
  const manifest = await loadManifest(signal);
  const engineFile = manifest.engines?.[format]?.file;
  const workerFile = manifest.workers?.[format]?.file;
  if (!engineFile || !workerFile) {
    throw new Error(`Asset manifest missing engine/worker entry for ${format}`);
  }
  const [engine, fontData] = await Promise.all([
    loadFormatEngine(format, engineFile, signal),
    loadFonts(manifest, signal),
  ]);
  return {
    engine,
    workerUrl: assetUrl(workerFile),
    fonts: fontData.fonts,
    profile: fontData.profile,
  };
}

import { loadEngine, type EngineHandle } from "@wasmoffice/wasm";
import type { BrowserEditorResources } from "@wasmoffice/wasm/assets";
import type { LiveDocumentFormat } from "../live-protocol.js";
import { resolveApiBase } from "./dsh-client-types.js";

interface AssetsManifestShape {
  readonly engines?: Readonly<
    Record<string, { readonly file?: string } | undefined>
  >;
  readonly workers?: Readonly<
    Record<string, { readonly file?: string } | undefined>
  >;
  readonly bundledFontsManifestSha256?: string | undefined;
}

let cachedManifest: Promise<AssetsManifestShape> | null = null;
const cachedEngines = new Map<LiveDocumentFormat, Promise<EngineHandle>>();

function assetUrl(relativePath: string): URL {
  const baseHref = globalThis.location?.href ?? "http://localhost/";
  const apiBase = resolveApiBase();
  const cleanRel = relativePath.replace(/^\/+/, "");
  return new URL(`${apiBase}/assets/${cleanRel}`, baseHref);
}

function loadManifest(signal?: AbortSignal): Promise<AssetsManifestShape> {
  if (!cachedManifest) {
    const pending = fetch(assetUrl("assets.manifest.json"), {
      cache: "no-store",
      ...(signal ? { signal } : {}),
    }).then(async (res) => {
      if (!res.ok) {
        throw new Error(
          `Failed to load assets.manifest.json: HTTP ${res.status}`,
        );
      }
      return (await res.json()) as AssetsManifestShape;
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

/**
 * Load runtime engine, worker URL, and bundled font manifest trust anchor from
 * `/wasmoffice-api/assets/` over any standard secure scheme (`http:`, `https:`, `dsh-app:`).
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
  const engine = await loadFormatEngine(format, engineFile, signal);
  const bundledSha = manifest.bundledFontsManifestSha256;
  return {
    engine,
    workerUrl: assetUrl(workerFile),
    ...(bundledSha !== undefined
      ? {
          fontsManifestUrl: assetUrl("fonts/fonts.manifest.json"),
          bundledFontsManifestSha256: bundledSha,
        }
      : {}),
  };
}

import { ARTIFACT_DEFINITIONS } from "@wasmoffice/wasm";
import "@wasmoffice/web-core/surface.css";
import {
  WasmOfficeSurface,
  type SurfaceDocumentAdapter,
  type SurfaceOptions,
  type SurfaceViewport,
  type WasmRasterModule,
} from "@wasmoffice/web-core";

export const DEFAULT_VIEW_ARTIFACT = ARTIFACT_DEFINITIONS["view-docx"].wasmFile;

export interface WebEmbedMountOptions {
  readonly container: HTMLElement;
  readonly canvas: HTMLCanvasElement;
  readonly overlayCanvas: HTMLCanvasElement;
  readonly rasterModule: WasmRasterModule;
  readonly adapter: SurfaceDocumentAdapter;
  readonly viewport?: Partial<SurfaceViewport>;
}

/**
 * Mount a bare WasmOfficeSurface with strict CSP (`style-src-attr 'none'`),
 * zero default chrome, and zero UI framework dependency.
 */
export async function mountWebSurface(
  options: WebEmbedMountOptions,
): Promise<WasmOfficeSurface> {
  const surfaceOptions: SurfaceOptions = {
    container: options.container,
    canvas: options.canvas,
    overlayCanvas: options.overlayCanvas,
    rasterModule: options.rasterModule,
    adapter: options.adapter,
    preferredBackend: "auto",
    enableRecovery: false,
    ...(options.viewport !== undefined ? { viewport: options.viewport } : {}),
  };
  return WasmOfficeSurface.create(surfaceOptions);
}

/**
 * Query required DOM mount nodes declared in index.html.
 */
export function resolveSurfaceElements(doc: Document = document): {
  readonly container: HTMLElement;
  readonly canvas: HTMLCanvasElement;
  readonly overlayCanvas: HTMLCanvasElement;
} {
  const container = doc.getElementById("surface-host");
  const canvas = doc.getElementById("surface-canvas");
  const overlayCanvas = doc.getElementById("surface-overlay");
  if (
    !(container instanceof HTMLElement) ||
    !(canvas instanceof HTMLCanvasElement) ||
    !(overlayCanvas instanceof HTMLCanvasElement)
  ) {
    throw new Error("Missing #surface-host or canvas mount elements");
  }
  return { container, canvas, overlayCanvas };
}

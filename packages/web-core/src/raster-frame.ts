import type { DrawRect, DrawingBatch } from "@open-document/wasm/abi/drawing";
import type { SceneRasterSource } from "@open-document/wasm/abi/flat-scene";
import type { SurfaceBitmap } from "./image.js";

export interface RasterFrame {
  readonly source: SceneRasterSource;
  readonly outlines: DrawingBatch["outlines"];
  readonly width: number;
  readonly height: number;
  readonly scale: number;
  readonly baseIds: readonly string[];
  readonly refreshBase: boolean;
  readonly damage: DrawRect;
  readonly images: readonly string[];
  readonly bitmaps: readonly SurfaceBitmap[];
  readonly cacheImageSamples: boolean;
  readonly cachePathMasks: boolean;
}

export type RasterCommand =
  | {
      operation: "attachSceneRaster";
      id: number;
      base: OffscreenCanvas;
      active: OffscreenCanvas;
    }
  | { operation: "paintSceneRaster"; id: number; frame: RasterFrame }
  | { operation: "releaseSceneRaster"; id: number };

export interface SceneRasterClient {
  paint(frame: RasterFrame): Promise<ImageBitmap>;
  dispose(): void;
}

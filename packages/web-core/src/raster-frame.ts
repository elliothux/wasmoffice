import type { DrawRect, DrawingBatch } from "@wasmoffice/wasm/abi/drawing";
import type { SceneRasterSource } from "@wasmoffice/wasm/abi/flat-scene";
import type { SurfaceBitmap } from "./image.js";

interface RasterOptions {
  readonly width: number;
  readonly height: number;
  readonly scale: number;
  readonly refreshBase: boolean;
  readonly damage: DrawRect;
  readonly images: readonly string[];
  readonly bitmaps: readonly SurfaceBitmap[];
  readonly cacheImageSamples: boolean;
  readonly cachePathMasks: boolean;
  readonly officeImageSampling: boolean;
}

export interface RasterFrame extends RasterOptions {
  readonly source: SceneRasterSource;
  readonly outlines: DrawingBatch["outlines"];
  readonly baseIds: readonly string[];
}

export type RasterPaint = Omit<RasterFrame, "baseIds"> & {
  readonly baseIds?: readonly string[];
};

type RasterReference = RasterOptions & {
  readonly scene: {
    readonly id: number;
    readonly index: number;
  };
  readonly baseIds?: readonly string[];
};

export type RasterCommand =
  | {
      operation: "attachSceneRaster";
      id: number;
      base: OffscreenCanvas;
      active: OffscreenCanvas;
    }
  | {
      operation: "paintSceneRaster";
      id: number;
      frame: RasterFrame | RasterReference;
    }
  | { operation: "releaseSceneRaster"; id: number };

export interface SceneRasterClient {
  paint(frame: RasterFrame): Promise<ImageBitmap>;
  dispose(): void;
}

export function isRasterOutlines(
  value: unknown,
): value is DrawingBatch["outlines"] {
  return (
    Array.isArray(value) &&
    value.every(
      (item: unknown) =>
        item !== null &&
        typeof item === "object" &&
        "key" in item &&
        typeof item.key === "string" &&
        "path" in item &&
        typeof item.path === "string",
    )
  );
}

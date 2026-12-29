import {
  SceneStrings,
  sceneRegionAt,
  sceneRasterRegion,
  sceneRasterSource,
} from "@wasmoffice/wasm/abi/flat-scene";
import type { SceneRasterSource } from "@wasmoffice/wasm/abi/flat-scene";
import { CanvasRenderer } from "./drawing.js";
import { intersectsDamage, rasterPatchNodes } from "./drawing-damage.js";
import { closeSurfaceBitmaps } from "./image.js";
import {
  canvasToImageBitmap,
  canvasUnavailableError,
} from "./canvas-context.js";
import type {
  RasterCommand,
  RasterFrame,
  RasterPaint,
} from "./raster-frame.js";

const retainedScenes = 2;
const retainedSceneBytes = 8 * 1024 * 1024;
const retainedOutlineUnits = 1024 * 1024;

interface RetainedScene {
  readonly data: ArrayBuffer;
  readonly outlines: RasterFrame["outlines"];
  readonly regions: Map<number, SceneRasterSource>;
}

export function isRasterCommand(command: {
  operation: string;
}): command is RasterCommand {
  return (
    command.operation === "attachSceneRaster" ||
    command.operation === "paintSceneRaster" ||
    command.operation === "releaseSceneRaster"
  );
}

class WorkerRaster {
  private readonly images = new Map<string, ImageBitmap>();
  private readonly colors = new Map<string, ImageBitmap>();
  private readonly pixels = new Map<string, Uint8Array>();
  private readonly renderer = new CanvasRenderer(
    undefined,
    this.pixels,
    this.colors,
  );
  private hasBase = false;
  private baseIds = new Set<string>();

  constructor(
    private readonly base: OffscreenCanvas,
    private readonly active: OffscreenCanvas,
  ) {}

  private retainImages(keys: ReadonlySet<string>): void {
    for (const [key, bitmap] of this.images) {
      if (keys.has(key)) continue;
      bitmap.close();
      this.images.delete(key);
      this.colors.get(key)?.close();
      this.colors.delete(key);
      this.pixels.delete(key);
    }
  }

  async paint(frame: RasterPaint, retained = false): Promise<ImageBitmap> {
    const { width, height, scale, damage } = frame;
    for (const { key, bitmap, colors, pixels } of frame.bitmaps) {
      this.images.get(key)?.close();
      this.colors.get(key)?.close();
      this.images.set(key, bitmap);
      if (colors) this.colors.set(key, colors);
      else this.colors.delete(key);
      if (pixels) this.pixels.set(key, pixels);
      else this.pixels.delete(key);
    }
    this.retainImages(new Set(frame.images));
    if (frame.baseIds) this.baseIds = new Set(frame.baseIds);
    const baseIds = this.baseIds;
    const partial = damage.width !== width || damage.height !== height;
    let source = frame.source;
    if (retained) {
      const nodes = source.region.nodes;
      source = {
        ...source,
        region: {
          ...source.region,
          ...(partial &&
            nodes && {
              nodes: rasterPatchNodes(nodes, baseIds, damage, scale),
            }),
          ...(frame.officeImageSampling && { imageSampling: "office" }),
        },
      };
    }
    const layout = {
      regions: [sceneRasterRegion(source)],
      outlines: frame.outlines,
      images: [...frame.images],
    };
    if (baseIds.size) {
      if (frame.refreshBase || !this.hasBase) {
        this.hasBase = false;
        if (this.base.width !== width) this.base.width = width;
        if (this.base.height !== height) this.base.height = height;
        const target = this.base.getContext("2d");
        if (!target)
          throw canvasUnavailableError("Static canvas is unavailable");
        target.resetTransform();
        target.clearRect(0, 0, width, height);
        target.setTransform(scale, 0, 0, scale, 0, 0);
        this.renderer.drawRegion(
          target,
          layout,
          0,
          this.images,
          undefined,
          false,
          frame.cacheImageSamples,
          undefined,
          frame.cachePathMasks,
          (node) => baseIds.has(node.nodeId),
        );
        this.hasBase = true;
      }
    } else if (this.hasBase) {
      this.hasBase = false;
      this.base.width = this.base.height = 0;
    }
    if (this.active.width !== width) this.active.width = width;
    if (this.active.height !== height) this.active.height = height;
    const target = this.active.getContext("2d");
    if (!target) throw canvasUnavailableError("Active canvas is unavailable");
    target.save();
    try {
      target.resetTransform();
      // The returned bitmap already crops damage. An outer clip changes Skia's
      // antialiasing where transformed object clips intersect.
      target.clearRect(damage.x, damage.y, damage.width, damage.height);
      if (this.hasBase) {
        target.imageSmoothingEnabled = false;
        target.drawImage(
          this.base,
          damage.x,
          damage.y,
          damage.width,
          damage.height,
          damage.x,
          damage.y,
          damage.width,
          damage.height,
        );
      }
      target.imageSmoothingEnabled = true;
      target.setTransform(scale, 0, 0, scale, 0, 0);
      this.renderer.drawRegion(
        target,
        layout,
        0,
        this.images,
        undefined,
        true,
        frame.cacheImageSamples,
        partial ? damage : undefined,
        frame.cachePathMasks,
        (node) =>
          !baseIds.has(node.nodeId) &&
          (!partial || intersectsDamage(node, damage, scale)),
      );
    } finally {
      target.restore();
    }
    if (partial) {
      try {
        return await createImageBitmap(
          this.active,
          damage.x,
          damage.y,
          damage.width,
          damage.height,
        );
      } catch (cause) {
        throw canvasUnavailableError(
          "Scene raster bitmap transfer failed",
          cause,
        );
      }
    }
    return canvasToImageBitmap(this.active);
  }

  dispose(): void {
    this.renderer.dispose();
    this.retainImages(new Set());
    this.base.width =
      this.base.height =
      this.active.width =
      this.active.height =
        0;
  }
}

export class WorkerRasters {
  private readonly layers = new Map<number, WorkerRaster>();
  private readonly scenes = new Map<number, RetainedScene>();
  private readonly strings = new SceneStrings();
  private nextScene = 0;

  retain(
    data: ArrayBuffer,
    sent: ArrayBuffer,
    outlines: RasterFrame["outlines"],
  ): number | undefined {
    if (data.byteLength > retainedSceneBytes) return undefined;
    let units = 0;
    for (const { key, path } of outlines) {
      units += key.length + path.length;
      if (units > retainedOutlineUnits) return undefined;
    }
    const oldest = this.scenes.keys().next();
    if (this.scenes.size === retainedScenes && !oldest.done)
      this.scenes.delete(oldest.value);
    const id = ++this.nextScene;
    this.scenes.set(id, {
      data: sent === data ? data.slice(0) : data,
      outlines,
      regions: new Map(),
    });
    return id;
  }

  execute(command: RasterCommand): Promise<ImageBitmap> | null {
    switch (command.operation) {
      case "attachSceneRaster":
        if (typeof OffscreenCanvas !== "function")
          throw canvasUnavailableError(
            "OffscreenCanvas is unavailable in Worker",
          );
        this.layers.set(
          command.id,
          new WorkerRaster(command.base, command.active),
        );
        return null;
      case "releaseSceneRaster":
        this.layers.get(command.id)?.dispose();
        this.layers.delete(command.id);
        return null;
      case "paintSceneRaster": {
        const raster = this.layers.get(command.id);
        if (!raster) throw new Error("Scene raster is closed");
        const frame = command.frame;
        if ("source" in frame) return raster.paint(frame);
        const { id, index } = frame.scene;
        const retained = this.scenes.get(id);
        if (!retained) {
          closeSurfaceBitmaps(frame.bitmaps);
          return null;
        }
        let source = retained.regions.get(index);
        try {
          if (!source) {
            source = sceneRasterSource(
              sceneRegionAt(retained.data, index, this.strings),
            );
            if (!source) throw new Error("Missing retained raster source");
            retained.regions.set(index, source);
          }
        } catch (error) {
          closeSurfaceBitmaps(frame.bitmaps);
          throw error;
        }
        return raster.paint(
          { ...frame, outlines: retained.outlines, source },
          true,
        );
      }
    }
  }

  clear(): void {
    for (const raster of this.layers.values()) raster.dispose();
    this.layers.clear();
    this.scenes.clear();
    this.strings.clear();
  }
}

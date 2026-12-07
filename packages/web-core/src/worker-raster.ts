import { sceneRasterRegion } from "@open-document/wasm/abi/flat-scene";
import { CanvasRenderer } from "./drawing.js";
import { intersectsDamage } from "./drawing-damage.js";
import type { RasterCommand, RasterFrame } from "./raster-frame.js";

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

  async paint(frame: RasterFrame): Promise<ImageBitmap> {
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
    const layout = {
      regions: [sceneRasterRegion(frame.source)],
      outlines: frame.outlines,
      images: [...frame.images],
    };
    const baseIds = new Set(frame.baseIds);
    if (baseIds.size) {
      if (frame.refreshBase || !this.hasBase) {
        this.hasBase = false;
        if (this.base.width !== width) this.base.width = width;
        if (this.base.height !== height) this.base.height = height;
        const target = this.base.getContext("2d");
        if (!target) throw new Error("Static canvas is unavailable");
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
    if (!target) throw new Error("Active canvas is unavailable");
    const partial = damage.width !== width || damage.height !== height;
    target.save();
    try {
      target.resetTransform();
      if (partial) {
        const clip = new Path2D();
        clip.rect(damage.x, damage.y, damage.width, damage.height);
        target.clip(clip);
      }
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
    return partial
      ? createImageBitmap(
          this.active,
          damage.x,
          damage.y,
          damage.width,
          damage.height,
        )
      : this.active.transferToImageBitmap();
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

  execute(command: RasterCommand): Promise<ImageBitmap> | null {
    switch (command.operation) {
      case "attachSceneRaster":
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
        return raster.paint(command.frame);
      }
    }
  }

  clear(): void {
    for (const raster of this.layers.values()) raster.dispose();
    this.layers.clear();
  }
}

import { CanvasRenderer } from "./drawing.js";
import { drawImagePlaceholder } from "./drawing-image.js";
import { imageSampleAtlasPixelBudget } from "./drawing-image-atlas.js";
import {
  intersectsDamage,
  sameNode,
  sameNodeOrder,
  sameRaster,
  sceneDamage,
  staticNodeCount,
} from "./drawing-damage.js";
import { documentFailure } from "./connection.js";
import { closeSurfaceBitmaps, type SurfaceBitmap } from "./image.js";
import { sceneRasterSource } from "@wasmoffice/wasm/abi/flat-scene";
import type { SceneRasterClient } from "./raster-frame.js";
import {
  beginNodeTransform,
  maxInteractiveReplayCommands,
} from "./retained-node-transform.js";
import {
  canvasToBlob,
  createCanvas2D,
  isCanvasUnavailableError,
  isOffscreenCanvas,
  type CanvasBacking,
} from "./canvas-context.js";
import type {
  DrawingBatch,
  DrawingRegion,
  DrawCommand,
  SceneNode,
} from "@wasmoffice/wasm/abi/drawing";

interface PaintedRegion {
  region: DrawingRegion;
  outlines: ReadonlyMap<string, string>;
  images: Map<string, ImageBitmap>;
  scale: number;
  base: readonly SceneNode[];
  baseIds: ReadonlySet<string>;
  uniqueNodes: boolean;
  worker: boolean;
}

function outlinePaths(
  outlines: DrawingBatch["outlines"],
  before?: ReadonlyMap<string, string>,
): ReadonlyMap<string, string> {
  if (before?.size === outlines.length) {
    let index = 0;
    let equal = true;
    for (const [key, path] of before) {
      const outline = outlines[index++]!;
      if (outline.key === key && outline.path === path) continue;
      equal = false;
      break;
    }
    if (equal) return before;
  }
  const paths = new Map<string, string>();
  for (const { key, path } of outlines) paths.set(key, path);
  return paths;
}

function uniqueNodeIds(nodes: readonly SceneNode[]): boolean {
  const ids = new Set<string>();
  for (const { nodeId } of nodes) {
    if (ids.has(nodeId)) return false;
    ids.add(nodeId);
  }
  return true;
}

/** Canvas size, DPR, overlays and renderer resources shared by format hosts. */
export class CanvasSurface {
  readonly canvas: HTMLCanvasElement;
  private overlayCanvas: HTMLCanvasElement | undefined;
  private readonly renderer: CanvasRenderer;
  protected readonly images = new Map<string, ImageBitmap>();
  protected readonly imagePixels = new Map<string, Uint8Array>();
  protected readonly imageColors = new Map<string, ImageBitmap>();
  protected readonly imageKeys = new Map<string, string>();
  private key: string | undefined;
  private painted: PaintedRegion | undefined;
  private baseCanvas: CanvasBacking | undefined;
  private raster: SceneRasterClient | undefined;
  private rasterUnavailable = false;
  private rasterImages = new Map<string, ImageBitmap>();
  private frame = 0;
  private rasterDpr: number | undefined;
  private imageLevel: number | undefined;
  private closed = false;

  constructor(
    private readonly options: {
      cacheImageSamples?: boolean;
      cachePathMasks?: boolean;
      officeImageSampling?: boolean;
    } = {},
    private readonly imageSource?: CanvasSurface,
    document: Document = window.document,
  ) {
    this.canvas = document.createElement("canvas");
    const { imagePixels, imageColors } = imageSource ?? this;
    this.renderer = new CanvasRenderer(undefined, imagePixels, imageColors);
    this.canvas.setAttribute("aria-hidden", "true");
    this.canvas.style.display = "block";
  }

  /** Draws another region with the source surface's bitmaps and its own canvas. */
  createImageView(document = this.canvas.ownerDocument): CanvasSurface {
    return new CanvasSurface(this.options, this.imageSource ?? this, document);
  }

  private get drawingImages(): ReadonlyMap<string, ImageBitmap> {
    return (this.imageSource ?? this).images;
  }

  protected invalidatePaint(): void {
    this.key = undefined;
    this.painted = undefined;
    this.frame++;
  }

  showUnavailable(): void {
    this.invalidatePaint();
    const context = this.canvas.getContext("2d");
    context?.reset();
    this.overlayCanvas?.getContext("2d")?.reset();
    if (context)
      drawImagePlaceholder(
        context,
        0,
        0,
        this.canvas.width,
        this.canvas.height,
      );
  }

  /** Takes ownership even when decoding completes after disposal. */
  protected cacheImage(
    identity: string,
    bitmap: ImageBitmap,
    pixels?: Uint8Array,
    colors?: ImageBitmap,
  ): void {
    const previous = this.images.get(identity);
    if (
      this.closed ||
      (previous?.width === bitmap.width && previous.height === bitmap.height)
    ) {
      bitmap.close();
      colors?.close();
      if (this.closed) throw new Error("Canvas surface is disposed");
      return;
    }
    if (previous) {
      this.invalidatePaint();
      previous.close();
      this.imagePixels.delete(identity);
      this.imageColors.get(identity)?.close();
      this.imageColors.delete(identity);
    }
    this.images.set(identity, bitmap);
    if (pixels) this.imagePixels.set(identity, pixels);
    if (colors) this.imageColors.set(identity, colors);
  }

  knownImages(): string[] {
    return [...this.images.keys()];
  }

  hasImageScale(scale: number): boolean {
    return this.imageLevel === Math.ceil(Math.log2(scale));
  }

  knownImagesForScale(scale: number): string[] {
    return this.hasImageScale(scale) ? this.knownImages() : [];
  }

  adoptBitmaps(
    bitmaps: readonly SurfaceBitmap[],
    active: readonly string[],
    scale?: number,
  ): void {
    if (this.closed) {
      closeSurfaceBitmaps(bitmaps);
      throw new Error("Canvas surface is disposed");
    }
    for (const { key, bitmap, colors, pixels } of bitmaps)
      this.cacheImage(key, bitmap, pixels, colors);
    this.retainImages(new Set(active));
    if (scale !== undefined) this.imageLevel = Math.ceil(Math.log2(scale));
  }

  protected retainImages(identities: ReadonlySet<string>): void {
    for (const [identity, bitmap] of this.images) {
      if (identities.has(identity)) continue;
      bitmap.close();
      this.images.delete(identity);
      this.imagePixels.delete(identity);
      this.imageColors.get(identity)?.close();
      this.imageColors.delete(identity);
    }
  }

  protected retainImageKeys(keys: ReadonlySet<string>): void {
    for (const key of this.imageKeys.keys())
      if (!keys.has(key)) this.imageKeys.delete(key);
    this.retainImages(new Set(this.imageKeys.values()));
  }

  protected retainImageKeysLru(
    activeKeys: ReadonlySet<string>,
    maxPixels: number,
    maxEntries: number,
  ): void {
    for (const key of activeKeys) {
      const identity = this.imageKeys.get(key);
      if (identity === undefined) continue;
      this.imageKeys.delete(key);
      this.imageKeys.set(key, identity);
    }
    const counts = new Map<string, number>();
    let totalPixels = 0;
    for (const identity of this.imageKeys.values()) {
      const count = counts.get(identity) ?? 0;
      counts.set(identity, count + 1);
      if (count === 0) {
        const bitmap = this.images.get(identity);
        if (bitmap) totalPixels += bitmap.width * bitmap.height;
      }
    }
    for (const [key, identity] of this.imageKeys) {
      if (this.imageKeys.size <= maxEntries && totalPixels <= maxPixels) break;
      if (activeKeys.has(key)) continue;
      this.imageKeys.delete(key);
      const remaining = (counts.get(identity) ?? 1) - 1;
      counts.set(identity, remaining);
      if (remaining <= 0) {
        const bitmap = this.images.get(identity);
        if (bitmap) totalPixels -= bitmap.width * bitmap.height;
      }
    }
    this.retainImages(new Set(this.imageKeys.values()));
  }

  get overlay(): HTMLCanvasElement {
    if (this.closed) throw new Error("Canvas surface is disposed");
    if (this.overlayCanvas) return this.overlayCanvas;
    const overlay = this.canvas.ownerDocument.createElement("canvas");
    overlay.setAttribute("aria-hidden", "true");
    Object.assign(overlay.style, {
      position: "absolute",
      left: "0",
      top: "0",
      pointerEvents: "none",
    });
    this.overlayCanvas = overlay;
    this.key = undefined;
    return overlay;
  }

  draw(
    layout: DrawingBatch & { id?: number },
    index: number,
    zoom: number,
    liveImages?: ReadonlyMap<DrawCommand, CanvasImageSource>,
    rasterPixelLimit = Infinity,
  ): number {
    return this.drawFrame(layout, index, zoom, liveImages, rasterPixelLimit);
  }

  async drawRetained(
    client: { createSceneRaster(): SceneRasterClient },
    layout: DrawingBatch & { id?: number },
    index: number,
    zoom: number,
    rasterPixelLimit = Infinity,
  ): Promise<number> {
    return this.drawFrame(
      layout,
      index,
      zoom,
      undefined,
      rasterPixelLimit,
      client,
    );
  }

  protected canReplayInteractiveRegion(region: DrawingRegion): boolean {
    let commands = 0;
    if (!region.nodes)
      return region.commands.length <= maxInteractiveReplayCommands;
    for (const node of region.nodes) {
      commands += node.commandCount;
      if (commands > maxInteractiveReplayCommands) return false;
    }
    return true;
  }

  protected beginRetainedTransform(layout: DrawingBatch, id: string) {
    const painted = this.painted;
    const region = layout.regions[0];
    const nodes = region?.nodes;
    if (!painted || painted.region !== region || !nodes || !painted.uniqueNodes)
      return;
    const index = nodes.findIndex((node) => node.nodeId === id);
    const object = nodes[index];
    if (!object?.commandCount) return;
    const context = this.canvas.getContext("2d");
    if (!context) throw new Error("Canvas is unavailable");
    const drag = beginNodeTransform(
      context,
      this.renderer,
      layout,
      nodes,
      index,
      painted.scale,
      this.drawingImages,
    );
    return {
      move: (transform: DOMMatrixReadOnly) =>
        this.painted === painted && drag.move(transform),
      restore: () => drag.finish(this.painted === painted),
    };
  }

  private drawFrame(
    layout: DrawingBatch & { id?: number },
    index: number,
    zoom: number,
    liveImages: ReadonlyMap<DrawCommand, CanvasImageSource> | undefined,
    rasterPixelLimit: number,
  ): number;
  private drawFrame(
    layout: DrawingBatch & { id?: number },
    index: number,
    zoom: number,
    liveImages: undefined,
    rasterPixelLimit: number,
    client: { createSceneRaster(): SceneRasterClient },
  ): number | Promise<number>;
  private drawFrame(
    layout: DrawingBatch & { id?: number },
    index: number,
    zoom: number,
    liveImages: ReadonlyMap<DrawCommand, CanvasImageSource> | undefined,
    rasterPixelLimit: number,
    client?: { createSceneRaster(): SceneRasterClient },
  ): number | Promise<number> {
    if (this.closed || this.imageSource?.closed)
      throw new Error("Canvas surface is disposed");
    const images = this.drawingImages;
    const page = layout.regions[index];
    if (!page) throw new Error("Unknown page");
    if (!Number.isFinite(zoom) || zoom <= 0 || zoom > 4)
      throw new Error("Invalid zoom");
    const cssScale = (zoom * 96) / 72;
    const dpr = this.canvas.ownerDocument.defaultView?.devicePixelRatio ?? 1;
    if (!Number.isFinite(dpr) || dpr <= 0) throw new Error("Invalid DPR");
    let scale = cssScale * dpr;
    let width = Math.ceil(page.width * scale);
    let height = Math.ceil(page.height * scale);
    const pixelLimit = Math.min(
      this.overlayCanvas ? 8388608 : 16777216,
      rasterPixelLimit,
    );
    if (width * height > pixelLimit) {
      // Preserve CSS geometry and lower raster density to fit both canvases.
      const fit = Math.sqrt(pixelLimit / width / height);
      width = Math.max(1, Math.floor(width * fit));
      height = Math.max(1, Math.floor(height * fit));
      scale = Math.min(scale, width / page.width, height / page.height);
    }
    if (!(width * height > 0 && width * height <= pixelLimit))
      throw new Error("Preview canvas exceeds budget");
    const cacheImageSamples =
      this.options.cacheImageSamples === true &&
      width * height * (this.overlayCanvas ? 2 : 1) +
        imageSampleAtlasPixelBudget <=
        16777216;
    if (this.options.cacheImageSamples && !cacheImageSamples)
      this.renderer.releaseImageSamples();
    const source =
      client &&
      !this.rasterUnavailable &&
      width * height * (this.overlayCanvas ? 5 : 4) <= 16777216
        ? sceneRasterSource(page)
        : undefined;
    const worker = source !== undefined;
    const key = `${layout.id}:${index}:${zoom}:${dpr}:${pixelLimit}:${page.glyphRaster ?? "integer"}:${worker}`;
    if (layout.id !== undefined && this.key === key && !liveImages?.size) {
      if (this.painted && this.painted.region !== page)
        this.painted = { ...this.painted, region: page };
      return cssScale;
    }
    const previous = this.painted;
    this.invalidatePaint();
    const request = this.frame;
    const sameSize =
      this.canvas.width === width && this.canvas.height === height;
    const canvases = this.overlayCanvas
      ? [this.canvas, this.overlayCanvas]
      : [this.canvas];
    const resize = () => {
      for (const canvas of canvases) {
        if (canvas.width !== width) canvas.width = width;
        if (canvas.height !== height) canvas.height = height;
        canvas.style.width = `${page.width * cssScale}px`;
        canvas.style.height = `${page.height * cssScale}px`;
      }
      this.rasterDpr = scale / cssScale;
    };
    try {
      const context = this.canvas.getContext("2d");
      if (!context) throw new Error("Canvas is unavailable");
      const compatible =
        previous &&
        sameSize &&
        !liveImages?.size &&
        previous.scale === scale &&
        previous.worker === worker &&
        sameRaster(previous.region, page) &&
        layout.outlines.every(({ key, path }) => {
          const old = previous.outlines.get(key);
          return old === undefined || old === path;
        }) &&
        previous.images.size === images.size &&
        [...images].every(
          ([key, bitmap]) => previous.images.get(key) === bitmap,
        );
      const nodes = page.nodes;
      const baseCount =
        nodes &&
        !liveImages?.size &&
        width * height * (this.overlayCanvas ? 3 : 2) <= 16777216
          ? staticNodeCount(nodes)
          : 0;
      let retainedBase = compatible && previous.base.length === baseCount;
      if (retainedBase && previous && nodes)
        for (let index = 0; index < baseCount; index++) {
          if (sameNode(previous.base[index]!, nodes[index]!)) continue;
          retainedBase = false;
          break;
        }
      const baseChanged = !retainedBase;
      const base =
        retainedBase && previous
          ? previous.base
          : (nodes?.slice(0, baseCount) ?? []);
      const baseIds =
        retainedBase && previous
          ? previous.baseIds
          : new Set(base.map((node) => node.nodeId));
      const ordered =
        previous?.uniqueNodes === true &&
        previous.region.nodes !== undefined &&
        nodes !== undefined &&
        sameNodeOrder(previous.region.nodes, nodes);
      const damage =
        compatible && !baseChanged && previous.region.nodes && nodes
          ? sceneDamage(
              previous.region.nodes,
              nodes,
              scale,
              width,
              height,
              base.length,
              ordered,
            )
          : undefined;
      const finish = () => {
        if (this.overlayCanvas) this.clearOverlay(cssScale);
        if (!liveImages?.size && nodes)
          this.painted = {
            region: page,
            outlines: outlinePaths(layout.outlines, previous?.outlines),
            images: compatible ? previous.images : new Map(images),
            scale,
            base,
            baseIds,
            uniqueNodes: ordered || uniqueNodeIds(nodes),
            worker,
          };
        this.key =
          liveImages?.size || layout.id === undefined ? undefined : key;
        return cssScale;
      };
      if (client && source) {
        if (this.baseCanvas) {
          this.baseCanvas.width = this.baseCanvas.height = 0;
          this.baseCanvas = undefined;
        }
        // A cropped patch copies its pixels into a bitmap before the DOM blit.
        // Transfer the active bitmap directly when the patch covers half the page.
        const patch =
          damage && 2 * damage.width * damage.height < width * height
            ? damage
            : { x: 0, y: 0, width, height };
        if (!patch.width || !patch.height) {
          resize();
          return finish();
        }
        const fallbackToMainThread = () => {
          this.raster?.dispose();
          this.raster = undefined;
          this.rasterUnavailable = true;
          this.rasterImages.clear();
          return this.drawFrame(
            layout,
            index,
            zoom,
            liveImages,
            rasterPixelLimit,
          );
        };
        let raster: SceneRasterClient;
        try {
          raster = this.raster ??= client.createSceneRaster();
        } catch (error) {
          if (isCanvasUnavailableError(error)) return fallbackToMainThread();
          throw error;
        }
        const frameImages = compatible ? previous.images : new Map(images);
        const { imagePixels, imageColors } = this.imageSource ?? this;
        const bitmaps: SurfaceBitmap[] = [];
        for (const [key, bitmap] of frameImages) {
          if (this.rasterImages.get(key) === bitmap) continue;
          const pixels = imagePixels.get(key);
          const colors = imageColors.get(key);
          bitmaps.push({
            key,
            bitmap,
            ...(pixels && { pixels }),
            ...(colors && { colors }),
          });
        }
        return raster
          .paint({
            source,
            width,
            height,
            scale,
            damage: patch,
            bitmaps,
            outlines: layout.outlines,
            baseIds: [...baseIds],
            refreshBase: baseChanged,
            images: [...frameImages.keys()],
            cacheImageSamples,
            cachePathMasks: this.options.cachePathMasks === true,
            officeImageSampling: this.options.officeImageSampling === true,
          })
          .then((bitmap) => {
            try {
              if (this.closed || this.frame !== request) return cssScale;
              // Resizing clears the current bitmap. Keep it visible until the
              // replacement arrives, including during a follow-up viewport paint.
              resize();
              context.save();
              try {
                context.resetTransform();
                context.imageSmoothingEnabled = false;
                context.clearRect(patch.x, patch.y, patch.width, patch.height);
                context.drawImage(bitmap, patch.x, patch.y);
              } finally {
                context.restore();
              }
              this.rasterImages = frameImages;
              return finish();
            } finally {
              bitmap.close();
            }
          })
          .catch((error: unknown) => {
            if (isCanvasUnavailableError(error)) {
              if (this.closed || this.frame !== request) return cssScale;
              return fallbackToMainThread();
            }
            this.rasterImages.clear();
            throw documentFailure("draw", error);
          });
      }
      resize();
      if (base.length && baseChanged) {
        const deviceClips = page.deviceClips === true;
        if (
          this.baseCanvas &&
          deviceClips &&
          isOffscreenCanvas(this.baseCanvas)
        ) {
          this.baseCanvas.width = this.baseCanvas.height = 0;
          this.baseCanvas = undefined;
        }
        // OffscreenCanvas snaps fractional clip edges in Chromium. Match the
        // visible canvas for print fragments that require device coverage.
        let canvas = this.baseCanvas;
        let target = canvas?.getContext("2d") ?? null;
        if (!canvas || !target) {
          if (canvas) canvas.width = canvas.height = 0;
          const created = createCanvas2D(width, height, undefined, {
            preferDom: deviceClips,
            doc: this.canvas.ownerDocument,
          });
          canvas = this.baseCanvas = created.canvas;
          target = created.context;
        }
        if (canvas.width !== width) canvas.width = width;
        if (canvas.height !== height) canvas.height = height;
        target.resetTransform();
        target.clearRect(0, 0, width, height);
        target.setTransform(scale, 0, 0, scale, 0, 0);
        this.renderer.drawRegion(
          target,
          layout,
          index,
          images,
          undefined,
          false,
          cacheImageSamples,
          undefined,
          this.options.cachePathMasks,
          (node) => baseIds.has(node.nodeId),
        );
      } else if (!base.length && this.baseCanvas) {
        this.baseCanvas.width = this.baseCanvas.height = 0;
        this.baseCanvas = undefined;
      }
      if (!damage || (damage.width > 0 && damage.height > 0)) {
        const partial =
          damage && (damage.width !== width || damage.height !== height)
            ? damage
            : undefined;
        context.save();
        try {
          context.resetTransform();
          if (partial) {
            const clip = new Path2D();
            clip.rect(partial.x, partial.y, partial.width, partial.height);
            context.clip(clip);
            context.clearRect(
              partial.x,
              partial.y,
              partial.width,
              partial.height,
            );
          } else context.clearRect(0, 0, width, height);
          if (this.baseCanvas) {
            context.imageSmoothingEnabled = false;
            context.drawImage(this.baseCanvas, 0, 0);
          }
          context.imageSmoothingEnabled = true;
          context.setTransform(scale, 0, 0, scale, 0, 0);
          this.renderer.drawRegion(
            context,
            layout,
            index,
            images,
            liveImages,
            true,
            cacheImageSamples,
            partial,
            this.options.cachePathMasks,
            base.length || partial
              ? (node) =>
                  !baseIds.has(node.nodeId) &&
                  (!partial || intersectsDamage(node, partial, scale))
              : undefined,
          );
        } finally {
          context.restore();
        }
      }
      return finish();
    } catch (error) {
      throw documentFailure("draw", error);
    }
  }

  clearOverlay(cssScale: number): CanvasRenderingContext2D {
    if (this.closed) throw new Error("Canvas surface is disposed");
    const context = this.overlay.getContext("2d");
    if (!context) throw new Error("Canvas is unavailable");
    context.resetTransform();
    context.clearRect(0, 0, this.overlay.width, this.overlay.height);
    const scale =
      cssScale *
      (this.rasterDpr ??
        this.canvas.ownerDocument.defaultView?.devicePixelRatio ??
        1);
    context.setTransform(scale, 0, 0, scale, 0, 0);
    return context;
  }

  drawOverlay(layout: DrawingBatch, cssScale: number): void {
    this.renderer.drawRegion(
      this.clearOverlay(cssScale),
      layout,
      0,
      this.drawingImages,
    );
  }

  async exportImage(
    layout: DrawingBatch,
    index: number,
    scale: number,
    outputBytes: number,
    maxOutputBytes: number,
    format: "png" | "jpeg" = "png",
  ): Promise<Uint8Array> {
    if (this.closed) throw new Error("Canvas surface is disposed");
    if (format !== "png" && format !== "jpeg")
      throw new Error("Unsupported image output format");
    if (!Number.isFinite(scale) || scale < 0.25 || scale > 4)
      throw new Error(
        "Image scale must be between 0.25 and 4 pixels per point",
      );
    if (
      !Number.isInteger(outputBytes) ||
      outputBytes < 1 ||
      outputBytes > maxOutputBytes
    )
      throw new Error("Invalid image output budget");
    const blob = await this.encodeImage(
      layout,
      index,
      scale,
      outputBytes,
      format,
    );
    const bytes = new Uint8Array(await blob.arrayBuffer());
    if (this.closed) throw new Error("Canvas surface is disposed");
    return bytes;
  }

  private async encodeImage(
    layout: DrawingBatch,
    index: number,
    scale: number,
    outputBytes: number,
    format: "png" | "jpeg",
  ): Promise<Blob> {
    if (this.closed) throw new Error("Canvas surface is disposed");
    const page = layout.regions[index];
    if (!page) throw new Error("Unknown page");
    const width = Math.ceil(page.width * scale),
      height = Math.ceil(page.height * scale);
    const retainedPixels =
      this.canvas.width * this.canvas.height +
      (this.overlayCanvas
        ? this.overlayCanvas.width * this.overlayCanvas.height
        : 0);
    if (
      !Number.isSafeInteger(width) ||
      !Number.isSafeInteger(height) ||
      width <= 0 ||
      height <= 0 ||
      width * height + retainedPixels > 16777216
    )
      throw new Error("Image canvas exceeds pixel budget");
    if (
      width * height + retainedPixels + imageSampleAtlasPixelBudget >
      16777216
    )
      this.renderer.releaseImageSamples();
    const canvas = this.canvas.ownerDocument.createElement("canvas");
    try {
      canvas.width = width;
      canvas.height = height;
      const context = canvas.getContext("2d");
      if (!context) throw new Error("Canvas is unavailable");
      if (format === "jpeg") {
        context.fillStyle = "#ffffff";
        context.fillRect(0, 0, width, height);
      }
      context.setTransform(scale, 0, 0, scale, 0, 0);
      this.renderer.drawRegion(context, layout, index, this.drawingImages);
      const blob = await canvasToBlob(canvas, `image/${format}`, 0.92);
      if (blob.type !== `image/${format}`)
        throw new Error("Image encoding failed");
      if (this.closed) throw new Error("Canvas surface is disposed");
      if (blob.size > outputBytes)
        throw new Error("Image output exceeds byte budget");
      return blob;
    } finally {
      canvas.width = canvas.height = 0;
    }
  }

  dispose(): void {
    if (this.closed) return;
    this.closed = true;
    this.raster?.dispose();
    this.rasterImages.clear();
    this.painted = undefined;
    this.key = undefined;
    this.canvas.width = this.canvas.height = 0;
    if (this.baseCanvas) this.baseCanvas.width = this.baseCanvas.height = 0;
    if (this.overlayCanvas)
      this.overlayCanvas.width = this.overlayCanvas.height = 0;
    this.renderer.dispose();
    this.retainImages(new Set());
    this.imageKeys.clear();
  }
}

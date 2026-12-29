import {
  canvasUnavailableError,
  type Canvas2D,
  type CanvasBacking,
} from "./canvas-context.js";
import type {
  DrawingBatch,
  DrawingRegion,
  DrawGlyphRun,
  DrawStyle,
  DrawCommand,
  DrawMatrix,
  DrawRect,
  PdfGlyphCommand,
} from "@wasmoffice/wasm/abi/drawing";
import type { ShapeBatch } from "@wasmoffice/wasm/abi/shape";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { drawingLayerCount } from "@wasmoffice/wasm/engine-source";
import {
  replayDrawing,
  SceneReplay,
  type SceneCommandSource,
  type SceneNodeFilter,
} from "@wasmoffice/wasm/abi/flat-scene";
import { StrokeMaskCache } from "./stroke-mask.js";
import { ChartBitmaps } from "./drawing-chart.js";
import { clipDeviceRectangle, type ClipBounds } from "./pdf-pixels.js";
import {
  compileGlyphPath,
  drawGlyphs,
  GlyphFillTile,
  translateGlyphOrigin,
  type GlyphPath,
} from "./drawing-glyphs.js";
import { drawBitmapPattern, drawTile } from "./drawing-tile.js";
import {
  canvasForLayer,
  drawImageCommand,
  drawPathClippedImage,
} from "./drawing-image.js";
import type { ImageClip } from "./image-clip.js";
import { ImageSampleAtlas } from "./drawing-image-atlas.js";
import {
  compositeLayer,
  drawingBackingClip,
  applyMaskTransfer,
  type MaskOptions,
} from "./drawing-layer.js";
import {
  alignImageFrame,
  applyDrawingClip,
  applyDrawingStyle,
  paintDrawingPath,
  fillDrawingRectangle,
  strokeRectangle,
} from "./drawing-path.js";
export type CanvasRasterMode = "integer" | "fractional" | "pdf";
const MAX_STATE_STACK_DEPTH = 128;

/** One renderer per core session. Platform resources never cross sessions. */
export class CanvasRenderer {
  private readonly glyphMasks = new StrokeMaskCache();
  private readonly glyphFillTile = new GlyphFillTile();
  private readonly paths = new Map<string, GlyphPath>();
  private readonly chartBitmaps = new ChartBitmaps();
  private readonly imageAtlas = new ImageSampleAtlas();
  private closed = false;
  private basePixels = 0;
  private layerPixels = 0;
  private imageWork = 0;
  // Preserve image sampling capacity when glyph refinement reaches its limit.
  private glyphWork = 0;
  constructor(
    private glyphRasterMode?: CanvasRasterMode,
    private readonly imagePixels: ReadonlyMap<string, Uint8Array> = new Map(),
    private readonly imageColors: ReadonlyMap<string, ImageBitmap> = new Map(),
    private readonly strokeGridScale = 1,
  ) {}
  setGlyphRasterMode(mode: CanvasRasterMode): boolean {
    if (this.closed) throw new Error("Renderer is disposed");
    if (!["integer", "fractional", "pdf"].includes(mode))
      throw new Error("Invalid glyph raster mode");
    const changed = this.glyphRasterMode !== mode;
    this.glyphRasterMode = mode;
    return changed;
  }
  private regionGlyphMode(region: DrawingRegion): CanvasRasterMode {
    return (
      this.glyphRasterMode ??
      (region.glyphRaster === "coverage"
        ? "pdf"
        : (region.glyphRaster ?? "integer"))
    );
  }
  drawRegion(
    context: Canvas2D,
    batch: DrawingBatch,
    index: number,
    images: ReadonlyMap<string, ImageBitmap> = new Map(),
    liveImages: ReadonlyMap<DrawCommand, CanvasImageSource> = new Map(),
    cacheChartTiles = false,
    cacheImageSamples = false,
    damage?: DrawRect,
    cachePathMasks = false,
    select?: SceneNodeFilter,
  ): void {
    if (this.closed) throw new Error("Renderer is disposed");
    const region = batch.regions[index];
    if (!region) throw new Error("Unknown drawing region");
    const retained = new Set(batch.outlines.map((outline) => outline.key));
    for (const key of this.paths.keys())
      if (!retained.has(key)) {
        this.paths.delete(key);
        this.chartBitmaps.clear();
      }
    this.prepare(batch.outlines);
    this.usedLayers = 0;
    this.basePixels = context.canvas.width * context.canvas.height;
    this.imageWork = 0;
    this.glyphWork = 0;
    const m = context.getTransform();
    const backingClip = drawingBackingClip(context.canvas, region, m);
    this.layerPixels = 0;
    for (const canvas of this.layers) {
      if (
        canvas.width !== context.canvas.width ||
        canvas.height !== context.canvas.height
      ) {
        canvas.width = 0;
        canvas.height = 0;
      } else this.layerPixels += canvas.width * canvas.height;
    }
    this.imageAtlas.active = cacheImageSamples && !liveImages.size;
    this.imageAtlas.fit(16777216 - this.basePixels - this.layerPixels);
    try {
      this.drawCommands(
        context,
        liveImages.size ? region.commands : replayDrawing(region, select),
        images,
        0,
        liveImages,
        region,
        false,
        cacheChartTiles && !liveImages.size ? m : undefined,
        backingClip,
        damage,
        cachePathMasks && !damage ? this.glyphMasks : undefined,
      );
      if (this.imageAtlas.active) this.imageAtlas.finish();
    } catch (error) {
      if (this.imageAtlas.active) this.releaseImageSamples();
      throw error;
    } finally {
      for (let i = this.usedLayers; i < this.layers.length; i++) {
        const canvas = this.layers[i]!;
        this.layerPixels -= canvas.width * canvas.height;
        canvas.width = 0;
        canvas.height = 0;
      }
    }
  }
  private readonly layers: CanvasBacking[] = [];
  private usedLayers = 0;
  private drawCommands(
    context: Canvas2D,
    source: SceneCommandSource,
    images: ReadonlyMap<string, ImageBitmap>,
    depth: number,
    liveImages: ReadonlyMap<DrawCommand, CanvasImageSource>,
    raster: DrawingRegion,
    nativePatternCell = false,
    chartRoot?: DOMMatrix,
    backingClip?: DrawRect,
    damage?: DrawRect,
    pathCache?: StrokeMaskCache,
  ): void {
    const chargeImageWork = (width: number, height: number) =>
      this.chargeImageWork(width, height);
    const commands = source instanceof SceneReplay ? undefined : source;
    const replay = source instanceof SceneReplay ? source : undefined;
    replay?.rewind();
    const coverageImages = raster.imageSampling === "coverage";
    const coverageStroke = raster.strokeRaster === "coverage";
    let clips = 0;
    let clipBounds: ClipBounds | undefined;
    let imageClip: ImageClip | undefined;
    let paintClipped = false;
    let pixelCenters = false;
    const defaultGlyphMode = this.regionGlyphMode(raster);
    let glyphRasterMode = defaultGlyphMode;
    let sourceMatrix: DrawMatrix = context.getTransform();
    let style: DrawStyle = {
      fillAlpha: 1,
      strokeAlpha: 1,
      evenOdd: false,
      cap: 0,
      join: 0,
      miter: 10,
      dash: [],
      dashOffset: 0,
      blend: "normal",
    };
    const defaultStyle = style;
    const styles: {
      style: DrawStyle;
      pixelCenters: boolean;
      glyphRasterMode: CanvasRasterMode;
      sourceMatrix: DrawMatrix;
      clipBounds: ClipBounds | undefined;
      chartClip: DrawRect | "transform" | undefined;
    }[] = [];
    const saveScope = (chartClip?: DrawRect | "transform") => {
      if (clips >= MAX_STATE_STACK_DEPTH)
        throw new DocumentError(
          "limit-exceeded",
          `Raster state stack depth exceeds ${MAX_STATE_STACK_DEPTH}`,
          "",
          -1,
          "draw",
        );
      context.save();
      clips++;
      styles.push({
        style,
        pixelCenters,
        glyphRasterMode,
        sourceMatrix,
        clipBounds,
        chartClip,
      });
    };
    context.save();
    try {
      if (coverageImages) context.imageSmoothingQuality = "medium";
      applyDrawingStyle(context, style);
      for (let index = 0; ; index++) {
        const command = replay ? replay.next() : commands?.[index];
        if (!command) break;
        if (imageClip && command.op !== "image" && command.op !== "style") {
          if (command.op !== "restore")
            applyDrawingClip(context, imageClip, false, clipBounds);
          imageClip = undefined;
        }
        if (
          clipBounds &&
          command.op !== "style" &&
          command.op !== "transform" &&
          command.op !== "restore" &&
          command.op !== "pixelCenters" &&
          command.op !== "integerScreenGlyphs" &&
          command.op !== "clipPath" &&
          command.op !== "clipRect"
        ) {
          context.save();
          paintClipped = true;
          clipDeviceRectangle(
            context,
            clipBounds,
            command.op === "pdfGlyphs" ||
              (command.op === "glyphs" &&
                command.runs.every(([, , strokeWidth]) => strokeWidth === 0)),
          );
        }
        switch (command.op) {
          case "chartTile": {
            const draw = () =>
              this.drawCommands(
                context,
                command.commands,
                images,
                depth,
                liveImages,
                raster,
                nativePatternCell,
                undefined,
                undefined,
                damage,
                pathCache,
              );
            const page = backingClip ?? styles[0]?.chartClip;
            const pane = styles[1]?.chartClip;
            const chart = styles[2]?.chartClip;
            if (
              chartRoot &&
              clips === 4 &&
              style === defaultStyle &&
              !pixelCenters &&
              glyphRasterMode === defaultGlyphMode &&
              page &&
              page !== "transform" &&
              pane &&
              pane !== "transform" &&
              chart &&
              chart !== "transform" &&
              styles[3]?.chartClip === "transform"
            )
              this.chartBitmaps.paint(
                context,
                chartRoot,
                glyphRasterMode,
                page,
                pane,
                chart,
                command.commands,
                command.key,
                draw,
                damage,
              );
            else draw();
            break;
          }
          case "tile":
            drawTile(
              context,
              command,
              (width, height, matrix) =>
                this.layerContext(context, depth, width, height, matrix),
              (target, commands, nativeCell) =>
                this.drawCommands(
                  target,
                  commands,
                  images,
                  depth + 1,
                  liveImages,
                  raster,
                  nativeCell,
                ),
            );
            break;
          case "layer":
            this.layer(
              context,
              command.commands,
              command.opacity,
              images,
              depth,
              liveImages,
              raster,
              null,
            );
            break;
          case "mask":
            this.layer(
              context,
              command.commands,
              1,
              images,
              depth,
              liveImages,
              raster,
              command.mask,
              command,
            );
            break;
          case "fillRect":
            fillDrawingRectangle(
              context,
              command,
              style.fillAlpha,
              pixelCenters,
              raster,
              clips === 1 ? backingClip : undefined,
            );
            break;
          case "patternRect":
            context.globalAlpha = style.fillAlpha;
            drawBitmapPattern(
              context,
              command,
              coverageImages,
              (width, height) =>
                this.imageTarget(context, depth, width, height),
            );
            break;
          case "strokeRect":
          case "strokeBands": {
            context.globalAlpha = style.strokeAlpha;
            context.strokeStyle = `#${command.color}`;
            context.lineWidth = command.lineWidth;
            if (command.op === "strokeRect") {
              strokeRectangle(context, command, pixelCenters, coverageStroke);
            } else {
              const rect = { x: 0, y: 0, width: 0, height: 0 };
              const stroke = {
                op: "strokeRect" as const,
                rect,
                color: command.color,
                lineWidth: command.lineWidth,
              };
              for (const [y, height, spans] of command.bands) {
                rect.y = y;
                rect.height = height;
                for (const [x, width] of spans) {
                  rect.x = x;
                  rect.width = width;
                  strokeRectangle(
                    context,
                    stroke,
                    pixelCenters,
                    coverageStroke,
                  );
                }
              }
            }
            break;
          }
          case "gradientRect":
          case "radialGradientRect": {
            const rect = command.rect;
            if (rect.width === 0 || rect.height === 0) break;
            const gradient =
              command.op === "radialGradientRect"
                ? context.createRadialGradient(...command.circles)
                : context.createLinearGradient(
                    rect.x,
                    rect.y,
                    rect.x + rect.width,
                    rect.y,
                  );
            for (const stop of command.stops) {
              gradient.addColorStop(
                stop.position,
                `rgba(${Number.parseInt(stop.color.slice(0, 2), 16)},${Number.parseInt(stop.color.slice(2, 4), 16)},${Number.parseInt(stop.color.slice(4, 6), 16)},${stop.opacity})`,
              );
            }
            context.globalAlpha = style.fillAlpha;
            context.fillStyle = gradient;
            context.fillRect(rect.x, rect.y, rect.width, rect.height);
            break;
          }
          case "pdfGlyphs":
            context.save();
            try {
              context.globalAlpha = style.fillAlpha;
              context.fillStyle = `#${command.color}`;
              this.glyphs(
                context,
                command,
                glyphRasterMode,
                false,
                sourceMatrix,
              );
            } finally {
              context.restore();
            }
            break;
          case "glyphs":
            context.globalAlpha = style.fillAlpha;
            context.fillStyle = `#${command.color}`;
            context.save();
            try {
              context.translate(command.x, command.y);
              this.glyphs(
                context,
                command.runs,
                pixelCenters ? "fractional" : glyphRasterMode,
                pixelCenters,
                translateGlyphOrigin(sourceMatrix, command.x, command.y),
                // Scene nodes can move between the main canvas and a Worker raster.
                raster.nodes !== undefined,
              );
            } finally {
              context.restore();
            }
            break;
          case "image": {
            if (imageClip) {
              const bitmap = images.get(command.image.key);
              const drawn =
                bitmap &&
                !replay?.canBatchImages &&
                commands?.[index + 1]?.op !== "image" &&
                drawPathClippedImage(
                  context,
                  command,
                  imageClip,
                  bitmap,
                  style.fillAlpha,
                  this.clipRasterBudget(),
                  (width, height) =>
                    this.imageTarget(context, depth, width, height, true),
                  this.imageColors.get(command.image.key),
                );
              applyDrawingClip(context, imageClip, false, clipBounds);
              imageClip = undefined;
              if (drawn) break;
            }
            const batch =
              !clipBounds &&
              (replay?.canBatchImages || commands?.[index + 1]?.op === "image");
            if (batch) replay?.startImageRun();
            const consumed =
              drawImageCommand(
                context,
                command,
                images,
                liveImages,
                this.imagePixels,
                this.imageColors,
                style.fillAlpha,
                nativePatternCell,
                (width, height, readPixels) =>
                  this.imageTarget(context, depth, width, height, readPixels),
                batch
                  ? {
                      length: replay?.imageRunLimit ?? commands!.length - index,
                      at: (offset) =>
                        replay
                          ? replay.imageAhead(offset)
                          : commands![index + offset],
                      charge: chargeImageWork,
                      atlas:
                        this.imageAtlas.active && depth === 0
                          ? this.imageAtlas
                          : undefined,
                    }
                  : undefined,
                raster.imageSampling === "office" &&
                  depth === 0 &&
                  this.basePixels <= 14680064 &&
                  this.imageWork < 33554432,
                coverageImages && this.imageWork < 33554432,
              ) - 1;
            replay?.consumeImages(consumed);
            index += consumed;
            break;
          }
          case "bitmapGlyph": {
            if (command.opacity <= 0) break;
            const img = images.get(command.image.key);
            if (!img) break;
            context.save();
            context.globalAlpha =
              context.globalAlpha * style.fillAlpha * command.opacity;
            context.imageSmoothingEnabled = command.image.interpolate !== false;
            context.drawImage(
              img,
              command.image.x,
              command.image.y,
              command.image.width,
              command.image.height,
            );
            context.restore();
            break;
          }
          case "style":
            style = command.style;
            applyDrawingStyle(context, style);
            break;
          case "pixelCenters":
            pixelCenters = true;
            break;
          case "integerScreenGlyphs":
            glyphRasterMode = "integer";
            break;
          case "path":
            paintDrawingPath(
              context,
              command,
              style,
              pixelCenters,
              raster.strokeRaster,
              this.strokeGridScale,
              16777216 - this.basePixels - this.layerPixels,
              damage,
              pathCache,
            );
            break;
          case "transform": {
            const m = command.matrix;
            saveScope(chartRoot ? "transform" : undefined);
            sourceMatrix = {
              a: sourceMatrix.a * m.a + sourceMatrix.c * m.b,
              b: sourceMatrix.b * m.a + sourceMatrix.d * m.b,
              c: sourceMatrix.a * m.c + sourceMatrix.c * m.d,
              d: sourceMatrix.b * m.c + sourceMatrix.d * m.d,
              e: sourceMatrix.a * m.e + sourceMatrix.c * m.f + sourceMatrix.e,
              f: sourceMatrix.b * m.e + sourceMatrix.d * m.f + sourceMatrix.f,
            };
            context.transform(m.a, m.b, m.c, m.d, m.e, m.f);
            break;
          }
          case "clipPath":
          case "clipRect":
            saveScope(
              chartRoot && command.op === "clipRect"
                ? { ...command.rect }
                : undefined,
            );
            if (
              raster.imageSampling === "office" &&
              depth === 0 &&
              !liveImages.size &&
              !clipBounds &&
              command.op === "clipPath" &&
              !("rectangle" in command) &&
              !command.shading &&
              command.path.length <= 128 &&
              command.path.some((segment) => segment.op === "cubic")
            ) {
              imageClip = { ...command };
              break;
            }
            if (
              raster.imageSampling === "office" &&
              command.op === "clipRect" &&
              command.imageFrame
            )
              alignImageFrame(context, command.rect);
            clipBounds = applyDrawingClip(
              context,
              command,
              raster.deviceClips === true,
              clipBounds,
              (replay ? replay.first : index === 0) ? backingClip : undefined,
            );
            break;
          case "restore":
            if (clips === 0) throw new Error("Invalid drawing clip stack");
            context.restore();
            ({
              style,
              pixelCenters,
              glyphRasterMode,
              sourceMatrix,
              clipBounds,
            } = styles.pop()!);
            clips--;
            break;
          default:
            throw new Error("Unknown drawing command");
        }
        if (paintClipped) {
          context.restore();
          paintClipped = false;
        }
      }
      if (clips !== 0) throw new Error("Unclosed drawing clip");
    } finally {
      if (paintClipped) context.restore();
      while (clips-- > 0) context.restore();
      context.restore();
    }
  }

  private layer(
    context: Canvas2D,
    commands: SceneCommandSource,
    opacity: number,
    images: ReadonlyMap<string, ImageBitmap>,
    depth: number,
    liveImages: ReadonlyMap<DrawCommand, CanvasImageSource>,
    raster: DrawingRegion,
    mask: SceneCommandSource | null,
    maskOptions?: MaskOptions,
  ): void {
    const target = this.layerContext(context, depth);
    this.drawCommands(target, commands, images, depth + 1, liveImages, raster);
    if (mask !== null) {
      const alpha = this.layerContext(context, depth + 1);
      this.drawCommands(alpha, mask, images, depth + 2, liveImages, raster);
      if (maskOptions?.luminosity || maskOptions?.transfer) {
        this.chargeImageWork(alpha.canvas.width, alpha.canvas.height);
        applyMaskTransfer(alpha, maskOptions);
      }
      compositeLayer(target, alpha.canvas, 1, "destination-in");
    }
    compositeLayer(
      context,
      target.canvas,
      opacity,
      context.globalCompositeOperation,
    );
  }

  private imageTarget(
    context: Canvas2D,
    depth: number,
    width: number,
    height: number,
    readPixels = false,
  ): Canvas2D {
    this.chargeImageWork(width, height);
    return this.layerContext(
      context,
      depth,
      width,
      height,
      new DOMMatrix(),
      readPixels,
    );
  }
  private chargeImageWork(width: number, height: number): void {
    this.imageWork += width * height * 2;
    if (this.imageWork > 67108864)
      throw new Error("Image sampling exceeds pixel work budget");
  }
  private clipRasterBudget(): number {
    return Math.min(
      2097152,
      16777216 - this.basePixels,
      (67108864 - this.imageWork) / 2,
    );
  }
  private layerContext(
    context: Canvas2D,
    depth: number,
    width = context.canvas.width,
    height = context.canvas.height,
    matrix = context.getTransform(),
    readPixels = false,
  ): Canvas2D {
    let pixels = this.basePixels + width * height;
    for (let i = 0; i < depth; i++)
      pixels += (this.layers[i]?.width ?? 0) * (this.layers[i]?.height ?? 0);
    if (
      depth >= drawingLayerCount ||
      !Number.isSafeInteger(width) ||
      !Number.isSafeInteger(height) ||
      width < 1 ||
      height < 1 ||
      pixels > 16777216
    )
      throw new Error("Drawing layers exceed pixel budget");
    this.imageAtlas.fit(16777216 - pixels);
    for (let i = depth + 1; i < this.layers.length; i++) {
      this.layers[i]!.width = 0;
      this.layers[i]!.height = 0;
    }
    const doc =
      "ownerDocument" in context.canvas
        ? context.canvas.ownerDocument
        : undefined;
    let canvas = canvasForLayer(this.layers[depth], readPixels, doc);
    if (canvas.width !== width) canvas.width = width;
    if (canvas.height !== height) canvas.height = height;
    let target = canvas.getContext("2d");
    if (!target) {
      canvas.width = canvas.height = 0;
      canvas = canvasForLayer(undefined, readPixels, doc);
      if (canvas.width !== width) canvas.width = width;
      if (canvas.height !== height) canvas.height = height;
      target = canvas.getContext("2d");
    }
    if (!target) throw canvasUnavailableError("Layer canvas is unavailable");
    this.layers[depth] = canvas;
    this.usedLayers = Math.max(this.usedLayers, depth + 1);
    this.layerPixels = pixels - this.basePixels;
    target.resetTransform();
    target.clearRect(0, 0, width, height);
    target.setTransform(matrix);
    return target;
  }

  /** Standalone shaping probe, whose positions are already resolved by the core. */
  draw(context: Canvas2D, batch: ShapeBatch, x = 0, baseline = 48): void {
    if (this.closed) throw new Error("Renderer is disposed");
    this.basePixels = context.canvas.width * context.canvas.height;
    this.imageWork = 0;
    this.glyphWork = 0;
    this.prepare(batch.outlines);
    this.glyphs(
      context,
      batch.glyphs.map<DrawGlyphRun>((glyph) => {
        const font = batch.fonts[glyph.font]!;
        return [
          font.upem,
          [font.bbox[0]!, font.bbox[1]!, font.bbox[2]!, font.bbox[3]!],
          glyph.strokeWidth,
          glyph.scale,
          -glyph.scale,
          [[glyph.outline, x + glyph.x, baseline + glyph.y]],
        ];
      }),
    );
  }
  private prepare(outlines: DrawingBatch["outlines"]): void {
    for (const outline of outlines)
      if (!this.paths.has(outline.key))
        this.paths.set(outline.key, compileGlyphPath(outline.path));
  }

  private glyphs(
    context: Canvas2D,
    runs: DrawGlyphRun[] | PdfGlyphCommand,
    mode: CanvasRasterMode = this.glyphRasterMode ?? "integer",
    pixelSize = false,
    sourceMatrix?: DrawMatrix,
    replayable = false,
  ): void {
    this.glyphWork += drawGlyphs(
      context,
      runs,
      mode,
      pixelSize,
      sourceMatrix,
      this.paths,
      16777216 - this.basePixels - this.layerPixels,
      67108864 - this.glyphWork,
      this.glyphMasks,
      this.glyphFillTile,
      replayable,
    );
  }

  releaseImageSamples(): void {
    this.imageAtlas.release();
  }

  dispose(): void {
    this.releaseImageSamples();
    this.glyphMasks.clear();
    this.glyphFillTile.clear();
    this.chartBitmaps.clear();
    for (const canvas of this.layers) {
      canvas.width = 0;
      canvas.height = 0;
    }
    this.layers.length = 0;
    this.paths.clear();
    this.closed = true;
  }
}

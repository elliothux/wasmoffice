import { DocumentError } from "@wasmoffice/wasm";
import type {
  DrawCommand,
  DrawGlyphRun,
  DrawRect,
  PdfGlyphCommand,
} from "@wasmoffice/wasm/abi/drawing";
import {
  replayScene,
  SceneReplay,
  sceneRasterSource,
  sceneRegionAt,
  type SceneCommandSource,
} from "@wasmoffice/wasm/abi/flat-scene";
import {
  resolveRenderBudgetLimits,
  validateAndEstimateRender,
  WorkingSetTracker,
  type RenderBudgetLimits,
  type WorkingSetLease,
} from "./budget.js";
import { ChartTileCache, MAX_CHART_NESTING_DEPTH } from "./chart-cache.js";
import {
  buildOutlinesMap,
  checkCancelled,
  computeTilePlan,
  createUnsupportedOpcodeError,
  executePathCommand,
  getCompiledOutline,
  nextReplayCommand,
  strokeBox,
  toSceneArrayBuffer,
  type DecodedRasterImage,
  type ExecutionContext,
  type TileCommand,
} from "./executor-helpers.js";
import { IDENTITY_MATRIX } from "./math.js";
import { parseCssColor, type AffineMatrix2D } from "./path.js";
import { encodePngRgba } from "./png.js";
import {
  alignImageFrameMatrix,
  drawingBackingClip,
  normalizeRasterMode,
  snapGlyphTransform,
  type RasterMode,
} from "./raster-hints.js";
import {
  invertMatrix,
  matrixFromDrawMatrix,
  multiplyMatrix,
  RasterSurface,
  transformPoint,
} from "./surface.js";

export type { DecodedRasterImage };

const ODC2_MAGIC = 0x3243444f;

export interface ExecuteSceneOptions {
  readonly scale?: number | undefined;
  readonly width?: number | undefined;
  readonly height?: number | undefined;
  readonly regionIndex?: number | undefined;
  readonly target?: string | undefined;
  readonly outlines?:
    | ReadonlyMap<string, string>
    | readonly { readonly key: string; readonly path: string }[]
    | undefined;
  readonly images?: ReadonlyMap<string, DecodedRasterImage> | undefined;
  readonly background?: "white" | "transparent" | undefined;
  readonly limits?: Partial<RenderBudgetLimits> | undefined;
  readonly signal?: AbortSignal | undefined;
  readonly cancelFlag?: Int32Array | undefined;
  readonly tracker?: WorkingSetTracker | undefined;
  readonly sceneAlreadyTracked?: boolean | undefined;
  readonly output?: "png" | "rgba" | undefined;
  readonly chartCache?: ChartTileCache | undefined;
}

export interface ExecutedRgbaScene {
  readonly width: number;
  readonly height: number;
  readonly stride: number;
  readonly rgba: Uint8Array;
  readonly peakWorkingSetBytes: number;
  release(): void;
}

function renderGlyphRuns(
  surface: RasterSurface,
  ctx: ExecutionContext,
  runs: readonly DrawGlyphRun[] | PdfGlyphCommand,
  rgba: readonly [number, number, number, number],
): void {
  const pdf = "op" in runs ? runs : undefined;
  const list: readonly (DrawGlyphRun<string> | DrawGlyphRun<number>)[] =
    "op" in runs ? [runs.run] : runs;
  const alpha = surface.style.fillAlpha;
  const pixelSize = !pdf && surface.pixelCenters;
  const effectiveMode: RasterMode = pixelSize
    ? "fractional"
    : surface.integerScreenGlyphs
      ? "integer"
      : ctx.glyphRaster;

  let glyphCount = 0;
  for (const [upem, fontBounds, strokeWidth, scaleX, scaleY, glyphs] of list) {
    for (const [resource, tx, ty] of glyphs) {
      if ((glyphCount++ & 31) === 0) checkCancelled(ctx.signal, ctx.cancelFlag);
      const key =
        typeof resource === "string" ? resource : pdf?.outlines[resource];
      if (key === undefined) {
        throw new DocumentError(
          "invalid-scene",
          "Invalid PDF glyph outline index",
          "",
          -1,
          "draw",
        );
      }
      const segments = getCompiledOutline(ctx, key, pdf !== undefined);
      if (segments.length === 0) continue;

      surface.save();
      try {
        if (pdf) {
          const [a, b, c, d] = pdf.matrix;
          surface.multiplyTransform([a, b, c, d, tx, ty]);
          surface.multiplyTransform([1, 0, 0, 1, pdf.origin[0], pdf.origin[1]]);
        } else {
          surface.multiplyTransform([1, 0, 0, 1, tx, ty]);
        }
        surface.multiplyTransform([scaleX, 0, 0, scaleY, 0, 0]);
        const snapped = snapGlyphTransform(
          surface.transform,
          effectiveMode,
          pixelSize,
          upem,
          fontBounds,
          strokeWidth,
        );
        if (!snapped) continue;
        surface.transform = snapped;
        surface.fillPath(segments, rgba, false, alpha);
        if (strokeWidth > 0) {
          surface.style = {
            ...surface.style,
            join: 0,
            miter: 10,
            dash: [],
            dashOffset: 0,
          };
          surface.strokePath(segments, rgba, strokeWidth, alpha);
        }
      } finally {
        surface.restore();
      }
    }
  }
}

function renderTileCommand(
  surface: RasterSurface,
  ctx: ExecutionContext,
  command: TileCommand,
): void {
  checkCancelled(ctx.signal, ctx.cancelFlag);
  const plan = computeTilePlan(surface.transform, command);
  if (!plan) return;
  const {
    matrix: m,
    sx,
    sy,
    tileWidth,
    tileHeight,
    repeatX,
    repeatY,
    shouldReplay,
  } = plan;
  const { width, height, columns, rows } = command;
  if (!Number.isSafeInteger(repeatX * repeatY) || repeatX * repeatY > 4096) {
    throw new DocumentError(
      "limit-exceeded",
      "Drawing tile repetitions exceed budget",
      "",
      -1,
      "draw",
    );
  }

  if (shouldReplay) {
    for (let row = 0; row < rows; row++) {
      for (let col = 0; col < columns; col++) {
        checkCancelled(ctx.signal, ctx.cancelFlag);
        surface.save();
        try {
          surface.multiplyTransform([
            m[0],
            m[1],
            m[2],
            m[3],
            m[4] + m[0] * width * col + m[2] * height * row,
            m[5] + m[1] * width * col + m[3] * height * row,
          ]);
          executeCommandSource(surface, ctx, command.commands);
        } finally {
          surface.restore();
        }
      }
    }
    return;
  }

  if (
    tileWidth > ctx.limits.maxEdge ||
    tileHeight > ctx.limits.maxEdge ||
    tileWidth * tileHeight > ctx.limits.maxPixels ||
    tileWidth * tileHeight * 4 > ctx.limits.maxWorkingSetBytes
  ) {
    throw new DocumentError(
      "limit-exceeded",
      `Tile surface ${tileWidth}x${tileHeight} exceeds budget`,
      "",
      -1,
      "draw",
    );
  }

  const tileSurface = surface.createLayerSurface(tileWidth, tileHeight);
  try {
    tileSurface.transform = [sx, 0, 0, sy, 0, 0];
    executeCommandSource(tileSurface, ctx, command.commands);

    const cellWorld = multiplyMatrix(surface.transform, m);
    const inv = invertMatrix(cellWorld);
    if (!inv) return;

    const totalW = width * columns,
      totalH = height * rows;
    const corners = [
      transformPoint(cellWorld, 0, 0),
      transformPoint(cellWorld, totalW, 0),
      transformPoint(cellWorld, totalW, totalH),
      transformPoint(cellWorld, 0, totalH),
    ];
    let minX = Infinity,
      minY = Infinity,
      maxX = -Infinity,
      maxY = -Infinity;
    for (const pt of corners) {
      if (pt.x < minX) minX = pt.x;
      if (pt.x > maxX) maxX = pt.x;
      if (pt.y < minY) minY = pt.y;
      if (pt.y > maxY) maxY = pt.y;
    }
    const left = Math.max(surface.clipRect[0], Math.floor(minX));
    const top = Math.max(surface.clipRect[1], Math.floor(minY));
    const right = Math.min(surface.clipRect[2], Math.ceil(maxX));
    const bottom = Math.min(surface.clipRect[3], Math.ceil(maxY));
    const tileData = tileSurface.data;

    for (let py = top; py < bottom; py++) {
      if ((py & 15) === 0) checkCancelled(ctx.signal, ctx.cancelFlag);
      for (let px = left; px < right; px++) {
        const u = transformPoint(inv, px + 0.5, py + 0.5);
        if (u.x < 0 || u.x >= totalW || u.y < 0 || u.y >= totalH) continue;
        const cellX = ((u.x % width) + width) % width,
          cellY = ((u.y % height) + height) % height;
        const tx = Math.max(
          0,
          Math.min(tileWidth - 1, Math.floor((cellX / width) * tileWidth)),
        );
        const ty = Math.max(
          0,
          Math.min(tileHeight - 1, Math.floor((cellY / height) * tileHeight)),
        );
        const idx = (ty * tileWidth + tx) * 4,
          sa = tileData[idx + 3]! / 255;
        if (sa > 0)
          surface.blendPixel(
            px,
            py,
            tileData[idx]!,
            tileData[idx + 1]!,
            tileData[idx + 2]!,
            sa,
          );
      }
    }
  } finally {
    tileSurface.dispose();
  }
}

function executeCommandSource(
  surface: RasterSurface,
  ctx: ExecutionContext,
  source: SceneCommandSource,
  chartRoot?: AffineMatrix2D,
  backingClip?: DrawRect,
  regionWidth?: number,
  regionHeight?: number,
): void {
  const replay = source instanceof SceneReplay ? source : undefined;
  const commands = replay ? undefined : (source as readonly DrawCommand[]);
  replay?.rewind();
  const baseDepth = surface.stackDepth;
  const scopes: {
    chartClip: DrawRect | "transform" | undefined;
    styleModified: boolean;
  }[] = [];
  let styleModified = false;

  for (let index = 0; ; index++) {
    if ((++ctx.commandCount & 63) === 0) {
      checkCancelled(ctx.signal, ctx.cancelFlag);
    }
    const command = replay ? nextReplayCommand(replay, ctx) : commands?.[index];
    if (!command) break;

    switch (command.op) {
      case "fillRect": {
        const fill = command.rect;
        const r =
          scopes.length === 1 &&
          backingClip &&
          fill.x === 0 &&
          fill.y === 0 &&
          (fill.width === regionWidth ||
            fill.width === Math.fround(regionWidth ?? NaN)) &&
          (fill.height === regionHeight ||
            fill.height === Math.fround(regionHeight ?? NaN))
            ? { ...backingClip, color: fill.color }
            : fill;
        const rgba = parseCssColor(r.color);
        const m = surface.transform;
        if (
          !surface.pixelCenters &&
          !command.screenFractional &&
          surface.style.fillAlpha === 1 &&
          surface.style.blend === "normal" &&
          m[1] === 0 &&
          m[2] === 0 &&
          r.width > 0 &&
          r.height > 0
        ) {
          const ax = m[0] * r.x + m[4],
            ay = m[3] * r.y + m[5];
          const bx = m[0] * (r.x + r.width) + m[4],
            by = m[3] * (r.y + r.height) + m[5];
          const lx = Math.round(Math.min(ax, bx)),
            rx = Math.round(Math.max(ax, bx));
          const ty = Math.round(Math.min(ay, by)),
            by2 = Math.round(Math.max(ay, by));
          if (rx > lx && by2 > ty) {
            surface.save();
            try {
              surface.transform = IDENTITY_MATRIX;
              surface.fillRect(lx, ty, rx - lx, by2 - ty, rgba, 1);
            } finally {
              surface.restore();
            }
            break;
          }
        }
        surface.fillRect(
          r.x,
          r.y,
          r.width,
          r.height,
          rgba,
          surface.style.fillAlpha,
        );
        break;
      }
      case "gradientRect":
        surface.fillGradientRect(command.rect, command.stops);
        break;
      case "radialGradientRect":
        surface.fillGradientRect(command.rect, command.stops, command.circles);
        break;
      case "patternRect":
        surface.fillPatternRect(
          command.rect,
          command.period,
          command.mask,
          command.zero,
          command.one,
          command.screenDevice === true,
        );
        break;
      case "strokeRect": {
        const { x, y, width, height } = command.rect;
        strokeBox(
          surface,
          x,
          y,
          width,
          height,
          parseCssColor(command.color),
          command.lineWidth,
          surface.pixelCenters ? 0.5 : 0,
          ctx.strokeRaster,
          command.screenFractional === true,
        );
        break;
      }
      case "strokeBands": {
        const rgba = parseCssColor(command.color),
          off = surface.pixelCenters ? 0.5 : 0;
        for (const [y, height, spans] of command.bands) {
          for (const [x, width] of spans)
            strokeBox(
              surface,
              x,
              y,
              width,
              height,
              rgba,
              command.lineWidth,
              off,
              ctx.strokeRaster,
            );
        }
        break;
      }
      case "glyphs":
        surface.save();
        try {
          surface.multiplyTransform([1, 0, 0, 1, command.x, command.y]);
          renderGlyphRuns(
            surface,
            ctx,
            command.runs,
            parseCssColor(command.color),
          );
        } finally {
          surface.restore();
        }
        break;
      case "pdfGlyphs":
        renderGlyphRuns(surface, ctx, command, parseCssColor(command.color));
        break;
      case "image": {
        const img = ctx.images.get(command.image.key);
        // Apply crop coverage once on crop.visible (matching web-core drawing-image.ts static image path).
        surface.drawRgbaImage(img, command.image, {
          interpolate: command.image.interpolate,
          preservePixels: command.preservePixels,
          crop: command.crop,
        });
        break;
      }
      case "bitmapGlyph": {
        if (command.opacity <= 0) break;
        const img = ctx.images.get(command.image.key);
        if (!img) break;
        const prevAlpha = surface.style.fillAlpha;
        surface.style.fillAlpha = prevAlpha * command.opacity;
        try {
          surface.drawRgbaImage(img, command.image, {
            interpolate: command.image.interpolate,
            preservePixels: false,
            crop: undefined,
          });
        } finally {
          surface.style.fillAlpha = prevAlpha;
        }
        break;
      }
      case "path":
        executePathCommand(surface, ctx, command);
        break;
      case "transform":
        surface.save();
        scopes.push({
          chartClip: chartRoot ? "transform" : undefined,
          styleModified,
        });
        surface.multiplyTransform(matrixFromDrawMatrix(command.matrix));
        break;
      case "clipRect":
        surface.save();
        scopes.push({
          chartClip: chartRoot ? { ...command.rect } : undefined,
          styleModified,
        });
        if (command.imageFrame && ctx.strokeRaster !== "coverage") {
          const aligned = alignImageFrameMatrix(
            surface.transform,
            command.rect,
          );
          if (aligned) surface.transform = aligned;
        }
        surface.clipToRect(
          command.rect.x,
          command.rect.y,
          command.rect.width,
          command.rect.height,
          command.shading,
        );
        break;
      case "clipPath":
        surface.save();
        scopes.push({ chartClip: undefined, styleModified });
        if ("rectangle" in command) {
          const [l, t, r, b] = command.rectangle;
          surface.clipToRect(l, t, r - l, b - t, command.shading);
        } else {
          surface.clipToPath(command.path, command.evenOdd, command.shading);
        }
        break;
      case "style":
        surface.style = { ...command.style, dash: [...command.style.dash] };
        styleModified = true;
        break;
      case "pixelCenters":
        surface.pixelCenters = true;
        break;
      case "integerScreenGlyphs":
        surface.integerScreenGlyphs = true;
        break;
      case "restore": {
        surface.restore();
        const prev = scopes.pop();
        if (prev) styleModified = prev.styleModified;
        break;
      }
      case "layer": {
        checkCancelled(ctx.signal, ctx.cancelFlag);
        const layer = surface.createLayerSurface();
        try {
          layer.transform = surface.transform;
          executeCommandSource(layer, ctx, command.commands);
          surface.compositeSurface(
            layer,
            command.opacity,
            "source-over",
            surface.style.blend,
          );
        } finally {
          layer.dispose();
        }
        break;
      }
      case "mask": {
        checkCancelled(ctx.signal, ctx.cancelFlag);
        const targetLayer = surface.createLayerSurface();
        try {
          targetLayer.transform = surface.transform;
          executeCommandSource(targetLayer, ctx, command.commands);
          const maskLayer = targetLayer.createLayerSurface();
          try {
            maskLayer.transform = surface.transform;
            executeCommandSource(maskLayer, ctx, command.mask);
            if (command.luminosity || command.transfer) {
              maskLayer.applyMaskTransfer({
                luminosity: command.luminosity,
                backdrop: command.backdrop,
                transfer: command.transfer,
              });
            }
            targetLayer.compositeSurface(
              maskLayer,
              1,
              "destination-in",
              "normal",
            );
          } finally {
            maskLayer.dispose();
          }
          surface.compositeSurface(
            targetLayer,
            1,
            "source-over",
            surface.style.blend,
          );
        } finally {
          targetLayer.dispose();
        }
        break;
      }
      case "tile":
        renderTileCommand(surface, ctx, command);
        break;
      case "chartTile": {
        checkCancelled(ctx.signal, ctx.cancelFlag);
        if (ctx.chartDepth >= MAX_CHART_NESTING_DEPTH) {
          throw new DocumentError(
            "limit-exceeded",
            `Nested chart tile depth exceeds ${MAX_CHART_NESTING_DEPTH}`,
            ctx.target,
            -1,
            "draw",
          );
        }
        const draw = () => {
          ctx.chartDepth++;
          try {
            executeCommandSource(surface, ctx, command.commands);
          } finally {
            ctx.chartDepth--;
          }
        };
        const page = backingClip ?? scopes[0]?.chartClip;
        const pane = scopes[1]?.chartClip;
        const chart = scopes[2]?.chartClip;
        const effectiveGlyphMode: RasterMode = surface.integerScreenGlyphs
          ? "integer"
          : ctx.glyphRaster;
        if (
          chartRoot &&
          scopes.length === 4 &&
          !styleModified &&
          !surface.pixelCenters &&
          !surface.integerScreenGlyphs &&
          page &&
          page !== "transform" &&
          pane &&
          pane !== "transform" &&
          chart &&
          chart !== "transform" &&
          scopes[3]?.chartClip === "transform"
        ) {
          ctx.chartCache.paint(
            surface,
            chartRoot,
            effectiveGlyphMode,
            page,
            pane,
            chart,
            command.commands,
            command.key,
            draw,
          );
        } else {
          draw();
        }
        break;
      }
      default: {
        const unknownOp = (command as { op?: unknown }).op;
        throw createUnsupportedOpcodeError(ctx.target, String(unknownOp));
      }
    }
  }

  if (surface.stackDepth !== baseDepth) {
    throw new DocumentError(
      "invalid-scene",
      "Unclosed clip or transform in FlatSceneBuffer",
      "",
      -1,
      "draw",
    );
  }
}

/** Validate and execute a FlatSceneBuffer region into straight-alpha RGBA8888 pixels. */
export function executeFlatSceneRgba(
  sceneBytes: Uint8Array,
  options: ExecuteSceneOptions = {},
): ExecutedRgbaScene {
  checkCancelled(options.signal, options.cancelFlag);
  if (!(sceneBytes instanceof Uint8Array) || sceneBytes.byteLength < 28) {
    throw new DocumentError(
      "invalid-scene",
      "FlatSceneBuffer is missing or shorter than 28-byte header",
      "",
      0,
      "draw",
    );
  }
  const view = new DataView(
    sceneBytes.buffer,
    sceneBytes.byteOffset,
    sceneBytes.byteLength,
  );
  if (view.getInt32(0, true) !== ODC2_MAGIC) {
    throw new DocumentError(
      "invalid-scene",
      "Invalid FlatSceneBuffer ODC2 magic header",
      "",
      0,
      "draw",
    );
  }

  const regionIndex = options.regionIndex ?? 0;
  const target = options.target ?? `region:${regionIndex}`;
  let region;
  try {
    region = sceneRegionAt(toSceneArrayBuffer(sceneBytes), regionIndex);
  } catch (err) {
    if (err instanceof DocumentError) throw err;
    throw new DocumentError(
      "invalid-scene",
      err instanceof Error ? err.message : "Invalid FlatSceneBuffer region",
      target,
      -1,
      "draw",
      { cause: err },
    );
  }

  const replay = replayScene(region);
  if (!replay) {
    throw new DocumentError(
      "invalid-scene",
      "FlatSceneBuffer region is missing binary command stream",
      target,
      -1,
      "draw",
    );
  }

  let width: number, height: number, scaleX: number, scaleY: number;
  if (options.width !== undefined || options.height !== undefined) {
    if (!(region.width > 0 && region.height > 0)) {
      throw new DocumentError(
        "invalid-scene",
        `Invalid scene region dimensions ${region.width}x${region.height}`,
        target,
        -1,
        "draw",
      );
    }
    width =
      options.width ??
      Math.max(1, Math.ceil((region.width * options.height!) / region.height));
    height =
      options.height ??
      Math.max(1, Math.ceil((region.height * options.width!) / region.width));
    scaleX = width / region.width;
    scaleY = height / region.height;
  } else {
    const scale = options.scale ?? 1;
    if (!Number.isFinite(scale) || scale <= 0) {
      throw new DocumentError(
        "invalid-operation",
        `Render scale must be a positive finite number (got ${scale})`,
        target,
        -1,
        "draw",
      );
    }
    width = Math.max(1, Math.ceil(region.width * scale));
    height = Math.max(1, Math.ceil(region.height * scale));
    scaleX = scale;
    scaleY = scale;
  }

  const limits = resolveRenderBudgetLimits(options.limits);
  const estimate = validateAndEstimateRender(width, height, {
    limits,
    output: options.output ?? "png",
    extraBytes: options.sceneAlreadyTracked ? 0 : sceneBytes.byteLength,
  });
  const ownsTracker = options.tracker === undefined;
  const tracker =
    options.tracker ?? new WorkingSetTracker(limits.maxWorkingSetBytes, target);
  const sceneLease: WorkingSetLease | undefined = options.sceneAlreadyTracked
    ? undefined
    : tracker.reserve(sceneBytes.byteLength, "scene");
  const ownedImageLeases: WorkingSetLease[] = [];
  if (ownsTracker && options.images) {
    for (const img of options.images.values()) {
      ownedImageLeases.push(tracker.reserve(img.rgba.byteLength, "image"));
      if (img.colors) {
        ownedImageLeases.push(
          tracker.reserve(img.colors.byteLength, "image-colors"),
        );
      }
    }
  }
  const releaseOwned = () => {
    for (const lease of ownedImageLeases) lease.release();
    ownedImageLeases.length = 0;
    sceneLease?.release();
  };

  let surface: RasterSurface;
  try {
    surface = new RasterSurface(
      estimate.width,
      estimate.height,
      options.background ?? "white",
      0,
      tracker,
    );
  } catch (error) {
    releaseOwned();
    throw error;
  }
  surface.transform = [scaleX, 0, 0, scaleY, 0, 0];

  const ownsChartCache = options.chartCache === undefined;
  const chartCache = options.chartCache ?? new ChartTileCache();
  const backingClip = drawingBackingClip(
    estimate.width,
    estimate.height,
    region.width,
    region.height,
    region.backingClip,
    surface.transform,
  );
  const ctx: ExecutionContext = {
    target,
    source: sceneRasterSource(region),
    outlines: buildOutlinesMap(options.outlines),
    compiledOutlines: new Map(),
    images: options.images ?? new Map(),
    limits,
    signal: options.signal,
    cancelFlag: options.cancelFlag,
    strokeRaster: normalizeRasterMode(region.strokeRaster),
    glyphRaster: normalizeRasterMode(region.glyphRaster),
    chartCache,
    chartDepth: 0,
    commandCount: 0,
  };

  try {
    executeCommandSource(
      surface,
      ctx,
      replay,
      surface.transform,
      backingClip,
      region.width,
      region.height,
    );
    checkCancelled(options.signal, options.cancelFlag);
  } catch (error) {
    if (ownsChartCache) chartCache.clear();
    surface.dispose();
    releaseOwned();
    throw error;
  }
  if (ownsChartCache) chartCache.clear();

  let released = false;
  return {
    width: estimate.width,
    height: estimate.height,
    stride: estimate.stride,
    rgba: surface.data,
    peakWorkingSetBytes: tracker.peakBytes,
    release: () => {
      if (released) return;
      released = true;
      surface.dispose();
      releaseOwned();
    },
  };
}

/** Validate and execute a FlatSceneBuffer region into an encoded RGBA8888 PNG. */
export function executeFlatScene(
  sceneBytes: Uint8Array,
  options: ExecuteSceneOptions = {},
): Uint8Array {
  const limits = resolveRenderBudgetLimits(options.limits);
  const target = options.target ?? `region:${options.regionIndex ?? 0}`;
  const tracker =
    options.tracker ?? new WorkingSetTracker(limits.maxWorkingSetBytes, target);
  const rendered = executeFlatSceneRgba(sceneBytes, {
    ...options,
    output: "png",
    limits,
    tracker,
  });
  try {
    const png = encodePngRgba(rendered.width, rendered.height, rendered.rgba, {
      checkCancelled: () => checkCancelled(options.signal, options.cancelFlag),
      tracker,
    });
    if (png.byteLength > limits.maxOutputBytes) {
      throw new DocumentError(
        "limit-exceeded",
        `Encoded PNG bytes ${png.byteLength} exceeds maxOutputBytes ${limits.maxOutputBytes}`,
        target,
        -1,
        "draw",
      );
    }
    return png;
  } finally {
    rendered.release();
  }
}

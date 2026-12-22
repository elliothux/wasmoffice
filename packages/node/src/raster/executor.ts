import { DocumentError } from "@wasmoffice/wasm";
import type {
  DrawCommand,
  DrawGlyphRun,
  PdfGlyphCommand,
} from "@wasmoffice/wasm/abi/drawing";
import { tileReplayWork } from "@wasmoffice/wasm/engine-source";
import {
  replayScene,
  SceneReplay,
  sceneRasterSource,
  sceneRegionAt,
  type FlatSceneBuffer,
  type SceneCommandSource,
  type SceneRasterSource,
} from "@wasmoffice/wasm/abi/flat-scene";
import {
  defaultSceneStyle,
  SceneCursor,
} from "@wasmoffice/wasm/abi/scene-cursor";
import {
  SceneOperands,
  type ReplayCommand,
} from "@wasmoffice/wasm/abi/scene-operands";
import {
  resolveRenderBudgetLimits,
  validateAndEstimateRender,
  type RenderBudgetLimits,
} from "./budget.js";
import { parseCssColor, parseSvgPath, type RasterPathSegment } from "./path.js";
import { encodePngRgba } from "./png.js";
import {
  invertMatrix,
  matrixFromDrawMatrix,
  multiplyMatrix,
  RasterSurface,
  transformPoint,
} from "./surface.js";

const ODC2_MAGIC = 0x3243444f;

export interface DecodedRasterImage {
  readonly width: number;
  readonly height: number;
  readonly rgba: Uint8Array;
  readonly colors?: Uint8Array | undefined;
}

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
}

type TileCommand = Extract<ReplayCommand<SceneCommandSource>, { op: "tile" }>;

interface ExecutionContext {
  readonly target: string;
  readonly source: SceneRasterSource | undefined;
  readonly outlines: ReadonlyMap<string, string>;
  readonly compiledOutlines: Map<string, readonly RasterPathSegment[]>;
  readonly images: ReadonlyMap<string, DecodedRasterImage>;
  readonly limits: RenderBudgetLimits;
  readonly signal: AbortSignal | undefined;
  commandCount: number;
}

function createUnsupportedOpcodeError(
  target: string,
  opcode: number | string,
  offset = -1,
): DocumentError & {
  readonly target: string;
  readonly opcode: number | string;
} {
  const err = new DocumentError(
    "unsupported-draw-opcode",
    `Unsupported draw opcode "${String(opcode)}" for target "${target}"`,
    target,
    offset,
    "draw",
  );
  return Object.assign(err, { target, opcode });
}

function buildOutlinesMap(
  outlines: ExecuteSceneOptions["outlines"],
): ReadonlyMap<string, string> {
  if (!outlines) return new Map();
  if (outlines instanceof Map) return outlines;
  const map = new Map<string, string>();
  if (Symbol.iterator in outlines) {
    for (const entry of outlines as Iterable<{
      readonly key: string;
      readonly path: string;
    }>) {
      map.set(entry.key, entry.path);
    }
  }
  return map;
}

function getCompiledOutline(
  ctx: ExecutionContext,
  key: string,
  inlineFallback = false,
): readonly RasterPathSegment[] {
  const cached = ctx.compiledOutlines.get(key);
  if (cached) return cached;
  const svg = ctx.outlines.get(key);
  if (svg !== undefined) {
    const parsed = parseSvgPath(svg);
    ctx.compiledOutlines.set(key, parsed);
    return parsed;
  }
  if (key === "") {
    const empty: readonly RasterPathSegment[] = [];
    ctx.compiledOutlines.set(key, empty);
    return empty;
  }
  if (inlineFallback && /^[Mm]/.test(key.trim())) {
    const parsed = parseSvgPath(key);
    ctx.compiledOutlines.set(key, parsed);
    return parsed;
  }
  throw new DocumentError(
    "missing-resource",
    `Missing glyph outline: ${key}`,
    key,
    -1,
    "draw",
  );
}

function findUnknownOpcodeInCursor(
  cursor: SceneCursor,
): { opcode: number; offset: number } | undefined {
  const operands = new SceneOperands<void>(undefined, defaultSceneStyle);
  let remaining = cursor.int();
  while (remaining > 0 && cursor.offset + 4 <= cursor.length) {
    const offset = cursor.offset;
    const opcode = cursor.peek();
    if (opcode === 19) {
      cursor.int();
      cursor.string();
      const nested = findUnknownOpcodeInCursor(cursor.nested());
      if (nested) return nested;
      remaining--;
      continue;
    }
    if (opcode === 24) {
      cursor.int();
      const rows = cursor.int();
      cursor.string();
      cursor.int();
      cursor.bool();
      cursor.number();
      cursor.number();
      cursor.number();
      for (let i = 0; i < rows; i++) cursor.number();
      remaining -= rows;
      continue;
    }
    let nestedFound: { opcode: number; offset: number } | undefined;
    try {
      operands.read(cursor, (nestedCursor) => {
        nestedFound = findUnknownOpcodeInCursor(nestedCursor);
      });
    } catch (err) {
      if (err instanceof Error && err.message === "Invalid scene command")
        return { opcode, offset };
      return undefined;
    }
    if (nestedFound) return nestedFound;
    remaining--;
  }
  return undefined;
}

function locateUnknownOpcode(source: SceneRasterSource | undefined): {
  opcode: number | string;
  offset: number;
} {
  if (!source) return { opcode: "unknown", offset: -1 };
  const cursor = new SceneCursor(
    source.data,
    source.wide,
    (idx) => source.strings[idx] ?? "",
    0,
  );
  return findUnknownOpcodeInCursor(cursor) ?? { opcode: "unknown", offset: -1 };
}

function nextReplayCommand(
  replay: SceneReplay,
  ctx: ExecutionContext,
):
  | ReplayCommand<SceneCommandSource>
  | { op: "chartTile"; key: string; commands: SceneReplay }
  | undefined {
  try {
    return replay.next();
  } catch (err) {
    if (err instanceof Error && err.message === "Invalid scene command") {
      const { opcode, offset } = locateUnknownOpcode(ctx.source);
      throw createUnsupportedOpcodeError(ctx.target, opcode, offset);
    }
    throw err;
  }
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

  for (const [, , strokeWidth, scaleX, scaleY, glyphs] of list) {
    for (const [resource, tx, ty] of glyphs) {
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
  ctx.signal?.throwIfAborted();
  const m = matrixFromDrawMatrix(command.matrix);
  const device = multiplyMatrix(surface.transform, m);
  const det = device[0] * device[3] - device[1] * device[2];
  if (!Number.isFinite(det) || det === 0) return;

  const { width, height, columns, rows, resolution } = command;
  if (!(width > 0 && height > 0 && columns > 0 && rows > 0)) return;

  const kx = Math.abs(device[1]) > Math.abs(device[0]) ? -device[1] : device[0];
  const ky =
    Math.abs(device[1]) > Math.abs(device[0])
      ? device[2] - (device[0] * device[3]) / device[1]
      : device[3] - (device[1] * device[2]) / device[0];
  const resultWidth = Math.ceil(Math.abs(kx * width * columns));
  const resultHeight = Math.ceil(Math.abs(ky * height * rows));
  const sampleX =
    resolution.x * Math.hypot(surface.transform[0], surface.transform[1]);
  const sampleY =
    resolution.y * Math.hypot(surface.transform[2], surface.transform[3]);
  const sx =
    (sampleX * resultWidth) /
    (Math.max(1, Math.ceil(sampleX * width)) * columns);
  const sy =
    (sampleY * resultHeight) /
    (Math.max(1, Math.ceil(sampleY * height)) * rows);
  const tileWidth = Math.max(1, Math.ceil(sx * width));
  const tileHeight = Math.max(1, Math.ceil(sy * height));
  const repeatX = Math.max(columns, Math.ceil(resultWidth / tileWidth));
  const repeatY = Math.max(rows, Math.ceil(resultHeight / tileHeight));
  if (!Number.isSafeInteger(repeatX * repeatY) || repeatX * repeatY > 4096) {
    throw new DocumentError(
      "limit-exceeded",
      "Drawing tile repetitions exceed budget",
      "",
      -1,
      "draw",
    );
  }

  const cmdLen =
    command.commands instanceof SceneReplay
      ? command.commands.length
      : command.commands.length;
  if (
    command.replay &&
    repeatX * repeatY <= 4 &&
    columns * rows * cmdLen <= tileReplayWork
  ) {
    for (let row = 0; row < rows; row++) {
      for (let col = 0; col < columns; col++) {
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
}

function strokeBox(
  surface: RasterSurface,
  x: number,
  y: number,
  w: number,
  h: number,
  rgba: readonly [number, number, number, number],
  lineWidth: number,
  off: number,
): void {
  surface.strokePath(
    [
      { op: "move", x, y },
      { op: "line", x: x + w, y },
      { op: "line", x: x + w, y: y + h },
      { op: "line", x, y: y + h },
      { op: "close" },
    ],
    rgba,
    lineWidth,
    surface.style.strokeAlpha,
    off,
    off,
  );
}

function executeCommandSource(
  surface: RasterSurface,
  ctx: ExecutionContext,
  source: SceneCommandSource,
): void {
  const replay = source instanceof SceneReplay ? source : undefined;
  const commands = replay ? undefined : (source as readonly DrawCommand[]);
  replay?.rewind();
  const baseDepth = surface.stackDepth;

  for (let index = 0; ; index++) {
    if ((++ctx.commandCount & 255) === 0) ctx.signal?.throwIfAborted();
    const command = replay ? nextReplayCommand(replay, ctx) : commands?.[index];
    if (!command) break;

    switch (command.op) {
      case "fillRect": {
        const r = command.rect,
          rgba = parseCssColor(r.color),
          m = surface.transform;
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
              surface.transform = [1, 0, 0, 1, 0, 0];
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
        const imgOpts = {
          interpolate: command.image.interpolate,
          preservePixels: command.preservePixels,
          crop: command.crop,
        };
        if (command.crop) {
          surface.save();
          try {
            const c = command.crop.clip;
            surface.clipToRect(c.x, c.y, c.width, c.height);
            surface.drawRgbaImage(img, command.image, imgOpts);
          } finally {
            surface.restore();
          }
        } else {
          surface.drawRgbaImage(img, command.image, imgOpts);
        }
        break;
      }
      case "path": {
        const off = surface.pixelCenters ? 0.5 : 0;
        if (command.fill) {
          const fillColor = parseCssColor(command.fill);
          if (off !== 0) {
            surface.save();
            try {
              const m = surface.transform;
              surface.transform = [
                m[0],
                m[1],
                m[2],
                m[3],
                m[4] + off,
                m[5] + off,
              ];
              surface.fillPath(command.path, fillColor);
            } finally {
              surface.restore();
            }
          } else {
            surface.fillPath(command.path, fillColor);
          }
        }
        if (command.stroke) {
          const strokeColor = parseCssColor(command.stroke);
          if (command.strokeDashes && command.strokeDashes.length > 0) {
            const dashSegs: RasterPathSegment[] = [];
            for (const poly of command.strokeDashes) {
              for (let i = 0; i < poly.length; i++) {
                const pt = poly[i]!;
                dashSegs.push({
                  op: i === 0 ? "move" : "line",
                  x: pt[0],
                  y: pt[1],
                });
              }
            }
            surface.save();
            try {
              surface.style = { ...surface.style, dash: [], dashOffset: 0 };
              surface.strokePath(
                dashSegs,
                strokeColor,
                command.lineWidth,
                surface.style.strokeAlpha,
                off,
                off,
              );
            } finally {
              surface.restore();
            }
          } else {
            surface.strokePath(
              command.path,
              strokeColor,
              command.lineWidth,
              surface.style.strokeAlpha,
              off,
              off,
            );
          }
        }
        break;
      }
      case "transform":
        surface.save();
        surface.multiplyTransform(matrixFromDrawMatrix(command.matrix));
        break;
      case "clipRect":
        surface.save();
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
        if ("rectangle" in command) {
          const [l, t, r, b] = command.rectangle;
          surface.clipToRect(l, t, r - l, b - t, command.shading);
        } else {
          surface.clipToPath(command.path, command.evenOdd, command.shading);
        }
        break;
      case "style":
        surface.style = { ...command.style, dash: [...command.style.dash] };
        break;
      case "pixelCenters":
        surface.pixelCenters = true;
        break;
      case "integerScreenGlyphs":
        surface.integerScreenGlyphs = true;
        break;
      case "restore":
        surface.restore();
        break;
      case "layer": {
        ctx.signal?.throwIfAborted();
        const layer = surface.createLayerSurface();
        layer.transform = surface.transform;
        executeCommandSource(layer, ctx, command.commands);
        surface.compositeSurface(
          layer,
          command.opacity,
          "source-over",
          surface.style.blend,
        );
        break;
      }
      case "mask": {
        ctx.signal?.throwIfAborted();
        const targetLayer = surface.createLayerSurface();
        targetLayer.transform = surface.transform;
        executeCommandSource(targetLayer, ctx, command.commands);
        const maskLayer = targetLayer.createLayerSurface();
        maskLayer.transform = surface.transform;
        executeCommandSource(maskLayer, ctx, command.mask);
        if (command.luminosity || command.transfer) {
          maskLayer.applyMaskTransfer({
            luminosity: command.luminosity,
            backdrop: command.backdrop,
            transfer: command.transfer,
          });
        }
        targetLayer.compositeSurface(maskLayer, 1, "destination-in", "normal");
        surface.compositeSurface(
          targetLayer,
          1,
          "source-over",
          surface.style.blend,
        );
        break;
      }
      case "tile":
        renderTileCommand(surface, ctx, command);
        break;
      case "chartTile":
        ctx.signal?.throwIfAborted();
        executeCommandSource(surface, ctx, command.commands);
        break;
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

function toArrayBuffer(bytes: Uint8Array): FlatSceneBuffer {
  if (
    bytes.byteOffset === 0 &&
    bytes.byteLength === bytes.buffer.byteLength &&
    bytes.buffer instanceof ArrayBuffer
  ) {
    return bytes.buffer;
  }
  return bytes.slice().buffer;
}

/** Validate and execute a FlatSceneBuffer region into an encoded RGBA8888 PNG. */
export function executeFlatScene(
  sceneBytes: Uint8Array,
  options: ExecuteSceneOptions = {},
): Uint8Array {
  options.signal?.throwIfAborted();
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
    region = sceneRegionAt(toArrayBuffer(sceneBytes), regionIndex);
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

  const estimate = validateAndEstimateRender(width, height, {
    limits: options.limits,
  });
  const surface = new RasterSurface(
    estimate.width,
    estimate.height,
    options.background ?? "white",
  );
  surface.transform = [scaleX, 0, 0, scaleY, 0, 0];

  const ctx: ExecutionContext = {
    target,
    source: sceneRasterSource(region),
    outlines: buildOutlinesMap(options.outlines),
    compiledOutlines: new Map(),
    images: options.images ?? new Map(),
    limits: resolveRenderBudgetLimits(options.limits),
    signal: options.signal,
    commandCount: 0,
  };

  executeCommandSource(surface, ctx, replay);
  options.signal?.throwIfAborted();

  const png = encodePngRgba(estimate.width, estimate.height, surface.data);
  if (png.byteLength > estimate.maxOutputBytes) {
    throw new DocumentError(
      "limit-exceeded",
      `Encoded PNG bytes ${png.byteLength} exceeds maxOutputBytes ${estimate.maxOutputBytes}`,
      target,
      -1,
      "draw",
    );
  }
  return png;
}

import { DocumentError } from "@wasmoffice/wasm";
import type { DrawCommand } from "@wasmoffice/wasm/abi/drawing";
import { tileReplayWork } from "@wasmoffice/wasm/engine-source";
import {
  replayScene,
  SceneReplay,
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
import type { RenderBudgetLimits } from "./budget.js";
import { MAX_CHART_NESTING_DEPTH, type ChartTileCache } from "./chart-cache.js";
import {
  IDENTITY_MATRIX,
  matrixFromDrawMatrix,
  multiplyMatrix,
  type MatrixTuple,
} from "./math.js";
import {
  parseCssColor,
  parseSvgPath,
  type AffineMatrix2D,
  type RasterPathSegment,
} from "./path.js";
import {
  boundsIntersectClip,
  computeSnappedPathRectangles,
  computeSnappedRectStroke,
  computeSnappedTextRule,
  type RasterMode,
} from "./raster-hints.js";
import {
  MAX_LAYER_DEPTH,
  MAX_STATE_STACK_DEPTH,
  type RasterSurface,
} from "./surface.js";

const ODC2_MAGIC = 0x3243444f;

export type TileCommand = Extract<
  ReplayCommand<SceneCommandSource>,
  { op: "tile" }
>;

export interface TilePlan {
  readonly matrix: MatrixTuple;
  readonly sx: number;
  readonly sy: number;
  readonly tileWidth: number;
  readonly tileHeight: number;
  readonly repeatX: number;
  readonly repeatY: number;
  readonly shouldReplay: boolean;
}

export function computeTilePlan(
  transform: AffineMatrix2D,
  command: TileCommand,
): TilePlan | undefined {
  const m = matrixFromDrawMatrix(command.matrix);
  const device = multiplyMatrix(transform, m);
  const det = device[0] * device[3] - device[1] * device[2];
  if (!Number.isFinite(det) || det === 0) return undefined;

  const { width, height, columns, rows, resolution } = command;
  if (!(width > 0 && height > 0 && columns > 0 && rows > 0)) return undefined;

  const kx = Math.abs(device[1]) > Math.abs(device[0]) ? -device[1] : device[0];
  const ky =
    Math.abs(device[1]) > Math.abs(device[0])
      ? device[2] - (device[0] * device[3]) / device[1]
      : device[3] - (device[1] * device[2]) / device[0];
  const resultWidth = Math.ceil(Math.abs(kx * width * columns));
  const resultHeight = Math.ceil(Math.abs(ky * height * rows));
  const sampleX = resolution.x * Math.hypot(transform[0], transform[1]);
  const sampleY = resolution.y * Math.hypot(transform[2], transform[3]);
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
  const cmdLen = command.commands.length;
  const shouldReplay =
    Boolean(command.replay) &&
    repeatX * repeatY <= 4 &&
    columns * rows * cmdLen <= tileReplayWork;
  return {
    matrix: m,
    sx,
    sy,
    tileWidth,
    tileHeight,
    repeatX,
    repeatY,
    shouldReplay,
  };
}

export interface DecodedRasterImage {
  readonly width: number;
  readonly height: number;
  readonly rgba: Uint8Array;
  readonly colors?: Uint8Array | undefined;
}

export interface ExecutionContext {
  readonly target: string;
  readonly source: SceneRasterSource | undefined;
  readonly outlines: ReadonlyMap<string, string>;
  readonly compiledOutlines: Map<string, readonly RasterPathSegment[]>;
  readonly images: ReadonlyMap<string, DecodedRasterImage>;
  readonly limits: RenderBudgetLimits;
  readonly signal: AbortSignal | undefined;
  readonly cancelFlag: Int32Array | undefined;
  readonly strokeRaster: RasterMode;
  readonly glyphRaster: RasterMode;
  readonly chartCache: ChartTileCache;
  chartDepth: number;
  commandCount: number;
}

export function checkCancelled(
  signal: AbortSignal | undefined,
  cancelFlag: Int32Array | undefined,
): void {
  if (signal?.aborted || (cancelFlag && Atomics.load(cancelFlag, 0) !== 0)) {
    throw new DocumentError("aborted", "Operation was aborted", "", -1, "draw");
  }
}

export function createUnsupportedOpcodeError(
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

export function buildOutlinesMap(
  outlines:
    | ReadonlyMap<string, string>
    | readonly { readonly key: string; readonly path: string }[]
    | undefined,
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

export function getCompiledOutline(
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
      if (err instanceof Error && err.message === "Invalid scene command") {
        return { opcode, offset };
      }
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

export function nextReplayCommand(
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

export function strokeBox(
  surface: RasterSurface,
  x: number,
  y: number,
  w: number,
  h: number,
  rgba: readonly [number, number, number, number],
  lineWidth: number,
  off: number,
  strokeRaster: RasterMode = "integer",
  screenFractional = false,
): void {
  const coverageStroke = strokeRaster === "coverage";
  if (
    off === 0 &&
    !(screenFractional && !coverageStroke) &&
    strokeRaster !== "fractional"
  ) {
    const snapped = computeSnappedRectStroke(
      surface.transform,
      x,
      y,
      w,
      h,
      lineWidth,
      surface.style,
      coverageStroke,
    );
    if (snapped) {
      surface.save();
      try {
        surface.transform = IDENTITY_MATRIX;
        surface.fillPath(snapped, rgba, true, surface.style.strokeAlpha);
      } finally {
        surface.restore();
      }
      return;
    }
  }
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

export function executePathCommand(
  surface: RasterSurface,
  ctx: ExecutionContext,
  command: Extract<DrawCommand, { op: "path" }>,
): void {
  const off = surface.pixelCenters ? 0.5 : 0;
  if (command.fill) {
    const fillColor = parseCssColor(command.fill);
    if (off !== 0) {
      surface.save();
      try {
        const m = surface.transform;
        surface.transform = [m[0], m[1], m[2], m[3], m[4] + off, m[5] + off];
        surface.fillPath(command.path, fillColor);
      } finally {
        surface.restore();
      }
    } else {
      surface.fillPath(command.path, fillColor);
    }
  }
  if (!command.stroke) return;
  const strokeColor = parseCssColor(command.stroke);
  const coverageStroke = ctx.strokeRaster === "coverage";
  const fractionalStroke = ctx.strokeRaster === "fractional";
  if (
    off === 0 &&
    command.strokeBounds &&
    !boundsIntersectClip(
      surface.transform,
      command.strokeBounds,
      surface.clipRect,
    )
  ) {
    return;
  }
  if (
    off === 0 &&
    !fractionalStroke &&
    command.strokeOutline &&
    command.strokeOutline.length > 0
  ) {
    surface.fillPath(
      command.strokeOutline,
      strokeColor,
      false,
      surface.style.strokeAlpha,
    );
    return;
  }
  if (off === 0 && command.textRule) {
    const rule = computeSnappedTextRule(
      surface.transform,
      command.path,
      command.lineWidth,
    );
    if (rule) {
      surface.save();
      try {
        surface.transform = IDENTITY_MATRIX;
        surface.fillPath(rule, strokeColor, false, surface.style.strokeAlpha);
      } finally {
        surface.restore();
      }
      return;
    }
  }
  if (off === 0 && !fractionalStroke) {
    const snapped = computeSnappedPathRectangles(
      surface.transform,
      command.path,
      command.lineWidth,
      surface.style,
      command.strokeGeometry,
      coverageStroke,
      command.rectangleDashes,
    );
    if (snapped) {
      surface.save();
      try {
        surface.transform = IDENTITY_MATRIX;
        if (snapped.dashClipSegments) {
          surface.clipToPath(snapped.dashClipSegments, false);
        }
        surface.fillPath(
          snapped.fillSegments,
          strokeColor,
          true,
          surface.style.strokeAlpha,
        );
      } finally {
        surface.restore();
      }
      return;
    }
  }
  if (command.strokeDashes && command.strokeDashes.length > 0) {
    const dashSegs: RasterPathSegment[] = [];
    for (const poly of command.strokeDashes) {
      for (let i = 0; i < poly.length; i++) {
        const pt = poly[i]!;
        dashSegs.push({ op: i === 0 ? "move" : "line", x: pt[0], y: pt[1] });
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
    return;
  }
  surface.strokePath(
    command.path,
    strokeColor,
    command.lineWidth,
    surface.style.strokeAlpha,
    off,
    off,
  );
}

export function toSceneArrayBuffer(bytes: Uint8Array): FlatSceneBuffer {
  if (
    bytes.byteOffset === 0 &&
    bytes.byteLength === bytes.buffer.byteLength &&
    bytes.buffer instanceof ArrayBuffer
  ) {
    return bytes.buffer;
  }
  return bytes.slice().buffer;
}

export interface ScenePeakEstimateOptions {
  readonly regionIndex?: number | undefined;
  readonly scaleX?: number | undefined;
  readonly scaleY?: number | undefined;
}

function addSafeBytes(a: number, b: number): number {
  return a > Number.MAX_SAFE_INTEGER - b ? Number.MAX_SAFE_INTEGER : a + b;
}

function willAllocateRectMask(
  m: AffineMatrix2D,
  x: number,
  y: number,
  w: number,
  h: number,
  hasShading: boolean,
): boolean {
  if (hasShading || m[1] !== 0 || m[2] !== 0) return true;
  const x0 = m[0] * x + m[4];
  const x1 = m[0] * (x + w) + m[4];
  const y0 = m[3] * y + m[5];
  const y1 = m[3] * (y + h) + m[5];
  return !(
    Number.isInteger(Math.min(x0, x1)) &&
    Number.isInteger(Math.max(x0, x1)) &&
    Number.isInteger(Math.min(y0, y1)) &&
    Number.isInteger(Math.max(y0, y1))
  );
}

/**
 * Scan flat scene opcodes linearly once (`O(ops)`) to compute peak extra bytes
 * allocated simultaneously for offscreen layers, mask layers, tiles, and clip masks
 * on top of the root raster surface.
 */
export function estimateSceneLayerPeakBytes(
  sceneBytes: Uint8Array,
  width: number,
  height: number,
  options?: ScenePeakEstimateOptions,
): number {
  if (!(sceneBytes instanceof Uint8Array) || sceneBytes.byteLength < 28) {
    return 0;
  }
  const view = new DataView(
    sceneBytes.buffer,
    sceneBytes.byteOffset,
    sceneBytes.byteLength,
  );
  if (view.getInt32(0, true) !== ODC2_MAGIC) return 0;
  if (
    !Number.isSafeInteger(width) ||
    !Number.isSafeInteger(height) ||
    width <= 0 ||
    height <= 0
  ) {
    return 0;
  }
  if (
    width > Math.floor(Number.MAX_SAFE_INTEGER / height) ||
    width * height > Math.floor(Number.MAX_SAFE_INTEGER / 4)
  ) {
    throw new DocumentError(
      "limit-exceeded",
      `Scene layer estimate for ${width}x${height} overflows safe integer`,
      "",
      -1,
      "draw",
    );
  }

  let region;
  let replay: SceneReplay | undefined;
  try {
    region = sceneRegionAt(
      toSceneArrayBuffer(sceneBytes),
      options?.regionIndex ?? 0,
    );
    replay = replayScene(region);
  } catch {
    return 0;
  }
  if (!replay) return 0;

  const scaleX =
    options?.scaleX ?? (region.width > 0 ? width / region.width : 1);
  const scaleY =
    options?.scaleY ?? (region.height > 0 ? height / region.height : 1);
  let peakExtraBytes = 0;
  const updatePeak = (bytes: number): void => {
    if (bytes > peakExtraBytes) peakExtraBytes = bytes;
  };

  const scanSource = (
    source: SceneCommandSource,
    baseExtraBytes: number,
    layerDepth: number,
    chartDepth: number,
    curW: number,
    curH: number,
    initialMatrix: AffineMatrix2D,
  ): void => {
    const maskBytes = curW * curH;
    const layerBytes = maskBytes * 4;
    const srcReplay = source instanceof SceneReplay ? source : undefined;
    const commands = srcReplay ? undefined : (source as readonly DrawCommand[]);
    srcReplay?.rewind();
    let localMaskBytes = 0;
    let matrix: AffineMatrix2D = initialMatrix;
    const stack: {
      readonly matrix: AffineMatrix2D;
      readonly hasMask: boolean;
    }[] = [];

    for (let index = 0; ; index++) {
      let command;
      try {
        command = srcReplay ? srcReplay.next() : commands?.[index];
      } catch {
        return;
      }
      if (!command) break;

      switch (command.op) {
        case "transform":
          if (stack.length >= MAX_STATE_STACK_DEPTH) return;
          stack.push({ matrix, hasMask: false });
          matrix = multiplyMatrix(matrix, matrixFromDrawMatrix(command.matrix));
          break;
        case "clipRect": {
          if (stack.length >= MAX_STATE_STACK_DEPTH) return;
          const alloc = willAllocateRectMask(
            matrix,
            command.rect.x,
            command.rect.y,
            command.rect.width,
            command.rect.height,
            command.shading !== undefined,
          );
          stack.push({ matrix, hasMask: alloc });
          if (alloc) {
            localMaskBytes = addSafeBytes(localMaskBytes, maskBytes);
            updatePeak(addSafeBytes(baseExtraBytes, localMaskBytes));
          }
          break;
        }
        case "clipPath": {
          if (stack.length >= MAX_STATE_STACK_DEPTH) return;
          let alloc = true;
          if ("rectangle" in command) {
            const [l, t, r, b] = command.rectangle;
            alloc = willAllocateRectMask(
              matrix,
              l,
              t,
              r - l,
              b - t,
              command.shading !== undefined,
            );
          }
          stack.push({ matrix, hasMask: alloc });
          if (alloc) {
            localMaskBytes = addSafeBytes(localMaskBytes, maskBytes);
            updatePeak(addSafeBytes(baseExtraBytes, localMaskBytes));
          }
          break;
        }
        case "restore": {
          const prev = stack.pop();
          if (prev) {
            matrix = prev.matrix;
            if (prev.hasMask) {
              localMaskBytes = Math.max(0, localMaskBytes - maskBytes);
            }
          }
          break;
        }
        case "layer": {
          if (layerDepth >= MAX_LAYER_DEPTH) break;
          const childBase = addSafeBytes(
            addSafeBytes(baseExtraBytes, localMaskBytes),
            layerBytes,
          );
          updatePeak(childBase);
          scanSource(
            command.commands,
            childBase,
            layerDepth + 1,
            chartDepth,
            curW,
            curH,
            matrix,
          );
          break;
        }
        case "mask": {
          const targetCmds = command.commands;
          const maskCmds = command.mask;
          if (layerDepth >= MAX_LAYER_DEPTH) break;
          const targetBase = addSafeBytes(
            addSafeBytes(baseExtraBytes, localMaskBytes),
            layerBytes,
          );
          updatePeak(targetBase);
          scanSource(
            targetCmds,
            targetBase,
            layerDepth + 1,
            chartDepth,
            curW,
            curH,
            matrix,
          );
          if (layerDepth + 1 < MAX_LAYER_DEPTH) {
            const maskBase = addSafeBytes(targetBase, layerBytes);
            updatePeak(maskBase);
            scanSource(
              maskCmds,
              maskBase,
              layerDepth + 2,
              chartDepth,
              curW,
              curH,
              matrix,
            );
          }
          break;
        }
        case "tile": {
          const plan = computeTilePlan(matrix, command);
          if (!plan) break;
          if (
            !Number.isSafeInteger(plan.repeatX * plan.repeatY) ||
            plan.repeatX * plan.repeatY > 4096
          ) {
            break;
          }
          if (plan.shouldReplay) {
            scanSource(
              command.commands,
              addSafeBytes(baseExtraBytes, localMaskBytes),
              layerDepth,
              chartDepth,
              curW,
              curH,
              multiplyMatrix(matrix, plan.matrix),
            );
            break;
          }
          if (
            layerDepth >= MAX_LAYER_DEPTH ||
            !Number.isSafeInteger(plan.tileWidth) ||
            !Number.isSafeInteger(plan.tileHeight) ||
            plan.tileWidth <= 0 ||
            plan.tileHeight <= 0 ||
            plan.tileWidth >
              Math.floor(Number.MAX_SAFE_INTEGER / plan.tileHeight) ||
            plan.tileWidth * plan.tileHeight >
              Math.floor(Number.MAX_SAFE_INTEGER / 4)
          ) {
            break;
          }
          const tileBytes = plan.tileWidth * plan.tileHeight * 4;
          const tileBase = addSafeBytes(
            addSafeBytes(baseExtraBytes, localMaskBytes),
            tileBytes,
          );
          updatePeak(tileBase);
          scanSource(
            command.commands,
            tileBase,
            layerDepth + 1,
            chartDepth,
            plan.tileWidth,
            plan.tileHeight,
            [plan.sx, 0, 0, plan.sy, 0, 0],
          );
          break;
        }
        case "chartTile":
          if (chartDepth >= MAX_CHART_NESTING_DEPTH) break;
          scanSource(
            command.commands,
            addSafeBytes(baseExtraBytes, localMaskBytes),
            layerDepth,
            chartDepth + 1,
            curW,
            curH,
            matrix,
          );
          break;
        default:
          break;
      }
    }
  };

  scanSource(replay, 0, 0, 0, width, height, [scaleX, 0, 0, scaleY, 0, 0]);
  return peakExtraBytes;
}

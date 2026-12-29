import type { DrawCommand, DrawRect } from "@wasmoffice/wasm/abi/drawing";
import {
  SceneReplay,
  type SceneCommandSource,
} from "@wasmoffice/wasm/abi/flat-scene";
import type { RasterMode } from "./raster-hints.js";
import type { AffineMatrix2D } from "./path.js";
import type { RasterSurface } from "./surface.js";

export const CHART_PIXEL_LIMIT = 2_097_152;
export const CHART_KEY_LIMIT = 1_048_576;
export const MAX_CHART_NESTING_DEPTH = 32;

interface CachedChartTile {
  readonly width: number;
  readonly height: number;
  readonly rgba: Uint8Array;
}

function deviceBox(rect: DrawRect, matrix: AffineMatrix2D): DrawRect {
  return {
    x: rect.x * matrix[0] + matrix[4],
    y: rect.y * matrix[3] + matrix[5],
    width: rect.width * matrix[0],
    height: rect.height * matrix[3],
  };
}

function contains(outer: DrawRect, inner: DrawRect): boolean {
  return (
    outer.x <= inner.x &&
    outer.y <= inner.y &&
    outer.x + outer.width >= inner.x + inner.width &&
    outer.y + outer.height >= inner.y + inner.height
  );
}

function isPositiveAxisAligned(m: AffineMatrix2D): boolean {
  return m[1] === 0 && m[2] === 0 && m[0] > 0 && m[3] > 0;
}

function hasOpaqueBase(
  source: SceneCommandSource,
  matrix: AffineMatrix2D,
  box: DrawRect,
): boolean {
  const replay = source instanceof SceneReplay ? source : undefined;
  const commands = replay ? undefined : (source as readonly DrawCommand[]);
  replay?.rewind();
  let opaque = false;
  try {
    for (let index = 0; ; index++) {
      const command = replay ? replay.next() : commands?.[index];
      if (!command) break;
      if (
        command.op === "image" ||
        command.op === "bitmapGlyph" ||
        command.op === "layer" ||
        command.op === "mask" ||
        command.op === "tile" ||
        command.op === "chartTile"
      ) {
        return false;
      }
      if (
        opaque ||
        command.op === "integerScreenGlyphs" ||
        (command.op === "clipRect" &&
          contains(deviceBox(command.rect, matrix), box))
      ) {
        continue;
      }
      if (
        command.op !== "fillRect" ||
        !/^[0-9a-f]{6}$/i.test(command.rect.color) ||
        !contains(deviceBox(command.rect, matrix), box)
      ) {
        return false;
      }
      opaque = true;
    }
  } finally {
    replay?.rewind();
  }
  return opaque;
}

/**
 * Bounded FIFO cache for opaque axis-aligned chart tiles matching
 * `packages/web-core/src/drawing-chart.ts` (`ChartBitmaps`).
 */
export class ChartTileCache {
  private readonly tiles = new Map<string, CachedChartTile>();
  private pixels = 0;
  private keys = 0;
  private _hits = 0;
  private _misses = 0;

  get size(): number {
    return this.tiles.size;
  }

  get cachedPixels(): number {
    return this.pixels;
  }

  get cachedKeyChars(): number {
    return this.keys;
  }

  get hits(): number {
    return this._hits;
  }

  get misses(): number {
    return this._misses;
  }

  paint(
    surface: RasterSurface,
    root: AffineMatrix2D,
    mode: RasterMode,
    page: DrawRect,
    pane: DrawRect,
    chart: DrawRect,
    body: SceneCommandSource,
    identity: string,
    draw: () => void,
    damage?: DrawRect,
  ): void {
    const matrix = surface.transform;
    if (!isPositiveAxisAligned(root) || !isPositiveAxisAligned(matrix)) {
      draw();
      return;
    }
    const box = deviceBox(chart, root);
    const { x, y, width, height } = box;
    if (
      ![x, y, width, height].every(Number.isSafeInteger) ||
      width <= 0 ||
      height <= 0 ||
      width * height > CHART_PIXEL_LIMIT ||
      !contains(
        { x: 0, y: 0, width: surface.width, height: surface.height },
        box,
      ) ||
      !contains(deviceBox(page, root), box) ||
      !contains(deviceBox(pane, root), box) ||
      (damage !== undefined && !contains(damage, box))
    ) {
      draw();
      return;
    }
    const key = [
      mode,
      matrix[0],
      matrix[3],
      matrix[4] - x,
      matrix[5] - y,
      width,
      height,
      identity,
    ].join(":");
    if (key.length > CHART_KEY_LIMIT) {
      draw();
      return;
    }
    const cached = this.tiles.get(key);
    if (cached) {
      this._hits++;
      this.blit(surface, cached, x, y);
      return;
    }
    this._misses++;
    const opaque = hasOpaqueBase(body, matrix, box);
    draw();
    if (opaque) this.capture(surface, key, box);
  }

  private blit(
    surface: RasterSurface,
    tile: CachedChartTile,
    dstX: number,
    dstY: number,
  ): void {
    const src = tile.rgba;
    for (let row = 0; row < tile.height; row++) {
      const py = dstY + row;
      for (let col = 0; col < tile.width; col++) {
        const px = dstX + col;
        const idx = (row * tile.width + col) * 4;
        surface.blendPixel(
          px,
          py,
          src[idx]!,
          src[idx + 1]!,
          src[idx + 2]!,
          src[idx + 3]! / 255,
          "normal",
          "source-over",
        );
      }
    }
  }

  private capture(surface: RasterSurface, key: string, box: DrawRect): void {
    const { x, y, width, height } = box;
    const area = width * height;
    const byteLength = area * 4;
    if (surface.tracker && surface.tracker.remainingBytes < byteLength) return;
    while (
      this.pixels + area > CHART_PIXEL_LIMIT ||
      this.keys + key.length > CHART_KEY_LIMIT
    ) {
      const oldest = this.tiles.keys().next().value;
      if (oldest === undefined) return;
      this.release(oldest);
    }
    const rgba = new Uint8Array(byteLength);
    for (let row = 0; row < height; row++) {
      const srcOffset = ((y + row) * surface.width + x) * 4;
      rgba.set(
        surface.data.subarray(srcOffset, srcOffset + width * 4),
        row * width * 4,
      );
    }
    this.tiles.set(key, { width, height, rgba });
    this.pixels += area;
    this.keys += key.length;
  }

  private release(key: string): void {
    const tile = this.tiles.get(key);
    if (!tile) return;
    this.pixels -= tile.width * tile.height;
    this.keys -= key.length;
    this.tiles.delete(key);
  }

  clear(): void {
    for (const key of this.tiles.keys()) this.release(key);
  }
}

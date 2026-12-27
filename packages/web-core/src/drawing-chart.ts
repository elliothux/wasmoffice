import {
  tryCreateCanvas2D,
  type Canvas2D,
  type CanvasBacking,
} from "./canvas-context.js";
import type { DrawRect } from "@wasmoffice/wasm/abi/drawing";
import type { SceneReplay } from "@wasmoffice/wasm/abi/flat-scene";

const pixelLimit = 2_097_152;
const keyLimit = 1_048_576;

function deviceBox(rect: DrawRect, matrix: DOMMatrix): DrawRect {
  return {
    x: rect.x * matrix.a + matrix.e,
    y: rect.y * matrix.d + matrix.f,
    width: rect.width * matrix.a,
    height: rect.height * matrix.d,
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

function hasOpaqueBase(
  body: SceneReplay,
  matrix: DOMMatrix,
  box: DrawRect,
): boolean {
  body.rewind();
  let opaque = false;
  for (let command = body.next(); command; command = body.next()) {
    if (
      command.op === "image" ||
      command.op === "layer" ||
      command.op === "mask" ||
      command.op === "tile" ||
      command.op === "chartTile"
    )
      return false;
    if (
      opaque ||
      command.op === "integerScreenGlyphs" ||
      (command.op === "clipRect" &&
        contains(deviceBox(command.rect, matrix), box))
    )
      continue;
    if (
      command.op !== "fillRect" ||
      !/^[0-9a-f]{6}$/i.test(command.rect.color) ||
      !contains(deviceBox(command.rect, matrix), box)
    )
      return false;
    opaque = true;
  }
  return opaque;
}

export class ChartBitmaps {
  private readonly tiles = new Map<string, CanvasBacking>();
  private pixels = 0;
  private keys = 0;

  paint(
    context: Canvas2D,
    root: DOMMatrix,
    mode: string,
    page: DrawRect,
    pane: DrawRect,
    chart: DrawRect,
    body: SceneReplay,
    identity: string,
    draw: () => void,
    damage?: DrawRect,
  ): void {
    const matrix = context.getTransform();
    if (
      root.b !== 0 ||
      root.c !== 0 ||
      root.a <= 0 ||
      root.d <= 0 ||
      matrix.b !== 0 ||
      matrix.c !== 0 ||
      matrix.a <= 0 ||
      matrix.d <= 0 ||
      context.filter !== "none" ||
      context.shadowColor !== "rgba(0, 0, 0, 0)" ||
      ("getContextAttributes" in context &&
        context.getContextAttributes().colorSpace !== "srgb")
    )
      return draw();
    const box = deviceBox(chart, root);
    const { x, y, width, height } = box;
    if (
      ![x, y, width, height].every(Number.isSafeInteger) ||
      width <= 0 ||
      height <= 0 ||
      width * height > pixelLimit ||
      !contains(
        {
          x: 0,
          y: 0,
          width: context.canvas.width,
          height: context.canvas.height,
        },
        box,
      ) ||
      !contains(deviceBox(page, root), box) ||
      !contains(deviceBox(pane, root), box) ||
      (damage && !contains(damage, box))
    )
      return draw();
    const key = [
      mode,
      matrix.a,
      matrix.d,
      matrix.e - x,
      matrix.f - y,
      width,
      height,
      identity,
    ].join(":");
    if (key.length > keyLimit) return draw();
    const bitmap = this.tiles.get(key);
    if (bitmap) {
      context.save();
      try {
        context.resetTransform();
        context.globalAlpha = 1;
        context.globalCompositeOperation = "source-over";
        context.imageSmoothingEnabled = false;
        context.drawImage(bitmap, x, y);
      } finally {
        context.restore();
      }
      return;
    }
    const opaque = hasOpaqueBase(body, matrix, box);
    draw();
    if (opaque) this.capture(context, key, box);
  }

  private capture(
    source: Canvas2D,
    key: string,
    { x, y, width, height }: DrawRect,
  ): void {
    const area = width * height;
    while (
      this.pixels + area > pixelLimit ||
      this.keys + key.length > keyLimit
    ) {
      const oldest = this.tiles.keys().next().value;
      if (oldest === undefined) return;
      this.release(oldest);
    }
    const doc =
      "ownerDocument" in source.canvas
        ? source.canvas.ownerDocument
        : undefined;
    const created = tryCreateCanvas2D(1, 1, undefined, { doc });
    if (!created) return;
    const { canvas: bitmap, context: target } = created;
    bitmap.width = width;
    bitmap.height = height;
    const active = bitmap.getContext("2d") ?? target;
    active.imageSmoothingEnabled = false;
    try {
      active.drawImage(source.canvas, x, y, width, height, 0, 0, width, height);
    } catch {
      bitmap.width = bitmap.height = 0;
      return;
    }
    this.tiles.set(key, bitmap);
    this.pixels += area;
    this.keys += key.length;
  }

  private release(key: string): void {
    const bitmap = this.tiles.get(key)!;
    this.pixels -= bitmap.width * bitmap.height;
    this.keys -= key.length;
    bitmap.width = bitmap.height = 0;
    this.tiles.delete(key);
  }

  clear(): void {
    for (const key of this.tiles.keys()) this.release(key);
  }
}

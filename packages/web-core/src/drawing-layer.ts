import type { Canvas2D } from "./canvas-context.js";
import type { DrawCommand, DrawingRegion } from "@wasmoffice/wasm/abi/drawing";

export type MaskOptions = Pick<
  Extract<DrawCommand, { op: "mask" }>,
  "luminosity" | "backdrop" | "transfer"
>;

export function drawingBackingClip(
  canvas: Canvas2D["canvas"],
  region: DrawingRegion,
  matrix: DOMMatrix,
) {
  const { a, b, c, d, e, f } = matrix;
  if (
    region.backingClip &&
    b === 0 &&
    c === 0 &&
    e === 0 &&
    f === 0 &&
    a > 0 &&
    d > 0 &&
    canvas.width === Math.ceil(region.width * a) &&
    canvas.height === Math.ceil(region.height * d)
  )
    return { x: 0, y: 0, width: canvas.width / a, height: canvas.height / d };
}

export function applyMaskTransfer(
  context: Canvas2D,
  { luminosity, backdrop, transfer }: MaskOptions,
): void {
  const { width, height } = context.canvas;
  const pixels = context.getImageData(0, 0, width, height);
  const data = pixels.data;
  const rgb = Number.parseInt(backdrop || "0", 16);
  const background =
    0.3 * (rgb >> 16) + 0.59 * ((rgb >> 8) & 255) + 0.11 * (rgb & 255);
  for (let at = 0; at < data.length; at += 4) {
    const alpha = data[at + 3]!;
    const gray = luminosity
      ? 0.3 * data[at]! + 0.59 * data[at + 1]! + 0.11 * data[at + 2]!
      : 255;
    const value = Math.round((alpha * gray + (255 - alpha) * background) / 255);
    data[at + 3] = transfer ? transfer.charCodeAt(value) : value;
  }
  context.putImageData(pixels, 0, 0);
}

export function compositeLayer(
  context: Canvas2D,
  layer: OffscreenCanvas | HTMLCanvasElement,
  opacity: number,
  operation: GlobalCompositeOperation,
): void {
  context.save();
  try {
    context.resetTransform();
    context.globalAlpha = opacity;
    context.globalCompositeOperation = operation;
    context.drawImage(layer, 0, 0);
  } finally {
    context.restore();
  }
}

import type { Canvas2D } from "./canvas-context.js";
import type { DrawingRegion } from "@open-document/wasm/abi/drawing";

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

export function useMaskLuminosity(context: Canvas2D): void {
  const { width, height } = context.canvas;
  const pixels = context.getImageData(0, 0, width, height);
  const data = pixels.data;
  for (let at = 0; at < data.length; at += 4) {
    const gray = 0.3 * data[at]! + 0.59 * data[at + 1]! + 0.11 * data[at + 2]!;
    data[at + 3] = Math.round((data[at + 3]! * gray) / 255);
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

import type { PointerPoint } from "./pointer-selection.js";

export interface GestureOutline {
  points: readonly PointerPoint[];
  handles?: readonly PointerPoint[];
  highlight?: PointerPoint;
}

/** Paint transient geometry independently of the committed canvas and selection. */
export class GestureOverlay {
  private readonly canvas: HTMLCanvasElement;
  private readonly context: CanvasRenderingContext2D;

  constructor(
    private readonly source: HTMLCanvasElement,
    predicted = false,
  ) {
    this.canvas = source.ownerDocument.createElement("canvas");
    if (!predicted) this.canvas.dataset.wasmofficeGestureOverlay = "";
    this.canvas.setAttribute("aria-hidden", "true");
    Object.assign(this.canvas.style, {
      position: "absolute",
      pointerEvents: "none",
      zIndex: "2",
    });
    const context = this.canvas.getContext("2d");
    if (!context) throw new Error("Canvas 2D context is unavailable");
    this.context = context;
  }

  paint(outline: GestureOutline | undefined, scale: number): void {
    if (!outline) {
      this.canvas.remove();
      return;
    }
    const context = this.prepare(scale);
    if (!context) return;
    context.lineWidth = 1.25 / scale;
    context.strokeStyle = "#2563eb";
    context.fillStyle = "rgba(37, 99, 235, 0.08)";
    const first = outline.points[0];
    if (first) {
      context.beginPath();
      context.moveTo(first.x, first.y);
      for (const point of outline.points.slice(1))
        context.lineTo(point.x, point.y);
      if (outline.points.length > 2) {
        context.closePath();
        context.fill();
      }
      context.stroke();
    }
    context.fillStyle = "#ffffff";
    const radius = 3 / scale;
    for (const { x, y } of outline.handles ?? []) {
      context.fillRect(x - radius, y - radius, 2 * radius, 2 * radius);
      context.strokeRect(x - radius, y - radius, 2 * radius, 2 * radius);
    }
    if (outline.highlight) {
      context.beginPath();
      context.fillStyle = "#fbbf24";
      context.arc(
        outline.highlight.x,
        outline.highlight.y,
        1.5 * radius,
        0,
        2 * Math.PI,
      );
      context.fill();
      context.stroke();
    }
  }

  prepare(scale: number, clear = true): CanvasRenderingContext2D | undefined {
    const { canvas, context, source } = this;
    if (!source.parentElement) return;
    const width = source.style.width.endsWith("px")
      ? parseFloat(source.style.width)
      : source.clientWidth;
    const height = source.style.height.endsWith("px")
      ? parseFloat(source.style.height)
      : source.clientHeight;
    if (width <= 0 || height <= 0 || scale <= 0) return;
    Object.assign(canvas.style, {
      left: `${source.offsetLeft}px`,
      top: `${source.offsetTop}px`,
      width: `${width}px`,
      height: `${height}px`,
    });
    if (canvas.width !== source.width) canvas.width = source.width;
    if (canvas.height !== source.height) canvas.height = source.height;
    if (canvas.parentElement !== source.parentElement)
      source.parentElement.append(canvas);
    context.resetTransform();
    if (clear) context.clearRect(0, 0, canvas.width, canvas.height);
    const ratio = source.width / width;
    context.scale(scale * ratio, scale * ratio);
    return context;
  }
}

export function rectangleOutline(
  x: number,
  y: number,
  width: number,
  height: number,
): GestureOutline {
  const points = [
    { x, y },
    { x: x + width, y },
    { x: x + width, y: y + height },
    { x, y: y + height },
  ];
  const handles = points.concat(
    { x: x + width / 2, y },
    { x: x + width, y: y + height / 2 },
    { x: x + width / 2, y: y + height },
    { x, y: y + height / 2 },
  );
  return { points, handles };
}

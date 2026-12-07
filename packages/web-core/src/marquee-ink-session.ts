import { PointerTransformSession } from "./interaction-session.js";
import type { PointerPoint } from "./pointer-selection.js";
import { GestureOverlay } from "./gesture-overlay.js";

/** Collect real samples for commit and keep predicted samples in the preview only. */
export class MarqueeAndInkSession {
  private readonly real: PointerPoint[] = [];
  private readonly frame: PointerTransformSession<readonly PointerPoint[]>;

  constructor(
    private readonly maximum: number,
    paint: (
      points: readonly PointerPoint[],
      predicted: readonly PointerPoint[],
    ) => void,
  ) {
    this.frame = new PointerTransformSession((predicted) =>
      paint(this.real, predicted),
    );
  }

  append(
    event: PointerEvent,
    point: (event: PointerEvent) => PointerPoint | undefined,
    predict = true,
  ): boolean {
    const batch = event.getCoalescedEvents?.() ?? [];
    for (const sample of batch.length ? batch : [event]) {
      const next = point(sample);
      const last = this.real.at(-1);
      if (!next || (last?.x === next.x && last.y === next.y)) continue;
      if (this.real.length >= this.maximum) return false;
      this.real.push(next);
    }
    if (predict)
      this.frame.update(
        (event.getPredictedEvents?.() ?? []).flatMap(
          (sample) => point(sample) ?? [],
        ),
      );
    return true;
  }

  finish(): PointerPoint[] {
    this.frame.finish();
    return this.real.splice(0);
  }
}

/** Retain real segments and replace the predicted tail independently. */
export class InkStrokeOverlay {
  private readonly confirmed: GestureOverlay;
  private readonly predicted: GestureOverlay;
  private painted = 0;
  private size = "";

  constructor(private readonly source: HTMLCanvasElement) {
    this.confirmed = new GestureOverlay(source);
    this.predicted = new GestureOverlay(source, true);
  }

  paint(
    points: readonly PointerPoint[],
    predicted: readonly PointerPoint[],
    scale: number,
    color: string,
    width: number,
    alpha = 1,
  ): void {
    const last = points.at(-1);
    if (!last) return;
    const { width: pixels, height, style } = this.source;
    const size = `${pixels}:${height}:${style.width}:${scale}`;
    const reset = this.size !== size;
    this.size = size;
    if (reset) this.painted = 0;
    const context = this.confirmed.prepare(scale, reset);
    if (!context) return;
    const opacity = String(alpha);
    context.canvas.style.opacity = opacity;
    if (this.painted < points.length) {
      const start = Math.max(0, this.painted - 1);
      strokeInkPreview(context, points.slice(start), color, width);
      this.painted = points.length;
    }
    if (!predicted.length) {
      this.predicted.paint(undefined, scale);
      return;
    }
    const tail = this.predicted.prepare(scale);
    if (tail) {
      tail.canvas.style.opacity = opacity;
      strokeInkPreview(tail, [last, ...predicted], color, width);
    }
  }

  clear(): void {
    this.confirmed.paint(undefined, 1);
    this.predicted.paint(undefined, 1);
    this.painted = 0;
    this.size = "";
  }
}

function strokeInkPreview(
  context: CanvasRenderingContext2D,
  points: readonly PointerPoint[],
  color: string,
  width: number,
): void {
  const first = points[0];
  if (!first) return;
  context.save();
  context.strokeStyle = color;
  context.lineWidth = width;
  context.lineCap = context.lineJoin = "round";
  context.beginPath();
  context.moveTo(first.x, first.y);
  for (const point of points.slice(1)) context.lineTo(point.x, point.y);
  if (points.length === 1) context.lineTo(first.x + 0.01, first.y);
  context.stroke();
  context.restore();
}

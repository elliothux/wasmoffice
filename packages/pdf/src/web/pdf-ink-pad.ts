import {
  InkStrokeOverlay,
  MarqueeAndInkSession,
} from "@open-document/web-core/marquee-ink-session";
import type { PointerPoint } from "@open-document/web-core/pointer-selection";
import type { PdfInputLimits, PdfPlacement } from "../core/pdf.js";
import { parsePdfInk } from "./pdf-property-draft.js";

interface InkPadState {
  disabled: boolean;
  strokes: string;
  placement: PdfPlacement;
}

export class PdfInkPad {
  private readonly events = new AbortController();
  private state: InkPadState | undefined;
  private readonly overlay: InkStrokeOverlay;
  private active:
    | {
        id: number;
        strokes: number[][];
        placement: PdfPlacement;
        samples: MarqueeAndInkSession;
      }
    | undefined;

  constructor(
    private readonly canvas: HTMLCanvasElement,
    private readonly limits: Pick<
      PdfInputLimits,
      "inkCoordinates" | "inkStrokeCount"
    >,
    private readonly change: (strokes: string) => void,
    private readonly dragging: (value: boolean) => void,
    private readonly validation?: (message: string) => void,
  ) {
    this.overlay = new InkStrokeOverlay(canvas);
    const signal = this.events.signal;
    canvas.addEventListener("pointerdown", this.start, { signal });
    canvas.addEventListener("pointermove", this.move, { signal });
    canvas.addEventListener("pointerup", this.end, { signal });
    for (const event of [
      "pointercancel",
      "lostpointercapture",
      "blur",
    ] as const)
      canvas.addEventListener(event, this.cancel, { signal });
    canvas.addEventListener(
      "keydown",
      (event) => {
        if (event.key !== "Escape" || !this.active) return;
        event.preventDefault();
        event.stopPropagation();
        this.cancel();
      },
      { signal },
    );
  }

  sync(state: InkPadState): void {
    const previous = this.state;
    this.state = state;
    if (state.disabled) this.cancel();
    if (
      previous?.strokes === state.strokes &&
      Object.keys(state.placement).every(
        (key) =>
          previous.placement[key as keyof PdfPlacement] ===
          state.placement[key as keyof PdfPlacement],
      )
    )
      return;
    this.validate("");
    if (!this.active) this.paint();
  }

  dispose(): void {
    this.events.abort();
    this.cancel();
  }

  private readonly start = (event: PointerEvent): void => {
    const state = this.state;
    if (
      !state ||
      state.disabled ||
      event.button !== 0 ||
      !event.isPrimary ||
      this.active
    )
      return;
    let strokes: number[][];
    try {
      strokes = parsePdfInk(state.strokes, this.limits, true);
    } catch (error) {
      this.invalid(error instanceof Error ? error.message : String(error));
      return;
    }
    const capacity = Math.floor(
      (this.limits.inkCoordinates -
        strokes.reduce((count, path) => count + path.length, 0)) /
        2,
    );
    if (capacity < 2 || strokes.length >= this.limits.inkStrokeCount) {
      this.invalid("Ink exceeds the stroke budget");
      return;
    }
    this.active = {
      id: event.pointerId,
      strokes,
      placement: state.placement,
      samples: new MarqueeAndInkSession(capacity, (points, predicted) => {
        const scale = this.canvas.clientWidth / this.canvas.width;
        this.overlay.paint(points, predicted, scale, "#111827", 2);
      }),
    };
    this.canvas.focus({ preventScroll: true });
    this.canvas.setPointerCapture(event.pointerId);
    this.dragging(true);
    this.move(event);
  };

  private readonly move = (event: PointerEvent): void => {
    const active = this.active;
    if (!active || active.id !== event.pointerId) return;
    event.preventDefault();
    if (!active.samples.append(event, this.point)) {
      this.cancel();
      this.invalid("Ink exceeds the stroke budget");
    }
  };

  private readonly end = (event: PointerEvent): void => {
    const active = this.active;
    if (!active || active.id !== event.pointerId) return;
    event.preventDefault();
    const accepted = active.samples.append(event, this.point, false);
    const points = active.samples.finish();
    this.release();
    if (!accepted) this.invalid("Ink exceeds the stroke budget");
    if (!accepted || !points.length) return;
    if (points.length === 1) points.push(points[0]!);
    const p = active.placement;
    const path = points.flatMap(({ x, y }) => [
      p.x + (x / this.canvas.width) * p.width,
      p.y + (y / this.canvas.height) * p.height,
    ]);
    this.change(
      [...active.strokes, path].map((path) => path.join(", ")).join("\n"),
    );
  };

  private readonly point = (event: PointerEvent): PointerPoint | undefined => {
    const p = this.active?.placement;
    const bounds = this.canvas.getBoundingClientRect();
    if (!p || !bounds.width || !bounds.height || p.width <= 0 || p.height <= 0)
      return;
    return {
      x:
        Math.max(0, Math.min(1, (event.clientX - bounds.left) / bounds.width)) *
        this.canvas.width,
      y:
        Math.max(0, Math.min(1, (event.clientY - bounds.top) / bounds.height)) *
        this.canvas.height,
    };
  };

  private paint(): void {
    const state = this.state;
    const { canvas } = this;
    const context = canvas.getContext("2d");
    if (!state || !context) return;
    context.fillStyle = "#fff";
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.strokeStyle = "#64748b";
    context.strokeRect(0.5, 0.5, canvas.width - 1, canvas.height - 1);
    const p = state.placement;
    if (p.width <= 0 || p.height <= 0) return;
    const x = (value: number) => ((value - p.x) * canvas.width) / p.width;
    const y = (value: number) => ((value - p.y) * canvas.height) / p.height;
    let strokes: number[][];
    try {
      strokes =
        this.active?.strokes ?? parsePdfInk(state.strokes, this.limits, true);
    } catch {
      return;
    }
    context.strokeStyle = "#111827";
    context.lineWidth = 2;
    context.lineCap = context.lineJoin = "round";
    for (const stroke of strokes) {
      context.beginPath();
      context.moveTo(x(stroke[0]!), y(stroke[1]!));
      for (let index = 2; index < stroke.length; index += 2)
        context.lineTo(x(stroke[index]!), y(stroke[index + 1]!));
      context.stroke();
    }
  }

  private invalid(message: string): void {
    this.validate(message);
  }

  private validate(message: string): void {
    if (message) {
      this.canvas.setAttribute("aria-invalid", "true");
      this.canvas.title = message;
    } else {
      this.canvas.removeAttribute("aria-invalid");
      this.canvas.removeAttribute("title");
    }
    this.validation?.(message);
  }

  private readonly cancel = (): void => {
    if (!this.active) return;
    this.active.samples.finish();
    this.release();
    this.paint();
  };

  private release(): void {
    const active = this.active;
    this.active = undefined;
    this.overlay.clear();
    if (active && this.canvas.hasPointerCapture(active.id))
      this.canvas.releasePointerCapture(active.id);
    this.dragging(false);
  }
}

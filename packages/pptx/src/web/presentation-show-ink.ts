import { pptxShowInkStrokePoints } from "@wasmoffice/wasm/engine-source";
import {
  MarqueeAndInkSession,
  InkStrokeOverlay,
} from "@wasmoffice/web-core/marquee-ink-session";
import type { PptxShowInkChange, PptxShowState } from "../core/pptx.js";

export interface PresentationInkLabels {
  pen: string;
  penColor: string;
  clearInk: string;
}
interface InkFrame {
  id: number;
  slide: string;
  width: number;
  height: number;
}
interface InkGesture {
  pointer: number;
  frame: InkFrame;
  color: string;
}

/** Previews pointer samples locally and sends the stroke on release. */
export class PresentationShowInk {
  private gesture: InkGesture | undefined;
  private readonly samples: MarqueeAndInkSession;
  private readonly overlay: InkStrokeOverlay;
  private pending: Promise<void> | undefined;
  private suppressClick = false;
  private readonly clear: HTMLButtonElement;
  enabled = false;
  constructor(
    private readonly canvas: HTMLCanvasElement,
    private readonly pen: HTMLButtonElement,
    controls: HTMLElement,
    dialog: HTMLElement,
    signal: AbortSignal,
    labels: PresentationInkLabels,
    private readonly frame: () => InkFrame | undefined,
    private readonly send: (
      change: PptxShowInkChange,
      layoutId?: number,
    ) => Promise<void>,
    private readonly report: (error: unknown) => void,
    private readonly mirror: (preview?: {
      points: readonly { x: number; y: number }[];
      width: number;
      color: string;
    }) => void,
  ) {
    this.overlay = new InkStrokeOverlay(canvas);
    this.samples = new MarqueeAndInkSession(
      pptxShowInkStrokePoints,
      (points, predicted) => {
        const gesture = this.gesture;
        if (!gesture) return;
        this.overlay.paint(
          points,
          predicted,
          canvas.clientWidth / gesture.frame.width,
          `#${gesture.color}`,
          2.25,
        );
        this.mirror({
          points,
          width: gesture.frame.width,
          color: `#${gesture.color}`,
        });
      },
    );
    const document = controls.ownerDocument;
    const clear = document.createElement("button"),
      color = document.createElement("input"),
      colorLabel = document.createElement("label");
    this.clear = clear;
    clear.type = "button";
    pen.setAttribute("aria-pressed", "false");
    clear.textContent = labels.clearInk;
    clear.disabled = true;
    color.type = "color";
    color.value = "#ff0000";
    colorLabel.append(labels.penColor, color);
    controls.append(colorLabel, clear);
    const options = { signal };
    pen.addEventListener(
      "click",
      () => {
        this.enable(!this.enabled);
        if (!this.enabled) this.reset();
      },
      options,
    );
    clear.addEventListener(
      "click",
      () => {
        this.reset();
        void (this.pending ?? Promise.resolve())
          .then(() => this.send({ action: "clear" }))
          .catch(report);
      },
      options,
    );
    dialog.addEventListener(
      "keydown",
      (event) => {
        if (event.defaultPrevented || event.key !== "Escape" || !this.enabled)
          return;
        event.preventDefault();
        this.suppressClick = true;
        event.stopImmediatePropagation();
        this.enable(false);
        this.reset();
      },
      { signal, capture: true },
    );
    canvas.addEventListener(
      "pointerdown",
      (event) => {
        if (
          !this.enabled ||
          event.button !== 0 ||
          !event.isPrimary ||
          this.gesture ||
          this.pending
        )
          return;
        const frame = this.frame();
        if (!frame) return;
        event.preventDefault();
        this.gesture = {
          pointer: event.pointerId,
          frame,
          color: color.value.slice(1),
        };
        canvas.setPointerCapture(event.pointerId);
        this.sample(event);
      },
      options,
    );
    canvas.addEventListener(
      "pointermove",
      (event) => this.sample(event),
      options,
    );
    canvas.addEventListener(
      "pointerup",
      (event) => {
        if (this.gesture?.pointer !== event.pointerId) return;
        this.sample(event);
        this.commit();
      },
      options,
    );
    for (const type of ["pointercancel", "lostpointercapture"])
      canvas.addEventListener(
        type,
        (event) => {
          if (
            event instanceof PointerEvent &&
            this.gesture?.pointer === event.pointerId
          )
            this.reset();
        },
        options,
      );
    signal.addEventListener("abort", () => this.reset(), { once: true });
  }
  private enable(value: boolean): void {
    this.enabled = value;
    this.pen.setAttribute("aria-pressed", String(value));
    this.canvas.style.cursor = value ? "crosshair" : "";
    this.canvas.style.touchAction = value ? "none" : "";
  }
  disable(): void {
    if (!this.enabled) return;
    this.enable(false);
    this.reset();
  }
  update(state: PptxShowState): void {
    this.clear.disabled = state.ink.points === 0;
    if (this.gesture && this.gesture.frame.slide !== state.slide) this.reset();
  }
  consumeClick(): boolean {
    const suppress = this.enabled || this.suppressClick;
    this.suppressClick = false;
    return suppress;
  }
  reset(): void {
    const gesture = this.gesture;
    this.gesture = undefined;
    this.samples.finish();
    this.overlay.clear();
    this.mirror();
    if (gesture && this.canvas.hasPointerCapture(gesture.pointer))
      this.canvas.releasePointerCapture(gesture.pointer);
  }
  async settle(): Promise<void> {
    this.reset();
    await this.pending;
  }
  private sample(event: PointerEvent): void {
    const gesture = this.gesture;
    if (!gesture || gesture.pointer !== event.pointerId) return;
    const rect = this.canvas.getBoundingClientRect();
    if (!rect.width || !rect.height) return;
    const accepted = this.samples.append(event, (point) => ({
      x: Math.min(
        gesture.frame.width,
        Math.max(
          0,
          ((point.clientX - rect.left) * gesture.frame.width) / rect.width,
        ),
      ),
      y: Math.min(
        gesture.frame.height,
        Math.max(
          0,
          ((point.clientY - rect.top) * gesture.frame.height) / rect.height,
        ),
      ),
    }));
    if (!accepted) {
      this.reset();
      this.report(new Error("Ink pointer buffer exceeds budget"));
    }
  }
  private commit(): void {
    const gesture = this.gesture;
    const frame = this.frame();
    const points = this.samples.finish();
    this.reset();
    if (
      !gesture ||
      !frame ||
      frame.slide !== gesture.frame.slide ||
      !points.length
    )
      return;
    this.pending = this.send(
      { action: "add", color: gesture.color, width: 2.25, points },
      frame.id,
    )
      .catch(this.report)
      .finally(() => {
        this.pending = undefined;
      });
  }
}

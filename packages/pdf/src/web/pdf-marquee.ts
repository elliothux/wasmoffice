import type { PdfLayout, PdfQuery, PdfRedactionRegion } from "../core/pdf.js";
import type { PdfCanvas } from "./pdf-canvas.js";
import type { PdfReading } from "./pdf-reading.js";
import { PointerTransformSession } from "@wasmoffice/web-core/interaction-session";

export type PdfMarqueeMode = "note" | "Square" | "Circle" | "redaction";

export interface PdfMarqueeRect {
  page: string;
  x: number;
  y: number;
  width: number;
  height: number;
}

interface PdfMarqueeTarget {
  page: string;
  canvas: HTMLCanvasElement;
  host: HTMLElement;
  scale: number;
  width: number;
  height: number;
}

interface PdfMarqueeGesture {
  pointer: number;
  target: PdfMarqueeTarget;
  startX: number;
  startY: number;
  currentX: number;
  currentY: number;
}

export interface PdfMarqueeOptions {
  viewport(): HTMLElement;
  state(): PdfQuery;
  reading(): PdfReading | undefined;
  single(): {
    layout: PdfLayout | undefined;
    surface: PdfCanvas;
    scale: number;
  };
  onComplete(mode: PdfMarqueeMode, rect: PdfMarqueeRect): void;
  onChange(): void;
}

function clamp(value: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, value));
}

function roundPt(value: number): number {
  return Math.round(value * 100) / 100;
}

/** Canvas drag-to-select rectangle for annotations and redactions across single/continuous/double modes. */
export class PdfMarquee {
  private currentMode: PdfMarqueeMode | null = null;
  private gesture: PdfMarqueeGesture | undefined;
  private readonly preview = new PointerTransformSession<PdfMarqueeGesture>(
    () => this.renderBox(),
  );
  private readonly box = document.createElement("div");
  private readonly events = new AbortController();
  private locale: "zh-CN" | "en-US" = "en-US";
  private readonly redactionListeners = new Set<
    (region: PdfRedactionRegion) => void
  >();
  private readonly pendingRedactions: PdfRedactionRegion[] = [];

  constructor(private readonly options: PdfMarqueeOptions) {
    this.box.className = "wasmoffice-pdf-marquee-box";
    this.box.setAttribute("aria-hidden", "true");
    Object.assign(this.box.style, {
      position: "absolute",
      boxSizing: "border-box",
      pointerEvents: "none",
      zIndex: "4",
    });
    const viewport = options.viewport();
    const signal = this.events.signal;
    viewport.addEventListener(
      "pointerdown",
      (event) => this.onPointerDown(event),
      { capture: true, signal },
    );
    viewport.addEventListener(
      "pointermove",
      (event) => this.onPointerMove(event),
      { capture: true, signal },
    );
    viewport.addEventListener("pointerup", (event) => this.onPointerUp(event), {
      capture: true,
      signal,
    });
    for (const type of ["pointercancel", "lostpointercapture"] as const) {
      viewport.addEventListener(
        type,
        (event) => {
          if (this.gesture && event.pointerId === this.gesture.pointer)
            this.cancel();
        },
        { capture: true, signal },
      );
    }
    window.addEventListener(
      "keydown",
      (event) => {
        if (
          event.key === "Escape" &&
          !event.isComposing &&
          this.currentMode !== null
        ) {
          event.preventDefault();
          event.stopPropagation();
          this.cancel();
        }
      },
      { capture: true, signal },
    );
    window.addEventListener(
      "blur",
      () => {
        if (this.gesture) this.cancel();
      },
      { signal },
    );
  }

  get mode(): PdfMarqueeMode | null {
    return this.currentMode;
  }

  get active(): boolean {
    return this.currentMode !== null;
  }

  get dragging(): boolean {
    return this.gesture !== undefined;
  }

  setLocale(locale: "zh-CN" | "en-US"): void {
    this.locale = locale;
    this.syncViewportAttributes();
  }

  onRedactionRegion(
    listener: (region: PdfRedactionRegion) => void,
  ): () => void {
    this.redactionListeners.add(listener);
    return () => {
      this.redactionListeners.delete(listener);
    };
  }

  emitRedactionRegion(region: PdfRedactionRegion): void {
    this.pendingRedactions.push(region);
    for (const listener of this.redactionListeners) listener(region);
  }

  consumeRedactionRegions(): PdfRedactionRegion[] {
    return this.pendingRedactions.splice(0);
  }

  begin(mode: PdfMarqueeMode): void {
    this.releaseGesture();
    this.currentMode = this.currentMode === mode ? null : mode;
    this.syncViewportAttributes();
    this.options.onChange();
  }

  cancel(): void {
    if (this.currentMode === null && !this.gesture) return;
    this.releaseGesture();
    this.currentMode = null;
    this.syncViewportAttributes();
    this.options.onChange();
  }

  dispose(): void {
    this.cancel();
    this.pendingRedactions.length = 0;
    this.redactionListeners.clear();
    this.events.abort();
    this.box.remove();
  }

  private syncViewportAttributes(): void {
    const viewport = this.options.viewport();
    if (this.currentMode) {
      viewport.dataset.pdfMarqueeMode = this.currentMode;
      viewport.style.cursor = "crosshair";
      viewport.title =
        this.locale === "zh-CN"
          ? "在页面上拖拽框选区域，按 Esc 取消"
          : "Drag on a page to select a region; press Escape to cancel";
    } else {
      delete viewport.dataset.pdfMarqueeMode;
      viewport.style.cursor = "";
      viewport.title = "";
    }
  }

  private resolveTarget(
    clientX: number,
    clientY: number,
  ): PdfMarqueeTarget | undefined {
    const state = this.options.state();
    const reading = this.options.reading();
    if (reading) {
      const page = reading.at(clientX, clientY);
      if (!page) return undefined;
      const info = state.pages.find((item) => item.id === page.layout.page);
      if (!info) return undefined;
      return {
        page: page.layout.page,
        canvas: page.surface.canvas,
        host: page.host,
        scale: page.scale,
        width: page.layout.regions[0]?.width ?? info.width,
        height: page.layout.regions[0]?.height ?? info.height,
      };
    }
    const single = this.options.single();
    if (!single.layout) return undefined;
    const canvas = single.surface.canvas;
    const bounds = canvas.getBoundingClientRect();
    if (
      clientX < bounds.left ||
      clientX > bounds.right ||
      clientY < bounds.top ||
      clientY > bounds.bottom
    )
      return undefined;
    const info = state.pages.find((item) => item.id === single.layout?.page);
    const host =
      canvas.offsetParent instanceof HTMLElement
        ? canvas.offsetParent
        : canvas.parentElement;
    if (!host || !info) return undefined;
    return {
      page: single.layout.page,
      canvas,
      host,
      scale: single.scale,
      width: single.layout.regions[0]?.width ?? info.width,
      height: single.layout.regions[0]?.height ?? info.height,
    };
  }

  private pageCoords(
    target: PdfMarqueeTarget,
    clientX: number,
    clientY: number,
  ): { x: number; y: number } {
    const bounds = target.canvas.getBoundingClientRect();
    return {
      x: clamp((clientX - bounds.left) / target.scale, 0, target.width),
      y: clamp((clientY - bounds.top) / target.scale, 0, target.height),
    };
  }

  private onPointerDown(event: PointerEvent): void {
    if (!this.currentMode || event.button !== 0 || event.isPrimary === false)
      return;
    const target = this.resolveTarget(event.clientX, event.clientY);
    if (!target) return;
    event.preventDefault();
    event.stopPropagation();
    const point = this.pageCoords(target, event.clientX, event.clientY);
    this.gesture = {
      pointer: event.pointerId,
      target,
      startX: point.x,
      startY: point.y,
      currentX: point.x,
      currentY: point.y,
    };
    const viewport = this.options.viewport();
    viewport.focus({ preventScroll: true });
    viewport.setPointerCapture(event.pointerId);
    this.renderBox();
    this.options.onChange();
  }

  private onPointerMove(event: PointerEvent): void {
    const gesture = this.gesture;
    if (!gesture || event.pointerId !== gesture.pointer) return;
    event.preventDefault();
    event.stopPropagation();
    const point = this.pageCoords(gesture.target, event.clientX, event.clientY);
    gesture.currentX = point.x;
    gesture.currentY = point.y;
    this.preview.update(gesture);
  }

  private onPointerUp(event: PointerEvent): void {
    const gesture = this.gesture;
    const mode = this.currentMode;
    if (!gesture || !mode || event.pointerId !== gesture.pointer) return;
    event.preventDefault();
    event.stopPropagation();
    const point = this.pageCoords(gesture.target, event.clientX, event.clientY);
    gesture.currentX = point.x;
    gesture.currentY = point.y;
    const rect = this.computeRect(mode, gesture);
    this.releaseGesture();
    this.currentMode = null;
    this.syncViewportAttributes();
    this.options.onChange();
    this.options.onComplete(mode, rect);
  }

  private computeRect(
    mode: PdfMarqueeMode,
    gesture: PdfMarqueeGesture,
  ): PdfMarqueeRect {
    const { target, startX, startY, currentX, currentY } = gesture;
    const rawW = Math.abs(currentX - startX);
    const rawH = Math.abs(currentY - startY);
    const minX = Math.min(startX, currentX);
    const minY = Math.min(startY, currentY);
    if (mode === "note") {
      return {
        page: target.page,
        x: roundPt(clamp(minX, 0, Math.max(0, target.width - 1))),
        y: roundPt(clamp(minY, 0, Math.max(0, target.height - 1))),
        width: roundPt(Math.max(24, rawW)),
        height: roundPt(Math.max(24, rawH)),
      };
    }
    const defaultW = mode === "redaction" ? 120 : 100;
    const defaultH = mode === "redaction" ? 30 : 60;
    const width = rawW >= 4 ? rawW : Math.min(defaultW, target.width - minX);
    const height = rawH >= 4 ? rawH : Math.min(defaultH, target.height - minY);
    const x = clamp(minX, 0, Math.max(0, target.width - 4));
    const y = clamp(minY, 0, Math.max(0, target.height - 4));
    return {
      page: target.page,
      x: roundPt(x),
      y: roundPt(y),
      width: roundPt(clamp(width, 4, Math.max(4, target.width - x))),
      height: roundPt(clamp(height, 4, Math.max(4, target.height - y))),
    };
  }

  private renderBox(): void {
    const gesture = this.gesture;
    const mode = this.currentMode;
    if (!gesture || !mode || !gesture.target.canvas.isConnected) {
      this.box.remove();
      return;
    }
    const { target, startX, startY, currentX, currentY } = gesture;
    const x = Math.min(startX, currentX);
    const y = Math.min(startY, currentY);
    const width = Math.max(2, Math.abs(currentX - startX));
    const height = Math.max(2, Math.abs(currentY - startY));
    const redact = mode === "redaction";
    if (this.box.parentElement !== target.host) target.host.append(this.box);
    Object.assign(this.box.style, {
      left: `${target.canvas.offsetLeft + x * target.scale}px`,
      top: `${target.canvas.offsetTop + y * target.scale}px`,
      width: `${width * target.scale}px`,
      height: `${height * target.scale}px`,
      border: redact ? "2px dashed #dc2626" : "2px dashed #2563eb",
      background: redact ? "rgba(220,38,38,0.16)" : "rgba(37,99,235,0.14)",
    });
  }

  private releaseGesture(): void {
    this.preview.finish();
    const gesture = this.gesture;
    this.gesture = undefined;
    this.box.remove();
    const viewport = this.options.viewport();
    if (gesture && viewport.hasPointerCapture(gesture.pointer))
      viewport.releasePointerCapture(gesture.pointer);
  }
}

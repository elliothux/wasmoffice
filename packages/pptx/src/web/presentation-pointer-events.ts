import type { CommandQueue } from "@open-document/web-core/command-queue";
import { PointerTransformSession } from "@open-document/web-core/interaction-session";
import {
  bindViewportPinch,
  observeViewportSize,
} from "@open-document/web-core/viewport-zoom";
import type { PptxPoint } from "../core/pptx.js";
import type { PptxClient } from "./pptx.js";
import { PresentationTableHover } from "./presentation-table-hover.js";
import type { PresentationGestures } from "./presentation-pointer.js";

export interface PresentationPointerHost {
  viewport: HTMLElement;
  zoom: Parameters<typeof bindViewportPinch>[1];
  resize(): void;
  available(): boolean;
  finishTextInput(): boolean;
  point(event: MouseEvent): PptxPoint;
  fail(error: Error): void;
}

/** Coalesce preview motion; pointer release always sends its final point. */
export class PresentationPointer {
  private readonly tableHover: PresentationTableHover;
  private pointer: number | undefined;
  private deferredResize: (() => void) | undefined;
  private readonly transform = new PointerTransformSession<{
    point: PptxPoint;
    snap: boolean;
    shift: boolean;
    center: boolean;
  }>((move) => this.preview(move));
  private moving = false;
  constructor(
    private readonly canvas: HTMLCanvasElement,
    signal: AbortSignal,
    private readonly host: PresentationPointerHost,
    private readonly gestures: PresentationGestures,
    client: PptxClient,
    queue: CommandQueue,
  ) {
    this.tableHover = new PresentationTableHover(
      client,
      canvas,
      host.fail,
      queue,
    );
    const options = { signal };
    canvas.addEventListener(
      "pointerdown",
      (event) => {
        this.clearHover();
        if (event.button === 2) {
          // Keep the current text input focused for the selection's context menu.
          event.preventDefault();
          return;
        }
        if (event.button !== 0 || this.active) return;
        if (event.isPrimary) host.finishTextInput();
        if (!host.available()) return;
        event.preventDefault();
        this.pointer = event.pointerId;
        canvas.setPointerCapture(event.pointerId);
        const point = host.point(event),
          extend = event.shiftKey;
        this.run(
          this.gestures.press(point, false, extend).then(() => {
            if (this.active) {
              if (this.gestures.cursor)
                this.canvas.style.cursor = this.gestures.cursor;
              this.transform.requestPreview();
            }
          }),
        );
      },
      options,
    );
    canvas.addEventListener(
      "dblclick",
      (event) => {
        if (!host.available()) return;
        event.preventDefault();
        const point = host.point(event);
        this.run(this.gestures.press(point, true, event.shiftKey));
        this.run(
          this.gestures.release(
            point,
            true,
            event.shiftKey,
            centeredResize(event),
          ),
        );
      },
      options,
    );
    canvas.addEventListener(
      "pointermove",
      (event) => {
        if (!this.active) {
          this.updateHover(event);
          return;
        }
        if (
          event.pointerId !== this.pointer ||
          (event.pointerType === "mouse" && (event.buttons & 1) === 0)
        )
          return;
        this.transform.update({
          point: host.point(event),
          snap: !event.altKey,
          shift: event.shiftKey,
          center: centeredResize(event),
        });
      },
      options,
    );
    const updateModifiers = (event: KeyboardEvent) => {
      const move = this.transform.value;
      if (
        !move ||
        event.isComposing ||
        event.repeat ||
        !["Alt", "Shift", "Control"].includes(event.key)
      )
        return;
      const snap = !event.altKey,
        shift = event.shiftKey,
        center = centeredResize(event);
      if (move.snap === snap && move.shift === shift && move.center === center)
        return;
      this.transform.update({ point: move.point, snap, shift, center });
    };
    host.viewport.addEventListener("keydown", updateModifiers, options);
    host.viewport.addEventListener("keyup", updateModifiers, options);
    canvas.addEventListener("pointerleave", () => this.clearHover(), options);
    signal.addEventListener("abort", () => this.clearHover(), { once: true });
    for (const type of [
      "pointerup",
      "pointercancel",
      "lostpointercapture",
    ] as const)
      canvas.addEventListener(
        type,
        (event) => {
          if (event.pointerId !== this.pointer) return;
          if (
            type === "lostpointercapture" &&
            canvas.hasPointerCapture(event.pointerId)
          )
            return;
          if (type !== "pointerup") {
            const cancelled = this.cancel();
            if (cancelled) this.run(cancelled);
            return;
          }
          this.reset();
          this.run(
            this.gestures.release(
              host.point(event),
              !event.altKey,
              event.shiftKey,
              centeredResize(event),
            ),
          );
        },
        options,
      );
    canvas.ownerDocument.defaultView?.addEventListener(
      "blur",
      () => {
        const cancelled = this.cancel();
        if (cancelled) this.run(cancelled);
      },
      options,
    );
    bindViewportPinch(
      host.viewport,
      host.zoom,
      signal,
      host.fail,
      (event) => (event.pointerId === this.pointer ? this.cancel() : undefined),
      canvas,
    );
    const scheduleResize = observeViewportSize(host.viewport, signal, () => {
      // Keep gesture coordinates stable, then fit the latest viewport on release.
      if (this.active) this.deferredResize = scheduleResize;
      else host.resize();
    });
  }
  prepareContextMenu(
    event: MouseEvent,
    signal: AbortSignal,
  ): Promise<void> | undefined {
    if (
      event.target !== this.canvas ||
      event.button !== 2 ||
      this.active ||
      this.moving
    )
      return;
    const finishingText = this.host.finishTextInput();
    if (!this.host.available()) return;
    return this.gestures.prepareContextMenu(
      this.host.point(event),
      signal,
      finishingText,
    );
  }
  get active(): boolean {
    return this.pointer !== undefined;
  }
  private run(operation: Promise<void>): void {
    void operation.catch((error) =>
      this.host.fail(error instanceof Error ? error : new Error(String(error))),
    );
  }
  private updateHover(event: PointerEvent): void {
    if (
      event.pointerType !== "mouse" ||
      event.buttons !== 0 ||
      this.moving ||
      !this.host.available()
    )
      return this.clearHover();
    this.gestures.updateHover(
      this.canvas,
      this.tableHover,
      this.host.point(event),
    );
  }
  clearHover(): void {
    this.tableHover.clear();
    this.canvas.style.cursor = (this.active && this.gestures.cursor) || "";
  }
  private preview(move: {
    point: PptxPoint;
    snap: boolean;
    shift: boolean;
    center: boolean;
  }): void {
    if (
      !this.active ||
      !this.gestures.preview(move.point, move.snap, move.shift, move.center) ||
      this.moving
    )
      return;
    this.moving = true;
    this.run(
      this.gestures.moveText(move.point).finally(() => {
        this.moving = false;
        if (this.transform.value !== move) this.transform.requestPreview();
      }),
    );
  }
  private cancel(): Promise<void> | undefined {
    if (!this.active) return;
    this.reset();
    return this.gestures.release();
  }
  reset(): void {
    const id = this.pointer;
    this.pointer = undefined;
    this.clearHover();
    this.transform.finish();
    if (id !== undefined && this.canvas.hasPointerCapture(id))
      this.canvas.releasePointerCapture(id);
    this.deferredResize?.();
    this.deferredResize = undefined;
  }
}

function centeredResize(event: MouseEvent | KeyboardEvent): boolean {
  return event.altKey || (event.ctrlKey && !/mac/i.test(navigator.platform));
}

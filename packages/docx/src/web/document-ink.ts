import type { DocxInkStroke } from "../core/foundation.js";
import type { FoundationClient } from "./foundation.js";
import type { PageCanvas } from "./page-canvas.js";
import type { DocxPointerHost } from "./document-pointer.js";
import {
  MarqueeAndInkSession,
  InkStrokeOverlay,
} from "@open-document/web-core/marquee-ink-session";
import {
  PointerSelection,
  clampPointerPoint,
  type PointerPoint,
} from "@open-document/web-core/pointer-selection";

interface Draft {
  revision: number;
  layoutId: number;
  page: number;
  scale: number;
  stroke: DocxInkStroke;
}

/** Pointer samples and transient overlays only; the core owns saved ink geometry. */
export class DocumentInkGesture {
  private readonly pointer: PointerSelection;
  private readonly samples: MarqueeAndInkSession;
  private readonly overlay: InkStrokeOverlay;
  private draft: Draft | undefined;
  private ending = false;

  constructor(
    private readonly surface: PageCanvas,
    viewport: HTMLElement,
    private readonly client: FoundationClient,
    signal: AbortSignal,
    private readonly host: DocxPointerHost,
  ) {
    this.overlay = new InkStrokeOverlay(surface.canvas);
    this.samples = new MarqueeAndInkSession(
      client.inputLimits().inkPoints,
      (points, predicted) => this.preview(points, predicted),
    );
    this.pointer = new PointerSelection(
      surface.canvas,
      viewport,
      signal,
      (point, initial) => this.sample(point, initial),
      () =>
        host.available() &&
        host.ink().options.tool !== "select" &&
        !this.ending,
      (cancelled) => this.end(cancelled),
      false,
      false,
      false,
      (event) => this.capture(event),
    );
    window.addEventListener(
      "keydown",
      (event) => {
        if (event.key !== "Escape" || !this.pointer.active) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        this.pointer.finish(true);
      },
      { capture: true, signal },
    );
  }

  get active(): boolean {
    return this.pointer.active || this.ending;
  }
  flush(): void {
    this.pointer.flush();
  }
  finish(cancelled = false): void {
    if (
      cancelled &&
      this.pointer.active &&
      this.host.ink().options.tool === "eraser"
    ) {
      // Dropping a pending eraser sample avoids accepting an edit during takeover.
      this.pointer.cancel();
      void this.end(true).catch(() => {});
      return;
    }
    this.pointer.finish(cancelled);
  }
  cancel(): void {
    this.pointer.cancel();
    this.samples.finish();
    this.draft = undefined;
    this.overlay.clear();
  }

  private sample(point: PointerPoint, initial: boolean): Promise<void> {
    const current = this.host.current();
    const options = this.host.ink().options;
    if (initial) {
      this.host.input();
      this.draft =
        options.tool === "eraser"
          ? undefined
          : {
              revision: current.state.revision,
              layoutId: current.layout.id,
              page: current.page,
              scale: current.scale,
              stroke: {
                points: [],
                color: options.color,
                width: options.width,
                highlighter: options.tool === "highlighter",
              },
            };
    }
    const region = current.layout.regions[current.page];
    if (!region) return Promise.resolve();
    const local = clampPointerPoint(
      point,
      this.surface.canvas.getBoundingClientRect(),
      current.scale,
      region,
    );
    if (options.tool === "eraser")
      return this.host.run(async () => {
        const latest = this.host.current();
        const state = await this.client.execute({
          operation: "eraseInk",
          revision: latest.state.revision,
          layoutId: latest.layout.id,
          page: latest.page,
          x: local.x,
          y: local.y,
        });
        if (state.revision !== latest.state.revision)
          await this.host.selected(state);
      });
    return Promise.resolve();
  }

  private capture(event: PointerEvent): void {
    const draft = this.draft;
    const current = this.host.current();
    const region = current.layout.regions[current.page];
    if (
      !draft ||
      draft.page !== current.page ||
      draft.layoutId !== current.layout.id ||
      !region
    )
      return;
    const bounds = this.surface.canvas.getBoundingClientRect();
    this.samples.append(event, (sample) =>
      clampPointerPoint(
        { x: sample.clientX, y: sample.clientY },
        bounds,
        current.scale,
        region,
      ),
    );
  }

  private preview(
    points: readonly PointerPoint[],
    predicted: readonly PointerPoint[],
  ): void {
    const draft = this.draft;
    if (!draft) return;
    const { stroke } = draft;
    this.overlay.paint(
      points,
      predicted,
      draft.scale,
      `#${stroke.color}`,
      stroke.width,
      stroke.highlighter ? 0.35 : 1,
    );
  }

  private async end(cancelled: boolean): Promise<void> {
    const draft = this.draft;
    const points = this.samples.finish();
    this.draft = undefined;
    this.ending = true;
    this.overlay.clear();
    try {
      if (!cancelled && draft && points.length) {
        await this.host.run(async () => {
          const current = this.host.current();
          if (
            current.page !== draft.page ||
            current.layout.id !== draft.layoutId
          )
            return;
          const state = await this.client.execute({
            operation: "insertInk",
            revision: draft.revision,
            layoutId: draft.layoutId,
            page: draft.page,
            stroke: {
              ...draft.stroke,
              points: points.map(({ x, y }) => [x, y]),
            },
            profile: this.host.ink().profile,
          });
          await this.host.selected(state);
        });
      }
    } finally {
      this.ending = false;
      if (!draft) await this.host.settle();
      else this.host.changed();
    }
  }
}

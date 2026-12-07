import type { FoundationClient } from "./foundation.js";
import type {
  DocxPictures,
  DocxShapes,
  DocxCharts,
  DocxSelectionGeometry,
} from "../core/foundation.js";
import type { DocxPointerHost } from "./document-pointer.js";
import {
  PointerSelection,
  clampPointerPoint,
  scrollPointerViewport,
  type PointerPoint,
} from "@open-document/web-core/pointer-selection";
import {
  GestureOverlay,
  rectangleOutline,
} from "@open-document/web-core/gesture-overlay";

const handles = [
  { id: 1, x: 0, y: 0, labels: ["top left", "左上"], cursor: "nwse-resize" },
  { id: 2, x: 1, y: 0, labels: ["top right", "右上"], cursor: "nesw-resize" },
  {
    id: 3,
    x: 1,
    y: 1,
    labels: ["bottom right", "右下"],
    cursor: "nwse-resize",
  },
  { id: 4, x: 0, y: 1, labels: ["bottom left", "左下"], cursor: "nesw-resize" },
  { id: 5, x: 0.5, y: 0, labels: ["top", "上边"], cursor: "ns-resize" },
  { id: 6, x: 1, y: 0.5, labels: ["right", "右边"], cursor: "ew-resize" },
  { id: 7, x: 0.5, y: 1, labels: ["bottom", "下边"], cursor: "ns-resize" },
  { id: 8, x: 0, y: 0.5, labels: ["left", "左边"], cursor: "ew-resize" },
  { id: 0, x: 0, y: 0, labels: ["move", "移动"], cursor: "move" },
] as const;

/** Preview a selected drawing locally and commit its final geometry. */
export class DocxDrawingGesture {
  private image:
    | DocxPictures["images"][number]
    | DocxShapes["items"][number]
    | DocxCharts["items"][number]
    | undefined;
  private revision = -1;
  private readonly buttons: HTMLButtonElement[] = [];
  private readonly pointers: PointerSelection[] = [];
  private readonly overlay: GestureOverlay;
  private frame: DocxSelectionGeometry["rects"][number] | undefined;
  private startFrame: DocxSelectionGeometry["rects"][number] | undefined;
  private origin: PointerPoint = { x: 0, y: 0 };
  private point = this.origin;
  private scale = 1;
  private ending = false;
  private pageTime = 0;
  private originPage = 0;
  private originScroll = 0;
  private locale = "en-US";
  setLocale(locale: string): void {
    this.locale = locale;
    this.updateLabels();
  }
  private updateLabels(): void {
    const zh = this.locale === "zh-CN";
    const kind =
      this.image && "preset" in this.image
        ? zh
          ? "形状"
          : "shape"
        : this.image && "settings" in this.image
          ? zh
            ? "图表"
            : "chart"
          : zh
            ? "图片"
            : "picture";
    for (const [i, button] of this.buttons.entries()) {
      const handle = handles[i]!;
      button.setAttribute(
        "aria-label",
        handle.id === 0
          ? zh
            ? `移动${kind}`
            : `Move ${kind}`
          : zh
            ? `调整${kind}大小：${handle.labels[1]}`
            : `Resize ${kind} ${handle.labels[0]}`,
      );
    }
  }
  get pictureSelected(): boolean {
    return (
      !!this.image && !("preset" in this.image) && !("settings" in this.image)
    );
  }
  constructor(
    private readonly canvas: HTMLCanvasElement,
    viewport: HTMLElement,
    private readonly client: FoundationClient,
    signal: AbortSignal,
    private readonly host: DocxPointerHost,
  ) {
    this.overlay = new GestureOverlay(canvas);
    for (const { id: handle, x, y, labels, cursor } of handles) {
      const button = document.createElement("button");
      button.type = "button";
      button.hidden = true;
      button.setAttribute(
        "aria-label",
        handle === 0 ? "Move picture" : `Resize picture ${labels[0]}`,
      );
      button.setAttribute(
        "aria-keyshortcuts",
        "ArrowLeft ArrowRight ArrowUp ArrowDown Escape",
      );
      Object.assign(button.style, {
        position: "absolute",
        width: "12px",
        height: "12px",
        padding: "0",
        border: handle === 0 ? "none" : "2px solid white",
        background: handle === 0 ? "transparent" : "#174ca0",
        cursor,
        transform: handle === 0 ? "none" : "translate(-50%, -50%)",
        zIndex: handle === 0 ? "1" : "2",
      });
      viewport.append(button);
      this.buttons.push(button);
      const pointer = new PointerSelection(
        button,
        viewport,
        signal,
        async (point, initial, _extend, elapsed) => {
          this.point = point;
          if (initial) {
            this.startFrame = this.frame;
            this.origin = handle === 0 ? this.local(point) : point;
            this.scale = host.current().scale;
            this.originPage = host.current().page;
            this.originScroll = viewport.scrollTop;
            this.pageTime = performance.now();
            host.input();
            const drawing = this.image?.id;
            if (drawing === undefined)
              throw new Error("Select a drawing before starting a gesture");
            return host.gesture(() => ({ action: "begin", drawing, handle }));
          }
          if (handle === 0 && elapsed) {
            const current = host.current();
            const direction = scrollPointerViewport(
              viewport,
              point,
              elapsed,
              this.pageTime,
            );
            const next = current.page + direction;
            if (
              direction &&
              next >= 0 &&
              next < current.layout.regions.length
            ) {
              host.paint(next);
              viewport.scrollTop =
                direction < 0
                  ? viewport.scrollHeight - viewport.clientHeight
                  : 0;
              this.pageTime = performance.now();
            }
          }
          const rect = this.startFrame;
          if (rect) {
            const { dx, dy } = this.delta(point, handle);
            if (handle === 0) {
              this.overlay.paint(
                rectangleOutline(
                  rect.x + dx,
                  rect.y + dy,
                  rect.width,
                  rect.height,
                ),
                this.scale,
              );
            } else {
              let width = rect.width + (x === 0.5 ? 0 : x === 0 ? -dx : dx);
              let height = rect.height + (y === 0.5 ? 0 : y === 0 ? -dy : dy);
              if (this.pictureSelected && rect.width > 0 && rect.height > 0) {
                const ratio =
                  width === rect.width
                    ? height / rect.height
                    : height === rect.height
                      ? width / rect.width
                      : Math.max(width / rect.width, height / rect.height);
                width = rect.width * ratio;
                height = rect.height * ratio;
              }
              this.overlay.paint(
                rectangleOutline(
                  rect.x,
                  rect.y,
                  Math.max(0.1, width),
                  Math.max(0.1, height),
                ),
                this.scale,
              );
            }
          }
        },
        () =>
          host.available() &&
          host.ink().options.tool === "select" &&
          !this.active &&
          !!this.image &&
          this.revision === host.current().state.revision,
        (cancelled) => {
          this.ending = true;
          this.overlay.paint(undefined, this.scale);
          // Output and toolbar updates can reflow the canvas before the queued commit runs.
          const delta = this.delta(this.point, handle);
          if (cancelled && host.current().page !== this.originPage) {
            host.paint(this.originPage);
            viewport.scrollTop = this.originScroll;
          }
          return host
            .gesture(() =>
              cancelled
                ? { action: "cancel", id: this.identity() }
                : {
                    action: "commit",
                    id: this.identity(),
                    ...delta,
                  },
            )
            .finally(() => {
              this.ending = false;
              this.revision = host.current().state.revision;
              host.changed();
            });
        },
        handle === 0,
        false,
        true,
      );
      this.pointers.push(pointer);
      button.addEventListener(
        "keydown",
        (event) => {
          if (
            !["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown"].includes(
              event.key,
            ) ||
            !host.available() ||
            this.active ||
            !this.image ||
            this.revision !== host.current().state.revision
          )
            return;
          event.preventDefault();
          const drawing = this.image.id,
            step = event.shiftKey ? 10 : 1;
          const dx =
            event.key === "ArrowLeft"
              ? -step
              : event.key === "ArrowRight"
                ? step
                : 0;
          const dy =
            event.key === "ArrowUp"
              ? -step
              : event.key === "ArrowDown"
                ? step
                : 0;
          this.ending = true;
          void host
            .gesture(() => ({ action: "begin", drawing, handle }))
            .catch(() => {});
          void host
            .gesture(() => ({
              action: "commit",
              id: this.identity(),
              dx,
              dy,
            }))
            .finally(() => {
              this.ending = false;
              this.revision = host.current().state.revision;
              host.changed();
            })
            .catch(() => {});
        },
        { signal },
      );
    }
    window.addEventListener(
      "keydown",
      (event) => {
        if (event.key === "Escape" && this.pointers.some((p) => p.active)) {
          event.preventDefault();
          this.pointers.forEach((p) => p.finish(true));
        }
      },
      { signal },
    );
    signal.addEventListener(
      "abort",
      () => {
        this.reset();
        this.buttons.forEach((b) => b.remove());
      },
      { once: true },
    );
  }
  get active() {
    return this.ending || this.pointers.some((p) => p.active);
  }
  flush() {
    this.pointers.forEach((p) => p.flush());
  }
  finish(cancelled = false) {
    this.pointers.forEach((p) => p.finish(cancelled));
  }
  reset() {
    this.ending = false;
    this.overlay.paint(undefined, this.scale);
    this.pointers.forEach((p) => p.cancel());
    this.buttons.forEach((b) => (b.hidden = true));
  }
  private identity(): number {
    const id = this.host.current().state.drawingGestureId;
    if (id === null) throw new Error("Drawing gesture is no longer active");
    return id;
  }
  private local(point: PointerPoint): PointerPoint {
    const current = this.host.current();
    const frame = current.layout.regions[current.page];
    if (!frame) throw new Error("Unknown picture movement page");
    return clampPointerPoint(
      point,
      this.canvas.getBoundingClientRect(),
      current.scale,
      frame,
    );
  }
  private delta(point: PointerPoint, handle: number) {
    const local = handle === 0 ? this.local(point) : point;
    const scale = handle === 0 ? 1 : this.scale;
    return {
      ...(handle === 0 ? { page: this.host.current().page } : {}),
      dx: Math.max(-14400, Math.min(14400, (local.x - this.origin.x) / scale)),
      dy: Math.max(-14400, Math.min(14400, (local.y - this.origin.y) / scale)),
    };
  }
  async refresh(
    geometry: DocxSelectionGeometry | undefined,
    selectedText?: string,
  ): Promise<void> {
    const current = this.host.current(),
      selection = current.state.selection;
    if (current.state.drawingGestureId === null && !this.ending) {
      this.image = undefined;
      if (
        (!selectedText || selectedText.includes("\ufffc")) &&
        selection &&
        selection.anchor.paragraph === selection.focus.paragraph &&
        Math.abs(selection.anchor.offset - selection.focus.offset) === 1 &&
        this.host.available()
      ) {
        const catalog = await this.client.execute({
          operation: "pictures",
          revision: current.state.revision,
        });
        this.host.assertOpen();
        this.revision = catalog.revision;
        this.image = catalog.images.find((image) => image.selected);
        if (!this.image) {
          const shapes = await this.client.execute({
            operation: "shapes",
            revision: current.state.revision,
          });
          this.host.assertOpen();
          this.revision = shapes.revision;
          this.image = shapes.items.find((shape) => shape.selected);
        }
        if (!this.image) {
          const charts = await this.client.execute({
            operation: "charts",
            revision: current.state.revision,
          });
          this.host.assertOpen();
          this.revision = charts.revision;
          this.image = charts.items.find((chart) => chart.selected);
        }
      }
    }
    const rect =
      this.image && geometry?.rects.find((r) => r.page === current.page);
    this.frame = rect || undefined;
    this.updateLabels();
    for (const [i, button] of this.buttons.entries()) {
      const { id, x, y } = handles[i]!;
      button.hidden =
        !rect ||
        this.host.ink().options.tool !== "select" ||
        !this.host.available() ||
        (id === 0
          ? !this.image?.anchor || !!this.image.positionReason
          : !!this.image &&
            ("sizeReason" in this.image
              ? !!this.image.sizeReason
              : !!this.image.reason));
      if (rect) {
        button.style.left = `${(rect.x + rect.width * x) * current.scale}px`;
        button.style.top = `${(rect.y + rect.height * y) * current.scale}px`;
        if (id === 0) {
          button.style.width = `${rect.width * current.scale}px`;
          button.style.height = `${rect.height * current.scale}px`;
        }
      }
    }
  }
}

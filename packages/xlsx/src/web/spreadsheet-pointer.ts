import { scrollGridEdge } from "./spreadsheet-elements.js";
import { bindCellSelection } from "./spreadsheet-cell-pointer.js";
import { bindViewportPinch } from "@wasmoffice/web-core/viewport-zoom";
import type { XlsxClient, XlsxFillPreview, XlsxFillTarget } from "./xlsx.js";
import type {
  XlsxQuery,
  XlsxViewport,
  XlsxSelectionGeometry,
} from "../core/xlsx.js";
import type { CanvasSurface } from "@wasmoffice/web-core/canvas-surface";
import { paintGridSelection } from "./spreadsheet-input.js";
import { SpreadsheetNotes } from "./spreadsheet-notes.js";
import {
  SpreadsheetDrawingPointer,
  type ShapeTextSelection,
} from "./spreadsheet-drawing-pointer.js";
import { SpreadsheetSlicers } from "./spreadsheet-slicers.js";
import { SpreadsheetHeaders } from "./spreadsheet-headers.js";
import type {
  PageGeometryBinding,
  PageGeometryIndexCache,
  ProtocolPageGeometryIndex,
} from "@wasmoffice/web-core/page-geometry-index";

export interface PointerHost {
  zoom: Parameters<typeof bindViewportPinch>[1];
  documentId?(): string;
  fetchPageGeometryIndex?(
    binding: PageGeometryBinding,
  ): Promise<ProtocolPageGeometryIndex | undefined>;
  current(): {
    query: XlsxQuery;
    layout: XlsxViewport | undefined;
    scale: number;
    disabled: boolean;
    profile: Record<string, string>;
  };
  run<T>(action: () => Promise<T>, quiet?: boolean): Promise<T>;
  prepare(): Promise<void>;
  reference(address: string): boolean;
  assign(query: XlsxQuery): void;
  carryPictures?(fromRevision: number, toRevision: number): void;
  applyDrawingCommit?(query: XlsxQuery, layout: XlsxViewport): Promise<boolean>;
  render(paintOnly?: boolean): Promise<void>;
  renderSelection(): Promise<void>;
  focus(): void;
  edit(): void;
  changed(): void;
  shapeTextSelected(selection: ShapeTextSelection): void;
  report(error: unknown): void;
}
interface Source {
  revision: number;
  sheet: string;
  source: string;
}
interface Drag {
  id: number;
  origin: { x: number; y: number };
  ready: Promise<void>;
  source?: Source;
  point?: { x: number; y: number };
  pending?: { x: number; y: number };
  busy?: Promise<void>;
  released: boolean;
  ctrl: boolean;
}

/** Pointer intents and overlays; core geometry and the normal command queue own the result. */
export class SpreadsheetPointer {
  get slicerHover(): { object: string; index: number } | undefined {
    return this.dragging ? undefined : this.slicers.hover;
  }
  get geometryIndexCache(): PageGeometryIndexCache {
    return this.drawings.geometryIndexCache;
  }
  ensurePageGeometryIndex(page?: number) {
    return this.drawings.ensurePageGeometryIndex(page);
  }
  get dragging(): boolean {
    return (
      this.cells.active ||
      this.drag !== undefined ||
      this.drawings.active ||
      this.slicers.active
    );
  }
  setLocale(locale: string): void {
    this.notes.setLocale(locale);
    this.drawings.setLocale(locale);
    const zh = locale === "zh-CN";
    this.handle.setAttribute("aria-label", zh ? "填充柄" : "Fill handle");
    this.handle.title = zh
      ? "向外拖动可填充，向内拖动可清除内容；双击或按 Enter／空格键可沿相邻数据填充；Ctrl 切换复制与序列填充；方向键可扩展一行或一列"
      : "Drag outward to fill or inward to clear contents; double-click or press Enter/Space to fill along adjacent data; Ctrl toggles copy/series; arrow keys extend one row or column";
  }
  prepareContextMenu(
    event: MouseEvent,
    signal: AbortSignal,
    snapshot: { busy: number; draft: boolean },
  ): Promise<void> | undefined {
    const target = event.target;
    if (!(target instanceof HTMLButtonElement) || !target.dataset.drawingId)
      return this.cells.prepareContextMenu(event, signal);
    const id = target.dataset.drawingId;
    const displayed = this.host.current();
    const sheet = displayed.query.sheet;
    if (
      !snapshot.busy &&
      !snapshot.draft &&
      !this.dragging &&
      !displayed.disabled &&
      displayed.layout?.sheet === sheet &&
      displayed.layout.revision === displayed.query.revision &&
      displayed.layout.objects.some(
        (object) => object.id === id && object.selected,
      )
    ) {
      target.focus({ preventScroll: true });
      return;
    }
    return this.host.run(async () => {
      if (signal.aborted || this.host.current().disabled) return;
      await this.host.prepare();
      const { query, layout } = this.host.current();
      if (
        signal.aborted ||
        query.sheet !== sheet ||
        !layout ||
        !target.isConnected
      )
        return;
      if (
        !layout.objects.some((object) => object.id === id && object.selected)
      ) {
        await this.drawings.select(query.revision, layout.id, id);
        await this.host.render();
      }
      if (!signal.aborted) target.focus({ preventScroll: true });
    });
  }
  shapeText(id: string): string | undefined {
    return this.drawings.shapeText(id);
  }
  ownsDrawingScroll(): boolean {
    return this.drawings.ownsScroll();
  }
  clearReference(): void {
    this.cells.clearReference();
  }
  private readonly cells: ReturnType<typeof bindCellSelection>;
  private readonly handle = document.createElement("button");
  private geometry: XlsxSelectionGeometry | undefined;
  private drag: Drag | undefined;
  private frame = 0;
  private preparing = false;
  private readonly notes: SpreadsheetNotes;
  private readonly drawings: SpreadsheetDrawingPointer;
  private readonly slicers: SpreadsheetSlicers;
  private readonly headers: SpreadsheetHeaders;
  constructor(
    private readonly surface: CanvasSurface,
    holder: HTMLElement,
    private readonly viewport: HTMLElement,
    spacer: HTMLElement,
    input: HTMLTextAreaElement,
    private readonly client: XlsxClient,
    private readonly signal: AbortSignal,
    private readonly host: PointerHost,
  ) {
    bindViewportPinch(viewport, host.zoom, signal, host.report, () =>
      this.cancel(),
    );
    this.headers = new SpreadsheetHeaders(holder, client, host, signal);
    this.slicers = new SpreadsheetSlicers(
      surface,
      holder,
      viewport,
      client,
      signal,
      host,
    );
    this.drawings = new SpreadsheetDrawingPointer(
      surface,
      holder,
      viewport,
      client,
      signal,
      host,
    );
    this.notes = new SpreadsheetNotes(
      surface.canvas,
      holder,
      viewport,
      input,
      signal,
      () => host.current(),
    );
    this.handle.type = "button";
    this.handle.hidden = true;
    this.setLocale("en-US");
    this.handle.setAttribute(
      "aria-keyshortcuts",
      "ArrowUp ArrowDown ArrowLeft ArrowRight Enter Space",
    );
    Object.assign(this.handle.style, {
      position: "absolute",
      boxSizing: "border-box",
      padding: "0",
      border: "1px solid white",
      borderRadius: "0",
      background: "#2563eb",
      cursor: "crosshair",
      touchAction: "none",
      zIndex: "3",
    });
    holder.append(this.handle);
    const options = { signal };
    this.cells = bindCellSelection(
      surface.canvas,
      viewport,
      signal,
      client,
      host,
    );
    surface.canvas.addEventListener(
      "dblclick",
      (event) => {
        if (
          !event.ctrlKey &&
          !event.metaKey &&
          host.current().layout?.cells.length
        )
          host.edit();
      },
      options,
    );
    this.handle.addEventListener(
      "pointerdown",
      (event) => this.start(event),
      options,
    );
    this.handle.addEventListener(
      "pointermove",
      (event) => {
        if (this.drag?.id !== event.pointerId) return;
        this.move(this.drag, event.clientX, event.clientY, event.ctrlKey);
      },
      options,
    );
    this.handle.addEventListener(
      "pointerup",
      (event) => {
        const drag = this.drag;
        if (!drag || drag.id !== event.pointerId) return;
        drag.released = true;
        cancelAnimationFrame(this.frame);
        this.frame = 0;
        this.accept(
          this.finish(
            drag,
            { x: event.clientX, y: event.clientY },
            event.ctrlKey,
          ),
        );
      },
      options,
    );
    this.handle.addEventListener("pointercancel", () => this.cancel(), options);
    this.handle.addEventListener(
      "dblclick",
      (event) => {
        if (event.button !== 0) return;
        event.preventDefault();
        this.fillAdjacent(false);
      },
      options,
    );
    this.handle.addEventListener(
      "click",
      (event) => {
        if (event.detail === 0) this.fillAdjacent(true);
      },
      options,
    );
    this.handle.addEventListener(
      "lostpointercapture",
      () => {
        if (!this.drag?.released) this.cancel();
      },
      options,
    );
    this.handle.addEventListener(
      "keydown",
      (event) => {
        const now = host.current();
        if ((event.key === "Enter" || event.key === " ") && !now.disabled) {
          event.preventDefault();
          event.stopPropagation();
          this.fillAdjacent(true);
          return;
        }
        const directions: Record<
          string,
          "up" | "down" | "left" | "right" | undefined
        > = {
          ArrowUp: "up",
          ArrowDown: "down",
          ArrowLeft: now.layout?.rtl ? "right" : "left",
          ArrowRight: now.layout?.rtl ? "left" : "right",
        };
        const direction = directions[event.key];
        const ctrl = event.ctrlKey;
        if (!direction || host.current().disabled) return;
        event.preventDefault();
        event.stopPropagation();
        this.accept(
          this.host.run(async () => {
            await this.prepare(this.source());
            const current = host.current();
            if (!current.layout) return;
            const preview = await client.execute({
              operation: "fillPreviewXlsx",
              layoutId: current.layout.id,
              target: {
                kind: "direction",
                direction,
                ctrl,
              },
            });
            await this.apply(this.source(), preview, true);
          }),
        );
      },
      options,
    );
    window.addEventListener(
      "keydown",
      (event) => {
        if (event.key === "Control" && this.drag && !this.drag.released) {
          this.drag.ctrl = event.ctrlKey;
          if (this.drag.point)
            this.move(this.drag, this.drag.point.x, this.drag.point.y);
          return;
        }
        if (event.key !== "Escape" || !this.drag) return;
        event.preventDefault();
        event.stopPropagation();
        this.cancel();
      },
      { signal, capture: true },
    );
    window.addEventListener(
      "keyup",
      (event) => {
        if (event.key !== "Control" || !this.drag || this.drag.released) return;
        this.drag.ctrl = event.ctrlKey;
        if (this.drag.point)
          this.move(this.drag, this.drag.point.x, this.drag.point.y);
      },
      options,
    );
    window.addEventListener("blur", () => this.cancel(), options);
    signal.addEventListener("abort", () => this.cancel(false), { once: true });
  }
  private accept(task: Promise<unknown>): void {
    void task.catch((error) => {
      if (!this.signal.aborted) this.host.report(error);
    });
  }
  private fillAdjacent(keyboard: boolean): void {
    if (this.host.current().disabled) return;
    const selected = this.source();
    this.cancel(false);
    this.accept(
      this.host.run(async () => {
        await this.prepare(selected);
        const now = this.host.current();
        if (!now.layout) return;
        const preview = await this.client.execute({
          operation: "fillPreviewXlsx",
          layoutId: now.layout.id,
          target: {
            kind: "adjacent",
          },
        });
        await this.apply(this.source(), preview, keyboard);
      }),
    );
  }
  private source(): Source {
    const query = this.host.current().query;
    return {
      revision: query.revision,
      sheet: query.sheet,
      source: query.selection.address,
    };
  }
  private async prepare(selected: Source): Promise<void> {
    await this.host.prepare();
    const query = this.host.current().query;
    if (query.sheet !== selected.sheet) throw new Error("Fill source changed");
    if (query.selection.address !== selected.source) {
      this.host.assign(
        await this.client.execute({
          operation: "selectXlsx",
          revision: query.revision,
          sheet: selected.sheet,
          range: selected.source,
        }),
      );
      await this.host.render();
    }
  }
  private matches(source: Source, admitted = false): boolean {
    const now = this.host.current();
    return (
      (admitted || !now.disabled) &&
      !this.viewport.hidden &&
      now.query.revision === source.revision &&
      now.query.sheet === source.sheet &&
      now.query.selection.address === source.source
    );
  }
  private paint(
    geometry: XlsxSelectionGeometry,
    displayed?: XlsxViewport,
  ): void {
    const now = this.host.current();
    const layout = displayed ?? now.layout;
    if (layout && !this.signal.aborted)
      paintGridSelection(
        this.surface.clearOverlay(now.scale),
        geometry,
        layout,
      );
  }
  drawAngleSelection(layout: XlsxViewport): void {
    this.drawings.syncGeometryIndex(this.host.current().query, layout);
    if (this.drawings.update(this.slicers.active, layout)) {
      this.handle.hidden = true;
    } else if (this.geometry) {
      this.paint(this.geometry, layout);
    }
  }
  syncDrawingLayout(): void {
    const now = this.host.current();
    this.drawings.syncGeometryIndex(now.query, now.layout);
    this.cells.viewChanged();
    this.headers.update();
    this.slicers.update(this.drawings.active);
    this.notes.update();
    if (this.drawings.update(this.slicers.active)) this.handle.hidden = true;
    else if (this.geometry) this.update(this.geometry);
  }
  update(geometry: XlsxSelectionGeometry): void {
    const now = this.host.current();
    this.drawings.syncGeometryIndex(now.query, now.layout);
    this.cells.viewChanged();
    this.headers.update();
    this.slicers.update(this.drawings.active);
    this.notes.update();
    this.geometry = geometry;
    if (this.drawings.update(this.slicers.active)) {
      this.handle.hidden = true;
      return;
    }
    if (this.drag) {
      if (
        this.drag.source &&
        !this.matches(this.drag.source, this.drag.released)
      )
        this.cancel();
      else if (this.drag.point && !this.drag.released && !this.preparing)
        this.move(this.drag, this.drag.point.x, this.drag.point.y);
      return;
    }
    this.paint(geometry);
    const range = now.query.selection.range;
    const cell = now.layout?.cells.find(
      (item) =>
        item.range.top <= range.bottom &&
        item.range.bottom >= range.bottom &&
        item.range.left <= range.right &&
        item.range.right >= range.right,
    );
    const x =
      cell && (now.layout?.rtl ? cell.rect.x : cell.rect.x + cell.rect.width);
    const y = cell && cell.rect.y + cell.rect.height;
    const visible =
      cell &&
      x !== undefined &&
      y !== undefined &&
      cell.rect.width > 0 &&
      cell.rect.height > 0 &&
      x >= cell.clip.x - 0.01 &&
      x <= cell.clip.x + cell.clip.width + 0.01 &&
      y >= cell.clip.y &&
      y <= cell.clip.y + cell.clip.height + 0.01;
    this.handle.hidden =
      this.client.readOnly ||
      now.disabled ||
      this.viewport.hidden ||
      !visible ||
      !!now.query.readOnlyReason;
    this.handle.style.opacity = "1";
    if (visible) {
      const shortSide = Math.min(cell.rect.width, cell.rect.height) * now.scale;
      const size = Math.min(10, Math.max(2, shortSide / 2));
      this.handle.style.width = this.handle.style.height = `${size}px`;
      this.handle.style.left = `${x * now.scale - size / 2}px`;
      this.handle.style.top = `${y * now.scale - size / 2}px`;
    }
  }
  private start(event: PointerEvent): void {
    event.preventDefault();
    if (event.button !== 0 || this.drag || this.host.current().disabled) return;
    const drag: Drag = {
      id: event.pointerId,
      origin: { x: event.clientX, y: event.clientY },
      ready: Promise.resolve(),
      released: false,
      ctrl: event.ctrlKey,
    };
    this.drag = drag;
    const selected = this.source();
    this.handle.style.opacity = "0";
    this.handle.setPointerCapture(event.pointerId);
    drag.ready = this.host.run(async () => {
      await this.prepare(selected);
      if (this.drag === drag) drag.source = this.source();
    });
    this.accept(
      drag.ready.catch((error) => {
        this.cancel();
        throw error;
      }),
    );
  }
  private move(drag: Drag, x: number, y: number, ctrl = drag.ctrl): void {
    drag.ctrl = ctrl;
    if (!drag.point && Math.hypot(x - drag.origin.x, y - drag.origin.y) < 3)
      return;
    drag.point = drag.pending = { x, y };
    this.accept(this.pump(drag));
    if (!drag.released && !this.frame)
      this.frame = requestAnimationFrame(() => this.scroll(drag));
  }
  private pump(drag: Drag): Promise<void> {
    if (drag.busy) return drag.busy;
    drag.busy = (async () => {
      await drag.ready;
      while (this.drag === drag && !drag.released && drag.pending) {
        const point = drag.pending;
        delete drag.pending;
        const result = await this.host.run(async () => {
          if (!drag.source) throw new Error("Fill source changed");
          return this.preview(drag.source, point, drag.ctrl);
        });
        if (this.drag !== drag) return;
        if (this.host.current().layout?.id !== result.id) {
          drag.pending ??= point;
          continue;
        }
        this.paint(result.preview.geometry);
      }
    })()
      .catch((error) => {
        if (this.drag === drag) {
          this.cancel();
          throw error;
        }
      })
      .finally(() => {
        delete drag.busy;
      });
    return drag.busy;
  }
  private scroll(drag: Drag): void {
    this.frame = 0;
    if (this.drag !== drag || drag.released || !drag.point) return;
    if (scrollGridEdge(this.viewport, drag.point.x, drag.point.y))
      this.frame = requestAnimationFrame(() => this.scroll(drag));
  }
  private async preview(
    source: Source,
    point: { x: number; y: number },
    ctrl = false,
    admitted = false,
    local = false,
  ) {
    this.preparing = true;
    try {
      await this.host.prepare();
    } finally {
      this.preparing = false;
    }
    if (!this.matches(source, admitted)) throw new Error("Fill source changed");
    const now = this.host.current(),
      layout = now.layout;
    if (!layout) throw new Error("Fill geometry is unavailable");
    const rect = local
      ? { left: 0, top: 0 }
      : this.surface.canvas.getBoundingClientRect();
    const width = layout.regions[0]!.width,
      height = layout.regions[0]!.height;
    const target: XlsxFillTarget = {
      kind: "point",
      ctrl,
      x: Math.max(
        (layout.rtl ? 0 : layout.headerWidth) + 0.001,
        Math.min(
          width - (layout.rtl ? layout.headerWidth : 0) - 0.001,
          (point.x - rect.left) / now.scale,
        ),
      ),
      y: Math.max(
        layout.headerHeight + 0.001,
        Math.min(height - 0.001, (point.y - rect.top) / now.scale),
      ),
    };
    return {
      preview: await this.client.execute({
        operation: "fillPreviewXlsx",
        layoutId: layout.id,
        target: target,
      }),
      id: layout.id,
    };
  }
  private finish(
    drag: Drag,
    point: { x: number; y: number },
    ctrl: boolean,
  ): Promise<void> {
    // A following save may move the canvas before this queued release executes.
    const rect = this.surface.canvas.getBoundingClientRect();
    const local = { x: point.x - rect.left, y: point.y - rect.top };
    // Admit the release before a following save; no later move may enqueue a preview.
    return this.host.run(async () => {
      if (this.drag !== drag || !drag.source) return;
      if (Math.hypot(point.x - drag.origin.x, point.y - drag.origin.y) < 3) {
        this.cancel(false);
        if (this.geometry) this.update(this.geometry);
        this.host.focus();
        return;
      }
      try {
        const result = await this.preview(drag.source, local, ctrl, true, true);
        this.drag = undefined;
        if (this.handle.hasPointerCapture(drag.id))
          this.handle.releasePointerCapture(drag.id);
        if (this.geometry) this.update(this.geometry);
        await this.apply(drag.source, result.preview, false);
      } finally {
        if (this.drag === drag) {
          this.cancel(false);
          if (this.geometry) this.update(this.geometry);
        }
      }
    });
  }
  private async apply(
    source: Source,
    preview: XlsxFillPreview,
    keyboard: boolean,
  ): Promise<void> {
    if (!this.matches(source, true) || preview.source !== source.source)
      throw new Error("Fill source changed");
    if (preview.mode === "shrink" || preview.range !== source.source) {
      this.host.assign(
        await this.client.execute({
          operation: "editXlsxSheet",
          revision: source.revision,
          sheet: source.sheet,
          change: {
            action: "series",
            mode: preview.mode,
            source: source.source,
            range: preview.range,
            direction: preview.direction,
          },
        }),
      );
      {
        const now = this.host.current(),
          layout = now.layout;
        if (layout) {
          const end = preview.end;
          const left = layout.rtl ? 0 : layout.headerWidth,
            right =
              layout.regions[0]!.width - (layout.rtl ? layout.headerWidth : 0);
          const dx =
            end.x < left
              ? end.x - left
              : Math.max(0, end.x + end.width - right);
          const dy =
            end.y < layout.headerHeight
              ? end.y - layout.headerHeight
              : Math.max(0, end.y + end.height - layout.regions[0]!.height);
          this.viewport.scrollBy(
            Math.sign(dx) * Math.ceil(Math.abs(dx * now.scale)),
            Math.sign(dy) * Math.ceil(Math.abs(dy * now.scale)),
          );
        }
      }
      await this.host.render();
    }
    if (keyboard && !this.handle.hidden)
      this.handle.focus({ preventScroll: true });
    else this.host.focus();
  }
  cancel(paint = true): void {
    this.cells.cancel();
    this.drawings.cancel();
    this.slicers.cancel();
    const drag = this.drag;
    if (paint && drag?.released) return;
    this.drag = undefined;
    cancelAnimationFrame(this.frame);
    this.frame = 0;
    if (drag && this.handle.hasPointerCapture(drag.id))
      this.handle.releasePointerCapture(drag.id);
    if (paint && this.geometry) this.update(this.geometry);
    if (!this.signal.aborted) this.host.changed();
  }
}

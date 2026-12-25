import type { PdfPlacement } from "../core/pdf.js";
import { PointerTransformSession } from "@wasmoffice/web-core/interaction-session";
import {
  LocalDragPreview,
  PageGeometryIndexCache,
  type PageGeometryBinding,
  type ProtocolPageGeometryIndex,
} from "@wasmoffice/web-core/page-geometry-index";

export interface PdfObjectDragView {
  canvas: HTMLCanvasElement;
  page: string;
  scale: number;
}
export interface PdfObjectDragOptions {
  view(): PdfObjectDragView | undefined;
  placement(): PdfPlacement;
  commit(position: { x: string; y: string }): void;
  /** Validate the draft and switch text objects to geometry editing. */
  beforeStart(): boolean;
  change(): void;
  revision?(): number;
  layoutId?(): number;
  geometryIndex?(): PageGeometryIndexCache | undefined;
}
interface Gesture {
  pointer: number;
  view: PdfObjectDragView;
  startX: number;
  startY: number;
  x: number;
  y: number;
  revision: number | undefined;
  layoutId: number | undefined;
}

/** A movable candidate box that previews locally and commits once on pointer release. */
export class PdfObjectDrag {
  readonly element = document.createElement("div");
  readonly geometryIndexCache = new PageGeometryIndexCache({
    objectTransformSpace: "page",
    tableBoundsSpace: "page",
  });
  private readonly localDrag = new LocalDragPreview();
  private readonly events = new AbortController();
  private selected: { page: string; object: string } | undefined;
  private gesture: Gesture | undefined;
  private readonly preview = new PointerTransformSession<PdfPlacement>(
    (placement) => this.render(placement),
  );

  constructor(private readonly options: PdfObjectDragOptions) {
    this.element.tabIndex = 0;
    this.element.setAttribute("role", "button");
    this.element.dataset.pdfObjectMove = "";
    this.setLocale("en-US");
    Object.assign(this.element.style, {
      position: "absolute",
      boxSizing: "border-box",
      border: "2px dashed #2563eb",
      background: "rgba(37,99,235,0.04)",
      cursor: "move",
      touchAction: "none",
      transformOrigin: "0 0",
      zIndex: "2",
    });
    const signal = this.events.signal;
    this.element.addEventListener(
      "pointerdown",
      (event) => {
        if (
          event.button !== 0 ||
          event.isPrimary === false ||
          this.gesture ||
          !this.selected ||
          !options.beforeStart()
        )
          return;
        const view = options.view(),
          placement = options.placement();
        if (
          !view ||
          view.page !== this.selected.page ||
          !view.canvas.isConnected ||
          !this.valid(placement)
        )
          return;
        event.preventDefault();
        event.stopPropagation();
        const bounds = view.canvas.getBoundingClientRect();
        const start = this.activeGeometryCache().screenToPage(
          event.clientX,
          event.clientY,
          { zoom: view.scale, originX: bounds.left, originY: bounds.top },
        );
        this.gesture = {
          pointer: event.pointerId,
          view,
          startX: start.x,
          startY: start.y,
          x: placement.x,
          y: placement.y,
          revision: options.revision?.(),
          layoutId: options.layoutId?.(),
        };
        this.localDrag.begin(this.selected.object, start.x, start.y, [
          1,
          0,
          0,
          1,
          placement.x,
          placement.y,
        ]);
        this.element.focus({ preventScroll: true });
        this.element.setPointerCapture(event.pointerId);
        options.change();
      },
      { signal },
    );
    this.element.addEventListener("pointermove", (event) => this.move(event), {
      signal,
    });
    this.element.addEventListener(
      "pointerup",
      (event) => {
        if (event.pointerId !== this.gesture?.pointer) return;
        this.move(event);
        const gesture = this.gesture;
        const stale =
          gesture !== undefined &&
          ((gesture.revision !== undefined &&
            options.revision !== undefined &&
            options.revision() !== gesture.revision) ||
            (gesture.layoutId !== undefined &&
              options.layoutId !== undefined &&
              options.layoutId() !== gesture.layoutId));
        const committed = this.localDrag.commit();
        const placement = this.preview.finish();
        this.release();
        if (
          !stale &&
          gesture &&
          committed &&
          (committed.dx !== 0 || committed.dy !== 0)
        ) {
          options.commit({
            x: String(gesture.x + committed.dx),
            y: String(gesture.y + committed.dy),
          });
        } else if (
          !stale &&
          placement &&
          gesture &&
          (placement.x !== gesture.x || placement.y !== gesture.y)
        ) {
          options.commit({ x: String(placement.x), y: String(placement.y) });
        } else {
          this.cancel();
        }
      },
      { signal },
    );
    for (const event of ["pointercancel", "lostpointercapture"] as const)
      this.element.addEventListener(
        event,
        () => {
          if (this.gesture) this.cancel();
        },
        { signal },
      );
    this.element.addEventListener(
      "keydown",
      (event) => {
        if (event.key === "Escape" && !event.isComposing && this.gesture) {
          event.preventDefault();
          event.stopPropagation();
          this.cancel();
        }
      },
      { signal },
    );
    window.addEventListener(
      "blur",
      () => {
        if (this.gesture) this.cancel();
      },
      { signal },
    );
  }
  setLocale(locale: "zh-CN" | "en-US"): void {
    this.element.setAttribute(
      "aria-label",
      locale === "zh-CN" ? "移动所选 PDF 对象" : "Move selected PDF object",
    );
    this.element.title =
      locale === "zh-CN"
        ? "拖动以移动对象，松手提交。按 Esc 取消拖动"
        : "Drag to move. Release to commit or press Escape to cancel.";
  }
  get dragging(): boolean {
    return this.gesture !== undefined;
  }
  show(page?: string, object?: string): void {
    if (this.selected?.page !== page || this.selected?.object !== object) {
      this.release();
    }
    this.selected = page && object ? { page, object } : undefined;
    this.render();
  }
  private valid(placement: PdfPlacement): boolean {
    return (
      Object.values(placement).every(
        (value) => Number.isFinite(value) && Math.abs(value) <= 14400,
      ) &&
      placement.width > 0 &&
      placement.height > 0
    );
  }
  syncPageGeometryIndex(binding: {
    readonly documentId: string;
    readonly revision: number;
    readonly layoutId: number;
  }): boolean {
    const current = this.geometryIndexCache.currentBinding;
    if (
      current &&
      (current.documentId !== binding.documentId ||
        current.revision !== binding.revision ||
        current.layoutId !== binding.layoutId)
    ) {
      this.geometryIndexCache.invalidate();
      return true;
    }
    return false;
  }
  setPageGeometryIndex(
    binding: PageGeometryBinding,
    index: ProtocolPageGeometryIndex,
  ): void {
    this.geometryIndexCache.set(binding, index);
  }
  invalidatePageGeometryIndex(page?: number): void {
    this.geometryIndexCache.invalidate(page);
  }
  private activeGeometryCache(): PageGeometryIndexCache {
    return this.options.geometryIndex?.() ?? this.geometryIndexCache;
  }
  private move(event: PointerEvent): void {
    const gesture = this.gesture;
    if (!gesture || gesture.pointer !== event.pointerId) return;
    const view = this.options.view();
    if (
      !view ||
      view.canvas !== gesture.view.canvas ||
      view.page !== gesture.view.page ||
      view.scale !== gesture.view.scale ||
      !view.canvas.isConnected ||
      (gesture.revision !== undefined &&
        this.options.revision !== undefined &&
        this.options.revision() !== gesture.revision) ||
      (gesture.layoutId !== undefined &&
        this.options.layoutId !== undefined &&
        this.options.layoutId() !== gesture.layoutId)
    ) {
      this.cancel();
      return;
    }
    event.preventDefault();
    event.stopPropagation();
    const bounds = view.canvas.getBoundingClientRect();
    const pagePoint = this.activeGeometryCache().screenToPage(
      event.clientX,
      event.clientY,
      { zoom: view.scale, originX: bounds.left, originY: bounds.top },
    );
    const local = this.localDrag.update(pagePoint.x, pagePoint.y);
    const dx = local ? local.dx : pagePoint.x - gesture.startX;
    const dy = local ? local.dy : pagePoint.y - gesture.startY;
    this.preview.update({
      ...this.options.placement(),
      x: gesture.x + dx,
      y: gesture.y + dy,
    });
  }
  private render(placement = this.options.placement()): void {
    const view = this.options.view();
    const host =
      view?.canvas.offsetParent instanceof HTMLElement
        ? view.canvas.offsetParent
        : view?.canvas.parentElement;
    if (
      !this.selected ||
      !view ||
      view.page !== this.selected.page ||
      !host ||
      !this.valid(placement)
    ) {
      this.element.remove();
      return;
    }
    if (this.element.parentElement !== host) host.append(this.element);
    Object.assign(this.element.style, {
      left: `${view.canvas.offsetLeft + placement.x * view.scale}px`,
      top: `${view.canvas.offsetTop + placement.y * view.scale}px`,
      width: `${placement.width * view.scale}px`,
      height: `${placement.height * view.scale}px`,
      transform: `rotate(${placement.rotation}deg)`,
    });
  }
  private release(): void {
    this.preview.finish();
    this.localDrag.cancel();
    const gesture = this.gesture;
    this.gesture = undefined;
    if (gesture && this.element.hasPointerCapture(gesture.pointer))
      this.element.releasePointerCapture(gesture.pointer);
  }
  cancel(): void {
    this.release();
    this.render();
    this.options.change();
  }
  dispose(): void {
    this.release();
    this.geometryIndexCache.clear();
    this.events.abort();
    this.selected = undefined;
    this.element.remove();
  }
}

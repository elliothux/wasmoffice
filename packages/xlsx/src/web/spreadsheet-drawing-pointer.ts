import type { CanvasSurface } from "@wasmoffice/web-core/canvas-surface";
import { GestureOverlay } from "@wasmoffice/web-core/gesture-overlay";
import {
  LocalDragPreview,
  PageGeometryIndexCache,
  type PageGeometryBinding,
  type ProtocolPageGeometryIndex,
} from "@wasmoffice/web-core/page-geometry-index";
import type { DrawRect } from "@wasmoffice/wasm/abi/drawing";
import type { XlsxQuery, XlsxViewport } from "../core/xlsx.js";
import type {
  XlsxClient,
  XlsxDrawingGesture,
  XlsxDrawingSelection,
} from "./xlsx.js";
import type { PointerHost } from "./spreadsheet-pointer.js";
import {
  PointerSelection,
  scrollPointerViewport,
  type PointerPoint,
} from "@wasmoffice/web-core/pointer-selection";
import {
  copySpreadsheetDrawing,
  cutSpreadsheetDrawing,
} from "./spreadsheet-clipboard.js";

import {
  allowsDrawingGesture,
  angleUnit,
  drawingDragDelta,
  drawingCorners,
  drawingPoint,
  paintDrawingSelection,
  normalizeDrawingRotation,
  type PointerRotation,
  rotationHandle,
  resizeHandles,
  visibleHandles,
  syncMoveButton,
  syncHandleButton,
  deleteDrawingObject,
  type DrawingTargetCache,
} from "./spreadsheet-drawing-geometry.js";

interface Gesture {
  object: string;
  sheet: string;
  handle: number;
  origin: PointerPoint;
  point: PointerPoint;
  revision: number;
  layout: number;
  scale: number;
  cancelled: boolean;
  selectOnly: boolean;
  ready: boolean;
  frame?: DrawRect | undefined;
  angle: number;
  viewport: NonNullable<XlsxDrawingGesture["viewport"]>;
  rotation?: PointerRotation;
}

export type ShapeTextSelection = {
  sheet: string;
  id: string;
  revision: number;
  text: string;
};

/** Core selection and candidate drawing; pointer input is handled here. */
export class SpreadsheetDrawingPointer {
  readonly geometryIndexCache = new PageGeometryIndexCache({
    objectTransformSpace: "page",
    tableBoundsSpace: "page",
  });
  private readonly localDrag = new LocalDragPreview();
  private geometryFetch:
    | { key: string; promise: Promise<ProtocolPageGeometryIndex | undefined> }
    | undefined;
  private geometryGeneration = 0;
  private geometrySheet: string | undefined;
  private readonly controls = document.createElement("div");
  private readonly targets = new Map<
    string,
    {
      button: HTMLButtonElement;
      pointer: PointerSelection;
      cache: DrawingTargetCache;
      abort(): void;
    }
  >();
  private textSelection: ShapeTextSelection | undefined;

  shapeText(id: string): string | undefined {
    const { query } = this.host.current();
    const text = this.textSelection;
    if (
      text?.id === id &&
      text.sheet === query.sheet &&
      text.revision === query.revision
    )
      return text.text;
  }

  async select(revision: number, layout: number, objectId: string | null) {
    const result = await this.client.execute({
      operation: "selectDrawingXlsx",
      revision,
      layout,
      objectId,
    });
    const { id, sheet, shapeText } = result;
    this.textSelection =
      id !== null && shapeText !== undefined
        ? { id, sheet, revision: result.revision, text: shapeText }
        : undefined;
    if (this.textSelection) this.host.shapeTextSelected(this.textSelection);
    return result;
  }

  private gesture: Gesture | undefined;
  private readonly overlay: GestureOverlay;
  private ending = false;
  constructor(
    private readonly surface: CanvasSurface,
    holder: HTMLElement,
    private readonly viewport: HTMLElement,
    private readonly client: XlsxClient,
    private readonly signal: AbortSignal,
    private readonly host: PointerHost,
  ) {
    this.overlay = new GestureOverlay(surface.canvas);
    holder.append(this.controls);
    window.addEventListener(
      "keydown",
      (event) => {
        if (event.key === "Escape" && this.holdingPointer) {
          event.preventDefault();
          event.stopPropagation();
          this.cancel();
        }
      },
      { signal, capture: true },
    );
    viewport.addEventListener(
      "scroll",
      () => {
        if (!this.ownsScroll()) this.cancel();
      },
      { signal },
    );
    viewport.addEventListener("wheel", () => this.cancel(), {
      signal,
      passive: true,
    });
    signal.addEventListener(
      "abort",
      () => {
        this.cancel();
        this.controls.remove();
      },
      { once: true },
    );
  }
  setLocale(locale: string): void {
    if (this.controls.lang === locale) return;
    this.controls.lang = locale;
    if (!this.controls.hidden) this.update();
  }
  get active(): boolean {
    return this.ending || this.gesture !== undefined;
  }
  private get holdingPointer(): boolean {
    return this.gesture !== undefined && !this.ending;
  }
  syncGeometryIndex(query: XlsxQuery, layout: XlsxViewport | undefined): void {
    const documentId = this.host.documentId?.() ?? "xlsx";
    const current = this.geometryIndexCache.currentBinding;
    if (
      !layout ||
      (this.geometrySheet !== undefined &&
        this.geometrySheet !== query.sheet) ||
      (current &&
        (current.documentId !== documentId ||
          current.revision !== query.revision ||
          current.layoutId !== layout.id))
    ) {
      this.invalidateGeometryIndex();
    }
    this.geometrySheet = query.sheet;
  }
  invalidateGeometryIndex(page?: number): void {
    this.geometryGeneration++;
    this.geometryFetch = undefined;
    this.geometryIndexCache.invalidate(page);
  }
  ensurePageGeometryIndex(
    page = 0,
  ): Promise<ProtocolPageGeometryIndex | undefined> {
    const { query, layout } = this.host.current();
    this.syncGeometryIndex(query, layout);
    if (!layout) return Promise.resolve(undefined);
    const binding: PageGeometryBinding = {
      documentId: this.host.documentId?.() ?? "xlsx",
      revision: query.revision,
      layoutId: layout.id,
      page,
    };
    const cached = this.geometryIndexCache.get(binding);
    if (cached) return Promise.resolve(cached);
    const fetcher = this.host.fetchPageGeometryIndex;
    if (!fetcher) return Promise.resolve(undefined);
    const key = `${binding.documentId}:${query.sheet}:${binding.revision}:${binding.layoutId}:${binding.page}`;
    if (this.geometryFetch?.key === key) return this.geometryFetch.promise;
    const generation = this.geometryGeneration;
    const sheet = query.sheet;
    const promise = fetcher(binding)
      .then((index) => {
        if (!index || generation !== this.geometryGeneration) return undefined;
        const latest = this.host.current();
        if (
          !latest.layout ||
          latest.query.sheet !== sheet ||
          latest.query.revision !== binding.revision ||
          index.revision !== binding.revision ||
          index.page !== binding.page
        ) {
          return undefined;
        }
        this.geometryIndexCache.set(
          { ...binding, layoutId: index.layoutId },
          index,
        );
        return index;
      })
      .catch(() => undefined)
      .finally(() => {
        if (this.geometryFetch?.promise === promise) {
          this.geometryFetch = undefined;
        }
      });
    this.geometryFetch = { key, promise };
    return promise;
  }
  ownsScroll(): boolean {
    const gesture = this.gesture;
    return (
      gesture !== undefined &&
      Math.abs(
        Math.abs(this.viewport.scrollLeft) / gesture.scale -
          gesture.viewport.scrollX,
      ) < 0.1 &&
      Math.abs(
        this.viewport.scrollTop / gesture.scale - gesture.viewport.scrollY,
      ) < 0.1
    );
  }
  private report(error: unknown): void {
    if (!this.signal.aborted) this.host.report(error);
  }
  private applyLocalSelection(selectedId: string | null): boolean {
    const { query, layout, scale } = this.host.current();
    if (
      !layout ||
      layout.revision !== query.revision ||
      layout.sheet !== query.sheet
    )
      return false;
    for (const item of layout.objects) item.selected = item.id === selectedId;
    this.surface.clearOverlay(scale);
    this.update();
    this.host.changed();
    return true;
  }
  private target(
    key: string,
    object: string,
    handle: number,
    regionIndex: number,
    label: string,
  ) {
    const known = this.targets.get(key);
    if (known) return known;
    const button = document.createElement("button");
    const scope = new AbortController();
    const abort = () => {
      this.signal.removeEventListener("abort", abort);
      scope.abort();
    };
    this.signal.addEventListener("abort", abort, { once: true });
    button.type = "button";
    button.setAttribute("aria-label", label);
    Object.assign(button.style, {
      position: "absolute",
      padding: "0",
      margin: "0",
      border: "0",
      background: handle ? "#2563eb" : "transparent",
      cursor: resizeHandles[handle - 1]?.cursor ?? "move",
      zIndex: handle ? "5" : "4",
      touchAction: "none",
    });
    this.controls.append(button);
    const pointer = new PointerSelection(
      button,
      this.viewport,
      scope.signal,
      async (point, initial, _extend, elapsed, shiftKey) => {
        if (initial) {
          const now = this.host.current();
          const target = now.layout?.objects.find((item) => item.id === object);
          if (
            !now.layout ||
            !target ||
            (handle && handle !== rotationHandle && target.canResize === false)
          )
            return;
          const sheet = now.query.sheet;
          const rect = this.surface.canvas.getBoundingClientRect();
          const region = target.regions[regionIndex] ?? target.regions[0];
          const gesture: Gesture = {
            object,
            sheet,
            handle,
            origin: point,
            point,
            revision: now.query.revision,
            layout: now.layout.id,
            scale: now.scale,
            cancelled: false,
            selectOnly: handle === 0 && target.canMove === false,
            ready: false,
            frame: region?.frame ?? region?.rect,
            angle: target.rotation ?? 0,
            viewport: {
              originX: (point.x - rect.left) / now.scale,
              originY: (point.y - rect.top) / now.scale,
              scrollX: Math.abs(this.viewport.scrollLeft) / now.scale,
              scrollY: this.viewport.scrollTop / now.scale,
            },
          };
          if (handle === rotationHandle) {
            if (!target.canRotate || !region) return;
            const frame = region.frame ?? region.rect;
            const initial = target.rotation ?? 0;
            gesture.rotation = {
              center: {
                x: rect.left + (frame.x + frame.width / 2) * now.scale,
                y: rect.top + (frame.y + frame.height / 2) * now.scale,
              },
              initial,
              current: initial,
              snap: shiftKey,
            };
          }
          const startPage = this.geometryIndexCache.screenToPage(
            point.x,
            point.y,
            { zoom: now.scale, originX: rect.left, originY: rect.top },
          );
          const frame = region?.frame ?? region?.rect;
          this.localDrag.begin(
            object,
            startPage.x,
            startPage.y,
            frame ? [1, 0, 0, 1, frame.x, frame.y] : undefined,
          );
          // Blurring a property field may commit it and cancel the previous gesture.
          button.focus({ preventScroll: true });
          this.gesture = gesture;
          this.host.changed();
          if (gesture.selectOnly) return;
          return this.host
            .run(async () => {
              await this.host.prepare();
              const current = this.host.current();
              if (gesture.cancelled || !current.layout) return;
              if (current.query.sheet !== sheet)
                throw new Error("Worksheet object target changed");
              gesture.revision = current.query.revision;
              gesture.layout = current.layout.id;
              gesture.ready = true;
              const selection = await this.select(
                gesture.revision,
                gesture.layout,
                object,
              );
              if (handle !== 0 && !allowsDrawingGesture(selection, handle)) {
                this.cancel();
                return;
              }
              if (gesture.rotation) {
                const rotation = selection.rotation ?? 0;
                gesture.rotation.initial = rotation;
                gesture.rotation.current = rotation;
              }
              if (handle === 0 && selection.canMove === false)
                gesture.selectOnly = true;
              if (
                !gesture.selectOnly &&
                !gesture.cancelled &&
                !this.signal.aborted
              )
                this.paint(selection, true);
            })
            .catch((error) => {
              this.cancel();
              this.report(error);
            });
        }
        const gesture = this.gesture;
        if (!gesture || gesture.selectOnly || gesture.cancelled) return;
        gesture.point = point;
        if (gesture.rotation) gesture.rotation.snap = shiftKey;
        if (!this.ending && !gesture.rotation)
          scrollPointerViewport(
            this.viewport,
            point,
            elapsed,
            performance.now(),
          );
        gesture.viewport.scrollX =
          Math.abs(this.viewport.scrollLeft) / gesture.scale;
        gesture.viewport.scrollY = this.viewport.scrollTop / gesture.scale;
        this.previewDrawing(gesture);
      },
      () =>
        !this.client.readOnly && !this.host.current().disabled && !this.active,
      async (cancelled, moved) => {
        const gesture = this.gesture;
        if (!gesture) return;
        if (cancelled) gesture.cancelled = true;
        this.ending = true;
        let published = false;
        try {
          await this.host.run(async () => {
            let selectedOnly = false;
            let committed:
              { query: XlsxQuery; drawing: XlsxViewport } | undefined;
            if (!gesture.cancelled && gesture.selectOnly && !gesture.ready) {
              await this.host.prepare();
              const { query, layout } = this.host.current();
              if (
                !gesture.cancelled &&
                layout &&
                query.sheet === gesture.sheet
              ) {
                await this.select(query.revision, layout.id, object);
                selectedOnly = true;
              }
            } else if (!gesture.cancelled && !gesture.selectOnly && moved) {
              const latest = this.host.current();
              if (
                !latest.layout ||
                latest.query.sheet !== gesture.sheet ||
                latest.query.revision !== gesture.revision ||
                latest.layout.id !== gesture.layout
              ) {
                this.localDrag.cancel();
                throw new Error(
                  "Worksheet drawing layout became stale before commit",
                );
              }
              const delta = drawingDragDelta(gesture);
              this.localDrag.updateDelta(delta.dx, delta.dy);
              const committedPreview = this.localDrag.commit();
              const finalDelta =
                !gesture.rotation && committedPreview
                  ? {
                      ...delta,
                      dx: committedPreview.dx,
                      dy: committedPreview.dy,
                    }
                  : delta;
              const result = await this.client.execute({
                operation: "drawingGestureXlsx",
                revision: gesture.revision,
                layout: gesture.layout,
                gesture: { handle, ...finalDelta, commit: true },
                profile: latest.profile,
              });
              if (result.query) {
                this.host.carryPictures?.(
                  gesture.revision,
                  result.query.revision,
                );
                if (result.drawing)
                  committed = { query: result.query, drawing: result.drawing };
                else this.host.assign(result.query);
              }
            } else if (!gesture.cancelled && !moved) {
              selectedOnly = true;
            }
            this.localDrag.cancel();
            this.gesture = undefined;
            this.ending = false;
            this.controls.style.opacity = "";
            if (
              committed &&
              (await this.host.applyDrawingCommit?.(
                committed.query,
                committed.drawing,
              ))
            ) {
              published = true;
              return;
            }
            if (committed) this.host.assign(committed.query);
            if (!selectedOnly || !this.applyLocalSelection(object))
              await this.host.render();
          });
        } catch (error) {
          this.report(error);
        } finally {
          this.overlay.paint(undefined, gesture.scale);
          this.localDrag.cancel();
          this.gesture = undefined;
          this.ending = false;
          this.controls.style.opacity = "";
          if (!published) this.host.changed();
        }
      },
      handle !== rotationHandle,
      handle === rotationHandle,
      true,
    );
    button.addEventListener(
      "keydown",
      (event) => {
        if (event.isComposing) return;
        if (event.key === "Escape") {
          event.preventDefault();
          event.stopPropagation();
          const current = this.host.current();
          if (current.disabled) return;
          const sheet = current.query.sheet;
          void this.host
            .run(async () => {
              await this.host.prepare();
              const { disabled, query, layout } = this.host.current();
              if (disabled || query.sheet !== sheet || !layout) return;
              await this.select(query.revision, layout.id, null);
              if (!this.applyLocalSelection(null)) await this.host.render();
            }, true)
            .catch((error) => this.report(error));
          this.host.focus();
          return;
        }
        if (
          (event.ctrlKey || event.metaKey) &&
          !event.altKey &&
          !event.shiftKey &&
          ["x", "c"].includes(event.key.toLowerCase())
        ) {
          event.preventDefault();
          event.stopPropagation();
          const cut = event.key.toLowerCase() === "x";
          if (
            this.holdingPointer ||
            this.host.current().disabled ||
            (cut && this.client.readOnly)
          )
            return;
          if (
            this.host
              .current()
              .layout?.objects.some(
                (item) => item.id === object && (item.slicer || item.timeline),
              )
          )
            return;
          const sheet = this.host.current().query.sheet;
          void this.host
            .run(async () => {
              await this.host.prepare();
              const now = this.host.current();
              if (
                now.disabled ||
                now.query.sheet !== sheet ||
                !now.layout?.objects.some((item) => item.id === object) ||
                (cut && this.client.readOnly)
              )
                return;
              if (cut)
                await cutSpreadsheetDrawing(
                  this.client,
                  this.host.current().query,
                  object,
                );
              else
                await copySpreadsheetDrawing(
                  this.client,
                  this.host.current().query,
                  object,
                  this.host.current().profile,
                );
            })
            .catch((error) => this.report(error));
          return;
        }
        const { key, shiftKey } = event;
        const step = shiftKey ? 10 : 1;
        const dx =
          key === "ArrowLeft" ? -step : key === "ArrowRight" ? step : 0;
        const dy = key === "ArrowUp" ? -step : key === "ArrowDown" ? step : 0;
        const backspace =
          key === "Backspace" &&
          !event.metaKey &&
          !event.ctrlKey &&
          !event.altKey &&
          !shiftKey;
        const remove = key === "Delete" || backspace;
        if (!dx && !dy && !remove) return;
        event.preventDefault();
        event.stopPropagation();
        const { query, layout, disabled } = this.host.current();
        const target = layout?.objects.find((item) => item.id === object);
        if (
          this.holdingPointer ||
          disabled ||
          this.client.readOnly ||
          !target ||
          (remove ? event.repeat : !allowsDrawingGesture(target, handle))
        )
          return;
        const sheet = query.sheet;
        void this.host
          .run(async () => {
            await this.host.prepare();
            const now = this.host.current();
            if (
              now.disabled ||
              this.client.readOnly ||
              now.query.sheet !== sheet
            )
              return;
            const target = now.layout?.objects.find(
              (item) => item.id === object,
            );
            const rotate = handle === rotationHandle;
            if (
              !now.layout ||
              !target ||
              ((handle || backspace) && !target.selected) ||
              (!remove && !allowsDrawingGesture(target, handle))
            )
              return;
            const selection = await this.select(
              now.query.revision,
              now.layout.id,
              object,
            );
            if (remove) {
              this.host.assign(
                await deleteDrawingObject(
                  this.client,
                  now.query.revision,
                  now.query.sheet,
                  target,
                  now.profile,
                ),
              );
              if (button.matches(":focus")) this.host.focus();
            } else {
              if (!allowsDrawingGesture(selection, handle)) return;
              const rotation = normalizeDrawingRotation(
                (selection.rotation ?? 0) +
                  Math.sign(dx || dy) * (shiftKey ? 15 : 1) * angleUnit,
              );
              const result = await this.client.execute({
                operation: "drawingGestureXlsx",
                revision: now.query.revision,
                layout: now.layout.id,
                gesture: rotate
                  ? { handle, dx: 0, dy: 0, rotation, commit: true }
                  : { handle, dx, dy, commit: true },
                profile: now.profile,
              });
              if (result.query) this.host.assign(result.query);
            }
            await this.host.render();
          })
          .catch((error) => this.report(error));
      },
      { signal: scope.signal },
    );
    button.addEventListener(
      "click",
      (event) => {
        if (
          (event.detail !== 0 && !this.client.readOnly) ||
          this.holdingPointer ||
          this.host.current().disabled
        )
          return;
        const sheet = this.host.current().query.sheet;
        void this.host
          .run(async () => {
            await this.host.prepare();
            const now = this.host.current();
            if (now.query.sheet !== sheet)
              throw new Error("Worksheet object target changed");
            if (now.layout) {
              await this.select(now.query.revision, now.layout.id, object);
              if (this.applyLocalSelection(object)) return;
            }
            await this.host.render();
          })
          .catch((error) => this.report(error));
      },
      { signal: scope.signal },
    );
    const entry = {
      button,
      pointer,
      cache: { label, shortcuts: "", styleKey: "" },
      abort,
    };
    this.targets.set(key, entry);
    return entry;
  }
  private paint(
    selection: XlsxDrawingSelection,
    preview = false,
    outline = true,
  ) {
    const { scale } = this.host.current();
    if (preview) this.controls.style.opacity = "0";
    paintDrawingSelection(
      this.surface.clearOverlay(scale),
      selection,
      scale,
      this.client.readOnly,
      preview,
      outline,
    );
  }
  private previewDrawing(gesture: Gesture): void {
    const initial = gesture.frame;
    if (!initial) return;
    const { dx, dy, rotation = gesture.angle } = drawingDragDelta(gesture);
    this.localDrag.updateDelta(dx, dy);
    const frame = { ...initial };
    const handle = resizeHandles[gesture.handle - 1];
    if (!gesture.handle) {
      frame.x += dx;
      frame.y += dy;
    } else if (handle) {
      const angle = (gesture.angle * Math.PI) / (angleUnit * 180);
      const c = Math.cos(angle),
        s = Math.sin(angle);
      const xDelta = dx * c + dy * s;
      const yDelta = -dx * s + dy * c;
      const horizontal = 2 * handle.x - 1;
      const vertical = 2 * handle.y - 1;
      frame.width = Math.max(0.1, frame.width + horizontal * xDelta);
      frame.height = Math.max(0.1, frame.height + vertical * yDelta);
      const centerX = (horizontal * (frame.width - initial.width)) / 2;
      const centerY = (vertical * (frame.height - initial.height)) / 2;
      frame.x += centerX * c - centerY * s - (frame.width - initial.width) / 2;
      frame.y +=
        centerX * s + centerY * c - (frame.height - initial.height) / 2;
    }
    this.overlay.paint(
      {
        points: drawingCorners(frame, rotation),
        handles: resizeHandles.map(({ x, y }) =>
          drawingPoint(frame, rotation, x, y),
        ),
      },
      gesture.scale,
    );
  }
  update(blocked = false, displayed?: XlsxViewport): boolean {
    this.controls.hidden = blocked;
    if (blocked) return true;
    if (this.active) {
      if (
        this.gesture?.ready &&
        this.host.current().layout?.id !== this.gesture.layout
      )
        this.cancel();
      return true;
    }
    const zh = this.controls.lang === "zh-CN";
    const readOnly = this.client.readOnly;
    const now = this.host.current(),
      layout = displayed ?? now.layout,
      seen = new Set<string>();
    let selected = false;
    if (layout && !this.viewport.hidden && !now.disabled)
      for (const [layer, object] of layout.objects.entries()) {
        if (object.selectable === false) continue;
        const ordinary =
          object.kind !== "chart" &&
          object.kind !== "slicer" &&
          object.kind !== "timeline";
        const canMove = !readOnly && object.canMove !== false;
        const action = canMove
          ? zh
            ? "移动对象"
            : "Move object"
          : zh
            ? "选择对象"
            : "Select object";
        const arrows = " ArrowLeft ArrowRight ArrowUp ArrowDown";
        let shortcuts = readOnly ? "Escape" : "Delete Backspace Escape";
        if (!object.slicer && !object.timeline) {
          if (!readOnly) shortcuts += " Control+X Meta+X";
          shortcuts += " Control+C Meta+C";
        }
        const rotation = ordinary ? (object.rotation ?? 0) : 0;
        const canRotate = ordinary && object.canRotate === true;
        for (const [index, region] of (
          object.timeline?.move ??
          object.slicer?.move ??
          object.regions
        ).entries()) {
          const key = `${object.id}:${index}:move`;
          const label = `${action} ${object.name}`;
          const entry = this.target(key, object.id, 0, index, label);
          const editablePanel =
            object.kind !== "slicer" && object.kind !== "timeline";
          seen.add(key);
          syncMoveButton(entry.button, entry.cache, {
            label,
            shortcuts:
              shortcuts +
              (canMove ? arrows : "") +
              (editablePanel && !readOnly ? " Shift+F10" : ""),
            drawingKind: editablePanel
              ? ordinary && object.kind !== "picture"
                ? "shape"
                : object.kind
              : undefined,
            drawingId: editablePanel ? object.id : undefined,
            canMove,
            selected: !!object.selected,
            rotation,
            layer,
            scale: now.scale,
            region,
          });
        }
        if (!object.selected) continue;
        selected = true;
        if (object.slicer || object.timeline || rotation || canRotate)
          this.paint(
            {
              revision: now.query.revision,
              sheet: now.query.sheet,
              id: object.id,
              regions: object.regions,
              rotation,
              canRotate,
              ...(object.canResize === false && { canResize: false }),
            },
            false,
            !!(object.slicer || object.timeline || rotation),
          );
        if (readOnly) continue;
        for (const {
          index,
          offset,
          handle,
          rotate,
          size,
          x,
          y,
        } of visibleHandles(
          object.regions,
          rotation,
          canRotate,
          now.scale,
          object.canResize !== false,
        )) {
          const key = `${object.id}:${index}:${offset}`;
          const label = rotate
            ? zh
              ? "旋转工作表对象"
              : "Rotate worksheet object"
            : zh
              ? `调整工作表对象大小（${handle.zh}）`
              : `Resize worksheet object ${handle.en}`;
          const entry = this.target(key, object.id, offset + 1, index, label);
          seen.add(key);
          syncHandleButton(entry.button, entry.cache, {
            label,
            shortcuts: shortcuts + arrows,
            x,
            y,
            size,
            scale: now.scale,
            zIndex: layout.objects.length + (offset < 4 || rotate ? 5 : 4),
            rotate,
            rotation,
            handle,
          });
        }
      }
    for (const [key, target] of this.targets)
      if (!seen.has(key)) {
        target.pointer.cancel();
        target.abort();
        target.button.remove();
        this.targets.delete(key);
      }
    return selected;
  }
  cancel(): void {
    this.localDrag.cancel();
    if (!this.gesture) return;
    this.gesture.cancelled = true;
    for (const target of this.targets.values()) target.pointer.finish(true);
  }
}

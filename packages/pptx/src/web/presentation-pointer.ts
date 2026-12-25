import type { GestureOutline } from "@wasmoffice/web-core/gesture-overlay";
import {
  LocalDragPreview,
  PageGeometryIndexCache,
  type PageGeometryBinding,
  type ProtocolPageGeometryIndex,
} from "@wasmoffice/web-core/page-geometry-index";
import {
  PresentationDragPreview,
  presentationGesturePreview,
  tableDividerLine,
} from "./presentation-gesture-preview.js";
import {
  tableDividerCursor,
  type PresentationTableHover,
} from "./presentation-table-hover.js";
import { rejectedTransformError } from "./presentation-input-error.js";
import {
  adjustmentHandleOffset,
  marqueeRect,
  marqueeSelectedObjects,
  presentationGestureKind,
  presentationHandle,
  resizeCursor,
  rotationHandle,
  type MarqueeRect,
} from "./presentation-marquee.js";
export { presentationGestureKind, presentationHandle };
import type {
  PptxHit,
  PptxObject,
  PptxPoint,
  PptxPointerPreview,
  PptxGeometry,
  PptxQuery,
  PptxSelection,
} from "../core/pptx.js";
import type { PptxClient } from "./pptx.js";
import {
  objectSelection,
  pointerSelection,
  samePresentationSelection,
} from "./presentation-selection.js";

export interface PresentationGesture {
  start: PptxPoint;
  kind:
    | "text"
    | "transform"
    | "connector"
    | "guide"
    | "adjustment"
    | "divider"
    | "marquee";
  anchor: number;
  handle: number;
  geometry?: PptxGeometry | undefined;
  lockAspect?: boolean;
  canSnap?: boolean;
  pictureNode?: string | undefined;
  groupRotation?: boolean;
  translationNode?: string | undefined;
  dragging?: true;
  cursor?: string;
  baseObjects?: readonly string[];
  line?: [PptxPoint, PptxPoint] | undefined;
  token?: { revision: number; id: number } | undefined;
}

interface GestureHost {
  state(): PptxQuery;
  geometry(): PptxGeometry | undefined;
  layoutId(): number;
  scale(): number;
  documentId?(): string;
  fetchPageGeometryIndex?(
    binding: PageGeometryBinding,
  ): Promise<ProtocolPageGeometryIndex | undefined>;
  select(selection: PptxSelection, signal?: AbortSignal): Promise<void>;
  focus(): void;
  changed(state: PptxQuery, relayout?: boolean): Promise<void>;
  enqueue(operation: () => Promise<void>): Promise<void>;
  setMarquee?(rect: MarqueeRect | undefined): void;
  setPreview(outline: GestureOutline | undefined): void;
  translateNode(id: string, offset: PptxPoint): boolean;
  canPreviewGroupRotation(): boolean;
  paintNative(
    preview?: PptxPointerPreview,
    pictureNode?: string,
  ): Promise<void>;
  fail(error: unknown): void;
  publish(): void;
}

/** Share the editor queue and core candidates across text, objects and guides. */
export class PresentationGestures {
  readonly geometryIndexCache = new PageGeometryIndexCache({
    objectTransformSpace: "object-local",
    tableBoundsSpace: "table-local",
  });
  private readonly localDrag = new LocalDragPreview();
  private gesture: PresentationGesture | undefined;
  private readonly nativePreview: PresentationDragPreview;
  private geometryFetch:
    | { key: string; promise: Promise<ProtocolPageGeometryIndex | undefined> }
    | undefined;
  private geometryGeneration = 0;
  constructor(
    private readonly client: PptxClient,
    private readonly profile: Record<string, string>,
    private readonly host: GestureHost,
  ) {
    this.nativePreview = new PresentationDragPreview(
      (command, signal) =>
        client.execute(command, { lane: "interactive", signal }),
      (preview) => {
        const gesture = this.gesture;
        return host.paintNative(
          preview,
          gesture?.handle ? gesture.pictureNode : undefined,
        );
      },
      (error) => {
        this.reset();
        host.fail(rejectedTransformError(error));
      },
    );
  }
  get dragging(): boolean {
    return this.gesture?.dragging === true || this.gesture?.token !== undefined;
  }
  get cursor(): string | undefined {
    return this.gesture?.cursor;
  }
  reset(restorePreview = true): void {
    const dragging = this.dragging;
    this.nativePreview.reset();
    this.localDrag.cancel();
    if (restorePreview) void this.host.paintNative().catch(this.host.fail);
    this.gesture = undefined;
    this.host.setMarquee?.(undefined);
    this.host.setPreview(undefined);
    if (dragging) this.host.publish();
  }
  syncGeometryIndex(state: PptxQuery, layoutId: number): void {
    const documentId = this.host.documentId?.() ?? "pptx";
    const current = this.geometryIndexCache.currentBinding;
    if (
      current &&
      (current.documentId !== documentId ||
        current.revision !== state.revision ||
        current.layoutId !== layoutId)
    ) {
      this.invalidateGeometryIndex();
    }
  }
  invalidateGeometryIndex(page?: number): void {
    this.geometryGeneration++;
    this.geometryFetch = undefined;
    this.geometryIndexCache.invalidate(page);
  }
  ensurePageGeometryIndex(
    slide = this.host.state().slide,
  ): Promise<ProtocolPageGeometryIndex | undefined> {
    const state = this.host.state();
    const layoutId = this.host.layoutId();
    this.syncGeometryIndex(state, layoutId);
    const pageIndex = Math.max(
      0,
      state.slides.findIndex((item) => item.id === slide),
    );
    const binding: PageGeometryBinding = {
      documentId: this.host.documentId?.() ?? "pptx",
      revision: state.revision,
      layoutId,
      page: pageIndex,
    };
    const cached = this.geometryIndexCache.get(binding);
    if (cached) return Promise.resolve(cached);
    const fetcher = this.host.fetchPageGeometryIndex;
    if (!fetcher) return Promise.resolve(undefined);
    const key = `${binding.documentId}:${binding.revision}:${binding.layoutId}:${binding.page}`;
    if (this.geometryFetch?.key === key) return this.geometryFetch.promise;
    const generation = this.geometryGeneration;
    const promise = fetcher(binding)
      .then((index) => {
        if (!index || generation !== this.geometryGeneration) return undefined;
        const latest = this.host.state();
        if (
          latest.revision !== binding.revision ||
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
  private displayedGeometry(state: PptxQuery): PptxGeometry | undefined {
    const geometry = this.host.geometry();
    return geometry?.revision === state.revision &&
      geometry.layoutId === this.host.layoutId()
      ? geometry
      : undefined;
  }
  updateHover(
    canvas: HTMLCanvasElement,
    tableHover: PresentationTableHover,
    point: PptxPoint,
  ): void {
    const state = this.host.state();
    const geometry = this.displayedGeometry(state);
    if (
      this.client.readOnly ||
      state.readOnlyReason ||
      this.gesture ||
      state.candidateId !== null ||
      !geometry
    ) {
      tableHover.clear();
      return;
    }
    const scale = this.host.scale();
    const handle = presentationHandle(geometry, state, point, scale);
    if (!handle) {
      tableHover.update(point, state, geometry.layoutId, scale);
      return;
    }
    tableHover.clear();
    if (handle === rotationHandle) canvas.style.cursor = "grab";
    else if (handle > adjustmentHandleOffset || geometry.handles.length === 2)
      canvas.style.cursor = "crosshair";
    else canvas.style.cursor = resizeCursor(geometry, handle) ?? "";
  }
  private enqueue(operation: () => Promise<void>): Promise<void> {
    return this.host.enqueue(async () => {
      try {
        await operation();
      } catch (error) {
        const gesture = this.gesture;
        const token = gesture?.token;
        this.reset();
        const rejected =
          token || (gesture?.dragging && gesture.kind !== "text")
            ? rejectedTransformError(error)
            : error;
        if (token && rejected !== error) {
          await this.host.changed(
            await this.client.execute({
              operation: "cancelPptx",
              revision: token.revision,
              candidateId: token.id,
            }),
            true,
          );
        }
        throw rejected;
      }
    });
  }
  prepareContextMenu(
    point: PptxPoint,
    signal: AbortSignal,
    finishingText: boolean,
  ): Promise<void> | undefined {
    if (signal.aborted || (!finishingText && !this.canSelectContextTarget()))
      return;
    return this.enqueue(async () => {
      if (signal.aborted || !this.canSelectContextTarget()) return;
      const state = this.host.state();
      const hit = await this.client.execute({
        operation: "hitPptx",
        layoutId: this.host.layoutId(),
        ...point,
        tolerance: Math.min(72, 4 / this.host.scale()),
      });
      if (signal.aborted) return;
      if (
        !state.selection.objects.includes(hit.object) &&
        (state.selection.mode === "object" || hit.object)
      ) {
        const selection = objectSelection(state, hit.object, false);
        if (!samePresentationSelection(state.selection, selection)) {
          await this.host.select(selection, signal);
          return;
        }
      }
      this.host.focus();
    });
  }
  private canSelectContextTarget(): boolean {
    const state = this.host.state();
    return (
      (state.selection.mode === "object" ||
        (state.selection.mode === "text" &&
          state.selection.anchor === state.selection.focus)) &&
      state.candidateId === null &&
      !this.gesture
    );
  }
  press(point: PptxPoint, text: boolean, extend: boolean): Promise<void> {
    return this.enqueue(async () => {
      const state = this.host.state(),
        scale = this.host.scale(),
        handle = text
          ? 0
          : presentationHandle(
              this.displayedGeometry(state),
              state,
              point,
              scale,
            );
      const tolerance = Math.min(72, 4 / scale);
      const nearGuide =
        !this.client.readOnly &&
        !text &&
        !extend &&
        state.guides.visible &&
        !state.guides.reason &&
        state.guides.items.some(
          ({ orientation, position }) =>
            Math.abs(position - (orientation === "horz" ? point.y : point.x)) <=
            Math.min(64, 4 / scale),
        );
      let hit: PptxHit | undefined;
      if (!handle) {
        const geometryIndex = await this.ensurePageGeometryIndex(state.slide);
        if (
          geometryIndex &&
          !text &&
          state.selection.mode !== "text" &&
          !nearGuide &&
          !state.readOnlyReason
        ) {
          const localTable = this.geometryIndexCache.hitTestTableCell(
            point.x,
            point.y,
            geometryIndex.page,
          );
          if (!localTable) {
            const slideById = new Map(
              state.objects.map((item) => [item.id, item]),
            );
            const activeSelection = state.selection.object
              ? slideById.get(state.selection.object)
              : undefined;
            const hasGroupContext =
              state.selection.mode === "object" &&
              Boolean(activeSelection?.parent);
            const visibleWithGeometry = state.objects.filter(
              (item) => !item.hidden && item.geometry !== null,
            );
            const visibleTargets = state.objects.filter(
              (item) => !item.hidden && item.canvasSelectable,
            );
            const indexCoversVisible =
              geometryIndex.objects.length === visibleWithGeometry.length;
            if (!hasGroupContext && indexCoversVisible) {
              const maxStrokeHalf = visibleTargets.reduce(
                (max, obj) =>
                  obj.appearance.stroke
                    ? Math.max(max, obj.appearance.width / 2)
                    : max,
                0,
              );
              const broadTolerance = tolerance + maxStrokeHalf;
              const broadObjects = this.geometryIndexCache.hitTestObjects(
                point.x,
                point.y,
                geometryIndex.page,
                broadTolerance,
              );
              const isExactObb = (obj: PptxObject): boolean => {
                if (
                  obj.parent ||
                  !obj.canvasSelectable ||
                  obj.connector ||
                  obj.textFrame.upright
                ) {
                  return false;
                }
                if (obj.kind === "image") {
                  return !obj.shapeAdjustments.preset;
                }
                if (obj.kind === "shape") {
                  const hasVisibleFill = Boolean(
                    obj.appearance.fill ||
                    obj.appearance.gradient ||
                    obj.appearance.imageFill,
                  );
                  return (
                    obj.shapeAdjustments.preset === "rect" && hasVisibleFill
                  );
                }
                return false;
              };
              const isSafeMissObject = (obj: PptxObject): boolean => {
                if (obj.geometry === null || obj.connector) return false;
                if (obj.textFrame.upright) return false;
                if (obj.kind === "group" || obj.kind === "diagram") {
                  return false;
                }
                if (obj.kind === "shape") {
                  return (
                    obj.shapeAdjustments.preset === "rect" ||
                    obj.shapeAdjustments.preset === "ellipse"
                  );
                }
                return obj.kind === "image" || obj.kind === "table";
              };
              if (broadObjects.length === 0) {
                if (visibleTargets.every(isSafeMissObject)) {
                  hit = {
                    object: "",
                    offset: 0,
                    readOnlyReason: "",
                    textReadOnlyReason: "",
                  };
                }
              } else if (
                broadObjects.every((candidate) => {
                  if (candidate.kind === "table") return false;
                  const slideObj = slideById.get(candidate.id);
                  return slideObj !== undefined && isExactObb(slideObj);
                })
              ) {
                const topExact = this.geometryIndexCache.hitTestObject(
                  point.x,
                  point.y,
                  geometryIndex.page,
                  0,
                );
                const slideObj = topExact
                  ? slideById.get(topExact.id)
                  : undefined;
                if (slideObj && isExactObb(slideObj)) {
                  hit = {
                    object: slideObj.id,
                    offset: 0,
                    readOnlyReason: slideObj.readOnlyReason,
                    textReadOnlyReason: slideObj.textReadOnlyReason,
                  };
                }
              }
            }
          }
        }
        if (!hit) {
          hit = await this.client.execute({
            operation: "hitPptx",
            layoutId: this.host.layoutId(),
            ...point,
            tolerance,
            text: text || state.selection.mode === "text",
          });
        }
      }
      if (
        !this.client.readOnly &&
        !text &&
        !extend &&
        hit &&
        state.guides.visible &&
        !state.guides.reason &&
        state.guides.items.some(
          ({ orientation, position }) =>
            Math.abs(position - (orientation === "horz" ? point.y : point.x)) <=
            Math.min(64, 4 / scale),
        ) &&
        !state.selection.objects.includes(hit.object)
      ) {
        const tolerance = Math.min(64, 4 / scale);
        const next = await this.client.execute({
          operation: "beginGuidePptx",
          revision: state.revision,
          ...point,
          tolerance,
        });
        if (next.candidateId !== null) {
          const guide = state.guides.items.findLast(
            ({ orientation, position }) =>
              Math.abs(
                position - (orientation === "horz" ? point.y : point.x),
              ) <= tolerance,
          );
          this.gesture = {
            start: point,
            kind: "guide",
            anchor: state.selection.anchor,
            handle: 0,
            line:
              guide?.orientation === "horz"
                ? [
                    { x: 0, y: guide.position },
                    { x: state.width, y: guide.position },
                  ]
                : guide && [
                    { x: guide.position, y: 0 },
                    { x: guide.position, y: state.height },
                  ],
            token: { revision: next.revision, id: next.candidateId },
          };
          this.localDrag.begin("guide", point.x, point.y);
          this.host.focus();
          return;
        }
      }
      if (!this.client.readOnly && !text && !extend && hit?.tableDivider) {
        if (
          state.selection.object !== hit.object ||
          state.selection.objects.length !== 1
        )
          await this.host.select(objectSelection(state, hit.object, false));
        else this.host.focus();
        const selected = this.host.state();
        const started = await this.client.execute({
          operation: "beginTableDividerPptx",
          revision: selected.revision,
          layoutId: this.host.layoutId(),
          ...point,
          tolerance: Math.min(72, 4 / scale),
        });
        if (started.candidateId === null)
          throw new Error("Missing table divider candidate");
        const object = selected.objects.find(
          (object) => object.id === hit.object,
        );
        const geometry = object?.geometry;
        this.gesture = {
          start: point,
          kind: "divider",
          anchor: 0,
          handle: 0,
          token: { revision: started.revision, id: started.candidateId },
          line: geometry
            ? tableDividerLine(geometry, point, hit.tableDivider)
            : undefined,
          cursor: tableDividerCursor(
            hit.tableDivider,
            state.objects.find((object) => object.id === hit.object),
          ),
        };
        this.localDrag.begin(hit.object, point.x, point.y);
        return;
      }
      const selection = hit
        ? pointerSelection(state, hit, handle, text, extend)
        : state.selection;
      if (samePresentationSelection(state.selection, selection))
        this.host.focus();
      else await this.host.select(selection);
      if (hit && !hit.object && !text) {
        this.gesture = {
          start: point,
          kind: "marquee",
          anchor: 0,
          handle: 0,
          cursor: "crosshair",
          baseObjects: extend ? state.selection.objects : [],
        };
        return;
      }
      const selected = this.host.state();
      const kind = presentationGestureKind(selected, handle);
      if (!kind) {
        this.reset();
        return;
      }
      const object =
        kind === "transform" && selected.selection.objects.length === 1
          ? selected.objects.find(
              (object) =>
                object.id === selected.selection.object && !object.parent,
            )
          : undefined;
      const pictureNode = object?.kind === "image" ? object.id : undefined;
      const standaloneShape =
        object?.kind === "shape" &&
        !selected.objects.some(
          ({ connector }) =>
            connector?.start?.target === object.id ||
            connector?.end?.target === object.id,
        );
      this.gesture = {
        start: point,
        kind,
        anchor: selection.anchor,
        handle,
        geometry: this.displayedGeometry(selected),
        canSnap:
          kind === "transform" &&
          handle !== rotationHandle &&
          selected.selection.objects.length === 1 &&
          (selected.guides.items.length > 0 ||
            selected.snapping.grid ||
            (selected.snapping.objects &&
              selected.objects.some(
                (object) =>
                  object.geometry &&
                  !object.hidden &&
                  object.id !== selected.selection.object,
              ))),
        lockAspect: selected.objects.some(
          (object) =>
            object.id === selected.selection.object && object.kind === "image",
        ),
        pictureNode,
        groupRotation:
          object?.kind === "group" &&
          handle === rotationHandle &&
          this.host.canPreviewGroupRotation(),
        translationNode: standaloneShape ? object.id : pictureNode,
      };
      const baseMatrix = object?.geometry?.matrix;
      this.localDrag.begin(
        object?.id ?? selected.selection.object,
        point.x,
        point.y,
        baseMatrix
          ? [
              baseMatrix.a,
              baseMatrix.b,
              baseMatrix.c,
              baseMatrix.d,
              baseMatrix.e,
              baseMatrix.f,
            ]
          : undefined,
      );
    });
  }
  private moving(point: PptxPoint, gesture: PresentationGesture): boolean {
    const dx = point.x - gesture.start.x;
    const dy = point.y - gesture.start.y;
    return (
      gesture.dragging === true ||
      (gesture.handle
        ? dx !== 0 || dy !== 0
        : Math.hypot(dx, dy) >= 2 / this.host.scale())
    );
  }
  preview(
    point: PptxPoint,
    snap: boolean,
    shift: boolean,
    center: boolean,
  ): boolean {
    const gesture = this.gesture;
    if (!gesture || !this.moving(point, gesture)) return false;
    if (gesture.kind === "text") return true;
    if (this.client.readOnly && gesture.kind !== "marquee") return false;
    if (!gesture.dragging) {
      gesture.dragging = true;
      this.host.publish();
    }
    this.localDrag.update(point.x, point.y);
    if (gesture.kind === "marquee") {
      this.host.setMarquee?.(marqueeRect(gesture.start, point));
    } else if (gesture.kind === "guide" || gesture.kind === "divider") {
      const line = gesture.line;
      if (line) {
        const [start, end] = line;
        const ax = end.x - start.x,
          ay = end.y - start.y;
        const length = Math.hypot(ax, ay);
        if (!length) return false;
        const normalX = -ay / length,
          normalY = ax / length;
        const displacement =
          (point.x - gesture.start.x) * normalX +
          (point.y - gesture.start.y) * normalY;
        const offset = ({ x, y }: PptxPoint) => ({
          x: x + displacement * normalX,
          y: y + displacement * normalY,
        });
        this.host.setPreview({ points: line.map(offset) });
      }
    } else {
      const geometry = gesture.geometry;
      if (geometry) {
        const translated =
          !gesture.handle &&
          gesture.translationNode &&
          this.host.translateNode(`object:${gesture.translationNode}`, {
            x: point.x - gesture.start.x,
            y: point.y - gesture.start.y,
          });
        if (translated) this.host.publish();
        else
          this.host.setPreview(
            presentationGesturePreview(
              geometry,
              gesture.handle,
              gesture.start,
              point,
              center,
              shift ||
                (gesture.handle !== rotationHandle && !!gesture.lockAspect),
            ),
          );
        const kind = gesture.kind;
        if (
          kind === "adjustment" ||
          kind === "connector" ||
          gesture.groupRotation ||
          (gesture.pictureNode && gesture.handle !== 0) ||
          (gesture.canSnap && snap)
        ) {
          this.nativePreview.update({
            operation: "previewPointerPptx",
            kind,
            revision: geometry.revision,
            layoutId: geometry.layoutId,
            dx: point.x - gesture.start.x,
            dy: point.y - gesture.start.y,
            handle:
              kind === "adjustment"
                ? gesture.handle - adjustmentHandleOffset
                : gesture.handle,
            ...(kind === "transform" && gesture.handle === rotationHandle
              ? { start: gesture.start }
              : {}),
            tolerance: snap ? Math.min(64, 6 / this.host.scale()) : 0,
            shift,
            center,
            profile: this.profile,
          });
        } else if (gesture.canSnap) {
          this.nativePreview.reset();
          void this.host.paintNative().catch(this.host.fail);
        }
      }
    }
    return false;
  }
  moveText(point: PptxPoint): Promise<void> {
    return this.enqueue(async () => {
      const gesture = this.gesture;
      const state = this.host.state();
      if (gesture?.kind !== "text" || !this.moving(point, gesture)) return;
      const hit = await this.client.execute({
        operation: "hitPptx",
        layoutId: this.host.layoutId(),
        ...point,
        tolerance: Math.min(72, 4 / this.host.scale()),
        text: true,
      });
      if (
        hit.object === state.selection.object &&
        hit.offset !== state.selection.focus
      ) {
        gesture.dragging = true;
        await this.host.select({
          ...state.selection,
          anchor: gesture.anchor,
          focus: hit.offset,
        });
      }
    });
  }
  release(
    point?: PptxPoint,
    snap = false,
    shift = false,
    center = false,
  ): Promise<void> {
    this.nativePreview.reset();
    return this.enqueue(async () => {
      const gesture = this.gesture;
      if (!gesture) return;
      if (gesture.kind === "text") {
        // A fast pointer-up can be queued before the pointer-down hit has settled.
        if (point && this.moving(point, gesture)) {
          const state = this.host.state();
          const hit = await this.client.execute({
            operation: "hitPptx",
            layoutId: this.host.layoutId(),
            ...point,
            tolerance: Math.min(72, 4 / this.host.scale()),
            text: true,
          });
          if (
            hit.object === state.selection.object &&
            hit.offset !== state.selection.focus
          )
            await this.host.select({
              ...state.selection,
              anchor: gesture.anchor,
              focus: hit.offset,
            });
        }
        this.reset();
        return;
      }
      const { start, token, kind } = gesture;
      const state = this.host.state();
      const moved = point && this.moving(point, gesture);
      if (kind === "marquee") {
        this.reset();
        if (moved && point) {
          const objects = marqueeSelectedObjects(
            state,
            marqueeRect(start, point),
            gesture.baseObjects,
          );
          if (objects.length)
            await this.host.select({
              slide: state.slide,
              mode: "object",
              object: objects[0]!,
              objects,
              anchor: 0,
              focus: 0,
            });
        }
        return;
      }
      if (!point || !moved || this.client.readOnly) {
        this.reset();
        if (token)
          await this.host.changed(
            await this.client.execute({
              operation: "cancelPptx",
              revision: token.revision,
              candidateId: token.id,
            }),
            true,
          );
        return;
      }
      gesture.dragging = true;
      const previewDelta =
        this.localDrag.update(point.x, point.y) && this.localDrag.commit();
      const dx = previewDelta ? previewDelta.dx : point.x - start.x;
      const dy = previewDelta ? previewDelta.dy : point.y - start.y;
      const revision = token?.revision ?? state.revision;
      gesture.token = undefined;
      const next =
        kind === "divider" && token
          ? await this.client.execute({
              operation: "commitPptxTableDivider",
              revision,
              candidateId: token.id,
              dx,
              dy,
              profile: this.profile,
            })
          : await this.client.execute({
              operation: "commitPptxDrag",
              revision,
              ...(token
                ? { candidateId: token.id }
                : {
                    kind:
                      kind === "connector" || kind === "adjustment"
                        ? kind
                        : "transform",
                  }),
              dx,
              dy,
              handle:
                kind === "adjustment"
                  ? gesture.handle - adjustmentHandleOffset
                  : gesture.handle,
              ...(kind === "transform" && gesture.handle === rotationHandle
                ? { start }
                : {}),
              tolerance: snap ? Math.min(64, 6 / this.host.scale()) : 0,
              shift,
              center,
              profile: this.profile,
            });
      this.reset(false);
      await this.host.changed(next, true);
    });
  }
}

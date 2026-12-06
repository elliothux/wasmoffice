import type { CommandQueue } from "@open-document/web-core/command-queue";
import {
  PresentationTableHover,
  tableDividerCursor,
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
import {
  bindViewportPinch,
  observeViewportSize,
} from "@open-document/web-core/viewport-zoom";
import type {
  PptxPoint,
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
  dragging?: true;
  cursor?: string;
  baseObjects?: readonly string[];
  sourceObjects?: PptxQuery["objects"];
  lastPreview?: {
    x: number;
    y: number;
    snap: boolean;
    shift: boolean;
    center: boolean;
  };
  token?: { revision: number; id: number };
}

interface GestureHost {
  state(): PptxQuery;
  geometry(): PptxGeometry | undefined;
  layoutId(): number;
  scale(): number;
  select(selection: PptxSelection, signal?: AbortSignal): Promise<void>;
  focus(): void;
  changed(state: PptxQuery, relayout?: boolean): Promise<void>;
  enqueue(operation: () => Promise<void>): Promise<void>;
  setMarquee?(rect: MarqueeRect | undefined): void;
}

/** Share the editor queue and core candidates across text, objects and guides. */
export class PresentationGestures {
  private gesture: PresentationGesture | undefined;
  constructor(
    private readonly client: PptxClient,
    private readonly profile: Record<string, string>,
    private readonly host: GestureHost,
  ) {}
  get dragging(): boolean {
    return this.gesture?.dragging === true || this.gesture?.token !== undefined;
  }
  get cursor(): string | undefined {
    return this.gesture?.cursor;
  }
  reset(): void {
    this.gesture = undefined;
    this.host.setMarquee?.(undefined);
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
        handle = presentationHandle(
          this.displayedGeometry(state),
          state,
          point,
          scale,
        );
      const hit = handle
        ? undefined
        : await this.client.execute({
            operation: "hitPptx",
            layoutId: this.host.layoutId(),
            ...point,
            tolerance: Math.min(72, 4 / scale),
            text: text || state.selection.mode === "text",
          });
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
        const next = await this.client.execute({
          operation: "beginGuidePptx",
          revision: state.revision,
          ...point,
          tolerance: Math.min(64, 4 / scale),
        });
        if (next.candidateId !== null) {
          this.gesture = {
            start: point,
            kind: "guide",
            anchor: state.selection.anchor,
            handle: 0,
            token: { revision: next.revision, id: next.candidateId },
          };
          await this.host.changed(next);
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
        this.gesture = {
          start: point,
          kind: "divider",
          anchor: 0,
          handle: 0,
          cursor: tableDividerCursor(
            hit.tableDivider,
            state.objects.find((object) => object.id === hit.object),
          ),
        };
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
      const kind = presentationGestureKind(this.host.state(), handle);
      if (!kind) {
        this.reset();
        return;
      }
      this.gesture = {
        start: point,
        kind,
        anchor: selection.anchor,
        handle,
      };
    });
  }
  move(
    point: PptxPoint,
    snap: boolean,
    shift = false,
    center = false,
  ): Promise<void> {
    return this.enqueue(() => this.moveNow(point, snap, shift, center));
  }
  private async moveNow(
    point: PptxPoint,
    snap: boolean,
    shift: boolean,
    center: boolean,
    releasing = false,
  ): Promise<void> {
    const gesture = this.gesture,
      state = this.host.state(),
      scale = this.host.scale();
    if (
      !gesture ||
      (!state.selection.object &&
        gesture.kind !== "guide" &&
        gesture.kind !== "marquee")
    )
      return;
    const dx = point.x - gesture.start.x,
      dy = point.y - gesture.start.y;
    // Handles already express drag intent. Keep the movement threshold for body clicks.
    if (!gesture.dragging) {
      const stationary = gesture.handle
        ? dx === 0 && dy === 0
        : Math.hypot(dx, dy) < 2 / scale;
      if (stationary) return;
    }
    if (gesture.kind === "marquee") {
      gesture.dragging = true;
      if (!releasing) this.host.setMarquee?.(marqueeRect(gesture.start, point));
      return;
    }
    if (gesture.kind === "text") {
      const hit = await this.client.execute({
        operation: "hitPptx",
        layoutId: this.host.layoutId(),
        ...point,
        tolerance: Math.min(72, 4 / scale),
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
    } else if (!this.client.readOnly) {
      const last = gesture.lastPreview;
      if (
        last &&
        last.x === point.x &&
        last.y === point.y &&
        last.snap === snap &&
        last.shift === shift &&
        last.center === center
      )
        return;
      gesture.dragging = true;
      if (gesture.kind === "divider") {
        if (!gesture.token) {
          const started = await this.client.execute({
            operation: "beginTableDividerPptx",
            revision: state.revision,
            layoutId: this.host.layoutId(),
            ...gesture.start,
            tolerance: Math.min(72, 4 / scale),
          });
          if (started.candidateId === null)
            throw new Error("Missing table divider candidate");
          gesture.token = {
            revision: started.revision,
            id: started.candidateId,
          };
        }
        const preview = await this.client.execute({
          operation: "previewTableDividerPptx",
          revision: gesture.token.revision,
          candidateId: gesture.token.id,
          dx,
          dy,
          profile: this.profile,
        });
        gesture.lastPreview = { ...point, snap, shift, center };
        if (!releasing) await this.host.changed(preview, true);
        return;
      }
      const token = gesture.token;
      const revision = token?.revision ?? state.revision;
      const coordinates = {
        revision,
        dx,
        dy,
        handle:
          gesture.kind === "adjustment"
            ? gesture.handle - adjustmentHandleOffset
            : gesture.handle,
        ...(gesture.kind === "transform" && gesture.handle === rotationHandle
          ? { start: gesture.start }
          : {}),
        tolerance: snap ? Math.min(64, 6 / scale) : 0,
        shift,
        center,
      };
      let next: number | (PptxQuery & { candidateId: number });
      if (
        !releasing &&
        (gesture.kind === "transform" || gesture.kind === "adjustment")
      ) {
        // Every preview is relative to the committed objects at pointer-down.
        // Keep that baseline when a later move returns an object to its source geometry.
        const source = (gesture.sourceObjects ??= state.objects);
        const target =
          gesture.kind === "transform"
            ? {
                operation: "previewTransformPptx" as const,
                ...(token
                  ? { candidateId: token.id }
                  : { kind: "transform" as const }),
              }
            : {
                operation: "previewAdjustmentPptx" as const,
                ...(token
                  ? { candidateId: token.id }
                  : { kind: "adjustment" as const }),
              };
        const { changedObjects, ...preview } = await this.client.execute({
          ...coordinates,
          ...target,
        });
        const updates = new Map(
          changedObjects.map((object) => [object.id, object]),
        );
        next = {
          ...preview,
          objects: source.map((object) => updates.get(object.id) ?? object),
        };
      } else {
        let target;
        if (token) target = { candidateId: token.id };
        else {
          if (gesture.kind === "guide")
            throw new Error("Missing guide gesture identity");
          target = { kind: gesture.kind };
        }
        const command = {
          ...coordinates,
          ...target,
          operation: "dragPptx" as const,
        };
        next = await this.client.execute(
          releasing ? { ...command, candidateOnly: true } : command,
        );
      }
      if (!token)
        gesture.token = {
          revision,
          id: typeof next === "number" ? next : next.candidateId,
        };
      gesture.lastPreview = { ...point, snap, shift, center };
      if (typeof next !== "number") await this.host.changed(next, true);
    }
  }
  release(
    point?: PptxPoint,
    snap = false,
    shift = false,
    center = false,
  ): Promise<void> {
    return this.enqueue(async () => {
      if (point) await this.moveNow(point, snap, shift, center, true);
      const gesture = this.gesture;
      if (gesture?.kind === "marquee") {
        const dragging = gesture.dragging;
        const start = gesture.start;
        const baseObjects = gesture.baseObjects ?? [];
        this.reset();
        if (dragging && point) {
          const state = this.host.state();
          const objects = marqueeSelectedObjects(
            state,
            marqueeRect(start, point),
            baseObjects,
          );
          if (objects.length) {
            await this.host.select({
              slide: state.slide,
              mode: "object",
              object: objects[0]!,
              objects,
              anchor: 0,
              focus: 0,
            });
          }
        }
        return;
      }
      if (!gesture?.token) {
        this.reset();
        return;
      }
      const next = await this.client.execute({
        revision: gesture.token.revision,
        candidateId: gesture.token.id,
        ...(!point || !gesture.dragging
          ? { operation: "cancelPptx" as const }
          : { operation: "finishPptx" as const, profile: this.profile }),
      });
      this.reset();
      await this.host.changed(next, true);
    });
  }
}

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
  private latestMove:
    | { point: PptxPoint; snap: boolean; shift: boolean; center: boolean }
    | undefined;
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
            if (this.active && this.gestures.cursor)
              this.canvas.style.cursor = this.gestures.cursor;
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
        this.latestMove = {
          point: host.point(event),
          snap: !event.altKey,
          shift: event.shiftKey,
          center: centeredResize(event),
        };
        this.schedule();
      },
      options,
    );
    const updateModifiers = (event: KeyboardEvent) => {
      const move = this.latestMove;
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
      this.latestMove = { point: move.point, snap, shift, center };
      this.schedule();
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
  private schedule(): void {
    if (this.moving || !this.active || !this.latestMove) return;
    const move = this.latestMove;
    this.moving = true;
    this.run(
      this.gestures
        .move(move.point, move.snap, move.shift, move.center)
        .finally(() => {
          this.moving = false;
          if (this.latestMove !== move) this.schedule();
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
    this.latestMove = undefined;
    if (id !== undefined && this.canvas.hasPointerCapture(id))
      this.canvas.releasePointerCapture(id);
    this.deferredResize?.();
    this.deferredResize = undefined;
  }
}

function centeredResize(event: MouseEvent | KeyboardEvent): boolean {
  return event.altKey || (event.ctrlKey && !/mac/i.test(navigator.platform));
}

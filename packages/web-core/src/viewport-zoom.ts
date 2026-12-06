import type { EditorSnapshot } from "./editor-state.js";

import type { PointerPoint } from "./pointer-selection.js";

interface ZoomEditor {
  getSnapshot(): EditorSnapshot;
  getMinimumZoom?(): number;
  setZoom(zoom: number): Promise<void>;
}

function canZoom(state: EditorSnapshot): boolean {
  return (
    !state.paused &&
    !state.stopped &&
    !state.closed &&
    !state.composition &&
    !state.draft
  );
}

/** Share the zoom and scroll anchor between touchscreen and trackpad pinch. */
export function bindViewportPinch(
  viewport: HTMLElement,
  editor: ZoomEditor,
  signal: AbortSignal,
  report: (error: Error) => void,
  cancelPointer: (event: PointerEvent) => void | Promise<void>,
  page?: HTMLElement,
  eventRoot: HTMLElement = viewport,
): void {
  let target:
    | { zoom: number; center: PointerPoint; anchor: PointerPoint | undefined }
    | undefined;
  let frame = 0;
  let painting = false;
  let takingOver = false;
  const touches = new Map<number, PointerEvent>();
  let pinch:
    { distance: number; zoom: number; anchor: PointerPoint } | undefined;

  function contentOrigin(): PointerPoint {
    if (page) {
      const { left, top } = page.getBoundingClientRect();
      return { x: left, y: top };
    }
    const bounds = viewport.getBoundingClientRect();
    return {
      x:
        (viewport.dir === "rtl" ? bounds.right : bounds.left) -
        viewport.scrollLeft,
      y: bounds.top - viewport.scrollTop,
    };
  }

  function contentPoint(center: PointerPoint, zoom: number): PointerPoint {
    const origin = contentOrigin();
    return { x: (center.x - origin.x) / zoom, y: (center.y - origin.y) / zoom };
  }

  function schedule() {
    if (frame || painting || takingOver || signal.aborted) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      void paint().catch((error: unknown) => {
        if (!signal.aborted)
          report(error instanceof Error ? error : new Error(String(error)));
      });
    });
  }

  async function paint() {
    const next = target;
    if (next === undefined || takingOver || signal.aborted) return;
    const state = editor.getSnapshot();
    if (!canZoom(state)) {
      target = undefined;
      return;
    }
    const anchor = next.anchor ?? contentPoint(next.center, state.zoom);
    painting = true;
    try {
      if (next.zoom !== state.zoom) await editor.setZoom(next.zoom);
      if (signal.aborted) return;
      const origin = contentOrigin();
      const zoom = editor.getSnapshot().zoom;
      // Keep the same document point under the moving fingers, even when the scale stays fixed.
      viewport.scrollBy(
        origin.x + anchor.x * zoom - next.center.x,
        origin.y + anchor.y * zoom - next.center.y,
      );
    } catch (error) {
      target = undefined;
      throw error;
    } finally {
      painting = false;
      if (target === next) target = undefined;
      if (target !== undefined) schedule();
    }
  }

  function requestZoom(
    zoom: number,
    center: PointerPoint,
    anchor?: PointerPoint,
  ) {
    const current = target?.zoom ?? editor.getSnapshot().zoom;
    // A viewport resize can leave the current zoom below the new fit.
    const next =
      zoom < 0.25
        ? Math.max(
            zoom,
            Math.min(0.25, current, editor.getMinimumZoom?.() ?? 0.25),
          )
        : Math.min(4, zoom);
    if (next === current && !anchor) return;
    target = { zoom: next, center, anchor };
    schedule();
  }

  // Capture before the format owner sees a second finger. Keep both contacts
  // captured across repaint and quarantine the surviving finger until it lifts.
  eventRoot.style.touchAction = "none";
  const options = { capture: true, signal };
  const suppress = (event: PointerEvent) => {
    event.preventDefault();
    event.stopImmediatePropagation();
  };
  const pair = () => {
    const [a, b] = touches.values();
    if (!a || !b) return;
    return {
      distance: Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY),
      x: (a.clientX + b.clientX) / 2,
      y: (a.clientY + b.clientY) / 2,
    };
  };
  eventRoot.addEventListener(
    "pointerdown",
    (event) => {
      if (event.pointerType !== "touch") return;
      if (pinch || takingOver) {
        suppress(event);
        return;
      }
      const state = editor.getSnapshot();
      if (!canZoom(state)) return;
      touches.set(event.pointerId, event);
      const sample = pair();
      if (!sample) return;
      suppress(event);
      pinch = {
        distance: Math.max(1, sample.distance),
        zoom: target?.zoom ?? state.zoom,
        anchor: contentPoint(sample, state.zoom),
      };
      takingOver = true;
      const first = touches.values().next().value!;
      let cancelled: void | Promise<void>;
      try {
        cancelled = cancelPointer(first);
        for (const id of touches.keys()) viewport.setPointerCapture(id);
      } catch (error) {
        cancelled = Promise.reject(error);
      }
      void Promise.resolve(cancelled).then(
        () => {
          takingOver = false;
          if (target !== undefined) schedule();
        },
        (error: unknown) => {
          takingOver = false;
          target = undefined;
          if (!signal.aborted)
            report(error instanceof Error ? error : new Error(String(error)));
        },
      );
    },
    options,
  );
  eventRoot.addEventListener(
    "pointermove",
    (event) => {
      if (event.pointerType !== "touch") return;
      if (pinch) suppress(event);
      if (!touches.has(event.pointerId)) return;
      touches.set(event.pointerId, event);
      if (!pinch) return;
      const sample = pair();
      if (sample)
        requestZoom(
          (pinch.zoom * sample.distance) / pinch.distance,
          sample,
          pinch.anchor,
        );
    },
    options,
  );
  const endTouch = (event: PointerEvent) => {
    if (event.pointerType !== "touch") return;
    if (pinch) suppress(event);
    if (!touches.delete(event.pointerId) || !pinch) return;
    if (!touches.size) pinch = undefined;
  };
  eventRoot.addEventListener("pointerup", endTouch, options);
  eventRoot.addEventListener("pointercancel", endTouch, options);

  eventRoot.addEventListener(
    "wheel",
    (event) => {
      if (
        pinch ||
        !event.ctrlKey ||
        event.defaultPrevented ||
        !event.cancelable
      )
        return;
      const state = editor.getSnapshot();
      if (!canZoom(state) || state.dragging) return;
      event.preventDefault();
      const pixels =
        event.deltaY *
        (event.deltaMode === 1
          ? 16
          : event.deltaMode === 2
            ? viewport.clientHeight
            : 1);
      requestZoom((target?.zoom ?? state.zoom) * Math.exp(-pixels / 100), {
        x: event.clientX,
        y: event.clientY,
      });
    },
    { passive: false, signal },
  );
  signal.addEventListener("abort", () => cancelAnimationFrame(frame), {
    once: true,
  });
}

/** Repaint when the scroll viewport changes, including when a sidebar opens. */
export function observeViewportSize(
  viewport: HTMLElement,
  signal: AbortSignal,
  paint: () => void,
) {
  let frame = 0;
  const schedule = () => {
    if (frame || signal.aborted) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      paint();
    });
  };
  const resize = new ResizeObserver(schedule);
  resize.observe(viewport);
  window.addEventListener("resize", schedule, { signal });
  signal.addEventListener(
    "abort",
    () => {
      cancelAnimationFrame(frame);
      resize.disconnect();
    },
    { once: true },
  );
  return schedule;
}

export function fitPageZoom(
  viewport: HTMLElement,
  widthPt: number,
  heightPt: number,
) {
  const fit = Math.min(
    viewport.clientWidth / widthPt,
    viewport.clientHeight / heightPt,
  );
  return fit > 0 ? Math.min(4, (fit * 72) / 96) : 1;
}

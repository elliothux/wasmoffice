import {
  bindViewportPinch,
  observeViewportSize,
} from "@open-document/web-core/viewport-zoom";
import { bindClipboard } from "@open-document/web-core/clipboard";
import type { EditorSnapshot } from "@open-document/web-core/editor-state";
import type { EditState } from "../core/foundation.js";

export interface DocumentWheelHost {
  available(): boolean;
  busy(): boolean;
  page(): number;
  pageCount(): number;
  goToPage(index: number, edge: "top" | "bottom"): Promise<void>;
}

const wheelFlipThreshold = 40;
const wheelFlipCooldownMs = 120;
const wheelBurstResetMs = 400;

function normalizeWheelDeltaY(
  event: WheelEvent,
  viewport: HTMLElement,
): number {
  if (event.deltaMode === WheelEvent.DOM_DELTA_LINE) return event.deltaY * 16;
  if (event.deltaMode === WheelEvent.DOM_DELTA_PAGE)
    return event.deltaY * Math.max(viewport.clientHeight, 400);
  return event.deltaY;
}

/** Smooth wheel-driven cross-page navigation at viewport top/bottom boundaries. */
export function bindDocumentWheel(
  eventTarget: HTMLElement,
  viewport: HTMLElement,
  signal: AbortSignal,
  host: DocumentWheelHost,
): void {
  let accumulator = 0;
  let lastEventTime = 0;
  let lastFlipTime = 0;
  let flipping = false;

  eventTarget.addEventListener(
    "wheel",
    (event) => {
      if (event.defaultPrevented || event.ctrlKey || event.metaKey) return;
      if (!host.available() || host.pageCount() <= 1) {
        accumulator = 0;
        return;
      }
      if (event.deltaY === 0 || Math.abs(event.deltaX) > Math.abs(event.deltaY))
        return;
      const deltaY = normalizeWheelDeltaY(event, viewport);
      const page = host.page();
      const pageCount = host.pageCount();
      const atTop = viewport.scrollTop <= 2;
      const atBottom =
        viewport.scrollTop + viewport.clientHeight >= viewport.scrollHeight - 2;
      const movingDown = deltaY > 0;
      const movingUp = deltaY < 0;
      const canFlipDown = movingDown && atBottom && page < pageCount - 1;
      const canFlipUp = movingUp && atTop && page > 0;
      if (!canFlipDown && !canFlipUp) {
        accumulator = 0;
        return;
      }
      event.preventDefault();
      const now = performance.now();
      if (flipping || host.busy() || now - lastFlipTime < wheelFlipCooldownMs) {
        accumulator = 0;
        return;
      }
      if (
        now - lastEventTime > wheelBurstResetMs ||
        (accumulator > 0 && deltaY < 0) ||
        (accumulator < 0 && deltaY > 0)
      ) {
        accumulator = 0;
      }
      lastEventTime = now;
      accumulator += deltaY;
      if (canFlipDown && accumulator >= wheelFlipThreshold) {
        accumulator = 0;
        lastFlipTime = now;
        flipping = true;
        void host
          .goToPage(page + 1, "top")
          .catch(() => {})
          .finally(() => {
            flipping = false;
          });
      } else if (canFlipUp && accumulator <= -wheelFlipThreshold) {
        accumulator = 0;
        lastFlipTime = now;
        flipping = true;
        void host
          .goToPage(page - 1, "bottom")
          .catch(() => {})
          .finally(() => {
            flipping = false;
          });
      }
    },
    { signal, passive: false },
  );
}

export interface DocumentViewportHost extends DocumentWheelHost {
  getSnapshot(): EditorSnapshot<EditState>;
  getMinimumZoom(): number;
  setZoom(zoom: number): Promise<void>;
  stop(error: Error): void;
  finishPointer(cancelled?: boolean): void;
  onResize(): void;
  readOnly(): boolean;
  copy(cut: boolean): Promise<void>;
  paste(text: string): Promise<void>;
  pasteRich(): void;
  composing(): boolean;
  onBlur(): void;
  onFocus(): void;
}

export function bindDocumentViewport(
  root: HTMLElement,
  viewport: HTMLElement,
  input: HTMLTextAreaElement,
  signal: AbortSignal,
  host: DocumentViewportHost,
): void {
  bindViewportPinch(
    viewport,
    {
      getSnapshot: host.getSnapshot,
      getMinimumZoom: host.getMinimumZoom,
      setZoom: host.setZoom,
    },
    signal,
    host.stop,
    () => host.finishPointer(true),
  );
  bindDocumentWheel(root, viewport, signal, host);
  observeViewportSize(root, signal, host.onResize);
  bindClipboard(
    input,
    signal,
    (cut) => {
      if (!cut || !host.readOnly()) void host.copy(cut).catch(() => {});
    },
    (text) => {
      if (!host.readOnly()) void host.paste(text).catch(() => {});
    },
    host.stop,
    host.composing,
    () => false,
    host.pasteRich,
  );
  input.addEventListener("blur", host.onBlur, { signal });
  input.addEventListener("focus", host.onFocus, { signal });
}

export function scrollDocxPageEdge(
  viewport: HTMLElement,
  edge: "top" | "bottom" | undefined,
): void {
  if (edge === "top") viewport.scrollTop = 0;
  else if (edge === "bottom")
    viewport.scrollTop = Math.max(
      0,
      viewport.scrollHeight - viewport.clientHeight,
    );
}

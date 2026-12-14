import type {
  XlsxPane,
  XlsxQuery,
  XlsxSplitPane,
  XlsxSplitEdit,
  XlsxSplitScroll,
  XlsxViewport,
} from "../core/xlsx.js";

type SplitHost = {
  refresh(): void;
  resize(change: XlsxSplitEdit): void;
};

const splitWindows = new WeakMap<HTMLElement, SplitWindow>();

function savedPaneKey(query: XlsxQuery): string {
  return JSON.stringify([query.sheet, query.split]);
}

class SplitWindow {
  private layout: XlsxViewport | undefined;
  private scale = 1;
  private key = "";
  private saved: XlsxSplitPane | null = null;
  private scroll: XlsxSplitScroll | undefined;
  private readonly vertical: HTMLElement;
  private readonly horizontal: HTMLElement;

  constructor(
    private readonly viewport: HTMLElement,
    private readonly holder: HTMLElement,
    signal: AbortSignal,
    host: SplitHost,
  ) {
    this.vertical = this.divider("vertical", signal, host);
    this.horizontal = this.divider("horizontal", signal, host);
    viewport.addEventListener(
      "wheel",
      (event) => {
        const split = this.layout?.split;
        if (!split || !this.scroll || event.ctrlKey || event.metaKey) return;
        const pane = this.paneAt(event.clientX, event.clientY);
        const divisor =
          event.deltaMode === 1 ? 1 / 16 : event.deltaMode === 2 ? 1 / 120 : 1;
        const dx =
          (event.shiftKey && event.deltaX === 0 ? event.deltaY : event.deltaX) /
          divisor;
        const dy = (event.shiftKey ? 0 : event.deltaY) / divisor;
        if (!dx && !dy) return;
        const right = pane.endsWith("Right");
        const bottom = pane.startsWith("bottom");
        event.preventDefault();
        this.scroll = {
          ...this.scroll,
          rightScroll: right
            ? Math.max(
                0,
                this.scroll.rightScroll +
                  (this.layout?.rtl ? -dx : dx) / this.scale,
              )
            : this.scroll.rightScroll,
          bottomScroll: bottom
            ? Math.max(0, this.scroll.bottomScroll + dy / this.scale)
            : this.scroll.bottomScroll,
        };
        viewport.scrollBy(right ? 0 : dx, bottom ? 0 : dy);
        host.refresh();
      },
      { signal, passive: false },
    );
    viewport.addEventListener(
      "pointerdown",
      (event) => {
        if (
          !this.scroll ||
          event.button !== 0 ||
          event.target === this.vertical ||
          event.target === this.horizontal
        )
          return;
        const activePane = this.paneAt(event.clientX, event.clientY);
        if (activePane === this.scroll.activePane) return;
        this.scroll = { ...this.scroll, activePane };
        host.refresh();
      },
      { signal, capture: true },
    );
  }

  request(query: XlsxQuery): XlsxSplitScroll | undefined {
    return this.key === savedPaneKey(query) ? this.scroll : undefined;
  }

  apply(query: XlsxQuery, layout: XlsxViewport, scale: number): void {
    this.key = savedPaneKey(query);
    this.saved = query.split;
    this.layout = layout;
    this.scale = scale;
    const split = layout.split;
    this.scroll = split
      ? {
          rightScroll: split.rightScroll,
          bottomScroll: split.bottomScroll,
          activePane: split.activePane,
        }
      : undefined;
    const x = (layout.headerWidth + (split?.x ?? 0)) * scale;
    this.vertical.hidden = !split?.x;
    this.vertical.style.left = `${(layout.rtl ? this.viewport.clientWidth - x : x) - 3}px`;
    this.vertical.style.height = `${this.viewport.clientHeight}px`;
    this.horizontal.hidden = !split?.y;
    this.horizontal.style.top = `${(layout.headerHeight + (split?.y ?? 0)) * scale - 3}px`;
    this.horizontal.style.width = `${this.viewport.clientWidth}px`;
    for (const [handle, value] of [
      [this.vertical, query.split?.xSplit],
      [this.horizontal, query.split?.ySplit],
    ] as const) {
      handle.tabIndex = query.splitEditReason ? -1 : 0;
      handle.setAttribute("aria-disabled", String(!!query.splitEditReason));
      handle.setAttribute("aria-valuenow", String((value ?? 0) / 20));
    }
  }

  private paneAt(x: number, y: number): XlsxPane {
    const layout = this.layout;
    if (!layout?.split) return "topLeft";
    const { split, rtl, headerWidth, headerHeight } = layout;
    const bounds = this.holder.getBoundingClientRect();
    const column = (rtl ? bounds.right - x : x - bounds.left) / this.scale;
    const row = (y - bounds.top) / this.scale;
    const right = split.x > 0 && column >= headerWidth + split.x;
    const bottom = split.y > 0 && row >= headerHeight + split.y;
    return bottom
      ? right
        ? "bottomRight"
        : "bottomLeft"
      : right
        ? "topRight"
        : "topLeft";
  }

  private divider(
    axis: "vertical" | "horizontal",
    signal: AbortSignal,
    host: SplitHost,
  ): HTMLElement {
    const element = this.holder.ownerDocument.createElement("div");
    const vertical = axis === "vertical";
    const property = vertical ? "left" : "top";
    element.hidden = true;
    element.setAttribute("role", "separator");
    element.setAttribute("aria-orientation", axis);
    element.setAttribute(
      "aria-label",
      vertical ? "Vertical split" : "Horizontal split",
    );
    element.setAttribute("aria-valuemin", "0");
    Object.assign(element.style, {
      position: "absolute",
      left: "0",
      top: "0",
      zIndex: "4",
      width: vertical ? "6px" : "0",
      height: vertical ? "0" : "6px",
      background: "rgba(100, 116, 139, 0.55)",
      cursor: vertical ? "col-resize" : "row-resize",
      touchAction: "none",
    });
    const resize = (point: number) => {
      const layout = this.layout;
      if (
        !layout?.split ||
        !this.saved ||
        element.getAttribute("aria-disabled") === "true"
      )
        return;
      const header = vertical ? layout.headerWidth : layout.headerHeight;
      const length = vertical
        ? this.viewport.clientWidth
        : this.viewport.clientHeight;
      const twips = Math.round(
        Math.max(0, Math.min((length - 16) / this.scale - header, point)) * 20,
      );
      host.resize({
        action: "splitPanes",
        xSplit: vertical ? twips : this.saved.xSplit,
        ySplit: vertical ? this.saved.ySplit : twips,
      });
    };
    let drag: { id: number; original: string } | undefined;
    element.addEventListener(
      "pointerdown",
      (event) => {
        if (
          event.button !== 0 ||
          element.getAttribute("aria-disabled") === "true"
        )
          return;
        event.preventDefault();
        event.stopPropagation();
        drag = { id: event.pointerId, original: element.style[property] };
        element.setPointerCapture(event.pointerId);
      },
      { signal },
    );
    element.addEventListener(
      "pointermove",
      (event) => {
        if (drag?.id !== event.pointerId) return;
        const bounds = this.holder.getBoundingClientRect();
        element.style[property] =
          `${(vertical ? event.clientX - bounds.left : event.clientY - bounds.top) - 3}px`;
      },
      { signal },
    );
    element.addEventListener(
      "pointerup",
      (event) => {
        if (!drag || drag.id !== event.pointerId) return;
        element.style[property] = drag.original;
        drag = undefined;
        const bounds = this.holder.getBoundingClientRect();
        const layout = this.layout;
        if (!layout) return;
        const pixels = vertical
          ? layout.rtl
            ? bounds.right - event.clientX
            : event.clientX - bounds.left
          : event.clientY - bounds.top;
        resize(
          pixels / this.scale -
            (vertical ? layout.headerWidth : layout.headerHeight),
        );
      },
      { signal },
    );
    element.addEventListener(
      "lostpointercapture",
      () => {
        if (drag) element.style[property] = drag.original;
        drag = undefined;
      },
      { signal },
    );
    element.addEventListener(
      "keydown",
      (event) => {
        const position = vertical
          ? this.layout?.split?.x
          : this.layout?.split?.y;
        const key = vertical
          ? ["ArrowLeft", "ArrowRight"]
          : ["ArrowUp", "ArrowDown"];
        const direction = key.indexOf(event.key);
        if (position === undefined || direction < 0) return;
        event.preventDefault();
        event.stopPropagation();
        const flipped = vertical && this.layout?.rtl ? -1 : 1;
        resize(position + (direction === 0 ? -8 : 8) * flipped);
      },
      { signal },
    );
    this.holder.append(element);
    return element;
  }
}

export function bindSplitPanes(
  viewport: HTMLElement,
  holder: HTMLElement,
  signal: AbortSignal,
  host: SplitHost,
): void {
  splitWindows.set(viewport, new SplitWindow(viewport, holder, signal, host));
}

export function splitViewportScroll(viewport: HTMLElement, query: XlsxQuery) {
  return splitWindows.get(viewport)?.request(query);
}

export function presentSplitPanes(
  viewport: HTMLElement,
  query: XlsxQuery,
  layout: XlsxViewport,
  scale: number,
) {
  splitWindows.get(viewport)?.apply(query, layout, scale);
}

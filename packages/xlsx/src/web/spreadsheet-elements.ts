import { prepareGridInput } from "./spreadsheet-input.js";
import type { CanvasSurface } from "@wasmoffice/web-core/canvas-surface";
import type { XlsxViewport } from "../core/xlsx.js";
import { bindSplitPanes } from "./spreadsheet-split.js";

export function observeGridViewport(
  viewport: HTMLElement,
  input: HTMLElement,
  signal: AbortSignal,
  current: () => {
    layout: XlsxViewport | undefined;
    scale: number;
    drawingScroll: boolean;
  },
  render: () => void,
): ResizeObserver {
  const options = { signal };
  viewport.addEventListener(
    "focus",
    () => input.focus({ preventScroll: true }),
    options,
  );
  viewport.addEventListener(
    "scroll",
    () => {
      const { layout, scale, drawingScroll } = current();
      if (!drawingScroll && gridScrollChanged(viewport, layout, scale))
        render();
    },
    options,
  );
  const resize = new ResizeObserver(render);
  resize.observe(viewport);
  window.addEventListener("resize", render, options);
  return resize;
}

/** Move the viewport one step while a captured drag is held at its edge. */
export function scrollGridEdge(
  viewport: HTMLElement,
  x: number,
  y: number,
): boolean {
  const rect = viewport.getBoundingClientRect();
  const step = (value: number, start: number, end: number) =>
    value < start + 24 ? -16 : value > end - 24 ? 16 : 0;
  const dx = step(x, rect.left, rect.right);
  const dy = step(y, rect.top, rect.bottom);
  if (!dx && !dy) return false;
  const left = viewport.scrollLeft;
  const top = viewport.scrollTop;
  viewport.scrollBy(dx, dy);
  return left !== viewport.scrollLeft || top !== viewport.scrollTop;
}

function gridScrollX(viewport: HTMLElement, scale: number): number {
  return ((viewport.dir === "rtl" ? -1 : 1) * viewport.scrollLeft) / scale;
}

export function gridScrollChanged(
  viewport: HTMLElement,
  layout: Pick<XlsxViewport, "scrollX" | "scrollY"> | undefined,
  scale: number,
): boolean {
  return (
    !layout ||
    Math.abs(gridScrollX(viewport, scale) - layout.scrollX) > 0.1 ||
    Math.abs(viewport.scrollTop / scale - layout.scrollY) > 0.1
  );
}

export function prepareGridViewport(
  viewport: HTMLElement,
  rtl: boolean,
  scrollX: number,
  scale: number,
) {
  const direction = rtl ? "rtl" : "ltr";
  if (viewport.dir !== direction) {
    viewport.dir = direction;
    viewport.scrollLeft = (rtl ? -1 : 1) * scrollX * scale;
  }
  return {
    scrollX: gridScrollX(viewport, scale),
    scrollY: viewport.scrollTop / scale,
    width: Math.max(120, viewport.clientWidth / scale),
    height: Math.max(60, viewport.clientHeight / scale),
  };
}

export function updateGridScroll(
  viewport: HTMLElement,
  spacer: HTMLElement,
  layout: XlsxViewport,
  scale: number,
): void {
  spacer.style.width = `${(layout.extentWidth + layout.headerWidth) * scale}px`;
  spacer.style.height = `${(layout.extentHeight + layout.headerHeight) * scale}px`;
  viewport.scrollLeft = (layout.rtl ? -1 : 1) * layout.scrollX * scale;
  viewport.scrollTop = layout.scrollY * scale;
}

export function setGridLocale(
  container: HTMLElement,
  viewport: HTMLElement,
  locale: string,
): void {
  const zh = locale === "zh-CN";
  container.lang = locale;
  container.setAttribute(
    "aria-label",
    zh ? "电子表格编辑器" : "Spreadsheet editor",
  );
  viewport.setAttribute("aria-label", zh ? "工作表单元格" : "Worksheet cells");
}

export function createGridElements(
  root: HTMLElement,
  surface: CanvasSurface,
  printView: { element: HTMLElement },
  signal: AbortSignal,
  split: Parameters<typeof bindSplitPanes>[3],
) {
  const container = document.createElement("div");
  const viewport = document.createElement("div");
  const holder = document.createElement("div");
  const spacer = document.createElement("div");
  const input = document.createElement("textarea");
  const semantics = document.createElement("div");
  Object.assign(container.style, {
    display: "flex",
    flexDirection: "column",
    flex: "1",
    minHeight: "0",
    // Give the fixed cell editor a containing block outside the scrollport.
    contain: "layout",
  });
  container.setAttribute("role", "region");
  viewport.setAttribute("role", "grid");
  viewport.setAttribute("aria-multiselectable", "true");
  setGridLocale(container, viewport, "en-US");
  viewport.tabIndex = 0;
  viewport.setAttribute("data-wasmoffice-canvas-input", "");
  Object.assign(viewport.style, {
    position: "relative",
    overflow: "auto",
    flex: "1",
    minHeight: "0",
    width: "100%",
  });
  Object.assign(holder.style, {
    position: "sticky",
    left: "0",
    right: "0",
    top: "0",
    height: "0",
    zIndex: "1",
    direction: "ltr",
  });
  Object.assign(surface.canvas.style, {
    position: "absolute",
    left: "0",
    top: "0",
  });
  prepareGridInput(input);
  Object.assign(semantics.style, {
    position: "absolute",
    top: "0",
    left: "0",
    width: "1px",
    height: "1px",
    overflow: "hidden",
    clipPath: "inset(50%)",
  });
  semantics.setAttribute("role", "rowgroup");
  holder.append(surface.canvas, surface.overlay, input);
  bindSplitPanes(viewport, holder, signal, split);
  viewport.append(holder, spacer, semantics);
  container.append(viewport, printView.element);
  root.append(container);
  return { container, viewport, holder, spacer, input, semantics };
}

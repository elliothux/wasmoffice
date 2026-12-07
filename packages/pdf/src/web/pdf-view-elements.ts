import type { PdfHit } from "../core/pdf.js";
import type { PdfCanvas } from "./pdf-canvas.js";
import { pdfPageLabel, readingWidth } from "./pdf-reading.js";
import { bindViewportPinch } from "@wasmoffice/web-core/viewport-zoom";
import { bindPdfKeyboard } from "./pdf-keyboard.js";
import type { PdfView } from "./pdf-view.js";
import type { PdfViewHooks } from "./pdf-viewer-state.js";

export function protectedPdfInput(hooks: PdfViewHooks): boolean {
  const input = hooks.inputState?.();
  return !!(
    input &&
    (input.draft || input.composition || input.dragging || input.applying)
  );
}

export function isPdfAnnotationHit(view: PdfView, hit: PdfHit): boolean {
  return (
    !view.client.readOnly &&
    !view.paused &&
    !view.recoveryNeeded &&
    !view.closing &&
    hit.layoutId === view.layout?.id &&
    hit.revision === view.state.revision &&
    hit.page === view.state.page &&
    (hit.annotation === null ||
      view.state.annotations.some(
        ({ id, page }) => id === hit.annotation && page === hit.page,
      ))
  );
}

export function createPdfViewElements(surface: PdfCanvas) {
  const element = document.createElement("section");
  const viewport = document.createElement("div");
  const semantics = document.createElement("pre");
  Object.assign(element.style, {
    display: "flex",
    flexDirection: "column",
    flex: "1",
    minHeight: "0",
  });
  viewport.tabIndex = 0;
  viewport.setAttribute("data-wasmoffice-canvas-input", "");
  viewport.setAttribute("role", "group");
  Object.assign(viewport.style, {
    position: "relative",
    flex: "1",
    minHeight: "0",
    maxWidth: "100%",
    overflow: "auto",
    scrollbarGutter: "stable",
    touchAction: "none",
  });
  viewport.append(surface.canvas, surface.overlay);
  Object.assign(semantics.style, {
    position: "absolute",
    width: "1px",
    height: "1px",
    overflow: "hidden",
    clipPath: "inset(50%)",
    whiteSpace: "pre-wrap",
  });
  const setLocale = (locale: "zh-CN" | "en-US") => {
    if (viewport.lang === locale) return;
    viewport.lang = locale;
    const zh = locale === "zh-CN";
    element.setAttribute("aria-label", zh ? "PDF 文档" : "PDF document");
    viewport.setAttribute(
      "aria-label",
      zh
        ? "PDF 页面，按 Page Up 或 Page Down 翻页"
        : "PDF page; Page Up and Page Down navigate pages",
    );
    semantics.setAttribute(
      "aria-label",
      zh ? "按内容顺序排列的 PDF 页面文字" : "PDF page text in content order",
    );
    viewport
      .querySelectorAll("section[data-pdf-page]")
      .forEach((host, index) =>
        host.setAttribute("aria-label", pdfPageLabel(locale, index + 1)),
      );
  };
  setLocale("en-US");
  element.append(viewport, semantics);
  return { element, viewport, semantics, setLocale };
}

export function pdfAvailableWidth(
  root: HTMLElement,
  viewport: HTMLElement,
): number {
  const { paddingLeft, paddingRight } = getComputedStyle(root);
  return Math.max(
    0,
    root.clientWidth -
      parseFloat(paddingLeft) -
      parseFloat(paddingRight) -
      (viewport.offsetWidth - viewport.clientWidth),
  );
}

export function fitPdfWidth(
  view: PdfView,
  root: HTMLElement,
  mode: "single" | "continuous" | "double",
): number {
  const available = pdfAvailableWidth(root, view.viewport);
  if (available <= 0) return 1;
  if (mode !== "single") return readingWidth(view.state.pages, mode, available);

  const widthPt = view.layout?.regions[0]?.width;
  return widthPt ? Math.min(1, available / ((widthPt * 96) / 72)) : 1;
}

export function bindPdfViewInput(
  view: PdfView,
  zoomEditor: Parameters<typeof bindViewportPinch>[1],
  signal: AbortSignal,
  start: (event: PointerEvent) => boolean,
  move: (event: PointerEvent, released: boolean, click: boolean) => void,
  cancel: () => void,
): void {
  const { viewport } = view;
  let pointer: number | undefined;
  let originX = 0;
  let originY = 0;
  let click = false;
  const options = { signal };
  const track = ({ clientX, clientY }: PointerEvent) => {
    if (Math.hypot(clientX - originX, clientY - originY) > 4) click = false;
  };
  const release = (id: number) => {
    pointer = undefined;
    if (viewport.hasPointerCapture(id)) viewport.releasePointerCapture(id);
  };
  const cancelPointer = (event: PointerEvent) => {
    if (event.pointerId !== pointer) return;
    release(event.pointerId);
    cancel();
  };
  viewport.addEventListener(
    "pointerdown",
    (event) => {
      if (pointer !== undefined || !start(event)) return;
      pointer = event.pointerId;
      originX = event.clientX;
      originY = event.clientY;
      click = event.isPrimary;
      viewport.setPointerCapture(pointer);
    },
    options,
  );
  viewport.addEventListener(
    "pointermove",
    (event) => {
      if (event.pointerId !== pointer) return;
      if (click)
        for (const sample of event.getCoalescedEvents?.() ?? []) track(sample);
      track(event);
      move(event, false, false);
    },
    options,
  );
  viewport.addEventListener(
    "pointerup",
    (event) => {
      if (event.pointerId !== pointer) return;
      track(event);
      release(event.pointerId);
      const root = viewport.getRootNode();
      const hitRoot =
        root instanceof ShadowRoot ? root : viewport.ownerDocument;
      move(
        event,
        true,
        click &&
          hitRoot.elementFromPoint(event.clientX, event.clientY) ===
            view.surface.canvas,
      );
    },
    options,
  );
  viewport.addEventListener("pointercancel", cancelPointer, options);
  viewport.addEventListener("lostpointercapture", cancelPointer, options);
  bindViewportPinch(
    viewport,
    zoomEditor,
    signal,
    view.report,
    cancelPointer,
    undefined,
    view.element,
  );
  bindPdfKeyboard(view, signal, (action) => view.perform(action), view.report);
}

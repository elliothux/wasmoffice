import type { DocxHit } from "../core/docx-hit.js";
import type { SemanticPage } from "../core/preview.js";
import {
  setSemanticText,
  VirtualizedA11yProjector,
} from "@wasmoffice/web-core/a11y-projector";

function projectDocumentText(text: HTMLPreElement) {
  const pages = new WeakMap<SemanticPage, string>();
  return new VirtualizedA11yProjector<SemanticPage | undefined>(
    text,
    (page) => {
      const cached = page && pages.get(page);
      const content =
        cached ??
        page?.lines
          .map((line) =>
            ((line.marker ?? "") + line.text).replaceAll("\ufffc", "[drawing]"),
          )
          .join("\n") ??
        "";
      if (page && cached === undefined) pages.set(page, content);
      setSemanticText(text, content);
    },
  );
}

/** Native input and accessible text remain stable for the editor's lifetime. */
export function createDocumentElements(
  canvas: HTMLCanvasElement,
  overlay: HTMLCanvasElement,
  description: string,
) {
  const container = document.createElement("div"),
    viewport = document.createElement("div"),
    input = document.createElement("textarea"),
    text = document.createElement("pre");
  container.setAttribute("role", "region");
  container.tabIndex = -1;
  const setLocale = (locale: string) => {
    const zh = locale === "zh-CN";
    container.setAttribute("aria-label", zh ? "文档编辑器" : "Document editor");
    text.setAttribute("aria-label", zh ? "当前页文本" : "Current page text");
    input.setAttribute(
      "aria-label",
      zh ? "文档文本输入" : "Document text input",
    );
  };
  setLocale("en-US");
  input.setAttribute(
    "aria-keyshortcuts",
    "Shift+Enter Control+Enter Meta+Enter Tab Escape",
  );
  input.setAttribute("aria-description", description);
  input.setAttribute("data-wasmoffice-canvas-input", "");
  input.autocomplete = "off";
  input.spellcheck = false;
  input.setAttribute("autocapitalize", "off");
  Object.assign(input.style, {
    position: "absolute",
    width: "1px",
    padding: "0",
    border: "0",
    opacity: "0",
    pointerEvents: "none",
    resize: "none",
  });
  Object.assign(viewport.style, {
    position: "relative",
    overflow: "auto",
    scrollbarGutter: "stable",
    flex: "1",
    minHeight: "0",
  });
  viewport.append(canvas, overlay, input);
  Object.assign(container.style, {
    display: "flex",
    flexDirection: "column",
    flex: "1",
    minHeight: "0",
  });
  Object.assign(text.style, {
    position: "absolute",
    width: "1px",
    height: "1px",
    overflow: "hidden",
    clipPath: "inset(50%)",
  });
  container.append(viewport, text);
  return {
    container,
    viewport,
    input,
    semantics: projectDocumentText(text),
    setLocale,
  };
}

/** Anchor native text input only to a caret on the displayed page. */
export function positionDocumentInput(
  input: HTMLTextAreaElement,
  scale: number,
  caret?: DocxHit,
): void {
  input.style.left = caret ? `${caret.x * scale}px` : "0px";
  input.style.top = caret ? `${caret.y * scale}px` : "0px";
  input.style.height =
    caret && !caret.horizontal ? `${caret.height * scale}px` : "1px";
}

export function fitDocumentWidth(
  surface: HTMLElement,
  viewport: HTMLElement,
  widthPt: number,
): number {
  const { paddingLeft, paddingRight } = getComputedStyle(surface);
  const width =
    surface.clientWidth -
    parseFloat(paddingLeft) -
    parseFloat(paddingRight) -
    (viewport.offsetWidth - viewport.clientWidth);
  return width > 0 ? Math.min(1, width / ((widthPt * 96) / 72)) : 1;
}

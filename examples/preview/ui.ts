import type {
  SurfaceFormat,
  SurfaceState,
  WasmOfficeSurface,
} from "../../packages/web-core/src/index.js";
import type { PreviewDocumentAdapter } from "./adapter.js";

export interface LoadedFont {
  readonly bytes: Uint8Array;
  readonly family: string;
}

export interface ActiveSession {
  readonly format: SurfaceFormat;
  readonly filename: string;
  readonly adapter: PreviewDocumentAdapter;
  readonly surface: WasmOfficeSurface;
  readonly font: LoadedFont;
}

function requireElement<T extends HTMLElement>(
  id: string,
  ctor: new () => T,
): T {
  const el = document.getElementById(id);
  if (!(el instanceof ctor)) {
    throw new Error(`Missing required DOM element #${id}`);
  }
  return el;
}

export function queryPreviewUi() {
  return {
    tabs: Array.from(document.querySelectorAll<HTMLButtonElement>(".tab-btn")),
    fileInput: requireElement("file-input", HTMLInputElement),
    btnUndo: requireElement("btn-undo", HTMLButtonElement),
    btnRedo: requireElement("btn-redo", HTMLButtonElement),
    btnSave: requireElement("btn-save", HTMLButtonElement),
    btnExportPdf: requireElement("btn-export-pdf", HTMLButtonElement),
    btnZoomOut: requireElement("btn-zoom-out", HTMLButtonElement),
    btnZoomReset: requireElement("btn-zoom-reset", HTMLButtonElement),
    btnZoomIn: requireElement("btn-zoom-in", HTMLButtonElement),
    selectBackend: requireElement("select-backend", HTMLSelectElement),
    toggleUnicodeFont: requireElement("toggle-unicode-font", HTMLInputElement),
    ctxDocx: requireElement("ctx-docx", HTMLDivElement),
    ctxXlsx: requireElement("ctx-xlsx", HTMLDivElement),
    ctxPptx: requireElement("ctx-pptx", HTMLDivElement),
    ctxPdf: requireElement("ctx-pdf", HTMLDivElement),
    docxParaSelect: requireElement("docx-para-select", HTMLSelectElement),
    docxParaInput: requireElement("docx-para-input", HTMLInputElement),
    docxParaApply: requireElement("docx-para-apply", HTMLButtonElement),
    xlsxSheetSelect: requireElement("xlsx-sheet-select", HTMLSelectElement),
    xlsxCoordInput: requireElement("xlsx-coord-input", HTMLInputElement),
    xlsxValueInput: requireElement("xlsx-value-input", HTMLInputElement),
    xlsxCellApply: requireElement("xlsx-cell-apply", HTMLButtonElement),
    xlsxEvalBadge: requireElement("xlsx-eval-badge", HTMLSpanElement),
    pptxPrev: requireElement("pptx-prev", HTMLButtonElement),
    pptxNext: requireElement("pptx-next", HTMLButtonElement),
    pptxSlideLabel: requireElement("pptx-slide-label", HTMLSpanElement),
    pptxAddSlide: requireElement("pptx-add-slide", HTMLButtonElement),
    pptxDeleteSlide: requireElement("pptx-delete-slide", HTMLButtonElement),
    pptxShapeSelect: requireElement("pptx-shape-select", HTMLSelectElement),
    pptxShapeInput: requireElement("pptx-shape-input", HTMLInputElement),
    pptxShapeApply: requireElement("pptx-shape-apply", HTMLButtonElement),
    pdfPrev: requireElement("pdf-prev", HTMLButtonElement),
    pdfNext: requireElement("pdf-next", HTMLButtonElement),
    pdfPageLabel: requireElement("pdf-page-label", HTMLSpanElement),
    pdfRotate: requireElement("pdf-rotate", HTMLButtonElement),
    pdfRotBadge: requireElement("pdf-rot-badge", HTMLSpanElement),
    dropZone: requireElement("drop-zone", HTMLDivElement),
    dropBanner: requireElement("drop-banner", HTMLDivElement),
    surfaceHost: requireElement("surface-host", HTMLDivElement),
    canvas: requireElement("surface-canvas", HTMLCanvasElement),
    overlayCanvas: requireElement("surface-overlay", HTMLCanvasElement),
    statusBackend: requireElement("status-backend", HTMLSpanElement),
    statusDoc: requireElement("status-doc", HTMLSpanElement),
    statusVersion: requireElement("status-version", HTMLSpanElement),
    statusDirty: requireElement("status-dirty", HTMLSpanElement),
    statusFrame: requireElement("status-frame", HTMLSpanElement),
    statusFont: requireElement("status-font", HTMLSpanElement),
    statusMessage: requireElement("status-message", HTMLSpanElement),
  };
}

export type PreviewUi = ReturnType<typeof queryPreviewUi>;

export function syncTabs(ui: PreviewUi, activeFormat: SurfaceFormat): void {
  for (const tab of ui.tabs) {
    const isActive = tab.dataset["format"] === activeFormat;
    tab.classList.toggle("is-active", isActive);
    tab.setAttribute("aria-selected", isActive ? "true" : "false");
  }
}

export function syncContextControls(
  ui: PreviewUi,
  session: ActiveSession | null,
): void {
  if (session === null) return;
  const { adapter, format } = session;
  ui.ctxDocx.classList.toggle("is-hidden", format !== "docx");
  ui.ctxXlsx.classList.toggle("is-hidden", format !== "xlsx");
  ui.ctxPptx.classList.toggle("is-hidden", format !== "pptx");
  ui.ctxPdf.classList.toggle("is-hidden", format !== "pdf");

  if (format === "docx") {
    const paragraphs = adapter.listParagraphs();
    const activeId = adapter.activeParagraphId();
    ui.docxParaSelect.textContent = "";
    for (let i = 0; i < paragraphs.length; i += 1) {
      const p = paragraphs[i];
      if (p === undefined) continue;
      const opt = document.createElement("option");
      opt.value = p.id;
      const snippet = p.text.length > 28 ? `${p.text.slice(0, 28)}...` : p.text;
      opt.textContent = `P${i + 1}: ${snippet || "(empty)"}`;
      ui.docxParaSelect.appendChild(opt);
    }
    ui.docxParaSelect.value = activeId;
    ui.docxParaInput.value =
      paragraphs.find((p) => p.id === activeId)?.text ?? "";
  } else if (format === "xlsx") {
    ui.xlsxSheetSelect.textContent = "";
    for (const name of adapter.listSheets()) {
      const opt = document.createElement("option");
      opt.value = name;
      opt.textContent = name;
      ui.xlsxSheetSelect.appendChild(opt);
    }
    ui.xlsxSheetSelect.value = adapter.activeSheet();
    const coord = adapter.activeCellCoord();
    ui.xlsxCoordInput.value = coord;
    const cell = adapter.getCellValue(coord);
    ui.xlsxValueInput.value = cell.rawInput;
    ui.xlsxEvalBadge.textContent = `= ${cell.display || "(empty)"}`;
  } else if (format === "pptx") {
    const total = adapter.slideCount();
    const idx = adapter.activeSlideIndex();
    ui.pptxSlideLabel.textContent = `${idx + 1} / ${Math.max(1, total)}`;
    ui.pptxPrev.disabled = idx <= 0;
    ui.pptxNext.disabled = idx >= total - 1;
    ui.pptxDeleteSlide.disabled = total <= 1;
    const shapes = adapter.listShapes();
    const activeShape = adapter.activeShapeId();
    ui.pptxShapeSelect.textContent = "";
    for (const sh of shapes) {
      const opt = document.createElement("option");
      opt.value = String(sh.shapeId);
      opt.textContent = `${sh.name} (#${sh.shapeId})`;
      ui.pptxShapeSelect.appendChild(opt);
    }
    if (activeShape !== null) ui.pptxShapeSelect.value = String(activeShape);
    ui.pptxShapeInput.value =
      shapes.find((s) => s.shapeId === activeShape)?.text ?? "";
    ui.pptxShapeInput.disabled = shapes.length === 0;
    ui.pptxShapeApply.disabled = shapes.length === 0;
  } else {
    const total = adapter.pageCount();
    const idx = adapter.activePageIndex();
    ui.pdfPageLabel.textContent = `${idx + 1} / ${Math.max(1, total)}`;
    ui.pdfPrev.disabled = idx <= 0;
    ui.pdfNext.disabled = idx >= total - 1;
    ui.pdfRotBadge.textContent = `${adapter.activePageRotation()}°`;
  }
}

export function syncStatus(
  ui: PreviewUi,
  session: ActiveSession | null,
  zoom: number,
  state?: SurfaceState,
): void {
  if (session === null) return;
  const st = state ?? session.surface.getState();
  const meta = session.adapter.getLastProjectMeta();
  ui.statusBackend.textContent = `backend: ${st.telemetry.activeBackend}`;
  ui.statusDoc.textContent = `${session.format.toUpperCase()} · ${session.filename}`;
  ui.statusVersion.textContent = `v${st.docVersion.toString()}`;
  ui.statusDirty.classList.toggle("is-hidden", !session.adapter.isDirty());
  const mode = meta === null ? "--" : meta.isDelta ? "delta" : "full";
  ui.statusFrame.textContent = `${st.telemetry.lastCommitMs.toFixed(1)} ms · ${mode}`;
  ui.statusFont.textContent = `Font: ${session.font.family}`;
  ui.btnZoomReset.textContent = `${Math.round(zoom * 100)}%`;
  ui.btnUndo.disabled = !session.adapter.canUndo();
  ui.btnRedo.disabled = !session.adapter.canRedo();
  ui.btnExportPdf.disabled = session.format === "pdf";
}

import initRaster, { VelloWebHost } from "/raster/wasmoffice_raster.js";
import type { VectorPdfFormat } from "../../packages/wasm/src/index.js";
import {
  WasmOfficeSurface,
  type SurfaceFormat,
  type SurfaceSelection,
  type SurfaceViewport,
  type VelloBackendKind,
  type WasmRasterModule,
} from "../../packages/web-core/src/index.js";
import {
  exportVectorPdf,
  openPreviewAdapter,
  type PreviewDocumentAdapter,
} from "./adapter.js";
import { createSampleDocument } from "./samples.js";
import {
  queryPreviewUi,
  syncContextControls,
  syncStatus,
  syncTabs,
  type ActiveSession,
  type LoadedFont,
} from "./ui.js";

type BackendChoice = "auto" | VelloBackendKind;

const ZOOM_STEPS = [0.5, 0.75, 1, 1.25, 1.5, 2] as const;
const MIME_BY_FORMAT: Readonly<Record<SurfaceFormat, string>> = {
  docx: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  xlsx: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  pptx: "application/vnd.openxmlformats-officedocument.presentationml.presentation",
  pdf: "application/pdf",
};

interface PendingBackendSwitch {
  readonly format: SurfaceFormat;
  readonly filename: string;
  readonly adapter: PreviewDocumentAdapter;
  readonly font: LoadedFont;
  readonly viewport: SurfaceViewport;
  readonly selection: SurfaceSelection | null;
}

const ui = queryPreviewUi();
const wasmCache = new Map<string, Uint8Array>();
const fontCache = new Map<boolean, LoadedFont>();
let rasterPromise: Promise<WasmRasterModule> | null = null;
let currentSession: ActiveSession | null = null;
let pendingSwitch: PendingBackendSwitch | null = null;
let canvasHasWebGl2 = false;
let openSeq = 0;
let currentZoom = 1;
let scrollX = 0;
let scrollY = 0;
let preferredBackend: BackendChoice = "auto";
let useUnicodeFont = false;
let resizeRafId: number | null = null;

function setStatus(message: string, isError = false): void {
  ui.statusMessage.textContent = message;
  ui.statusMessage.classList.toggle("is-error", isError);
}

function errText(err: unknown): string {
  return err instanceof Error ? err.message : String(err);
}

async function fetchWasm(file: string): Promise<Uint8Array> {
  const cached = wasmCache.get(file);
  if (cached !== undefined) return cached;
  const res = await fetch(`/wasm/${file}`);
  if (!res.ok)
    throw new Error(`Failed to load /wasm/${file}: HTTP ${res.status}`);
  const bytes = new Uint8Array(await res.arrayBuffer());
  wasmCache.set(file, bytes);
  return bytes;
}

async function loadFont(unicode: boolean): Promise<LoadedFont> {
  const cached = fontCache.get(unicode);
  if (cached !== undefined) return cached;
  const url = unicode ? "/font?unicode=1" : "/font";
  const res = await fetch(url);
  if (!res.ok) throw new Error(`Failed to load ${url}: HTTP ${res.status}`);
  const loaded: LoadedFont = {
    bytes: new Uint8Array(await res.arrayBuffer()),
    family: res.headers.get("X-WasmOffice-Font-Family") ?? "Noto Sans",
  };
  fontCache.set(unicode, loaded);
  return loaded;
}

async function getRasterModule(): Promise<WasmRasterModule> {
  if (rasterPromise === null) {
    rasterPromise = (async () => {
      await initRaster({ module_or_path: "/raster/wasmoffice_raster_bg.wasm" });
      return { VelloWebHost };
    })();
  }
  return rasterPromise;
}

function triggerDownload(
  bytes: Uint8Array,
  filename: string,
  mimeType: string,
): void {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  const url = URL.createObjectURL(new Blob([copy], { type: mimeType }));
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  globalThis.setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function detectFormat(name: string): SurfaceFormat | null {
  const lower = name.toLowerCase();
  if (lower.endsWith(".docx")) return "docx";
  if (lower.endsWith(".xlsx")) return "xlsx";
  if (lower.endsWith(".pptx")) return "pptx";
  if (lower.endsWith(".pdf")) return "pdf";
  return null;
}

function measureViewport() {
  const rect = ui.surfaceHost.getBoundingClientRect();
  const rawDpr =
    typeof globalThis.devicePixelRatio === "number" &&
    Number.isFinite(globalThis.devicePixelRatio) &&
    globalThis.devicePixelRatio > 0
      ? globalThis.devicePixelRatio
      : 1;
  return {
    width: Math.max(320, Math.round(rect.width || 960)),
    height: Math.max(240, Math.round(rect.height || 640)),
    dpr: Math.min(2, rawDpr),
  };
}

function releaseCanvasWebGl2(
  canvas: HTMLCanvasElement,
  hadWebGl2: boolean,
): void {
  if (!hadWebGl2) return;
  try {
    const gl = canvas.getContext("webgl2");
    gl?.getExtension("WEBGL_lose_context")?.loseContext();
  } catch {
    // Best-effort context release before replacing the canvas element.
  }
}

function resetCanvasElements(width: number, height: number): void {
  releaseCanvasWebGl2(ui.canvas, canvasHasWebGl2);
  canvasHasWebGl2 = false;
  const nextCanvas = document.createElement("canvas");
  nextCanvas.id = "surface-canvas";
  nextCanvas.className = "surface-canvas";
  nextCanvas.width = width;
  nextCanvas.height = height;
  const nextOverlay = document.createElement("canvas");
  nextOverlay.id = "surface-overlay";
  nextOverlay.className = "surface-overlay";
  nextOverlay.width = width;
  nextOverlay.height = height;
  ui.canvas.replaceWith(nextCanvas);
  ui.overlayCanvas.replaceWith(nextOverlay);
  ui.canvas = nextCanvas;
  ui.overlayCanvas = nextOverlay;
}

function closeActiveSessions(): void {
  if (pendingSwitch !== null) {
    pendingSwitch.adapter.close();
    pendingSwitch = null;
  }
  if (currentSession !== null) {
    currentSession.surface.dispose();
    currentSession.adapter.close();
    currentSession = null;
  }
}

function syncOverlaySelection(
  preferredSelection?: SurfaceSelection | null,
): void {
  if (currentSession === null) return;
  const { adapter, surface, format } = currentSession;
  const currentSel =
    preferredSelection !== undefined
      ? preferredSelection
      : surface.getState().selection;
  const activeTarget = adapter.getInitialTargetId();
  const vp = surface.getViewport();
  if (format === "pdf") {
    if (currentSel === null) {
      surface.setSelection(null);
      return;
    }
    const next = adapter.computeSelection(
      currentSel.anchorId,
      currentSel.startOffset,
      currentSel.endOffset,
      vp,
    );
    surface.setSelection(next);
    return;
  }
  if (activeTarget === null) {
    surface.setSelection(null);
    return;
  }
  const sameTarget =
    currentSel !== null && currentSel.anchorId === activeTarget;
  const startOffset = sameTarget ? currentSel.startOffset : 0;
  const endOffset = sameTarget ? currentSel.endOffset : 0;
  const next = adapter.computeSelection(
    activeTarget,
    startOffset,
    endOffset,
    vp,
  );
  surface.setSelection(next);
}

async function openDocument(
  format: SurfaceFormat,
  bytes: Uint8Array,
  filename: string,
): Promise<void> {
  const seq = ++openSeq;
  setStatus(`Loading ${filename}...`);
  try {
    const [rasterModule, font, wasmBytes] = await Promise.all([
      getRasterModule(),
      loadFont(useUnicodeFont),
      fetchWasm(`view-${format}.wasm`),
    ]);
    if (seq !== openSeq) return;

    closeActiveSessions();
    scrollX = 0;
    scrollY = 0;

    const adapter = await openPreviewAdapter({
      format,
      bytes,
      wasmBytes,
      fontBytes: font.bytes,
      fontFamily: font.family,
      onTargetChange: () => {
        if (currentSession?.adapter === adapter) {
          syncContextControls(ui, currentSession);
        }
      },
    });
    if (seq !== openSeq) {
      adapter.close();
      return;
    }

    const hostVp = measureViewport();
    resetCanvasElements(
      Math.round(hostVp.width * hostVp.dpr),
      Math.round(hostVp.height * hostVp.dpr),
    );
    let surface: WasmOfficeSurface;
    try {
      surface = await WasmOfficeSurface.create({
        container: ui.surfaceHost,
        canvas: ui.canvas,
        overlayCanvas: ui.overlayCanvas,
        rasterModule,
        adapter,
        preferredBackend,
        viewport: { scrollX, scrollY, zoom: currentZoom, ...hostVp },
        enableRecovery: false,
        onStateChange: (st) => {
          if (currentSession?.surface === surface) {
            syncStatus(ui, currentSession, currentZoom, st);
          }
        },
      });
    } catch (err) {
      adapter.close();
      throw err;
    }
    const createdWebGl2 =
      surface.getState().telemetry.activeBackend === "webgl2";
    if (seq !== openSeq) {
      surface.dispose();
      releaseCanvasWebGl2(surface.getCanvas(), createdWebGl2);
      adapter.close();
      return;
    }
    canvasHasWebGl2 = createdWebGl2;

    adapter.attachSurface(surface);
    surface.registerFontTtf(1n, 1n, font.bytes);
    currentSession = { format, filename, adapter, surface, font };

    const outcome = surface.renderFrame();
    if (outcome.status !== "Applied") {
      surface.dispose();
      adapter.close();
      currentSession = null;
      throw new Error(`Initial render status: ${outcome.status}`);
    }
    syncOverlaySelection(null);

    syncTabs(ui, format);
    syncContextControls(ui, currentSession);
    syncStatus(ui, currentSession, currentZoom);
    setStatus(`Opened ${filename}`);
  } catch (err) {
    setStatus(`Error: ${errText(err)}`, true);
  }
}

async function switchBackend(): Promise<void> {
  const source: PendingBackendSwitch | null =
    currentSession !== null
      ? {
          format: currentSession.format,
          filename: currentSession.filename,
          adapter: currentSession.adapter,
          font: currentSession.font,
          viewport: currentSession.surface.getViewport(),
          selection: currentSession.surface.getState().selection,
        }
      : pendingSwitch;
  if (source === null) return;

  const seq = ++openSeq;
  if (currentSession !== null) {
    currentSession.surface.dispose();
    currentSession = null;
  }
  pendingSwitch = source;

  try {
    const rasterModule = await getRasterModule();
    if (seq !== openSeq) return;

    source.adapter.resetProjector?.();
    const hostVp = measureViewport();
    const nextViewport: SurfaceViewport = {
      scrollX: source.viewport.scrollX,
      scrollY: source.viewport.scrollY,
      zoom: currentZoom,
      ...hostVp,
    };
    resetCanvasElements(
      Math.round(hostVp.width * hostVp.dpr),
      Math.round(hostVp.height * hostVp.dpr),
    );
    const surface = await WasmOfficeSurface.create({
      container: ui.surfaceHost,
      canvas: ui.canvas,
      overlayCanvas: ui.overlayCanvas,
      rasterModule,
      adapter: source.adapter,
      preferredBackend,
      viewport: nextViewport,
      enableRecovery: false,
      onStateChange: (st) => {
        if (currentSession?.surface === surface) {
          syncStatus(ui, currentSession, currentZoom, st);
        }
      },
    });
    const createdWebGl2 =
      surface.getState().telemetry.activeBackend === "webgl2";
    if (seq !== openSeq) {
      surface.dispose();
      releaseCanvasWebGl2(surface.getCanvas(), createdWebGl2);
      return;
    }
    canvasHasWebGl2 = createdWebGl2;
    pendingSwitch = null;

    source.adapter.attachSurface(surface);
    surface.registerFontTtf(1n, 1n, source.font.bytes);
    currentSession = {
      format: source.format,
      filename: source.filename,
      adapter: source.adapter,
      surface,
      font: source.font,
    };

    const outcome = surface.renderFrame();
    if (outcome.status !== "Applied") {
      surface.dispose();
      currentSession = null;
      pendingSwitch = source;
      throw new Error(`Initial render status: ${outcome.status}`);
    }
    scrollX = nextViewport.scrollX;
    scrollY = nextViewport.scrollY;
    syncOverlaySelection(source.selection);

    syncContextControls(ui, currentSession);
    syncStatus(ui, currentSession, currentZoom);
    setStatus(
      `Switched backend to ${surface.getState().telemetry.activeBackend}`,
    );
  } catch (err) {
    setStatus(`Backend switch failed: ${errText(err)}`, true);
  }
}

async function reopenCurrent(): Promise<void> {
  if (currentSession === null) return;
  try {
    const latest = currentSession.adapter.save("copy");
    await openDocument(currentSession.format, latest, currentSession.filename);
  } catch (err) {
    setStatus(`Reload failed: ${errText(err)}`, true);
  }
}

function openSample(format: SurfaceFormat): void {
  const sample = createSampleDocument(format);
  void openDocument(format, sample.bytes, sample.filename);
}

function applyZoom(nextZoom: number): void {
  currentZoom = nextZoom;
  if (currentSession !== null) {
    currentSession.surface.setViewport({ zoom: currentZoom });
    syncOverlaySelection();
    syncStatus(ui, currentSession, currentZoom);
  }
}

function stepZoom(dir: -1 | 1): void {
  let idx = 2;
  let best = Number.POSITIVE_INFINITY;
  for (let i = 0; i < ZOOM_STEPS.length; i += 1) {
    const step = ZOOM_STEPS[i];
    if (step !== undefined && Math.abs(step - currentZoom) < best) {
      best = Math.abs(step - currentZoom);
      idx = i;
    }
  }
  const next =
    ZOOM_STEPS[Math.max(0, Math.min(ZOOM_STEPS.length - 1, idx + dir))];
  if (next !== undefined) applyZoom(next);
}

async function openFile(file: File): Promise<void> {
  const format = detectFormat(file.name);
  if (format === null) {
    setStatus(`Unsupported file '${file.name}'.`, true);
    return;
  }
  await openDocument(
    format,
    new Uint8Array(await file.arrayBuffer()),
    file.name,
  );
}

function runAction(fn: (s: ActiveSession) => string | void): void {
  if (currentSession === null) return;
  try {
    const msg = fn(currentSession);
    currentSession.surface.renderFrame();
    syncOverlaySelection();
    syncContextControls(ui, currentSession);
    syncStatus(ui, currentSession, currentZoom);
    if (typeof msg === "string") setStatus(msg);
  } catch (err) {
    setStatus(`Action failed: ${errText(err)}`, true);
  }
}

function wireEvents(): void {
  for (const tab of ui.tabs) {
    tab.addEventListener("click", () => {
      const fmt = tab.dataset["format"];
      if (fmt === "docx" || fmt === "xlsx" || fmt === "pptx" || fmt === "pdf") {
        openSample(fmt);
      }
    });
  }
  ui.fileInput.addEventListener("change", () => {
    const file = ui.fileInput.files?.[0];
    if (file !== undefined) void openFile(file);
    ui.fileInput.value = "";
  });
  ui.btnUndo.addEventListener("click", () => {
    if (currentSession === null) return;
    currentSession.surface.undo();
    syncOverlaySelection();
    syncContextControls(ui, currentSession);
    syncStatus(ui, currentSession, currentZoom);
  });
  ui.btnRedo.addEventListener("click", () => {
    if (currentSession === null) return;
    currentSession.surface.redo();
    syncOverlaySelection();
    syncContextControls(ui, currentSession);
    syncStatus(ui, currentSession, currentZoom);
  });
  ui.btnSave.addEventListener("click", () => {
    if (currentSession === null) return;
    try {
      const bytes = currentSession.adapter.save("primary");
      triggerDownload(
        bytes,
        currentSession.filename,
        MIME_BY_FORMAT[currentSession.format],
      );
      syncStatus(ui, currentSession, currentZoom);
      setStatus(
        `Saved ${currentSession.filename} (${bytes.byteLength.toLocaleString()} bytes)`,
      );
    } catch (err) {
      setStatus(`Save failed: ${errText(err)}`, true);
    }
  });
  ui.btnExportPdf.addEventListener("click", () => {
    const session = currentSession;
    if (session === null || session.format === "pdf") return;
    const fmt: VectorPdfFormat = session.format;
    setStatus(`Exporting ${session.filename} to Vector PDF...`);
    void (async () => {
      try {
        const docBytes = session.adapter.save("copy");
        const wasm = await fetchWasm(`output-${fmt}.wasm`);
        const res = await exportVectorPdf(
          fmt,
          docBytes,
          session.font.bytes,
          session.font.family,
          wasm,
          session.filename,
        );
        const name = session.filename.replace(/\.[^.]+$/, "") + ".pdf";
        triggerDownload(res.pdfBytes, name, "application/pdf");
        setStatus(
          `Exported ${name} (${res.pdfBytes.byteLength.toLocaleString()} bytes, ${res.metrics.pageCount} page(s))`,
        );
      } catch (err) {
        setStatus(`PDF export failed: ${errText(err)}`, true);
      }
    })();
  });

  ui.btnZoomOut.addEventListener("click", () => stepZoom(-1));
  ui.btnZoomIn.addEventListener("click", () => stepZoom(1));
  ui.btnZoomReset.addEventListener("click", () => applyZoom(1));
  ui.selectBackend.addEventListener("change", () => {
    const v = ui.selectBackend.value;
    if (v === "auto" || v === "webgl2" || v === "cpu") {
      preferredBackend = v;
      void switchBackend();
    }
  });
  ui.toggleUnicodeFont.addEventListener("change", () => {
    useUnicodeFont = ui.toggleUnicodeFont.checked;
    void reopenCurrent();
  });

  // DOCX
  ui.docxParaSelect.addEventListener("change", () => {
    if (currentSession?.format !== "docx") return;
    const pid = ui.docxParaSelect.value;
    currentSession.adapter.setActiveParagraphId(pid);
    syncOverlaySelection(null);
    syncContextControls(ui, currentSession);
  });
  const applyDocx = () =>
    runAction((s) => {
      if (s.format !== "docx") return;
      s.adapter.replaceParagraphText(
        s.adapter.activeParagraphId(),
        ui.docxParaInput.value,
      );
      return "Updated paragraph";
    });
  ui.docxParaApply.addEventListener("click", applyDocx);
  ui.docxParaInput.addEventListener("keydown", (e) => {
    if (e.key === "Enter") applyDocx();
  });

  // XLSX
  ui.xlsxSheetSelect.addEventListener("change", () =>
    runAction((s) => {
      if (s.format === "xlsx")
        s.adapter.setActiveSheet(ui.xlsxSheetSelect.value);
    }),
  );
  const syncXlsxCoord = (): void => {
    if (currentSession?.format !== "xlsx") return;
    const raw = ui.xlsxCoordInput.value.trim().toUpperCase();
    if (!/^[A-Z]+[1-9][0-9]*$/.test(raw)) return;
    currentSession.adapter.setActiveCellCoord(raw);
    const cell = currentSession.adapter.getCellValue(raw);
    ui.xlsxValueInput.value = cell.rawInput;
    ui.xlsxEvalBadge.textContent = `= ${cell.display || "(empty)"}`;
    syncOverlaySelection();
  };
  ui.xlsxCoordInput.addEventListener("input", syncXlsxCoord);
  ui.xlsxCoordInput.addEventListener("change", syncXlsxCoord);
  const applyXlsx = () =>
    runAction((s) => {
      if (s.format !== "xlsx") return;
      const coord = ui.xlsxCoordInput.value.trim().toUpperCase() || "A1";
      s.adapter.setCell(coord, ui.xlsxValueInput.value);
      return `Updated cell ${coord}`;
    });
  ui.xlsxCellApply.addEventListener("click", applyXlsx);
  ui.xlsxValueInput.addEventListener("keydown", (e) => {
    if (e.key === "Enter") applyXlsx();
  });

  // PPTX
  ui.pptxPrev.addEventListener("click", () =>
    runAction((s) => {
      if (s.format === "pptx") {
        s.adapter.setActiveSlide(s.adapter.activeSlideIndex() - 1);
      }
    }),
  );
  ui.pptxNext.addEventListener("click", () =>
    runAction((s) => {
      if (s.format === "pptx") {
        s.adapter.setActiveSlide(s.adapter.activeSlideIndex() + 1);
      }
    }),
  );
  ui.pptxAddSlide.addEventListener("click", () =>
    runAction((s) => {
      if (s.format === "pptx") return `Added slide ${s.adapter.addSlide() + 1}`;
    }),
  );
  ui.pptxDeleteSlide.addEventListener("click", () =>
    runAction((s) => {
      if (s.format === "pptx") {
        s.adapter.deleteActiveSlide();
        return "Deleted slide";
      }
    }),
  );
  ui.pptxShapeSelect.addEventListener("change", () => {
    if (currentSession?.format !== "pptx") return;
    const id = Number(ui.pptxShapeSelect.value);
    if (Number.isFinite(id)) {
      currentSession.adapter.setActiveShapeId(id);
      syncOverlaySelection();
      syncContextControls(ui, currentSession);
    }
  });
  const applyPptx = () =>
    runAction((s) => {
      if (s.format !== "pptx") return;
      const shapeId = s.adapter.activeShapeId();
      if (shapeId === null) return;
      s.adapter.setShapeText(shapeId, ui.pptxShapeInput.value);
      return `Updated shape #${shapeId}`;
    });
  ui.pptxShapeApply.addEventListener("click", applyPptx);
  ui.pptxShapeInput.addEventListener("keydown", (e) => {
    if (e.key === "Enter") applyPptx();
  });

  // PDF
  ui.pdfPrev.addEventListener("click", () =>
    runAction((s) => {
      if (s.format === "pdf") {
        s.adapter.setActivePage(s.adapter.activePageIndex() - 1);
      }
    }),
  );
  ui.pdfNext.addEventListener("click", () =>
    runAction((s) => {
      if (s.format === "pdf") {
        s.adapter.setActivePage(s.adapter.activePageIndex() + 1);
      }
    }),
  );
  ui.pdfRotate.addEventListener("click", () =>
    runAction((s) => {
      if (s.format === "pdf") {
        s.adapter.rotateActivePage(90);
        return `Rotated page to ${s.adapter.activePageRotation()}°`;
      }
    }),
  );

  // Drag-and-drop & wheel scroll
  let dragDepth = 0;
  ui.dropZone.addEventListener("dragenter", (e) => {
    e.preventDefault();
    dragDepth += 1;
    ui.dropZone.classList.add("is-dragover");
    ui.dropBanner.classList.remove("is-hidden");
  });
  ui.dropZone.addEventListener("dragover", (e) => e.preventDefault());
  ui.dropZone.addEventListener("dragleave", () => {
    dragDepth = Math.max(0, dragDepth - 1);
    if (dragDepth === 0) {
      ui.dropZone.classList.remove("is-dragover");
      ui.dropBanner.classList.add("is-hidden");
    }
  });
  ui.dropZone.addEventListener("drop", (e) => {
    e.preventDefault();
    dragDepth = 0;
    ui.dropZone.classList.remove("is-dragover");
    ui.dropBanner.classList.add("is-hidden");
    const file = e.dataTransfer?.files[0];
    if (file !== undefined) void openFile(file);
  });
  ui.surfaceHost.addEventListener(
    "wheel",
    (e) => {
      if (currentSession === null) return;
      e.preventDefault();
      scrollX = Math.max(0, scrollX + e.deltaX / currentZoom);
      scrollY = Math.max(0, scrollY + e.deltaY / currentZoom);
      currentSession.surface.setViewport({ scrollX, scrollY });
      syncOverlaySelection();
    },
    { passive: false },
  );

  if (typeof ResizeObserver !== "undefined") {
    new ResizeObserver(() => {
      if (resizeRafId !== null) return;
      resizeRafId = globalThis.requestAnimationFrame(() => {
        resizeRafId = null;
        if (currentSession === null) return;
        const vp = measureViewport();
        const cur = currentSession.surface.getViewport();
        if (
          vp.width !== cur.width ||
          vp.height !== cur.height ||
          vp.dpr !== cur.dpr
        ) {
          currentSession.surface.setViewport(vp);
          syncOverlaySelection();
        }
      });
    }).observe(ui.surfaceHost);
  }
}

wireEvents();
openSample("docx");

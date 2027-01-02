import {
  WasmOfficeError,
  createArtifactSession,
} from "../../packages/wasm/src/index.js";
import type {
  OverlayBox,
  SurfaceCommand,
  SurfaceCommandResult,
  SurfaceDocumentAdapter,
  SurfaceFormat,
  SurfaceHitTarget,
  SurfaceSelection,
  SurfaceViewport,
  WasmOfficeSurface,
} from "../../packages/web-core/src/index.js";
import {
  bigIntField,
  boolField,
  callView,
  exportVectorPdf,
  formatCellValue,
  isRecord,
  numField,
  parseOverlayRect,
  strArrayField,
  strField,
  toWireOverlay,
  type WireOverlay,
} from "./wire.js";

export { exportVectorPdf };

export interface PreviewProjectMeta {
  readonly isDelta: boolean;
}

export interface DocxParagraphInfo {
  readonly id: string;
  readonly text: string;
}

export interface XlsxCellInfo {
  readonly display: string;
  readonly rawInput: string;
}

export interface PptxShapeSummary {
  readonly shapeId: number;
  readonly name: string;
  readonly text: string;
}

export interface OpenPreviewAdapterOptions {
  readonly format: SurfaceFormat;
  readonly bytes: Uint8Array;
  readonly wasmBytes: Uint8Array;
  readonly fontBytes: Uint8Array;
  readonly fontFamily: string;
  readonly onTargetChange?: (() => void) | undefined;
}

export interface PreviewDocumentAdapter extends SurfaceDocumentAdapter {
  attachSurface(surface: WasmOfficeSurface): void;
  computeSelection(
    targetId: string,
    startOffset: number,
    endOffset: number,
    viewport?: SurfaceViewport,
  ): SurfaceSelection | null;
  isDirty(): boolean;
  canUndo(): boolean;
  canRedo(): boolean;
  getLastProjectMeta(): PreviewProjectMeta | null;
  getInitialTargetId(): string | null;
  save(target?: "primary" | "copy"): Uint8Array;
  close(): void;
  listParagraphs(): readonly DocxParagraphInfo[];
  activeParagraphId(): string;
  setActiveParagraphId(id: string): void;
  replaceParagraphText(paragraphId: string, text: string): void;
  listSheets(): readonly string[];
  activeSheet(): string;
  setActiveSheet(name: string): void;
  activeCellCoord(): string;
  setActiveCellCoord(coord: string): void;
  getCellValue(coord: string): XlsxCellInfo;
  setCell(coord: string, input: string): void;
  slideCount(): number;
  activeSlideIndex(): number;
  setActiveSlide(index: number): void;
  addSlide(): number;
  deleteActiveSlide(): void;
  listShapes(): readonly PptxShapeSummary[];
  activeShapeId(): number | null;
  setActiveShapeId(shapeId: number | null): void;
  setShapeText(shapeId: number, text: string): void;
  pageCount(): number;
  activePageIndex(): number;
  setActivePage(index: number): void;
  activePageRotation(): number;
  rotateActivePage(deltaDegrees: number): void;
}

function parseDocxParagraphId(targetId: string | undefined): string | null {
  if (targetId === undefined) return null;
  return /^docx-p-([0-9]+)$/.exec(targetId)?.[1] ?? null;
}

function clampUtf16Offset(
  text: string,
  offset: number,
  bias: "start" | "end" = "start",
): number {
  const len = text.length;
  const clamped = Number.isFinite(offset) ? Math.trunc(offset) : 0;
  if (clamped <= 0) return 0;
  if (clamped >= len) return len;
  const code = text.charCodeAt(clamped);
  const prev = text.charCodeAt(clamped - 1);
  if (code >= 0xdc00 && code <= 0xdfff && prev >= 0xd800 && prev <= 0xdbff) {
    return bias === "start" ? clamped - 1 : clamped + 1;
  }
  return clamped;
}

function clampDocxRange(
  text: string,
  startOffset: number,
  endOffset: number,
): { readonly start: number; readonly end: number } {
  if (startOffset === endOffset) {
    const pos = clampUtf16Offset(text, startOffset, "start");
    return { start: pos, end: pos };
  }
  const start = clampUtf16Offset(
    text,
    startOffset,
    startOffset <= endOffset ? "start" : "end",
  );
  const end = clampUtf16Offset(
    text,
    endOffset,
    startOffset <= endOffset ? "end" : "start",
  );
  return { start, end };
}

export async function openPreviewAdapter(
  options: OpenPreviewAdapterOptions,
): Promise<PreviewDocumentAdapter> {
  const { format, bytes, wasmBytes, fontBytes, fontFamily, onTargetChange } =
    options;
  const binding = await createArtifactSession(`view-${format}`, wasmBytes);
  const openReq: Record<string, unknown> = {
    command: "open",
    bytesSlot: 0,
    primaryFontFamily: fontFamily,
    fonts: [{ faceId: "1", version: "1", family: fontFamily, sfntSlot: 1 }],
    ...(format === "xlsx" ? { calcMode: "automatic" } : {}),
  };

  let openRes: Record<string, unknown>;
  try {
    openRes = callView(binding, openReq, [bytes, fontBytes]);
    if (format === "xlsx") callView(binding, { command: "recalculate" });
  } catch (err) {
    binding.close();
    throw err;
  }

  let versionId = bigIntField(openRes, "versionId", 1n);
  let docVersion = bigIntField(openRes, "docVersion", 1n);
  let dirty = false;
  let undoAvailable = false;
  let redoAvailable = false;
  let closed = false;
  let lastProjectMeta: PreviewProjectMeta | null = null;
  let surfaceRef: WasmOfficeSurface | null = null;
  let lastViewport: SurfaceViewport = {
    scrollX: 0,
    scrollY: 0,
    zoom: 1,
    width: 960,
    height: 640,
    dpr: 1,
  };
  let activeParagraph = strArrayField(openRes, "paragraphIds")[0] ?? "1";
  let activeSheetName = strArrayField(openRes, "sheetNames")[0] ?? "Sheet1";
  let activeCoord = "A1";
  let activeSlide = 0;
  let activeShape: number | null = null;
  let activePage = 0;

  const accessibleLabel = `${format.toUpperCase()} document preview surface`;

  const syncMeta = (res: Record<string, unknown>): void => {
    versionId = bigIntField(res, "versionId", versionId + 1n);
    docVersion = bigIntField(res, "docVersion", docVersion + 1n);
    const nextDirty = boolField(res, "isDirty");
    if (nextDirty !== null) dirty = nextDirty;
    const nextUndo = boolField(res, "canUndo");
    if (nextUndo !== null) undoAvailable = nextUndo;
    const nextRedo = boolField(res, "canRedo");
    if (nextRedo !== null) redoAvailable = nextRedo;
  };

  const readSlideShapes = (
    slideIndex: number,
  ): { slideId: string | null; shapes: PptxShapeSummary[] } => {
    const res = callView(binding, { command: "slide_shapes", slideIndex });
    const slideId = typeof res["slideId"] === "string" ? res["slideId"] : null;
    const shapes: PptxShapeSummary[] = [];
    if (Array.isArray(res["shapes"])) {
      for (const item of res["shapes"]) {
        if (!isRecord(item)) continue;
        const shapeId = numField(item, "shapeId");
        if (shapeId === null) continue;
        shapes.push({
          shapeId,
          name: strField(item, "name") || `Shape ${shapeId}`,
          text: strArrayField(item, "paragraphs").join("\n"),
        });
      }
    }
    return { slideId, shapes };
  };

  const readDocxParagraph = (
    preferredId?: string,
  ): { readonly id: string; readonly text: string } | null => {
    if (format !== "docx") return null;
    const ids = strArrayField(
      callView(binding, { command: "paragraph_ids" }),
      "ids",
    );
    if (ids.length === 0) return null;
    const id =
      preferredId !== undefined && ids.includes(preferredId)
        ? preferredId
        : ids.includes(activeParagraph)
          ? activeParagraph
          : (ids[0] ?? activeParagraph);
    activeParagraph = id;
    const text = strField(
      callView(binding, { command: "paragraph_text", paragraphId: id }),
      "text",
    );
    return { id, text };
  };

  const syncPptxShape = (): void => {
    if (format !== "pptx") return;
    const total =
      numField(callView(binding, { command: "slide_count" }), "count") ?? 1;
    if (activeSlide >= total) activeSlide = Math.max(0, total - 1);
    const { shapes } = readSlideShapes(activeSlide);
    if (shapes.length === 0) activeShape = null;
    else if (
      activeShape === null ||
      !shapes.some((s) => s.shapeId === activeShape)
    ) {
      activeShape = shapes[0]?.shapeId ?? null;
    }
  };
  if (format === "pptx") syncPptxShape();

  const targetFields = (): Record<string, unknown> =>
    format === "xlsx"
      ? { sheetName: activeSheetName }
      : format === "pptx"
        ? { slideIndex: activeSlide }
        : format === "pdf"
          ? { pageIndex: activePage }
          : {};

  const projectInternal = (
    viewport: SurfaceViewport,
    overlays?: readonly WireOverlay[],
  ): Uint8Array => {
    lastViewport = viewport;
    const req: Record<string, unknown> = {
      command: "project",
      ...targetFields(),
      viewport: {
        scrollX: viewport.scrollX,
        scrollY: viewport.scrollY,
        width: viewport.width * viewport.dpr,
        height: viewport.height * viewport.dpr,
        zoom: viewport.zoom * viewport.dpr,
        prefetchMargin: 0,
      },
      ...(overlays !== undefined ? { overlays } : {}),
    };
    const proj = callView(binding, req);
    const outSlot = numField(proj, "outputSlot");
    if (outSlot === null) throw new Error(`${format} project missing slot`);
    const frame = binding.takeOutput(outSlot);
    if (surfaceRef !== null && Array.isArray(proj["images"])) {
      for (const item of proj["images"]) {
        if (!isRecord(item)) continue;
        const imgSlot = numField(item, "outputSlot");
        const w = numField(item, "width");
        const h = numField(item, "height");
        if (imgSlot !== null && w !== null && h !== null) {
          surfaceRef.registerImageRgba(
            bigIntField(item, "imgId", 0n),
            bigIntField(item, "imgVer", 0n),
            w,
            h,
            binding.takeOutput(imgSlot),
          );
        }
      }
    }
    docVersion = bigIntField(proj, "docVersion", docVersion);
    lastProjectMeta = {
      isDelta: boolField(proj, "isDelta") === true,
    };
    return frame;
  };

  const computeSelection = (
    targetId: string,
    startOffset: number,
    endOffset: number,
    viewport?: SurfaceViewport,
  ): SurfaceSelection | null => {
    if (viewport !== undefined) lastViewport = viewport;
    const vp = viewport ?? lastViewport;
    let resolvedTargetId = targetId;
    let resolvedStart = Math.max(0, Math.trunc(startOffset));
    let resolvedEnd = Math.max(0, Math.trunc(endOffset));
    const req: Record<string, unknown> = {
      command: "selection_geometry",
      viewport: {
        scrollX: vp.scrollX,
        scrollY: vp.scrollY,
        width: vp.width,
        height: vp.height,
        zoom: vp.zoom,
        prefetchMargin: 0,
      },
    };
    if (format === "docx") {
      const para = readDocxParagraph(
        parseDocxParagraphId(targetId) ?? activeParagraph,
      );
      if (para === null) return null;
      const clamped = clampDocxRange(para.text, startOffset, endOffset);
      resolvedTargetId = `docx-p-${para.id}`;
      resolvedStart = clamped.start;
      resolvedEnd = clamped.end;
      req["paragraphId"] = para.id;
    } else if (format === "xlsx") {
      const sheets = strArrayField(
        callView(binding, { command: "sheet_names" }),
        "names",
      );
      const m = /^xlsx-(.+)-([A-Z]+[0-9]+)$/.exec(targetId);
      const parsedSheet = m?.[1];
      const sheetName =
        parsedSheet !== undefined && sheets.includes(parsedSheet)
          ? parsedSheet
          : sheets.includes(activeSheetName)
            ? activeSheetName
            : (sheets[0] ?? activeSheetName);
      const coord = m?.[2] ?? activeCoord;
      resolvedTargetId = `xlsx-${sheetName}-${coord}`;
      req["sheetName"] = sheetName;
      req["coord"] = coord;
    } else if (format === "pptx") {
      const total =
        numField(callView(binding, { command: "slide_count" }), "count") ?? 0;
      if (total <= 0) return null;
      const m = /^pptx-s([0-9]+)-sh([0-9]+)$/.exec(targetId);
      const parsedSlide = m?.[1] !== undefined ? Number(m[1]) : activeSlide;
      const slideIdx =
        parsedSlide >= 0 && parsedSlide < total
          ? parsedSlide
          : Math.max(0, Math.min(total - 1, activeSlide));
      const { shapes } = readSlideShapes(slideIdx);
      if (shapes.length === 0) return null;
      const parsedShape = m?.[2] !== undefined ? Number(m[2]) : activeShape;
      const shapeId =
        parsedShape !== null && shapes.some((s) => s.shapeId === parsedShape)
          ? parsedShape
          : activeShape !== null &&
              shapes.some((s) => s.shapeId === activeShape)
            ? activeShape
            : (shapes[0]?.shapeId ?? 2);
      resolvedTargetId = `pptx-s${slideIdx}-sh${shapeId}`;
      req["slideIndex"] = slideIdx;
      req["shapeId"] = shapeId;
    } else {
      const total =
        numField(callView(binding, { command: "page_count" }), "count") ?? 0;
      if (total <= 0) return null;
      if (activePage >= total) activePage = Math.max(0, total - 1);
      req["pageIndex"] = activePage;
    }
    req["startUtf16"] = resolvedStart;
    req["endUtf16"] = resolvedEnd;
    const res = callView(binding, req);
    if (format === "pdf") {
      const pageId = strField(res, "pageId");
      if (pageId) resolvedTargetId = `pdf-page-${pageId}`;
    }
    const caretRect = parseOverlayRect(res["caretRect"], "caret", "#0f172a");
    const highlightRects: OverlayBox[] = Array.isArray(res["highlightRects"])
      ? res["highlightRects"].map((r) =>
          parseOverlayRect(r, "selection", "rgba(37, 99, 235, 0.28)"),
        )
      : [];
    return {
      anchorId: resolvedTargetId,
      startOffset: resolvedStart,
      endOffset: resolvedEnd,
      caretRect,
      highlightRects,
    };
  };

  const hitTest = (docX: number, docY: number): SurfaceHitTarget => {
    const hit = callView(binding, {
      command: "hit_test",
      ...targetFields(),
      x: docX,
      y: docY,
    });
    const ok = boolField(hit, "hit") === true;
    const caret = (x: number, y: number, h: number): OverlayBox => ({
      kind: "caret",
      x,
      y,
      w: 2,
      h,
      color: "#0f172a",
    });
    if (format === "docx") {
      const pid = strField(hit, "paragraphId");
      if (ok && pid) {
        activeParagraph = pid;
        onTargetChange?.();
      }
      return {
        kind: ok ? "text" : "none",
        targetId: `docx-p-${ok && pid ? pid : activeParagraph}`,
        offset: numField(hit, "utf16Offset") ?? 0,
        rect: caret(
          numField(hit, "x") ?? docX,
          numField(hit, "y") ?? docY,
          numField(hit, "height") ?? 16,
        ),
      };
    }
    if (format === "xlsx") {
      const coord = strField(hit, "coord");
      if (ok && coord) {
        activeCoord = coord;
        onTargetChange?.();
      }
      return {
        kind: ok ? "cell" : "none",
        targetId: `xlsx-${activeSheetName}-${ok && coord ? coord : activeCoord}`,
        offset: 0,
        rect: caret(docX, docY, 20),
      };
    }
    if (format === "pptx") {
      const sid = numField(hit, "shapeId");
      if (ok && sid !== null) {
        activeShape = sid;
        onTargetChange?.();
      }
      return {
        kind: ok ? "shape" : "none",
        targetId: `pptx-s${activeSlide}-sh${ok && sid !== null ? sid : (activeShape ?? 0)}`,
        offset: 0,
        rect: caret(docX, docY, 20),
      };
    }
    return {
      kind: ok ? "page" : "none",
      targetId: `pdf-page-${strField(hit, "pageId") || "1"}`,
      offset: 0,
      rect: caret(docX, docY, 20),
    };
  };

  const setXlsxCell = (
    sheetName: string,
    coord: string,
    input: string,
  ): void => {
    const clean = coord.trim().toUpperCase();
    const trimmed = input.trim();
    const req: Record<string, unknown> = trimmed.startsWith("=")
      ? {
          command: "set_cell_formula",
          sheetName,
          coord: clean,
          formula: trimmed,
        }
      : trimmed.length > 0 && Number.isFinite(Number(trimmed))
        ? {
            command: "set_cell_number",
            sheetName,
            coord: clean,
            value: Number(trimmed),
          }
        : { command: "set_cell_string", sheetName, coord: clean, value: input };
    const res = callView(binding, req);
    callView(binding, { command: "recalculate" });
    syncMeta(res);
    activeCoord = clean;
  };

  const executeCommand = (cmd: SurfaceCommand): SurfaceCommandResult => {
    try {
      if (cmd.type === "move_caret") {
        let nextOffset = cmd.offset;
        if (format === "docx") {
          const para = readDocxParagraph(
            parseDocxParagraphId(cmd.targetId) ?? activeParagraph,
          );
          if (para !== null) {
            nextOffset = clampUtf16Offset(
              para.text,
              cmd.offset,
              cmd.delta !== undefined && cmd.delta > 0 ? "end" : "start",
            );
          }
        }
        return {
          ok: true,
          contentRevision: versionId,
          docVersion,
          selection: computeSelection(cmd.targetId, nextOffset, nextOffset),
        };
      }
      if (cmd.type === "select_range") {
        return {
          ok: true,
          contentRevision: versionId,
          docVersion,
          selection: computeSelection(
            cmd.targetId,
            cmd.startOffset,
            cmd.endOffset,
          ),
        };
      }
      if (cmd.type === "undo" || cmd.type === "redo") {
        const res = callView(binding, { command: cmd.type });
        syncMeta(res);
        const changed = boolField(res, "changed") === true;
        if (changed && format === "xlsx") {
          callView(binding, { command: "recalculate" });
          const sheets = strArrayField(
            callView(binding, { command: "sheet_names" }),
            "names",
          );
          if (sheets.length > 0 && !sheets.includes(activeSheetName)) {
            activeSheetName = sheets[0] ?? activeSheetName;
          }
        }
        if (changed && format === "pptx") {
          syncPptxShape();
        }
        if (changed && format === "pdf") {
          const total =
            numField(callView(binding, { command: "page_count" }), "count") ??
            1;
          if (activePage >= total) activePage = Math.max(0, total - 1);
        }
        const woscFrame = changed ? projectInternal(lastViewport) : undefined;
        let selection: SurfaceSelection | null | undefined;
        if (changed) {
          const prevSel = surfaceRef?.getState().selection ?? null;
          if (format === "docx") {
            const para = readDocxParagraph(
              parseDocxParagraphId(prevSel?.anchorId) ?? activeParagraph,
            );
            if (para !== null) {
              const clamped = clampDocxRange(
                para.text,
                prevSel?.startOffset ?? 0,
                prevSel?.endOffset ?? 0,
              );
              selection = computeSelection(
                `docx-p-${para.id}`,
                clamped.start,
                clamped.end,
              );
            } else {
              selection = null;
            }
          } else if (format === "xlsx") {
            selection = computeSelection(
              `xlsx-${activeSheetName}-${activeCoord}`,
              0,
              0,
            );
          } else if (format === "pptx") {
            selection =
              activeShape !== null
                ? computeSelection(
                    `pptx-s${activeSlide}-sh${activeShape}`,
                    0,
                    0,
                  )
                : null;
          } else if (prevSel !== null) {
            selection = computeSelection(prevSel.anchorId, 0, 0);
          }
          onTargetChange?.();
        }
        return {
          ok: true,
          contentRevision: versionId,
          docVersion,
          woscFrame,
          ...(selection !== undefined ? { selection } : {}),
        };
      }
      if (
        format === "docx" &&
        (cmd.type === "insert_text" || cmd.type === "delete_backward")
      ) {
        const para = readDocxParagraph(
          parseDocxParagraphId(cmd.targetId) ?? activeParagraph,
        );
        if (para === null) {
          return {
            ok: false,
            contentRevision: versionId,
            docVersion,
            errorCode: "InvalidTarget",
          };
        }
        const pid = para.id;
        const currentText = para.text;
        const isInsert = cmd.type === "insert_text";
        const end = clampUtf16Offset(
          currentText,
          cmd.offset ?? 0,
          isInsert ? "start" : "end",
        );
        const count = isInsert ? 0 : Math.max(0, Math.trunc(cmd.count ?? 1));
        const start = isInsert
          ? end
          : clampUtf16Offset(currentText, Math.max(0, end - count), "start");
        const text = isInsert ? cmd.text : "";
        if (!isInsert && start === end) {
          return {
            ok: true,
            contentRevision: versionId,
            docVersion,
            selection: computeSelection(`docx-p-${pid}`, start, start),
          };
        }
        const res = callView(binding, {
          command: "replace_text",
          paragraphId: pid,
          startUtf16: start,
          endUtf16: end,
          text,
        });
        syncMeta(res);
        activeParagraph = pid;
        const nextOff = isInsert ? end + text.length : start;
        const woscFrame = projectInternal(lastViewport);
        onTargetChange?.();
        return {
          ok: true,
          contentRevision: versionId,
          docVersion,
          woscFrame,
          selection: computeSelection(`docx-p-${pid}`, nextOff, nextOff),
        };
      }
      return {
        ok: false,
        contentRevision: versionId,
        docVersion,
        errorCode: "UnsupportedConstruct",
      };
    } catch (err) {
      if (err instanceof WasmOfficeError) {
        return {
          ok: false,
          contentRevision: versionId,
          docVersion,
          errorCode: err.code,
        };
      }
      throw err;
    }
  };

  return {
    format,
    accessibleLabel,
    attachSurface: (s) => {
      surfaceRef = s;
    },
    getContentRevision: () => versionId,
    getDocVersion: () => docVersion,
    isDirty: () => dirty,
    canUndo: () => undoAvailable,
    canRedo: () => redoAvailable,
    getLastProjectMeta: () => lastProjectMeta,
    getInitialTargetId: () =>
      format === "docx"
        ? `docx-p-${activeParagraph}`
        : format === "xlsx"
          ? `xlsx-${activeSheetName}-${activeCoord}`
          : format === "pptx" && activeShape !== null
            ? `pptx-s${activeSlide}-sh${activeShape}`
            : null,
    hitTest,
    computeSelection,
    executeCommand,
    projectViewport: (vp) => projectInternal(vp),
    projectSelectionOverlay(selection) {
      if (format !== "docx") return null;
      const overlays =
        selection === null
          ? []
          : [selection.caretRect, ...selection.highlightRects].map((b) =>
              toWireOverlay(b, lastViewport),
            );
      return projectInternal(lastViewport, overlays);
    },
    resetProjector: () => {
      callView(binding, { command: "reset" });
    },
    save(target: "primary" | "copy" = "copy") {
      const req: Record<string, unknown> =
        target === "primary"
          ? { command: "save", target: "primary", trackReceipt: true }
          : { command: "save", target: "copy" };
      const res = callView(binding, req);
      const slot = numField(res, "outputSlot");
      if (slot === null) throw new Error(`${format} save missing outputSlot`);
      const bytes = binding.takeOutput(slot);
      if (target === "primary") {
        const ack = callView(binding, {
          command: "confirm_save",
          receiptId: strField(res, "receiptId"),
          outcome: "confirmed",
          target: "primary",
          targetId: strField(res, "targetId"),
          requestVersion: strField(res, "requestVersion"),
          contentHash: strField(res, "contentHash"),
        });
        const ackDirty = boolField(ack, "isDirty");
        if (ackDirty !== null) dirty = ackDirty;
      } else {
        const nextDirty = boolField(res, "isDirty");
        if (nextDirty !== null) dirty = nextDirty;
      }
      return bytes;
    },
    listParagraphs: () =>
      format !== "docx"
        ? []
        : strArrayField(
            callView(binding, { command: "paragraph_ids" }),
            "ids",
          ).map((id) => ({
            id,
            text: strField(
              callView(binding, { command: "paragraph_text", paragraphId: id }),
              "text",
            ),
          })),
    activeParagraphId: () => activeParagraph,
    setActiveParagraphId: (id) => {
      activeParagraph = id;
    },
    replaceParagraphText(paragraphId, text) {
      syncMeta(
        callView(binding, {
          command: "replace_paragraph_text",
          paragraphId,
          text,
        }),
      );
      activeParagraph = paragraphId;
      onTargetChange?.();
    },
    listSheets: () =>
      format !== "xlsx"
        ? []
        : strArrayField(callView(binding, { command: "sheet_names" }), "names"),
    activeSheet: () => activeSheetName,
    setActiveSheet(name) {
      activeSheetName = name;
      onTargetChange?.();
    },
    activeCellCoord: () => activeCoord,
    setActiveCellCoord(coord) {
      const clean = coord.trim().toUpperCase();
      if (clean) activeCoord = clean;
    },
    getCellValue(coord) {
      const clean = coord.trim().toUpperCase() || "A1";
      const res = callView(binding, {
        command: "get_cell",
        sheetName: activeSheetName,
        coord: clean,
      });
      const display = formatCellValue(res["value"]);
      const formula =
        typeof res["formula"] === "string" ? res["formula"] : null;
      return {
        display,
        rawInput: formula ?? display,
      };
    },
    setCell(coord, input) {
      setXlsxCell(activeSheetName, coord, input);
      onTargetChange?.();
    },
    slideCount: () =>
      format !== "pptx"
        ? 0
        : (numField(callView(binding, { command: "slide_count" }), "count") ??
          0),
    activeSlideIndex: () => activeSlide,
    setActiveSlide(index) {
      const total =
        numField(callView(binding, { command: "slide_count" }), "count") ?? 1;
      activeSlide = Math.max(0, Math.min(total - 1, index));
      syncPptxShape();
      onTargetChange?.();
    },
    addSlide() {
      const layouts = strArrayField(
        callView(binding, { command: "available_layouts" }),
        "layouts",
      );
      const res = callView(binding, {
        command: "add_slide",
        ...(layouts[0] !== undefined ? { layoutPart: layouts[0] } : {}),
      });
      syncMeta(res);
      activeSlide = Math.max(0, (numField(res, "slideCount") ?? 1) - 1);
      syncPptxShape();
      onTargetChange?.();
      return activeSlide;
    },
    deleteActiveSlide() {
      const total =
        numField(callView(binding, { command: "slide_count" }), "count") ?? 0;
      if (total <= 1) throw new Error("Cannot delete the last slide.");
      const { slideId } = readSlideShapes(activeSlide);
      if (slideId === null) throw new Error("Active slide id unavailable.");
      const res = callView(binding, { command: "delete_slide", slideId });
      syncMeta(res);
      activeSlide = Math.max(
        0,
        Math.min((numField(res, "slideCount") ?? 1) - 1, activeSlide),
      );
      syncPptxShape();
      onTargetChange?.();
    },
    listShapes: () =>
      format !== "pptx" ? [] : readSlideShapes(activeSlide).shapes,
    activeShapeId: () => activeShape,
    setActiveShapeId: (id) => {
      activeShape = id;
    },
    setShapeText(shapeId, text) {
      const { slideId } = readSlideShapes(activeSlide);
      if (slideId === null) throw new Error("Active slide id unavailable.");
      syncMeta(
        callView(binding, {
          command: "set_shape_text",
          slideId,
          shapeId,
          paragraphs: text.split(/\r?\n/),
        }),
      );
      activeShape = shapeId;
      onTargetChange?.();
    },
    pageCount: () =>
      format !== "pdf"
        ? 0
        : (numField(callView(binding, { command: "page_count" }), "count") ??
          0),
    activePageIndex: () => activePage,
    setActivePage(index) {
      const total =
        numField(callView(binding, { command: "page_count" }), "count") ?? 1;
      activePage = Math.max(0, Math.min(total - 1, index));
      onTargetChange?.();
    },
    activePageRotation: () =>
      format !== "pdf"
        ? 0
        : (numField(
            callView(binding, { command: "page_meta", pageIndex: activePage }),
            "effectiveRotate",
          ) ?? 0),
    rotateActivePage(deltaDegrees) {
      const pageId = strField(
        callView(binding, { command: "page_meta", pageIndex: activePage }),
        "pageId",
      );
      syncMeta(
        callView(binding, {
          command: "rotate_page_by",
          pageId,
          deltaDegrees,
        }),
      );
      onTargetChange?.();
    },
    dispose() {
      surfaceRef = null;
    },
    close() {
      surfaceRef = null;
      if (closed) return;
      closed = true;
      binding.close();
    },
  };
}

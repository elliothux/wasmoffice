import type { DocxDiffGeometry, DocumentEditor } from "@wasmoffice/docx/web";

export type DiffReviewView =
  "final" | "allMarkup" | "simpleMarkup" | "original";
export type PanelPhase = "idle" | "reading" | "comparing" | "active" | "error";

export const ZOOM_PRESETS = [0.5, 0.75, 1, 1.25, 1.5, 2] as const;
export const REVIEW_VIEWS: readonly {
  readonly value: DiffReviewView;
  readonly en: string;
  readonly zh: string;
}[] = [
  { value: "final", en: "Final", zh: "最终版" },
  { value: "allMarkup", en: "All markup", zh: "所有标记" },
  { value: "simpleMarkup", en: "Simple markup", zh: "简单标记" },
  { value: "original", en: "Original", zh: "原稿" },
];
const DIFF_KIND_LABELS: Readonly<
  Record<string, { readonly en: string; readonly zh: string }>
> = {
  insert: { en: "Insert", zh: "插入" },
  delete: { en: "Delete", zh: "删除" },
  replace: { en: "Replace", zh: "替换" },
  modify: { en: "Modify", zh: "修改" },
  format: { en: "Format", zh: "格式" },
  paragraphInsert: { en: "Paragraph added", zh: "新增段落" },
  paragraphDelete: { en: "Paragraph removed", zh: "删除段落" },
  paragraphFormat: { en: "Paragraph format", zh: "段落格式" },
  runFormat: { en: "Text format", zh: "文本格式" },
  tableInsert: { en: "Table added", zh: "新增表格" },
  tableDelete: { en: "Table removed", zh: "删除表格" },
  tableRowInsert: { en: "Row added", zh: "新增行" },
  tableRowDelete: { en: "Row removed", zh: "删除行" },
  tableCellModify: { en: "Cell changed", zh: "单元格变更" },
};

export interface AnchorRangeInfo {
  readonly startUtf16: number;
  readonly endUtf16: number;
}

export const isAbortError = (error: unknown): boolean =>
  error instanceof DOMException && error.name === "AbortError";

export const abortReason = (signal: AbortSignal): Error =>
  signal.reason instanceof Error
    ? signal.reason
    : new DOMException("The operation was aborted.", "AbortError");

export const errorText = (error: unknown, zh: boolean): string => {
  if (error instanceof Error && error.message.length > 0) return error.message;
  const text = String(error);
  return text.length > 0
    ? text
    : zh
      ? "文档比较失败"
      : "Document comparison failed";
};

export const diffKindLabel = (kind: string, zh: boolean): string => {
  const known = DIFF_KIND_LABELS[kind];
  return known ? (zh ? known.zh : known.en) : kind;
};

export const isReviewView = (value: string): value is DiffReviewView =>
  value === "final" ||
  value === "allMarkup" ||
  value === "simpleMarkup" ||
  value === "original";

export function parseAnchorRange(anchor: unknown): AnchorRangeInfo | null {
  if (typeof anchor !== "object" || anchor === null) return null;
  let startUtf16: number | undefined;
  let endUtf16: number | undefined;
  for (const [key, value] of Object.entries(anchor)) {
    if (key === "startUtf16" && typeof value === "number") startUtf16 = value;
    else if (key === "endUtf16" && typeof value === "number") endUtf16 = value;
  }
  return startUtf16 !== undefined && endUtf16 !== undefined
    ? { startUtf16, endUtf16 }
    : null;
}

export function readFileWithAbort(
  file: File,
  signal: AbortSignal,
): Promise<Uint8Array> {
  if (signal.aborted) return Promise.reject(abortReason(signal));
  return new Promise<Uint8Array>((resolve, reject) => {
    const onAbort = () => reject(abortReason(signal));
    signal.addEventListener("abort", onAbort, { once: true });
    file.arrayBuffer().then(
      (buffer) => {
        signal.removeEventListener("abort", onAbort);
        if (signal.aborted) onAbort();
        else resolve(new Uint8Array(buffer));
      },
      (error: unknown) => {
        signal.removeEventListener("abort", onAbort);
        reject(error);
      },
    );
  });
}

export function findSurfaceViewport(surface: HTMLElement): {
  readonly viewport: HTMLElement;
  readonly canvas: HTMLCanvasElement;
} | null {
  const canvas = surface.querySelector("canvas");
  if (!(canvas instanceof HTMLCanvasElement)) return null;
  const viewport = canvas.parentElement;
  return viewport instanceof HTMLElement ? { viewport, canvas } : null;
}

export function clearOverlayLayer(layerRef: {
  current: HTMLDivElement | null;
}): void {
  layerRef.current?.remove();
  layerRef.current = null;
}

export function renderOverlayRects(
  surface: HTMLElement,
  editor: DocumentEditor,
  geometry: DocxDiffGeometry | null,
  layerRef: { current: HTMLDivElement | null },
  shouldScroll: boolean,
): void {
  const snapshot = editor.getSnapshot();
  if (
    !geometry ||
    !geometry.locatable ||
    geometry.leftPage === null ||
    snapshot.closed ||
    snapshot.page !== geometry.leftPage
  ) {
    clearOverlayLayer(layerRef);
    return;
  }
  const rects = geometry.leftRects.filter(
    (rect) => rect.page === geometry.leftPage,
  );
  const targets = rects.length > 0 ? findSurfaceViewport(surface) : null;
  if (!targets) {
    clearOverlayLayer(layerRef);
    return;
  }
  const { viewport, canvas } = targets;
  const pageRegion = editor.layout.regions[geometry.leftPage];
  const canvasRect = canvas.getBoundingClientRect();
  const viewportRect = viewport.getBoundingClientRect();
  const scale =
    canvasRect.width > 0 && pageRegion && pageRegion.width > 0
      ? canvasRect.width / pageRegion.width
      : (snapshot.zoom * 96) / 72;
  const originX = canvasRect.left - viewportRect.left + viewport.scrollLeft;
  const originY = canvasRect.top - viewportRect.top + viewport.scrollTop;

  let layer = layerRef.current;
  if (!layer || layer.parentElement !== viewport) {
    layer?.remove();
    layer = viewport.ownerDocument.createElement("div");
    layer.dataset.wasmofficeDiffOverlay = "true";
    layer.dataset.testid = "docx-diff-overlay";
    layer.setAttribute("aria-hidden", "true");
    Object.assign(layer.style, {
      position: "absolute",
      top: "0",
      left: "0",
      width: "0",
      height: "0",
      pointerEvents: "none",
      zIndex: "4",
    });
    viewport.append(layer);
    layerRef.current = layer;
  }

  const nodes = rects.map((rect) => {
    const marker = viewport.ownerDocument.createElement("div");
    marker.dataset.testid = "docx-diff-highlight-rect";
    marker.dataset.diffItem = geometry.itemId;
    marker.dataset.diffPage = String(rect.page);
    Object.assign(marker.style, {
      position: "absolute",
      left: `${originX + rect.x * scale}px`,
      top: `${originY + rect.y * scale}px`,
      width: `${Math.max(2, rect.width * scale)}px`,
      height: `${Math.max(2, rect.height * scale)}px`,
      background: "rgba(234, 179, 8, 0.28)",
      border: "1.5px solid rgba(202, 138, 4, 0.9)",
      borderRadius: "2px",
      boxSizing: "border-box",
      pointerEvents: "none",
    });
    return marker;
  });
  layer.replaceChildren(...nodes);

  const first =
    shouldScroll && viewport.clientHeight > 0 ? rects[0] : undefined;
  if (!first) return;
  const top = originY + first.y * scale;
  const left = originX + first.x * scale;
  const bottom = top + Math.max(2, first.height * scale);
  const right = left + Math.max(2, first.width * scale);
  if (
    top < viewport.scrollTop ||
    bottom > viewport.scrollTop + viewport.clientHeight ||
    left < viewport.scrollLeft ||
    right > viewport.scrollLeft + viewport.clientWidth
  ) {
    viewport.scrollTo({
      top: Math.max(0, top - viewport.clientHeight / 3),
      left: Math.max(0, left - viewport.clientWidth / 3),
    });
  }
}

export const isEditableTarget = (target: EventTarget | null): boolean =>
  target instanceof HTMLElement &&
  (target.isContentEditable ||
    target.tagName === "INPUT" ||
    target.tagName === "SELECT" ||
    target.tagName === "TEXTAREA");

export function formatTruncationNotice(
  truncated: boolean,
  unrefinedCount: number,
  zh: boolean,
): string {
  if (truncated && unrefinedCount > 0) {
    return zh
      ? `比较结果已截断，另有 ${unrefinedCount} 个未细化区域未完成逐项比较。`
      : `Comparison results are truncated. ${unrefinedCount} unrefined range(s) were not diffed in detail.`;
  }
  if (truncated) {
    return zh
      ? "比较结果达到上限并已截断，未显示全部差异。"
      : "Comparison results are truncated due to comparison limits.";
  }
  return zh
    ? `有 ${unrefinedCount} 个未细化区域未能完成逐项比较。`
    : `${unrefinedCount} unrefined range(s) could not be diffed in detail.`;
}

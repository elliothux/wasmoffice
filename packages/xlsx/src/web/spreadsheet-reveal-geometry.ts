import { DocumentError } from "@wasmoffice/wasm/abi/session";
import {
  xlsxWorksheetColumns,
  xlsxWorksheetRows,
} from "@wasmoffice/wasm/engine-source";
import type {
  XlsxAnchor,
  XlsxDocumentLocation,
} from "@wasmoffice/wasm/inspect";
import type { EditorSnapshot } from "@wasmoffice/web-core/editor-state";
import type {
  HighlightRect,
  RevealHostPolicy,
  RevealOverlay,
} from "@wasmoffice/web-core/reveal";
import type { CellRange, XlsxQuery, XlsxViewport } from "../core/xlsx.js";
import { xlsxBounds } from "../core/xlsx-geometry.js";
import type { SpreadsheetEditorData } from "./spreadsheet-semantics.js";
import { splitViewportScroll } from "./spreadsheet-split.js";
import {
  retryableViewportError,
  type GridRenderTarget,
} from "./spreadsheet-viewport.js";
import type { XlsxClient } from "./xlsx.js";

export interface CellRectTarget {
  readonly sheetId: string;
  readonly topRow: number;
  readonly leftCol: number;
  readonly bottomRow: number;
  readonly rightCol: number;
  readonly label: string;
}

export interface ActiveXlsxReveal {
  readonly revision: number;
  readonly location: XlsxDocumentLocation;
  readonly sheetId: string;
  readonly target: CellRectTarget;
  showing: boolean;
}

export interface XlsxRevealHost {
  readonly client: XlsxClient;
  readonly target: GridRenderTarget;
  readonly container: HTMLElement;
  readonly viewport: HTMLElement;
  readonly signal: AbortSignal;
  readonly profile: Record<string, string>;
  readonly slicerHover: { object: string; index: number } | undefined;
  editingShapeText(sheet: string): string | undefined;
  assertOpen(): void;
  snapshot(): EditorSnapshot<SpreadsheetEditorData>;
  state(): XlsxQuery;
  layout(): XlsxViewport | undefined;
  scale(): number;
  contentVersion(): string | undefined;
  initialRevision(): number;
  recoveredFromJournal(): boolean;
  revealPolicy(): RevealHostPolicy;
  generation(): number;
  nextGeneration(): number;
  overlay(): RevealOverlay;
  read<T>(action: () => Promise<T>): Promise<T>;
  commitViewport(
    query: XlsxQuery,
    layout: XlsxViewport,
    zoom: number,
  ): Promise<void>;
}

const recoveryZooms = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 4];

export function colIndexToName(col: number): string {
  let n = col;
  let out = "";
  while (n > 0) {
    const rem = (n - 1) % 26;
    out = String.fromCharCode(65 + rem) + out;
    n = Math.floor((n - 1) / 26);
  }
  return out;
}

export interface SelectionAreaEndpoint {
  readonly anchor: string;
  readonly focus: string;
}

export interface PreviousSelectionSnapshot {
  readonly areas: readonly string[];
  readonly anchor: string;
  readonly focus: string;
  readonly endpoints?: readonly SelectionAreaEndpoint[];
}

function formatCellRange({ top, left, bottom, right }: CellRange): string {
  const start = `${colIndexToName(left)}${top}`;
  return top === bottom && left === right
    ? start
    : `${start}:${colIndexToName(right)}${bottom}`;
}

export function collectPreviousSelection(
  state: XlsxQuery,
): PreviousSelectionSnapshot {
  const allAreas = state.selection.areas;
  const activeRange = allAreas.at(-1) ?? state.selection.range;
  const areas =
    allAreas.length > 0
      ? allAreas.map(formatCellRange)
      : [formatCellRange(activeRange)];
  const insideRange = (
    ref: string | undefined,
    boundsRange: CellRange,
  ): string | undefined => {
    const bounds = parseOptionalBounds(ref);
    if (
      bounds &&
      bounds.top === bounds.bottom &&
      bounds.left === bounds.right &&
      bounds.top >= boundsRange.top &&
      bounds.top <= boundsRange.bottom &&
      bounds.left >= boundsRange.left &&
      bounds.left <= boundsRange.right
    ) {
      return `${colIndexToName(bounds.left)}${bounds.top}`;
    }
    return undefined;
  };
  const insideActive = (ref: string | undefined): string | undefined =>
    insideRange(ref, activeRange);
  const anchor =
    insideActive(state.selection.anchor) ??
    `${colIndexToName(activeRange.left)}${activeRange.top}`;
  const explicitFocus = insideActive(state.selection.focus);
  let focus = explicitFocus;
  if (focus === undefined) {
    const anchorBounds = parseOptionalBounds(anchor);
    if (
      anchorBounds &&
      (anchorBounds.top === activeRange.top ||
        anchorBounds.top === activeRange.bottom) &&
      (anchorBounds.left === activeRange.left ||
        anchorBounds.left === activeRange.right)
    ) {
      const focusRow =
        anchorBounds.top === activeRange.top
          ? activeRange.bottom
          : activeRange.top;
      const focusCol =
        anchorBounds.left === activeRange.left
          ? activeRange.right
          : activeRange.left;
      focus = `${colIndexToName(focusCol)}${focusRow}`;
    } else {
      focus = anchor;
    }
  }
  const rawEndpoints = state.selection.areaEndpoints;
  let endpoints: SelectionAreaEndpoint[] | undefined;
  if (
    rawEndpoints !== undefined &&
    allAreas.length > 0 &&
    rawEndpoints.length === allAreas.length
  ) {
    const validated: SelectionAreaEndpoint[] = [];
    for (let i = 0; i < allAreas.length; i++) {
      const areaRange = allAreas[i]!;
      const ep = rawEndpoints[i]!;
      if (i === allAreas.length - 1) {
        validated.push({ anchor, focus });
      } else {
        const epAnchor = insideRange(ep.anchor, areaRange);
        const epFocus = insideRange(ep.focus, areaRange);
        if (epAnchor !== undefined && epFocus !== undefined) {
          validated.push({ anchor: epAnchor, focus: epFocus });
        } else {
          validated.push({
            anchor: `${colIndexToName(areaRange.left)}${areaRange.top}`,
            focus: `${colIndexToName(areaRange.right)}${areaRange.bottom}`,
          });
        }
      }
    }
    endpoints = validated;
  }
  return endpoints !== undefined
    ? { areas, anchor, focus, endpoints }
    : { areas, anchor, focus };
}

function parseOptionalBounds(
  ref: string | undefined,
):
  | { top: number; left: number; bottom: number; right: number }
  | null
  | undefined {
  if (ref === undefined) return undefined;
  try {
    return xlsxBounds(ref, xlsxWorksheetRows * xlsxWorksheetColumns);
  } catch {
    return null;
  }
}

function isValidCoord(value: number | undefined, max: number): boolean {
  return (
    value === undefined ||
    (Number.isInteger(value) && value >= 1 && value <= max)
  );
}

export function resolveCellTarget(
  anchor: XlsxAnchor,
): CellRectTarget | undefined {
  if (typeof anchor.sheetId !== "string" || anchor.sheetId.length === 0) {
    return undefined;
  }
  if (
    !isValidCoord(anchor.row, xlsxWorksheetRows) ||
    !isValidCoord(anchor.col, xlsxWorksheetColumns) ||
    !isValidCoord(anchor.startCol, xlsxWorksheetColumns) ||
    !isValidCoord(anchor.endCol, xlsxWorksheetColumns)
  ) {
    return undefined;
  }
  if (
    anchor.col !== undefined &&
    anchor.startCol !== undefined &&
    anchor.col !== anchor.startCol
  ) {
    return undefined;
  }
  if (
    anchor.startCol !== undefined &&
    anchor.endCol !== undefined &&
    anchor.endCol < anchor.startCol
  ) {
    return undefined;
  }

  const a1Bounds = parseOptionalBounds(anchor.a1);
  const rangeBounds = parseOptionalBounds(anchor.range);
  if (a1Bounds === null || rangeBounds === null) return undefined;

  if (a1Bounds && rangeBounds) {
    const a1IsSingle =
      a1Bounds.top === a1Bounds.bottom && a1Bounds.left === a1Bounds.right;
    const sameBox =
      a1Bounds.top === rangeBounds.top &&
      a1Bounds.bottom === rangeBounds.bottom &&
      a1Bounds.left === rangeBounds.left &&
      a1Bounds.right === rangeBounds.right;
    const isTopLeft =
      a1IsSingle &&
      a1Bounds.top === rangeBounds.top &&
      a1Bounds.left === rangeBounds.left;
    if (!sameBox && !isTopLeft) return undefined;
  }

  const refBounds = rangeBounds ?? a1Bounds;
  if (refBounds) {
    if (anchor.row !== undefined && anchor.row !== refBounds.top) {
      return undefined;
    }
    if (anchor.col !== undefined && anchor.col !== refBounds.left) {
      return undefined;
    }
    if (anchor.startCol !== undefined && anchor.startCol !== refBounds.left) {
      return undefined;
    }
    if (anchor.endCol !== undefined && anchor.endCol !== refBounds.right) {
      return undefined;
    }
    const label = anchor.range ?? anchor.a1!;
    return {
      sheetId: anchor.sheetId,
      topRow: refBounds.top,
      leftCol: refBounds.left,
      bottomRow: refBounds.bottom,
      rightCol: refBounds.right,
      label,
    };
  }

  const topRow = anchor.row;
  if (topRow === undefined) return undefined;
  const leftCol =
    anchor.col ??
    anchor.startCol ??
    (anchor.endCol === undefined ? 1 : undefined);
  const rightCol = anchor.endCol ?? anchor.col ?? anchor.startCol ?? leftCol;
  if (leftCol === undefined || rightCol === undefined || leftCol > rightCol) {
    return undefined;
  }
  const startLabel = `${colIndexToName(leftCol)}${topRow}`;
  const label =
    leftCol === rightCol
      ? startLabel
      : `${startLabel}:${colIndexToName(rightCol)}${topRow}`;
  return {
    sheetId: anchor.sheetId,
    topRow,
    leftCol,
    bottomRow: topRow,
    rightCol,
    label,
  };
}

export function matchingVisibleCells(
  layout: XlsxViewport,
  target: CellRectTarget,
) {
  return layout.cells.filter(
    ({ range }) =>
      range.top <= target.bottomRow &&
      range.bottom >= target.topRow &&
      range.left <= target.rightCol &&
      range.right >= target.leftCol,
  );
}

export function hasVisibleIntersection(
  layout: XlsxViewport,
  target: CellRectTarget,
): boolean {
  const matches = matchingVisibleCells(layout, target);
  return matches.some((item) => {
    const left = Math.max(item.rect.x, item.clip.x);
    const top = Math.max(item.rect.y, item.clip.y);
    const right = Math.min(
      item.rect.x + item.rect.width,
      item.clip.x + item.clip.width,
    );
    const bottom = Math.min(
      item.rect.y + item.rect.height,
      item.clip.y + item.clip.height,
    );
    return right > left && bottom > top;
  });
}

export function isTargetUnclipped(
  layout: XlsxViewport,
  target: CellRectTarget,
): boolean {
  const matches = matchingVisibleCells(layout, target);
  if (matches.length === 0) return false;
  return matches.some(
    ({ rect, clip }) =>
      rect.width > 0 &&
      rect.height > 0 &&
      rect.x >= clip.x - 0.5 &&
      rect.x + rect.width <= clip.x + clip.width + 0.5 &&
      rect.y >= clip.y - 0.5 &&
      rect.y + rect.height <= clip.y + clip.height + 0.5,
  );
}

export function computeCellHighlightRects(
  layout: XlsxViewport,
  target: CellRectTarget,
  scale: number,
  canvas: HTMLCanvasElement,
  container: HTMLElement,
): { rects: HighlightRect[]; display: string } {
  const matches = matchingVisibleCells(layout, target);
  if (matches.length === 0) {
    return { rects: [], display: "" };
  }
  const canvasBounds = canvas.getBoundingClientRect();
  const containerBounds = container.getBoundingClientRect();
  const hasLayout = containerBounds.width > 0 || containerBounds.height > 0;
  const originX = hasLayout ? canvasBounds.left - containerBounds.left : 0;
  const originY = hasLayout ? canvasBounds.top - containerBounds.top : 0;

  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  let display = "";

  for (const item of matches) {
    if (!display && item.display) display = item.display;
    const left = Math.max(item.rect.x, item.clip.x);
    const top = Math.max(item.rect.y, item.clip.y);
    const right = Math.min(
      item.rect.x + item.rect.width,
      item.clip.x + item.clip.width,
    );
    const bottom = Math.min(
      item.rect.y + item.rect.height,
      item.clip.y + item.clip.height,
    );
    if (right <= left || bottom <= top) continue;
    minX = Math.min(minX, left);
    minY = Math.min(minY, top);
    maxX = Math.max(maxX, right);
    maxY = Math.max(maxY, bottom);
  }

  if (!Number.isFinite(minX) || maxX <= minX || maxY <= minY) {
    return { rects: [], display };
  }

  return {
    rects: [
      {
        x: originX + minX * scale,
        y: originY + minY * scale,
        width: Math.max(2, (maxX - minX) * scale),
        height: Math.max(2, (maxY - minY) * scale),
      },
    ],
    display,
  };
}

export async function probeViewport(
  host: XlsxRevealHost,
  query: XlsxQuery,
  scrollX: number,
  scrollY: number,
  requestedZoom: number,
  signal: AbortSignal | undefined,
): Promise<{ layout: XlsxViewport; zoom: number }> {
  let zoom = requestedZoom;
  let initialError: DocumentError | undefined;
  const splitScroll = splitViewportScroll(host.viewport, query);
  const editingShapeText = host.editingShapeText(query.sheet);

  for (;;) {
    const scale = (zoom * 96) / 72;
    const width = Math.max(120, host.viewport.clientWidth / scale);
    const height = Math.max(60, host.viewport.clientHeight / scale);
    const geometry = {
      scrollX,
      scrollY,
      width,
      height,
      profile: host.profile,
      reveal: false,
      screenScale: scale * window.devicePixelRatio,
      ...(splitScroll ? { splitScroll } : {}),
      ...(host.slicerHover ? { slicerHover: host.slicerHover } : {}),
      ...(editingShapeText ? { editingShapeText } : {}),
    };
    try {
      const layout = await host.client.execute(
        { operation: "viewportXlsx", ...geometry, sheet: query.sheet },
        signal ? { lane: "viewport", signal } : undefined,
      );
      return { layout, zoom };
    } catch (error) {
      if (
        !(error instanceof DocumentError) ||
        !retryableViewportError(error, geometry)
      ) {
        throw error;
      }
      initialError ??= error;
      const next = recoveryZooms.find((candidate) => candidate > zoom);
      if (next === undefined) throw initialError;
      zoom = next;
    }
  }
}

export function nextScrollAdjustment(
  layout: XlsxViewport,
  query: XlsxQuery,
  target: CellRectTarget,
): { scrollX: number; scrollY: number } | undefined {
  const defaultRowH = query.dimensions.rowHeight ?? 15;
  const defaultColW = query.dimensions.columnWidth ?? 64;

  const matches = matchingVisibleCells(layout, target);
  if (matches.length > 0) {
    const first = matches[0]!;
    let nextX = layout.scrollX;
    let nextY = layout.scrollY;
    if (first.rect.y < first.clip.y - 0.5) {
      nextY = Math.max(0, layout.scrollY - (first.clip.y - first.rect.y));
    } else if (
      first.rect.y + first.rect.height >
      first.clip.y + first.clip.height + 0.5
    ) {
      nextY =
        layout.scrollY +
        (first.rect.y + first.rect.height - (first.clip.y + first.clip.height));
    }
    const dxLeft = first.clip.x - first.rect.x;
    const dxRight =
      first.rect.x + first.rect.width - (first.clip.x + first.clip.width);
    if (layout.rtl) {
      if (dxRight > 0.5) nextX = Math.max(0, layout.scrollX - dxRight);
      else if (dxLeft > 0.5) nextX = layout.scrollX + dxLeft;
    } else {
      if (dxLeft > 0.5) nextX = Math.max(0, layout.scrollX - dxLeft);
      else if (dxRight > 0.5) nextX = layout.scrollX + dxRight;
    }
    if (
      Math.abs(nextX - layout.scrollX) < 0.5 &&
      Math.abs(nextY - layout.scrollY) < 0.5
    ) {
      return undefined;
    }
    return { scrollX: nextX, scrollY: nextY };
  }

  let minScrollRow = Infinity;
  let maxScrollRow = -Infinity;
  let minScrollCol = Infinity;
  let maxScrollCol = -Infinity;
  let minRowTop = Infinity;
  let maxRowBottom = -Infinity;
  let minColLeft = Infinity;
  let maxColRight = -Infinity;

  for (const item of layout.cells) {
    if (item.cell.row > query.frozen.rows) {
      minScrollRow = Math.min(minScrollRow, item.range.top);
      maxScrollRow = Math.max(maxScrollRow, item.range.bottom);
      minRowTop = Math.min(minRowTop, item.rect.y);
      maxRowBottom = Math.max(maxRowBottom, item.rect.y + item.rect.height);
    }
    if (item.cell.column > query.frozen.columns) {
      minScrollCol = Math.min(minScrollCol, item.range.left);
      maxScrollCol = Math.max(maxScrollCol, item.range.right);
      minColLeft = Math.min(minColLeft, item.rect.x);
      maxColRight = Math.max(maxColRight, item.rect.x + item.rect.width);
    }
  }

  let nextY = layout.scrollY;
  if (target.topRow <= query.frozen.rows) {
    nextY = 0;
  } else if (Number.isFinite(minScrollRow) && Number.isFinite(maxScrollRow)) {
    const rowSpan = Math.max(1, maxScrollRow - minScrollRow + 1);
    const avgRowH = Math.max(
      8,
      (maxRowBottom - minRowTop) / rowSpan || defaultRowH,
    );
    if (target.topRow > maxScrollRow) {
      nextY =
        layout.scrollY +
        Math.max(defaultRowH, (target.topRow - maxScrollRow) * avgRowH);
    } else if (target.topRow < minScrollRow) {
      nextY = Math.max(
        0,
        layout.scrollY -
          Math.max(defaultRowH, (minScrollRow - target.topRow) * avgRowH),
      );
    }
  }

  let nextX = layout.scrollX;
  if (target.leftCol <= query.frozen.columns) {
    nextX = 0;
  } else if (Number.isFinite(minScrollCol) && Number.isFinite(maxScrollCol)) {
    const colSpan = Math.max(1, maxScrollCol - minScrollCol + 1);
    const avgColW = Math.max(
      20,
      (maxColRight - minColLeft) / colSpan || defaultColW,
    );
    if (target.leftCol > maxScrollCol) {
      nextX =
        layout.scrollX +
        Math.max(defaultColW, (target.leftCol - maxScrollCol) * avgColW);
    } else if (target.leftCol < minScrollCol) {
      nextX = Math.max(
        0,
        layout.scrollX -
          Math.max(defaultColW, (minScrollCol - target.leftCol) * avgColW),
      );
    }
  }

  if (
    Math.abs(nextX - layout.scrollX) < 0.5 &&
    Math.abs(nextY - layout.scrollY) < 0.5
  ) {
    return undefined;
  }
  return { scrollX: nextX, scrollY: nextY };
}

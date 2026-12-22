import { DocumentError } from "@wasmoffice/wasm/abi/session";
import {
  xlsxWorksheetColumns,
  xlsxWorksheetRows,
} from "@wasmoffice/wasm/engine-source";
import type {
  DocumentLocation,
  RevealResult,
  XlsxAnchor,
  XlsxDocumentLocation,
} from "@wasmoffice/wasm/inspect";
import {
  validateRevealLocation,
  type HighlightRect,
  type RevealOptions,
  type RevealOverlay,
} from "@wasmoffice/web-core/reveal";
import type { EditorSnapshot } from "@wasmoffice/web-core/editor-state";
import type { XlsxQuery, XlsxViewport } from "../core/xlsx.js";
import { xlsxBounds } from "../core/xlsx-geometry.js";
import type { SpreadsheetEditorData } from "./spreadsheet-semantics.js";
import { splitViewportScroll } from "./spreadsheet-split.js";
import {
  retryableViewportError,
  type GridRenderTarget,
} from "./spreadsheet-viewport.js";
import type { XlsxClient } from "./xlsx.js";

interface CellRectTarget {
  readonly sheetId: string;
  readonly topRow: number;
  readonly leftCol: number;
  readonly bottomRow: number;
  readonly rightCol: number;
  readonly label: string;
}

interface ActiveXlsxReveal {
  readonly revision: number;
  readonly sheetId: string;
  readonly target: CellRectTarget;
  showing: boolean;
}

export interface XlsxRevealHost {
  readonly client: XlsxClient;
  readonly target: GridRenderTarget;
  readonly container: HTMLElement;
  readonly viewport: HTMLElement;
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

const abortSentinel = Symbol("xlsx-reveal-aborted");
const recoveryZooms = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 4];

function colIndexToName(col: number): string {
  let n = col;
  let out = "";
  while (n > 0) {
    const rem = (n - 1) % 26;
    out = String.fromCharCode(65 + rem) + out;
    n = Math.floor((n - 1) / 26);
  }
  return out;
}

function resolveCellTarget(anchor: XlsxAnchor): CellRectTarget | undefined {
  if (typeof anchor.sheetId !== "string" || anchor.sheetId.length === 0) {
    return undefined;
  }
  const ref = anchor.range ?? anchor.a1;
  if (ref !== undefined) {
    try {
      const bounds = xlsxBounds(ref, xlsxWorksheetRows * xlsxWorksheetColumns);
      return {
        sheetId: anchor.sheetId,
        topRow: bounds.top,
        leftCol: bounds.left,
        bottomRow: bounds.bottom,
        rightCol: bounds.right,
        label: ref,
      };
    } catch {
      return undefined;
    }
  }
  const topRow = anchor.row;
  const leftCol = anchor.col ?? anchor.startCol ?? 1;
  const rightCol = anchor.endCol ?? anchor.col ?? anchor.startCol ?? leftCol;
  if (
    !Number.isInteger(topRow) ||
    !Number.isInteger(leftCol) ||
    !Number.isInteger(rightCol) ||
    topRow < 1 ||
    topRow > xlsxWorksheetRows ||
    leftCol < 1 ||
    rightCol > xlsxWorksheetColumns ||
    leftCol > rightCol
  ) {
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

function matchingVisibleCells(layout: XlsxViewport, target: CellRectTarget) {
  return layout.cells.filter(
    ({ range }) =>
      range.top <= target.bottomRow &&
      range.bottom >= target.topRow &&
      range.left <= target.rightCol &&
      range.right >= target.leftCol,
  );
}

function isTargetUnclipped(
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

function computeCellHighlightRects(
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

async function probeViewport(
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

function nextScrollAdjustment(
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

export class XlsxRevealController {
  private active: ActiveXlsxReveal | undefined;

  constructor(private readonly host: XlsxRevealHost) {}

  private wasDismissedByEscape(active: ActiveXlsxReveal): boolean {
    return (
      active.showing &&
      !this.host.container.querySelector("[data-wasmoffice-reveal-overlay]")
    );
  }

  sync(): void {
    const active = this.active;
    if (!active) return;
    if (this.wasDismissedByEscape(active)) {
      this.active = undefined;
      return;
    }
    const state = this.host.state();
    const layout = this.host.layout();
    if (
      state.revision !== active.revision ||
      state.sheet !== active.sheetId ||
      !layout
    ) {
      this.active = undefined;
      this.host.overlay().clear(false);
      return;
    }
    const { rects } = computeCellHighlightRects(
      layout,
      active.target,
      this.host.scale(),
      this.host.target.surface.canvas,
      this.host.container,
    );
    active.showing = rects.length > 0;
    this.host.overlay().show(rects);
  }

  async reveal(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult> {
    this.host.assertOpen();
    const snapshot = this.host.snapshot();
    const validationError = validateRevealLocation(location, {
      format: "xlsx",
      contentVersion: this.host.contentVersion(),
      sessionId: String(snapshot.documentId),
      revision: snapshot.revision,
      initialRevision: this.host.initialRevision(),
      dirty: snapshot.modified,
      allowHidden: true,
      allowComments: true,
      allowNotes: true,
      allowDeleted: false,
    });
    if (validationError) return validationError;

    const signal = options?.signal;
    signal?.throwIfAborted();
    const generation = this.host.nextGeneration();
    const xlsxLocation = location as XlsxDocumentLocation;
    const target = resolveCellTarget(xlsxLocation.anchor);
    if (!target) {
      return {
        status: "not-found",
        reason: "Target XLSX cell anchor not found",
      };
    }

    const currentState = this.host.state();
    const sheetInfo = currentState.sheets.find((s) => s.id === target.sheetId);
    if (!sheetInfo) {
      return { status: "not-found", reason: "Target worksheet not found" };
    }
    if (
      sheetInfo.state !== "visible" &&
      !xlsxLocation.viewPolicy?.includeHidden
    ) {
      return {
        status: "forbidden",
        reason: "Target worksheet is hidden",
        location,
      };
    }
    if (sheetInfo.kind === "chartsheet") {
      return {
        status: "unsupported",
        reason: "Chart sheets do not support cell reveal",
        location,
      };
    }

    const result = await this.host.read(
      async (): Promise<RevealResult | typeof abortSentinel> => {
        try {
          signal?.throwIfAborted();
          if (generation !== this.host.generation()) {
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }

          const latestState = this.host.state();
          if (this.host.client.isRangeBacked() && !this.host.client.readOnly) {
            await this.host.client.execute({
              operation: "extractXlsxRows",
              sheetId: target.sheetId,
              startRow: target.topRow,
              startCol: target.leftCol,
              batchSize: 1,
              sparse: true,
              allowHidden: Boolean(xlsxLocation.viewPolicy?.includeHidden),
            });
            signal?.throwIfAborted();
            if (generation !== this.host.generation()) {
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }
          }

          const targetQuery =
            latestState.sheet === target.sheetId
              ? latestState
              : await this.host.client.execute({
                  operation: "queryXlsx",
                  sheet: target.sheetId,
                });
          signal?.throwIfAborted();
          if (generation !== this.host.generation()) {
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }

          const existingLayout = this.host.layout();
          const alreadyVisible =
            latestState.sheet === target.sheetId &&
            existingLayout !== undefined &&
            isTargetUnclipped(existingLayout, target);

          let finalLayout = existingLayout;
          if (!alreadyVisible || !finalLayout) {
            const defaultRowH = targetQuery.dimensions.rowHeight ?? 15;
            const defaultColW = targetQuery.dimensions.columnWidth ?? 64;
            const requestedZoom =
              this.host.target.surface.sheetZoom(targetQuery);
            let scrollY =
              target.topRow <= targetQuery.frozen.rows
                ? 0
                : Math.max(
                    0,
                    (target.topRow - targetQuery.frozen.rows - 2) * defaultRowH,
                  );
            let scrollX =
              target.leftCol <= targetQuery.frozen.columns
                ? 0
                : Math.max(
                    0,
                    (target.leftCol - targetQuery.frozen.columns - 2) *
                      defaultColW,
                  );
            if (latestState.sheet === target.sheetId && existingLayout) {
              const visible = matchingVisibleCells(existingLayout, target);
              if (visible.length > 0) {
                scrollX = existingLayout.scrollX;
                scrollY = existingLayout.scrollY;
              }
            }

            let probeZoom = requestedZoom;
            let probeLayout: XlsxViewport | undefined;
            for (let step = 0; step < 6; step++) {
              const probed = await probeViewport(
                this.host,
                targetQuery,
                scrollX,
                scrollY,
                probeZoom,
                signal,
              );
              signal?.throwIfAborted();
              if (generation !== this.host.generation()) {
                return {
                  status: "stale",
                  reason: "Superseded by a newer reveal request",
                  location,
                };
              }
              probeLayout = probed.layout;
              probeZoom = probed.zoom;
              if (isTargetUnclipped(probeLayout, target)) break;
              const adj = nextScrollAdjustment(
                probeLayout,
                targetQuery,
                target,
              );
              if (!adj) break;
              scrollX = adj.scrollX;
              scrollY = adj.scrollY;
            }

            if (!probeLayout) {
              return {
                status: "not-found",
                reason: "Target cell viewport unavailable",
              };
            }

            await this.host.target.surface.prepare(
              this.host.client,
              targetQuery.revision,
              targetQuery.hasDrawing ? [targetQuery.sheet] : [],
              this.host.profile,
              signal,
              probeZoom,
            );
            signal?.throwIfAborted();
            if (generation !== this.host.generation()) {
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }

            await this.host.commitViewport(targetQuery, probeLayout, probeZoom);
            signal?.throwIfAborted();
            if (generation !== this.host.generation()) {
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }
            finalLayout = this.host.layout() ?? probeLayout;
          }

          const overlay = this.host.overlay();
          if (options?.highlight !== false) {
            const { rects, display } = computeCellHighlightRects(
              finalLayout,
              target,
              this.host.scale(),
              this.host.target.surface.canvas,
              this.host.container,
            );
            const announcement = display
              ? `Revealed ${sheetInfo.name}!${target.label}: ${display.slice(0, 120)}`
              : `Revealed ${sheetInfo.name}!${target.label}`;
            this.active = {
              revision: targetQuery.revision,
              sheetId: target.sheetId,
              target,
              showing: rects.length > 0,
            };
            overlay.show(rects, announcement);
          } else {
            this.active = undefined;
            overlay.clear(false);
          }

          return { status: "revealed", location };
        } catch (error) {
          if (signal?.aborted) return abortSentinel;
          throw error;
        }
      },
    );

    if (result === abortSentinel) {
      signal?.throwIfAborted();
      throw new DOMException("Aborted", "AbortError");
    }
    return result;
  }

  dispose(): void {
    this.active = undefined;
  }
}

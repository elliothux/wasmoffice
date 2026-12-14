import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { frameScene } from "@wasmoffice/web-core/frame";
import type {
  XlsxQuery,
  XlsxSelectionGeometry,
  XlsxViewport,
} from "../core/xlsx.js";
import type { SpreadsheetCanvas } from "./spreadsheet-canvas.js";
import { gridScrollChanged, updateGridScroll } from "./spreadsheet-elements.js";
import { prepareGridViewport } from "./spreadsheet-elements.js";
import type { XlsxClient } from "./xlsx.js";
import type { XlsxFrameView } from "../core/xlsx-frame.js";
import type { SpreadsheetEditorQueue } from "./spreadsheet-editor-queue.js";
import { presentSplitPanes, splitViewportScroll } from "./spreadsheet-split.js";
import {
  type RichDraftSelection,
  commitCellDraft,
  replaceCellDraft,
  type CellDraft,
} from "./spreadsheet-input.js";

export function gridFrameViewport(
  viewport: HTMLElement,
  query: XlsxQuery,
  previousScrollX: number,
  zoom: number,
  profile: Record<string, string>,
  reveal: boolean,
  slicerHover?: { object: string; index: number },
  editingShapeText?: string,
): XlsxFrameView["viewport"] {
  const scale = (zoom * 96) / 72;
  const splitScroll = splitViewportScroll(viewport, query);
  return {
    ...prepareGridViewport(viewport, query.view.rtl, previousScrollX, scale),
    profile,
    reveal,
    screenScale: scale * window.devicePixelRatio,
    ...(splitScroll ? { splitScroll } : {}),
    ...(slicerHover ? { slicerHover } : {}),
    ...(editingShapeText ? { editingShapeText } : {}),
  };
}

const recoveryZooms = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 4];
const visibleGridBudgetMessages = new Set([
  "Visible cells exceed 4096 cells",
  "Visible cells including aligned text exceed 4096 cells",
  "Visible cells including overflowing text exceed 4096 cells",
  "Visible text exceeds budget",
  "Visible filled text exceeds budget",
  "Visible overflow text exceeds budget",
]);

export function retryableViewportError(
  error: DocumentError,
  { width, height, scrollX, scrollY }: ReturnType<typeof prepareGridViewport>,
): boolean {
  if (error.code === "limit-exceeded")
    return visibleGridBudgetMessages.has(error.message);
  // Session::build_viewport uses the same error for invalid size and scroll.
  return (
    error.code === "invalid-viewport" &&
    error.message === "Invalid grid viewport" &&
    Number.isFinite(width) &&
    Number.isFinite(height) &&
    width >= 90 &&
    height >= 45 &&
    (width > 14400 || height > 14400) &&
    scrollX >= 0 &&
    scrollX <= 1000000000 &&
    scrollY >= 0 &&
    scrollY <= 1000000000
  );
}

export async function requestGridViewport(
  client: XlsxClient,
  viewport: HTMLElement,
  query: XlsxQuery,
  previousScrollX: number,
  requestedZoom: number,
  profile: Record<string, string>,
  reveal: boolean,
  slicerHover?: { object: string; index: number },
  editingShapeText?: string,
  signal?: AbortSignal,
) {
  let zoom = requestedZoom;
  let initialError: DocumentError | undefined;
  for (;;) {
    const scale = (zoom * 96) / 72;
    const geometry = gridFrameViewport(
      viewport,
      query,
      previousScrollX,
      zoom,
      profile,
      reveal,
      slicerHover,
      editingShapeText,
    );
    try {
      const layout = await client.execute(
        {
          operation: "viewportXlsx",
          ...geometry,
          sheet: query.sheet,
        },
        reveal
          ? undefined
          : {
              lane: "viewport",
              coalesce: "grid",
              ...(signal ? { signal } : {}),
            },
      );
      return { layout, viewport: geometry, scale, zoom };
    } catch (error) {
      if (
        !(error instanceof DocumentError) ||
        !retryableViewportError(error, geometry)
      )
        throw error;
      initialError ??= error;
      const next = recoveryZooms.find((candidate) => candidate > zoom);
      if (next === undefined) throw initialError;
      zoom = next;
    }
  }
}

export class GridViewportCache {
  private key = "";

  invalidate(): void {
    this.key = "";
  }

  private compute(
    state: XlsxQuery,
    geometry: ReturnType<typeof prepareGridViewport>,
    zoom: number,
    slicerHover?: { object: string; index: number },
    editingShapeText?: string,
  ): string {
    return JSON.stringify([
      state.revision,
      state.sheet,
      geometry.width,
      geometry.height,
      geometry.scrollX,
      geometry.scrollY,
      zoom,
      window.devicePixelRatio,
      slicerHover?.object ?? "",
      slicerHover?.index ?? -1,
      editingShapeText ?? "",
    ]);
  }

  record(
    state: XlsxQuery,
    geometry: ReturnType<typeof prepareGridViewport>,
    zoom: number,
    slicerHover?: { object: string; index: number },
    editingShapeText?: string,
  ): void {
    this.key = this.compute(
      state,
      geometry,
      zoom,
      slicerHover,
      editingShapeText,
    );
  }

  isFresh(
    layout: XlsxViewport | undefined,
    viewport: HTMLElement,
    state: XlsxQuery,
    zoom: number,
    slicerHover?: { object: string; index: number },
    editingShapeText?: string,
  ): boolean {
    if (!layout || viewport.hidden) return false;
    const split = splitViewportScroll(viewport, state);
    if (
      split &&
      (split.activePane !== layout.split?.activePane ||
        split.rightScroll !== layout.split.rightScroll ||
        split.bottomScroll !== layout.split.bottomScroll)
    )
      return false;
    const scale = (zoom * 96) / 72;
    const geometry = prepareGridViewport(
      viewport,
      state.view.rtl,
      layout.scrollX,
      scale,
    );
    return (
      this.key ===
      this.compute(state, geometry, zoom, slicerHover, editingShapeText)
    );
  }

  isCurrent(
    target: GridRenderTarget,
    layout: XlsxViewport | undefined,
    state: XlsxQuery,
    slicerHover?: { object: string; index: number },
    editingShapeText?: string,
  ): boolean {
    return this.isFresh(
      layout,
      target.viewport,
      state,
      target.surface.sheetZoom(state),
      slicerHover,
      editingShapeText,
    );
  }

  recordCommitted(
    viewport: HTMLElement,
    state: XlsxQuery,
    layout: XlsxViewport,
    zoom: number,
    slicerHover?: { object: string; index: number },
    editingShapeText?: string,
  ): void {
    const scale = (zoom * 96) / 72;
    const geometry = prepareGridViewport(
      viewport,
      state.view.rtl,
      layout.scrollX,
      scale,
    );
    this.record(state, geometry, zoom, slicerHover, editingShapeText);
  }
}

export interface GridRenderTarget {
  readonly viewport: HTMLElement;
  readonly spacer: HTMLElement;
  readonly surface: SpreadsheetCanvas;
  readonly viewportCache: GridViewportCache;
}

export function createGridRenderTarget(
  elements: Pick<GridRenderTarget, "viewport" | "spacer">,
  surface: SpreadsheetCanvas,
  viewportCache: GridViewportCache,
): GridRenderTarget {
  return {
    viewport: elements.viewport,
    spacer: elements.spacer,
    surface,
    viewportCache,
  };
}

export async function presentGridSelection(
  client: XlsxClient,
  layout: XlsxViewport | undefined,
  isCurrent: () => boolean,
  onSelection: (rect: XlsxSelectionGeometry) => void,
): Promise<void> {
  if (!layout) return;
  const rect = await client.execute({
    operation: "selectionXlsx",
    layoutId: layout.id,
  });
  if (isCurrent()) onSelection(rect);
}

export async function initializeGridEditor<
  T extends { dispose(): Promise<void> },
>(editor: T, init: () => Promise<void>): Promise<T> {
  try {
    await init();
    return editor;
  } catch (error) {
    await editor.dispose();
    throw error;
  }
}

export function disposeGridResources(
  surface: SpreadsheetCanvas,
  printView: { dispose(): void },
  formula: HTMLElement,
  container: HTMLElement,
): void {
  surface.dispose();
  printView.dispose();
  formula.remove();
  container.remove();
}

export async function loadGridViewport(
  client: XlsxClient,
  target: GridRenderTarget,
  state: XlsxQuery,
  scrollX: number,
  profile: Record<string, string>,
  signal: AbortSignal,
  reveal: boolean,
  slicerHover: { object: string; index: number } | undefined,
  editingShapeText: string | undefined,
  queue: SpreadsheetEditorQueue,
  isCurrent: () => boolean,
  force: boolean,
) {
  const generation = queue.viewportGeneration;
  await target.surface.prepare(
    client,
    state.revision,
    state.hasDrawing ? [state.sheet] : [],
    profile,
    signal,
    target.surface.sheetZoom(state),
  );
  // An aborted response can leave the Worker on a newer grid than the canvas.
  target.viewportCache.invalidate();
  const result = await requestGridViewport(
    client,
    target.viewport,
    state,
    scrollX,
    target.surface.sheetZoom(state),
    profile,
    reveal,
    slicerHover,
    editingShapeText,
    signal,
  );
  if (!isCurrent()) return;
  // Native scroll offsets may change before the scroll event requests a frame.
  if (
    !force &&
    viewportWasReplaced(
      target.viewport,
      result,
      generation,
      queue.viewportGeneration,
    )
  ) {
    queue.request();
    return;
  }
  return result;
}

export async function commitGridDraft(
  client: XlsxClient,
  target: GridRenderTarget,
  state: XlsxQuery,
  draft: CellDraft,
  text: string,
  acceptWarnings: boolean,
  scrollX: number,
  profile: Record<string, string>,
  paint: boolean,
  movement: XlsxFrameView["movement"],
  slicerHover?: { object: string; index: number },
  editingShapeText?: string,
  rich?: RichDraftSelection,
) {
  if (
    !rich &&
    ((!paint && !movement) ||
      target.viewport.hidden ||
      text === draft.originalInput)
  ) {
    const updated = await commitCellDraft(client, draft, text, acceptWarnings);
    return { updated, moved: false };
  }
  const command = replaceCellDraft(draft, rich?.text ?? text, acceptWarnings);
  if (rich) {
    const { start, end, patch } = rich;
    command.rich = { start, end, ...(patch ? { patch } : {}) };
  }
  if (target.viewport.hidden)
    return { updated: await client.execute(command), moved: false };
  const viewport = gridFrameViewport(
    target.viewport,
    state,
    scrollX,
    target.surface.sheetZoom(state),
    profile,
    true,
    slicerHover,
    editingShapeText,
  );
  const frame = await client.dispatchFrame({
    operation: "dispatchFrame",
    command,
    present: {
      viewport,
      knownPictures: target.surface.knownPictures(viewport.screenScale),
      ...(movement ? { movement } : {}),
    },
  });
  return {
    updated: frame.state,
    moved: movement !== undefined,
    present: () => {
      try {
        const scene = frameScene(frame.presentation);
        target.surface.usePictures(
          scene,
          undefined,
          false,
          viewport.screenScale,
        );
        return scene;
      } catch (error) {
        if (!(
          error instanceof DocumentError &&
          retryableViewportError(error, viewport)
        ))
          throw error;
      }
    },
  };
}

function viewportWasReplaced(
  element: HTMLElement,
  result: Awaited<ReturnType<typeof requestGridViewport>>,
  oldGeneration: number,
  generation: number,
): boolean {
  return (
    oldGeneration !== generation ||
    gridScrollChanged(element, result.viewport, result.scale)
  );
}

export function carryGridPictures(
  target: GridRenderTarget,
  client: XlsxClient,
  state: XlsxQuery,
  fromRevision: number,
  toRevision: number,
  profile: Record<string, string>,
): void {
  target.surface.carryForward(
    client,
    fromRevision,
    toRevision,
    state.hasDrawing ? [state.sheet] : [],
    profile,
  );
}

export async function applyCommittedDrawingLayout(
  target: GridRenderTarget,
  client: XlsxClient,
  query: XlsxQuery,
  layout: XlsxViewport,
  zoom: number,
  slicerHover?: { object: string; index: number },
  editingShapeText?: string,
  paintOnly = false,
): Promise<number> {
  target.viewportCache.recordCommitted(
    target.viewport,
    query,
    layout,
    zoom,
    slicerHover,
    editingShapeText,
  );
  const scale = await target.surface.drawSheet(client, query, layout, zoom);
  presentSplitPanes(target.viewport, query, layout, scale);
  const diagnostics = target.surface.pictureDiagnostics;
  if (diagnostics.length)
    layout.diagnostics = [...new Set([...layout.diagnostics, ...diagnostics])];
  if (!paintOnly)
    updateGridScroll(target.viewport, target.spacer, layout, scale);
  return scale;
}

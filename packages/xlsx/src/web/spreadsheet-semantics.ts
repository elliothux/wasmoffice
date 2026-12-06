import { EditorState } from "@open-document/web-core/editor-state";
import type { XlsxViewport, XlsxQuery } from "../core/xlsx.js";
import type { SpreadsheetPrint } from "./spreadsheet-print.js";

export interface SpreadsheetEditorData {
  readonly query: XlsxQuery;
  readonly printPage: number;
  readonly printPages: number;
  readonly printVisible: boolean;
}

export function spreadsheetHistory(state: XlsxQuery) {
  return {
    revision: state.revision,
    contentRevision: state.contentRevision,
    canUndo: state.canUndo,
    canRedo: state.canRedo,
  };
}

export function createSpreadsheetState(
  state: XlsxQuery,
): EditorState<SpreadsheetEditorData> {
  return new EditorState<SpreadsheetEditorData>("xlsx", {
    ...spreadsheetHistory(state),
    readOnlyReason: state.readOnlyReason,
    diagnostics: state.diagnostics,
    data: { query: state, printPage: 0, printPages: 0, printVisible: false },
  });
}

export function publishSpreadsheetState(
  observable: EditorState<SpreadsheetEditorData>,
  params: {
    state: XlsxQuery;
    layout: XlsxViewport | undefined;
    printView: SpreadsheetPrint;
    zoom: number;
    activeAddress: string;
    activeReadOnly: string;
    composition: boolean;
    dragging: boolean;
    draft: boolean;
    busy: number;
    blocking: number;
    paused: boolean;
    stopped: boolean;
    closed: boolean;
    error: string;
  },
): void {
  const { state, layout, printView } = params;
  const data = spreadsheetSnapshotData(
    state,
    printView,
    observable.getSnapshot().data,
  );
  observable.update({
    ...spreadsheetHistory(state),
    page: printView.visible ? printView.page : 0,
    pageCount: printView.visible ? printView.pageCount : 1,
    zoom: params.zoom,
    selection: params.activeAddress,
    composition: params.composition,
    dragging: params.dragging,
    draft: params.draft,
    busy: params.busy,
    blocking: params.blocking,
    paused: params.paused,
    stopped: params.stopped,
    closed: params.closed,
    error: params.error,
    readOnlyReason: state.readOnlyReason || params.activeReadOnly || "",
    diagnostics:
      layout?.sheet === state.sheet && layout.revision === state.revision
        ? layout.diagnostics
        : state.diagnostics,
    data,
  });
}

export function spreadsheetSnapshotData(
  query: XlsxQuery,
  print: SpreadsheetPrint,
  old: SpreadsheetEditorData,
): SpreadsheetEditorData {
  return old.query === query &&
    old.printPage === print.page &&
    old.printPages === print.pageCount &&
    old.printVisible === print.visible
    ? old
    : {
        query,
        printPage: print.page,
        printPages: print.pageCount,
        printVisible: print.visible,
      };
}

export function activeGridCell(
  state: XlsxQuery,
  layout: XlsxViewport | undefined,
) {
  const { anchor } = state.selection;
  return (
    state.cells.find((cell) => cell.address === anchor) ??
    layout?.cells.find((item) => item.cell.address === anchor)?.cell
  );
}

export function updateGridSelection(
  root: HTMLElement,
  areas: XlsxQuery["selection"]["areas"],
): void {
  for (const row of root.children) {
    const index = Number(row.getAttribute("aria-rowindex"));
    const matching = areas.filter(
      ({ top, bottom }) => index >= top && index <= bottom,
    );
    for (const cell of row.children) {
      const column = Number(cell.getAttribute("aria-colindex"));
      const selected = String(
        matching.some(({ left, right }) => column >= left && column <= right),
      );
      if (cell.getAttribute("aria-selected") !== selected)
        cell.setAttribute("aria-selected", selected);
    }
  }
}

const semanticsCache = new WeakMap<HTMLElement, string>();

function semanticsSignature(
  cells: XlsxViewport["cells"],
  notes: XlsxViewport["notes"],
  sparklines: XlsxQuery["sparklines"],
): string {
  const parts: string[] = [];
  for (const item of cells) {
    parts.push(
      item.cell.address,
      item.accessibleText ?? item.display,
      item.cell.readOnlyReason ?? "",
    );
  }
  for (const note of notes)
    parts.push("N", note.address, note.author, note.text);
  for (const line of sparklines.items)
    parts.push("S", line.cell, line.kind, line.source);
  return parts.join("\0");
}

/** Expose only the bounded, core-provided visible grid to assistive technology. */
export function updateGridSemantics(
  root: HTMLElement,
  { cells, notes }: XlsxViewport,
  { sparklines }: XlsxQuery,
): void {
  const signature = semanticsSignature(cells, notes, sparklines);
  if (semanticsCache.get(root) === signature) return;
  semanticsCache.set(root, signature);
  const rows = new Map<number, HTMLDivElement>();
  const descriptions = new Map(
    notes.map((note) => [note.address, `${note.author}: ${note.text}`]),
  );
  root.replaceChildren();
  for (const item of cells) {
    let row = rows.get(item.cell.row);
    if (!row) {
      row = document.createElement("div");
      row.setAttribute("role", "row");
      row.setAttribute("aria-rowindex", String(item.cell.row));
      rows.set(item.cell.row, row);
      root.append(row);
    }
    const cell = document.createElement("div");
    cell.dataset.address = item.cell.address;
    cell.setAttribute("role", "gridcell");
    cell.setAttribute("aria-colindex", String(item.cell.column));
    cell.setAttribute("aria-readonly", String(!!item.cell.readOnlyReason));
    cell.setAttribute(
      "aria-label",
      `${item.cell.address}: ${item.accessibleText ?? item.display}${item.cell.readOnlyReason ? "; " + item.cell.readOnlyReason : ""}`,
    );
    cell.textContent = item.accessibleText ?? item.display;
    const sparkline = sparklines.items.find(
      (line) => line.cell === item.cell.address,
    );
    const description = [
      descriptions.get(item.cell.address),
      sparkline && `Sparkline ${sparkline.kind}: ${sparkline.source}`,
    ]
      .filter(Boolean)
      .join("; ");
    if (description) cell.setAttribute("aria-description", description);
    row.append(cell);
  }
}

import { EditorState } from "@wasmoffice/web-core/editor-state";
import {
  orderSemanticChildren,
  setSemanticAttribute,
  setSemanticText,
  VirtualizedA11yProjector,
} from "@wasmoffice/web-core/a11y-projector";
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
    formulaDiagnostic: string | undefined;
    composition: boolean;
    dragging: boolean;
    draft: boolean;
    busy: number;
    blocking: number;
    paused: boolean;
    recoveryNeeded: boolean;
    closed: boolean;
    error: string;
  },
): void {
  const { state, layout, printView } = params;
  const diagnostics =
    layout?.sheet === state.sheet && layout.revision === state.revision
      ? layout.diagnostics
      : state.diagnostics;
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
    recoveryNeeded: params.recoveryNeeded,
    closed: params.closed,
    error: params.error,
    readOnlyReason: state.readOnlyReason || params.activeReadOnly || "",
    diagnostics:
      params.formulaDiagnostic &&
      !diagnostics.includes(params.formulaDiagnostic)
        ? [...diagnostics, params.formulaDiagnostic]
        : diagnostics,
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

type Areas = XlsxQuery["selection"]["areas"];

interface SemanticRow {
  element: HTMLDivElement;
  cells: Map<number, HTMLDivElement>;
}

function rowAreas(areas: Areas, row: number): Areas {
  return areas.filter(({ top, bottom }) => row >= top && row <= bottom);
}

function containsColumn(areas: Areas, column: number): boolean {
  return areas.some(({ left, right }) => column >= left && column <= right);
}

/** Only the core-provided visible grid is exposed to assistive technology. */
export class SpreadsheetSemantics {
  private rows = new Map<number, SemanticRow>();
  private sheet: string | undefined;
  private areas: Areas = [];
  private window:
    | {
        layout: XlsxViewport;
        sparklines: XlsxQuery["sparklines"];
      }
    | undefined;
  private readonly projector: VirtualizedA11yProjector<Areas>;

  constructor(private readonly root: HTMLElement) {
    this.projector = new VirtualizedA11yProjector(root, (areas) => {
      const window = this.window;
      this.window = undefined;
      if (window) this.project(window.layout, window.sparklines);
      this.applySelection(areas);
    });
  }

  schedule(layout: XlsxViewport, query: XlsxQuery): void {
    this.window = { layout, sparklines: query.sparklines };
    this.select(query.selection.areas);
  }

  readonly flush = (): void => this.projector.flush();

  dispose(): void {
    this.projector.dispose();
  }

  select(areas: Areas): void {
    this.projector.schedule(areas);
  }

  private applySelection(areas: Areas): void {
    const previous = this.areas;
    this.areas = areas;
    if (previous === areas) return;
    for (const [row, { cells }] of this.rows) {
      const before = rowAreas(previous, row);
      const after = rowAreas(areas, row);
      if (!before.length && !after.length) continue;
      for (const [column, cell] of cells) {
        const selected = containsColumn(after, column);
        if (selected !== containsColumn(before, column))
          cell.setAttribute("aria-selected", String(selected));
      }
    }
  }

  private project(
    { cells, notes, sheet }: XlsxViewport,
    sparklines: XlsxQuery["sparklines"],
  ): void {
    const descriptions = new Map(
      notes.map((note) => [note.address, `${note.author}: ${note.text}`]),
    );
    const lines = new Map<string, string>();
    for (const line of sparklines.items)
      if (!lines.has(line.cell))
        lines.set(line.cell, `Sparkline ${line.kind}: ${line.source}`);
    const previousRows =
      this.sheet === sheet ? this.rows : new Map<number, SemanticRow>();
    this.sheet = sheet;
    const rows = new Map<number, SemanticRow>();
    const document = this.root.ownerDocument;
    for (const item of cells) {
      const { address, row, column } = item.cell;
      const readOnlyReason = item.cell.richText ? "" : item.cell.readOnlyReason;
      const previous = previousRows.get(row);
      let target = rows.get(row);
      if (!target) {
        const element = previous?.element ?? document.createElement("div");
        if (!previous) {
          element.setAttribute("role", "row");
          element.setAttribute("aria-rowindex", String(row));
        }
        target = { element, cells: new Map() };
        rows.set(row, target);
      }
      const existing = previous?.cells.get(column);
      const cell = existing ?? document.createElement("div");
      if (!existing) {
        cell.dataset.address = address;
        cell.setAttribute("role", "gridcell");
        cell.setAttribute("aria-colindex", String(column));
        cell.setAttribute(
          "aria-selected",
          String(containsColumn(rowAreas(this.areas, row), column)),
        );
      }
      const content = item.accessibleText ?? item.display;
      const note = descriptions.get(address);
      const sparkline = lines.get(address);
      setSemanticText(cell, content);
      setSemanticAttribute(cell, "aria-readonly", String(!!readOnlyReason));
      setSemanticAttribute(
        cell,
        "aria-label",
        `${address}: ${content}${readOnlyReason ? `; ${readOnlyReason}` : ""}`,
      );
      setSemanticAttribute(
        cell,
        "aria-description",
        note && sparkline ? `${note}; ${sparkline}` : (note ?? sparkline),
      );
      target.cells.set(column, cell);
    }
    for (const [row, previous] of previousRows) {
      const target = rows.get(row);
      if (!target) previous.element.remove();
      else
        for (const [column, cell] of previous.cells)
          if (!target.cells.has(column)) cell.remove();
    }
    for (const { element, cells } of rows.values())
      orderSemanticChildren(element, cells.values());
    orderSemanticChildren(
      this.root,
      Array.from(rows.values(), ({ element }) => element),
    );
    this.rows = rows;
  }
}

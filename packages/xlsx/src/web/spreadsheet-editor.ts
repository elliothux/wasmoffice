import {
  createGridElements,
  gridScrollChanged,
  observeGridViewport,
  setGridLocale,
} from "./spreadsheet-elements.js";
import { SpreadsheetShapeTextSession } from "./spreadsheet-shape-text-session.js";
import { SpreadsheetEditorQueue } from "./spreadsheet-editor-queue.js";
import {
  GridViewportCache,
  applyCommittedDrawingLayout,
  carryGridPictures,
  createGridRenderTarget,
  disposeGridResources,
  initializeGridEditor,
  loadGridViewport,
  presentGridSelection,
  type GridRenderTarget,
} from "./spreadsheet-viewport.js";
import { createSpreadsheetSearch } from "./spreadsheet-search.js";
export type { SpreadsheetSearchResult } from "./spreadsheet-search.js";
import {
  createSpreadsheetState,
  publishSpreadsheetState,
  updateGridSelection,
  activeGridCell,
  type SpreadsheetEditorData,
} from "./spreadsheet-semantics.js";
export type { SpreadsheetEditorData } from "./spreadsheet-semantics.js";
import { SpreadsheetPrint } from "./spreadsheet-print.js";
import { SpreadsheetCanvas } from "./spreadsheet-canvas.js";
import { createSpreadsheetData } from "./spreadsheet-data.js";
import { createSpreadsheetObjects } from "./spreadsheet-objects.js";
import { createSpreadsheetClipboard } from "./spreadsheet-clipboard-host.js";
import { SpreadsheetFormula } from "./spreadsheet-formula.js";
import { SpreadsheetPointer } from "./spreadsheet-pointer.js";
import {
  type GridDirection,
  type CellDraft,
  commitCellDraft,
  bindSpreadsheetKeys,
  syncCellDraftUi,
  bindCellDraft,
  requireCellCompositionEnd,
  showCellDraft,
} from "./spreadsheet-input.js";
import {
  autoFitGrid,
  formatGrid,
  checkCopiedFormatFonts,
  clearGrid,
} from "./spreadsheet-format.js";
import { bindSpreadsheetClipboard } from "./spreadsheet-clipboard.js";
import {
  focusedElement,
  type EditorState,
  type EditorOutput,
} from "@open-document/web-core/editor-state";
import type { SheetEdit } from "./spreadsheet-host.js";
import type { XlsxClient } from "./xlsx.js";
import type {
  XlsxQuery,
  XlsxViewport,
  XlsxPrintLayout,
  PrintOptions,
  XlsxCellFormat,
  CopiedCellFormat,
  XlsxClearMode,
  XlsxSelectionGeometry,
} from "../core/xlsx.js";
export class SpreadsheetEditor {
  readonly objects: ReturnType<typeof createSpreadsheetObjects>;
  readonly clipboard: ReturnType<typeof createSpreadsheetClipboard>;
  readonly data: ReturnType<typeof createSpreadsheetData>;
  acceptValidationWarnings = false;
  readonly search: ReturnType<typeof createSpreadsheetSearch>;
  private readonly container: HTMLDivElement;
  private readonly viewport: HTMLDivElement;
  private readonly input: HTMLTextAreaElement;
  private readonly semantics: HTMLDivElement;
  private readonly surface = new SpreadsheetCanvas();
  private readonly target: GridRenderTarget;
  private readonly printView: SpreadsheetPrint;
  private readonly observable: EditorState<SpreadsheetEditorData>;
  private paused = false;
  private blocked = false;
  private errorMessage = "";
  private cleanup: Promise<void> | undefined;
  private readonly listeners = new AbortController();
  private readonly formula: SpreadsheetFormula;
  private readonly pointer: SpreadsheetPointer;
  private readonly shapeText: SpreadsheetShapeTextSession;
  private readonly resize: ResizeObserver;
  private state: XlsxQuery;
  private layout: XlsxViewport | undefined;
  private readonly viewportCache = new GridViewportCache();
  private scale = 96 / 72;
  readonly getMinimumZoom = () => 0.1;
  private draft: CellDraft | undefined;
  private draftIntent: object | undefined;
  private composing = false;
  private committing = false;
  private closed = false;
  private readonly queue = new SpreadsheetEditorQueue(
    () => ({ closed: this.closed, paused: this.paused, blocked: this.blocked }),
    () => this.present(),
    () => this.publish(),
    (error) => this.report(error),
  );
  readonly inputLimits: ReturnType<XlsxClient["inputLimits"]>;
  private constructor(
    root: HTMLElement,
    private readonly client: XlsxClient,
    private readonly profile: Record<string, string>,
    state: XlsxQuery,
  ) {
    this.inputLimits = client.inputLimits();
    this.state = state;
    this.printView = new SpreadsheetPrint(client, profile, () =>
      this.publish(),
    );
    this.observable = createSpreadsheetState(state);
    const host = {
      read: this.read.bind(this),
      change: this.change.bind(this),
      state: () => this.state,
      snapshot: () => this.getSnapshot(),
      closed: () => this.closed,
      drawAngleSelection: (grid: XlsxViewport) =>
        this.pointer.drawAngleSelection(grid),
      view: () => ({ layout: this.layout, scale: this.scale }),
      selectedDrawing: () =>
        this.layout?.objects.find((object) => object.selected)?.id,
      acceptWarnings: () => this.acceptValidationWarnings,
    };
    this.search = createSpreadsheetSearch(client, host);
    this.objects = createSpreadsheetObjects(
      client,
      profile,
      this.surface,
      host,
    );
    this.clipboard = createSpreadsheetClipboard(
      client,
      profile,
      this.surface,
      host,
    );
    this.data = createSpreadsheetData(client, host);
    const elements = createGridElements(root, this.surface, this.printView);
    this.container = elements.container;
    this.viewport = elements.viewport;
    this.input = elements.input;
    this.semantics = elements.semantics;
    this.target = createGridRenderTarget(
      elements,
      this.surface,
      this.viewportCache,
    );
    this.shapeText = new SpreadsheetShapeTextSession(
      elements.holder,
      client,
      profile,
      {
        current: () => ({
          state: this.state,
          ...host.view(),
          disabled:
            this.closed ||
            this.blocked ||
            client.readOnly ||
            this.printView.visible,
        }),
        enqueue: (action) => this.queue.run(action),
        prepare: () => this.commitCellDraft(),
        commit: (returnFocus) => {
          if (!this.paused && !this.closed)
            this.handle(() =>
              this.queue.run(() => this.commitDraft(true, returnFocus)),
            );
        },
        changed: (repaint) => {
          if (repaint) this.queue.request();
          this.publish();
        },
      },
    );
    this.formula = new SpreadsheetFormula(
      this.input,
      elements.holder,
      this.listeners.signal,
      {
        edit: () => this.handle(() => this.editFormula()),
        current: () => ({ client, layout: this.layout, scale: this.scale }),
        queue: this.queue,
      },
    );
    bindSpreadsheetKeys(
      [this.viewport, this.formula.element],
      this.listeners.signal,
      () => ({
        rtl: this.state.view.rtl,
        paused: this.paused,
        readOnly: this.client.readOnly,
        composing: this.composing,
        draft: !!this.draft || !!this.draftIntent,
        cancelDraft: () => this.cancelDraft(),
        handle: (action) => this.handle(action),
        move: (direction, extend) => this.move(direction, extend),
        undo: () => this.undo(),
        redo: () => this.redo(),
        edit: () => this.queue.run(async () => this.beginDraft(false)),
        clear: () => this.clear(),
      }),
    );
    this.pointer = new SpreadsheetPointer(
      this.surface,
      elements.holder,
      this.viewport,
      elements.spacer,
      this.input,
      client,
      this.listeners.signal,
      {
        zoom: this,
        shapeTextSelected: (selection) => this.shapeText.seed(selection),
        current: () => ({
          query: this.state,
          ...host.view(),
          profile: this.profile,
          disabled:
            this.closed ||
            this.paused ||
            this.blocked ||
            this.composing ||
            this.shapeText.composing,
        }),
        run: (action, quiet = false) =>
          this.queue.run(action, false, false, quiet ? "viewport" : false),
        prepare: async () => {
          await this.commitDraft();
          if (
            !this.viewportCache.isCurrent(
              this.target,
              this.layout,
              this.state,
              this.pointer.slicerHover,
              this.shapeText.editingId(this.state.sheet),
            )
          )
            await this.present(false, true);
        },
        assign: (query) => (this.state = query),
        carryPictures: (from, to) =>
          carryGridPictures(this.target, client, this.state, from, to, profile),
        applyDrawingCommit: (query, layout) => {
          if (this.closed || this.viewport.hidden) return false;
          this.state = query;
          this.applyLayout(query, layout);
          this.pointer.syncDrawingLayout();
          this.publish();
          return true;
        },
        render: async (paintOnly = false) => {
          this.queue.viewportGeneration++;
          await this.present(false, true, paintOnly);
        },
        renderSelection: () => this.presentSelection(),
        focus: () => this.handle(async () => this.focus()),
        edit: () =>
          this.handle(() => this.queue.run(async () => this.beginDraft(false))),
        report: this.report,
        changed: () => this.publish(),
      },
    );
    bindCellDraft(this.input, this.listeners.signal, {
      start: () => this.queueDraft(),
      composition: (active, discardDraft) => {
        this.composing = active;
        if (discardDraft) this.cancelDraft();
        else this.publish();
      },
      changed: () => {
        this.styleInput();
        this.publish();
      },
      blur: () => {
        if (
          !this.formula.switching &&
          (this.draft || this.draftIntent) &&
          !this.composing &&
          !this.committing
        )
          this.handle(() => this.queue.run(() => this.commitCellDraft()));
      },
      reject: this.report,
    });
    bindSpreadsheetClipboard(
      this.input,
      this.listeners.signal,
      this.clipboard,
      () => this.composing,
      () => this.draft !== undefined || this.draftIntent !== undefined,
      (action) => this.handle(action),
      this.report,
    );
    this.resize = observeGridViewport(
      this.viewport,
      this.input,
      this.listeners.signal,
      () => ({
        layout: this.layout,
        scale: this.scale,
        drawingScroll: this.pointer.ownsDrawingScroll(),
      }),
      () => this.queue.request(),
    );
    this.publish();
    this.styleInput();
  }
  static async mount(
    root: HTMLElement,
    client: XlsxClient,
    profile: Record<string, string>,
  ): Promise<SpreadsheetEditor> {
    const editor = new SpreadsheetEditor(
      root,
      client,
      profile,
      await client.execute({ operation: "queryXlsx" }),
    );
    return initializeGridEditor(editor, async () => {
      await editor.queue.run(() => editor.present(true));
      editor.state = await editor.queue.run(() =>
        client.execute({ operation: "queryXlsx" }),
      );
      editor.publish();
    });
  }
  get currentState() {
    return this.state;
  }
  get currentLayout() {
    return this.layout;
  }
  get formulaBar() {
    return this.formula.element;
  }
  readonly setLocale = (locale: string) => {
    setGridLocale(this.container, this.viewport, locale);
    this.formula.setLocale(locale);
    this.pointer.setLocale(locale);
    this.shapeText.setLocale(locale);
  };
  setFormulaLocale(locale: string, label: string): void {
    this.formula.setLocale(locale, label);
  }
  readonly getSnapshot = () => this.observable.getSnapshot();
  readonly subscribe = (listener: () => void): (() => void) =>
    this.observable.subscribe(listener);
  readonly markSaved = (output: EditorOutput) =>
    this.observable.markSaved(output);
  readonly markDownloaded = (output: EditorOutput) =>
    this.observable.markDownloaded(output);
  readonly prepareContextMenu = (event: MouseEvent, signal: AbortSignal) =>
    this.pointer.prepareContextMenu(event, signal, this.getSnapshot());
  readonly copy = () => this.clipboard.copy();
  focus(): void {
    if (this.closed) throw new Error("Editor is disposed");
    this.input.focus({ preventScroll: true });
  }
  editShapeText(id: string, trigger: HTMLElement): Promise<void> {
    if (this.composing || this.paused) return Promise.resolve();
    return this.shapeText.open(id, trigger, this.pointer.shapeText(id));
  }
  setReadOnly(readOnly: boolean): void {
    if (readOnly === this.client.readOnly) return;
    this.client.readOnly = readOnly;
    if (readOnly) this.shapeText.cancel();
    this.pointer.cancel();
    this.input.readOnly = readOnly || this.paused || this.committing;
    this.publish();
  }
  async setPaused(paused: boolean): Promise<void> {
    if (this.closed) throw new Error("Editor is disposed");
    this.paused = paused;
    if (!paused) {
      this.shapeText.resume();
      this.queue.request();
    }
    this.pointer.cancel();
    this.container.inert = paused;
    this.input.readOnly = this.client.readOnly || paused || this.committing;
    this.publish();
    if (paused) await this.queue.whenIdle();
  }
  whenIdle = () => this.queue.whenIdle();
  private handle(action: () => Promise<unknown>): void {
    void action().then(() => {
      if (!this.closed && !this.blocked && !this.draft) {
        this.errorMessage = "";
        this.publish();
      }
    }, this.report);
  }
  private readonly report = (error: unknown): void => {
    if (!this.closed) {
      this.errorMessage =
        error instanceof Error ? error.message : String(error);
      this.publish();
      if (this.draft && !this.paused) this.input.focus({ preventScroll: true });
    }
  };
  private active = () => activeGridCell(this.state, this.layout);
  private editFormula(): Promise<void> {
    return this.queue.run(async () => {
      requireCellCompositionEnd(this.composing);
      if (!this.draft) this.beginDraft(false);
      this.formula.show(true);
      this.styleInput();
    });
  }
  private queueDraft(): boolean {
    if (this.client.readOnly || this.draft || this.draftIntent) return false;
    if (this.queue.pending === 0) {
      this.beginDraft(true);
    } else {
      const intent = (this.draftIntent = {});
      this.handle(() =>
        this.queue.run(async () => {
          if (this.draftIntent !== intent) return;
          this.draftIntent = undefined;
          this.beginDraft(true, true);
        }),
      );
    }
    return true;
  }
  private beginDraft(replace: boolean, retainValue = false): void {
    if (this.closed || this.paused || this.committing)
      throw new Error("Cell input is busy");
    if (this.client.readOnly) return;
    const cell = this.active();
    if (!cell) throw new Error("Select a visible cell first");
    if (cell.readOnlyReason) throw new Error(cell.readOnlyReason);
    this.draft = {
      sheet: this.state.sheet,
      address: cell.address,
      revision: this.state.revision,
    };
    showCellDraft(
      this.input,
      () => this.styleInput(),
      retainValue ? undefined : replace ? "" : cell.input,
    );
    if (!replace) this.draft.originalInput = this.input.value;
    this.publish();
  }
  cancelDraft(): void {
    if (this.closed || this.committing || this.composing || this.shapeText.busy)
      throw new Error("Finish the accepted edit or composition first");
    this.shapeText.cancel();
    this.draft = undefined;
    this.draftIntent = undefined;
    this.formula.show(false);
    this.input.value = "";
    this.errorMessage = "";
    this.styleInput();
    this.publish();
  }
  private async commitDraft(
    paint = true,
    returnShapeFocus = false,
  ): Promise<void> {
    requireCellCompositionEnd(this.composing);
    const shaped = await this.shapeText.commit(returnShapeFocus);
    if (shaped) {
      this.state = shaped;
      this.errorMessage = "";
      this.queue.viewportGeneration++;
      if (paint) await this.present(true);
    }
    return this.commitCellDraft(paint);
  }
  private async commitCellDraft(paint = true): Promise<void> {
    const draft = this.draft;
    if (!draft) return;
    requireCellCompositionEnd(this.composing);
    this.committing = true;
    this.input.readOnly = true;
    try {
      const updated = await commitCellDraft(
        this.client,
        draft,
        this.input.value,
        this.acceptValidationWarnings,
      );
      if (updated) this.state = updated;
      this.draft = undefined;
      this.errorMessage = "";
      this.formula.show(false);
      this.input.value = "";
      if (updated) {
        this.queue.viewportGeneration++;
        if (paint) await this.present(true);
      }
    } finally {
      this.committing = false;
      this.input.readOnly = this.client.readOnly || this.paused;
      this.styleInput();
      this.publish();
    }
  }
  private async present(
    reveal = false,
    force = reveal,
    paintOnly = false,
  ): Promise<void> {
    if (this.viewport.hidden) return;
    if (!paintOnly) this.publish();
    try {
      const generation = this.queue.viewportGeneration;
      const { layout, viewport, scale } = await loadGridViewport(
        this.client,
        this.target,
        this.state,
        this.layout?.scrollX ?? 0,
        this.profile,
        this.listeners.signal,
        reveal,
        this.pointer.slicerHover,
        this.shapeText.editingId(this.state.sheet),
      );
      // Queued commands must reveal their selection despite intervening scroll events.
      if (this.closed) return;
      // The DOM may have scrolled before its scroll event reaches requestRender.
      if (
        !force &&
        (generation !== this.queue.viewportGeneration ||
          gridScrollChanged(this.viewport, viewport, scale))
      ) {
        this.queue.request();
        return;
      }
      this.applyLayout(this.state, layout, paintOnly);
      if (paintOnly) return;
      this.publish();
      await this.presentSelection();
    } catch (error) {
      this.blocked = true;
      this.report(error);
      throw error;
    }
  }
  private applyLayout(
    query: XlsxQuery,
    layout: XlsxViewport,
    paintOnly = false,
  ) {
    this.layout = layout;
    this.scale = applyCommittedDrawingLayout(
      this.target,
      query,
      layout,
      this.pointer.slicerHover,
      this.shapeText.editingId(query.sheet),
      paintOnly,
    );
    this.shapeText.update(layout, this.scale);
  }
  private presentSelection(): Promise<void> {
    const layout = this.layout;
    return presentGridSelection(
      this.client,
      layout,
      () => !this.closed && layout === this.layout,
      (rect) => {
        this.pointer.update(rect);
        updateGridSelection(this.semantics, this.state.selection.areas);
        this.styleInput(rect);
      },
    );
  }
  private styleInput(selection?: XlsxSelectionGeometry): void {
    syncCellDraftUi(
      this.input,
      this.formula,
      this.draft,
      !!this.draftIntent,
      this.scale,
      this.layout,
      this.viewport.clientWidth,
      this.active(),
      this.client.readOnly || this.paused || this.blocked,
      selection,
    );
  }
  private publish(): void {
    if (!this.observable) return;
    const cell = this.active();
    publishSpreadsheetState(this.observable, {
      state: this.state,
      layout: this.layout,
      printView: this.printView,
      zoom: this.surface.sheetZoom(this.state),
      activeAddress: cell?.address ?? "",
      activeReadOnly: cell?.readOnlyReason ?? "",
      composition: this.composing || this.shapeText.composing,
      dragging: this.pointer.dragging,
      draft: !!this.draft || !!this.draftIntent || this.shapeText.active,
      busy: this.queue.pendingDocumentCommands,
      blocking: this.queue.blocking,
      paused: this.paused,
      stopped: this.blocked,
      closed: this.closed,
      error: this.errorMessage,
    });
  }
  autoFit = (axis: "rows" | "columns") =>
    this.change(() => autoFitGrid(this.client, this.state, axis, this.profile));
  formatCells = (patch: XlsxCellFormat, verify?: () => void) =>
    this.change(() =>
      formatGrid(this.client, this.state, patch, this.profile, verify),
    );
  captureFormat = (): Promise<CopiedCellFormat> =>
    this.read(() =>
      this.client.execute({
        operation: "captureXlsxFormat",
        revision: this.state.revision,
      }),
    );
  private read<T>(
    action: () => Promise<T>,
    commit = true,
    nonBlocking = false,
  ): Promise<T> {
    if (!commit) return this.queue.run(action, false, false, "viewport");
    const run = async () => {
      await this.commitDraft();
      return action();
    };
    return this.queue.run(run, false, false, nonBlocking);
  }
  applyFormat(format: CopiedCellFormat): Promise<void> {
    return this.change(() => {
      checkCopiedFormatFonts(format, this.state.formatting, this.profile);
      return this.client.execute({
        operation: "applyXlsxFormat",
        revision: this.state.revision,
        format: format,
      });
    });
  }
  private change(action: SheetEdit, focusGrid = true, nonBlocking = false) {
    this.pointer.cancel();
    const update = async () => {
      this.state = await action();
      this.errorMessage = "";
      if (this.printView.visible) {
        this.printView.hide();
        this.viewport.hidden = false;
      }
      this.queue.viewportGeneration++;
      await this.present(true);
      if (focusGrid) this.input.focus({ preventScroll: true });
    };
    return this.read(update, true, nonBlocking);
  }
  move(direction: GridDirection, extend = false): Promise<void> {
    const origin = focusedElement(this.input);
    return this.queue.run(async () => {
      await this.commitDraft(false);
      try {
        this.state = await this.client.execute({
          operation: "navigateXlsx",
          revision: this.state.revision,
          direction,
          extend,
        });
      } finally {
        await this.present(true);
      }
      if (!this.closed && focusedElement(this.input) === origin) this.focus();
    });
  }
  private history(redo: boolean): Promise<void> {
    return this.queue.run(async () => {
      requireCellCompositionEnd(this.composing || this.shapeText.composing);
      if (this.draft || this.shapeText.active)
        throw new Error("Finish or cancel the draft before workbook history");
      this.state = await this.client.execute({
        operation: redo ? "redoXlsx" : "undoXlsx",
        revision: this.state.revision,
      });
      this.blocked = false;
      this.queue.viewportGeneration++;
      await this.present(true);
    }, !redo);
  }
  undo = () => this.history(false);
  redo = () => this.history(true);
  refresh(): Promise<void> {
    return this.queue.run(async () => {
      this.state = await this.client.execute({ operation: "queryXlsx" });
      this.blocked = false;
      this.queue.viewportGeneration++;
      await this.present(true);
    }, true);
  }
  setZoom(zoom: number): Promise<void> {
    if (!Number.isFinite(zoom) || zoom < this.getMinimumZoom() || zoom > 4)
      return Promise.reject(new Error("Invalid zoom"));
    return this.queue.run(async () => {
      this.surface.setSheetZoom(this.state, zoom);
      this.queue.viewportGeneration++;
      await this.present(true);
    });
  }
  save = () =>
    this.output("xlsx", () => this.client.execute({ operation: "saveXlsx" }));
  exportCsv = (selection = false) =>
    this.output("csv", () =>
      this.client.execute({
        operation: "exportXlsxCsv",
        revision: this.state.revision,
        selection,
      }),
    );
  private output(
    format: EditorOutput["format"],
    bytes: () => Promise<Uint8Array>,
  ): Promise<EditorOutput> {
    this.pointer.cancel();
    return this.queue.run(
      async () => {
        await this.commitDraft();
        return this.observable.output(
          this.state.revision,
          format,
          await bytes(),
          format === "xlsx",
          this.state.contentRevision,
        );
      },
      false,
      true,
    );
  }
  printLayout(options: PrintOptions | null = null): Promise<XlsxPrintLayout> {
    return this.read(async () => {
      const layout = await this.printView.prepare(this.state, options);
      this.printView.show(layout);
      this.viewport.hidden = true;
      this.pointer.cancel();
      return layout;
    });
  }
  exportPdf = (
    options: PrintOptions | null = null,
    outputBytes = this.inputLimits.exportBytes,
  ) =>
    this.output("pdf", () =>
      this.printView.exportPdf(this.state, options, outputBytes),
    );
  clear = (mode: XlsxClearMode = "contents") =>
    this.change(() => clearGrid(this.client, this.state, this.profile, mode));
  showPrintPage = (index: number) =>
    this.queue.run(async () => this.printView.showPage(index));
  closePrintPreview(): Promise<void> {
    return this.queue.run(async () => {
      this.printView.hide();
      this.viewport.hidden = false;
      this.pointer.cancel();
      this.focus();
    });
  }
  dispose(): Promise<void> {
    if (this.cleanup) return this.cleanup;
    this.closed = true;
    this.container.inert = true;
    this.listeners.abort();
    this.resize.disconnect();
    this.queue.disposeViewport();
    this.shapeText.cancel();
    this.draftIntent = undefined;
    this.observable.close();
    this.cleanup = this.queue.whenIdle().finally(() => {
      this.draft = undefined;
      disposeGridResources(
        this.surface,
        this.printView,
        this.formula.element,
        this.container,
      );
    });
    return this.cleanup;
  }
}

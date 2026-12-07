import { needsEditorRecovery } from "@open-document/web-core/frame";
import {
  createGridElements,
  observeGridViewport,
  setGridLocale,
} from "./spreadsheet-elements.js";
import { SpreadsheetShapeTextSession } from "./spreadsheet-shape-text-session.js";
import {
  createWorkbookRecovery,
  SpreadsheetEditorQueue,
} from "./spreadsheet-editor-queue.js";
import {
  GridViewportCache,
  applyCommittedDrawingLayout,
  carryGridPictures,
  commitGridDraft,
  createGridRenderTarget,
  disposeGridResources,
  initializeGridEditor,
  loadGridViewport,
  presentGridSelection,
  viewportWasReplaced,
  type GridRenderTarget,
} from "./spreadsheet-viewport.js";
import { createSpreadsheetSearch } from "./spreadsheet-search.js";
export type { SpreadsheetSearchResult } from "./spreadsheet-search.js";
import {
  createSpreadsheetState,
  publishSpreadsheetState,
  SpreadsheetSemantics,
  activeGridCell,
  type SpreadsheetEditorData,
} from "./spreadsheet-semantics.js";
export type { SpreadsheetEditorData } from "./spreadsheet-semantics.js";
import { SpreadsheetPrint } from "./spreadsheet-print.js";
import { createSpreadsheetOutput } from "./spreadsheet-output.js";
import { SpreadsheetCanvas } from "./spreadsheet-canvas.js";
import { createSpreadsheetData } from "./spreadsheet-data.js";
import { createSpreadsheetObjects } from "./spreadsheet-objects.js";
import { createSpreadsheetClipboard } from "./spreadsheet-clipboard-host.js";
import { CellFormulaSession } from "@open-document/web-core/cell-formula-session";
import { SpreadsheetFormula } from "./spreadsheet-formula.js";
import { SpreadsheetPointer } from "./spreadsheet-pointer.js";
import {
  type GridDirection,
  type CellDraft,
  bindSpreadsheetKeys,
  syncCellDraftUi,
  bindCellDraft,
  requireCellCompositionEnd,
  beginCellDraft,
  queueCellDraft,
  moveGridSelection,
} from "./spreadsheet-input.js";
import {
  autoFitGrid,
  captureGridFormat,
  formatGrid,
  applyCopiedGridFormat,
  clearGrid,
} from "./spreadsheet-format.js";
import { bindSpreadsheetClipboard } from "./spreadsheet-clipboard.js";
import {
  type EditorState,
  type EditorOutput,
} from "@open-document/web-core/editor-state";
import type { SheetEdit } from "./spreadsheet-host.js";
import type { XlsxClient } from "./xlsx.js";
import type {
  XlsxQuery,
  XlsxViewport,
  XlsxCellFormat,
  CopiedCellFormat,
  XlsxClearMode,
  XlsxSelectionGeometry,
} from "../core/xlsx.js";
import type { XlsxFrameView } from "../core/xlsx-frame.js";
export class SpreadsheetEditor {
  readonly objects: ReturnType<typeof createSpreadsheetObjects>;
  readonly clipboard: ReturnType<typeof createSpreadsheetClipboard>;
  readonly data: ReturnType<typeof createSpreadsheetData>;
  acceptValidationWarnings = false;
  readonly search: ReturnType<typeof createSpreadsheetSearch>;
  private readonly container: HTMLDivElement;
  private readonly viewport: HTMLDivElement;
  private readonly input: HTMLTextAreaElement;
  private readonly semantics: SpreadsheetSemantics;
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
  private readonly cellEdit = new CellFormulaSession<CellDraft>();
  private committing = false;
  private closed = false;
  private readonly queue = new SpreadsheetEditorQueue(
    () => ({ closed: this.closed, paused: this.paused, blocked: this.blocked }),
    (signal) => this.present(false, false, false, signal),
    () => this.publish(),
    (error) => this.report(error),
  );
  private readonly output = createSpreadsheetOutput({
    client: () => this.client,
    state: () => this.state,
    observable: () => this.observable,
    queue: this.queue,
    print: () => this.printView,
    cancelPointer: () => this.pointer.cancel(),
    commitDraft: () => (this.blocked ? Promise.resolve() : this.commitDraft()),
    read: (action) => this.read(action),
    setGridVisible: (visible) => (this.viewport.hidden = !visible),
    focusGrid: () => this.focus(),
  });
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
    this.semantics = new SpreadsheetSemantics(elements.semantics);
    this.input.addEventListener("focus", this.semantics.flush, {
      signal: this.listeners.signal,
    });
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
        prepare: async () => {
          await this.commitCellDraft();
        },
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
        composing: this.cellEdit.composing,
        draft: this.cellEdit.active,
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
            this.cellEdit.composing ||
            this.shapeText.composing,
        }),
        run: (action, quiet = false) =>
          this.queue.run(action, false, false, quiet ? "viewport" : false),
        reference: (address) =>
          this.formula.insertReference(address, this.state, this.cellEdit),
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
        applyDrawingCommit: async (query, layout) => {
          if (this.closed || this.viewport.hidden) return false;
          this.state = query;
          try {
            await this.applyLayout(query, layout);
            this.pointer.syncDrawingLayout();
            this.publish();
          } catch (error) {
            this.viewFailed(error);
          }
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
    bindCellDraft(this.input, this.listeners.signal, this.cellEdit, {
      start: () => this.queueDraft(),
      discard: () => this.cancelDraft(),
      changed: () => {
        this.styleInput();
        this.publish();
      },
      canBlur: () => !this.formula.switching && !this.committing,
      blur: () =>
        this.handle(() => this.queue.run(() => this.commitCellDraft())),
      reject: this.report,
    });
    bindSpreadsheetClipboard(
      this.input,
      this.listeners.signal,
      this.clipboard,
      () => this.cellEdit.composing,
      () => this.cellEdit.active,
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
    if (this.cellEdit.composing || this.paused) return Promise.resolve();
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
      if (!this.closed && !this.blocked && !this.cellEdit.draft) {
        this.errorMessage = "";
        this.publish();
      }
    }, this.report);
  }
  private readonly report = (error: unknown): void => {
    if (!this.closed) {
      if (needsEditorRecovery(error)) {
        this.blocked = true;
        this.input.readOnly = true;
      }
      this.errorMessage =
        error instanceof Error ? error.message : String(error);
      this.publish();
      if (this.cellEdit.draft && !this.paused)
        this.input.focus({ preventScroll: true });
    }
  };
  private active = () => activeGridCell(this.state, this.layout);
  private editFormula(): Promise<void> {
    return this.queue.run(async () => {
      requireCellCompositionEnd(this.cellEdit.composing);
      if (!this.cellEdit.draft) this.beginDraft(false);
      this.formula.show(true);
      this.styleInput();
    });
  }
  private queueDraft(): boolean {
    if (this.client.readOnly || this.cellEdit.active || this.blocked)
      return false;
    queueCellDraft(this.queue, this.cellEdit, this.beginDraft, (action) =>
      this.handle(action),
    );
    return true;
  }
  private beginDraft = (replace: boolean, retainValue = false): void => {
    if (this.closed || this.paused || this.committing || this.blocked)
      throw new Error("Cell input is busy");
    if (this.client.readOnly) return;
    beginCellDraft(
      this.cellEdit,
      this.input,
      () => this.styleInput(),
      this.state,
      this.active(),
      replace,
      retainValue,
    );
    this.publish();
  };
  cancelDraft(): void {
    if (
      this.closed ||
      this.committing ||
      this.cellEdit.composing ||
      this.shapeText.busy
    )
      throw new Error("Finish the accepted edit or composition first");
    this.shapeText.cancel();
    this.cellEdit.clear();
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
    requireCellCompositionEnd(this.cellEdit.composing);
    const shaped = await this.shapeText.commit(returnShapeFocus);
    if (shaped) {
      this.state = shaped;
      this.errorMessage = "";
      this.queue.viewportGeneration++;
      if (paint) await this.present(true);
    }
    await this.commitCellDraft(paint);
  }
  private async commitCellDraft(
    paint = true,
    movement?: XlsxFrameView["movement"],
  ): Promise<boolean> {
    const draft = this.cellEdit.draft;
    if (!draft) return false;
    requireCellCompositionEnd(this.cellEdit.composing);
    this.committing = true;
    this.input.readOnly = true;
    try {
      const { updated, moved, present } = await commitGridDraft(
        this.client,
        this.target,
        this.state,
        draft,
        this.cellEdit.input,
        this.acceptValidationWarnings,
        this.layout?.scrollX ?? 0,
        this.profile,
        paint,
        movement,
        this.pointer.slicerHover,
        this.shapeText.editingId(this.state.sheet),
      );
      if (updated) this.state = updated;
      this.cellEdit.clear();
      this.errorMessage = "";
      this.formula.show(false);
      this.input.value = "";
      if (updated) {
        this.queue.viewportGeneration++;
        if (present) {
          try {
            const scene = present();
            if (!scene) await this.present(true);
            else if (!this.closed) {
              await this.applyLayout(updated, scene.layout);
              this.applySelection(scene.selection);
            }
          } catch (error) {
            this.viewFailed(error);
          }
        } else if (paint) await this.present(true);
      }
      return moved;
    } finally {
      this.committing = false;
      this.input.readOnly = this.client.readOnly || this.paused || this.blocked;
      this.styleInput();
      this.publish();
    }
  }
  private async present(
    reveal = false,
    force = reveal,
    paintOnly = false,
    viewportSignal?: AbortSignal,
  ): Promise<void> {
    if (this.viewport.hidden) return;
    if (!paintOnly) this.publish();
    try {
      const generation = this.queue.viewportGeneration;
      const result = await loadGridViewport(
        this.client,
        this.target,
        this.state,
        this.layout?.scrollX ?? 0,
        this.profile,
        viewportSignal
          ? AbortSignal.any([this.listeners.signal, viewportSignal])
          : this.listeners.signal,
        reveal,
        this.pointer.slicerHover,
        this.shapeText.editingId(this.state.sheet),
      );
      // Queued commands must reveal their selection despite intervening scroll events.
      if (this.closed) return;
      // The DOM may have scrolled before its scroll event reaches requestRender.
      if (
        !force &&
        viewportWasReplaced(
          this.viewport,
          result,
          generation,
          this.queue.viewportGeneration,
        )
      ) {
        this.queue.request();
        return;
      }
      await this.applyLayout(this.state, result.layout, paintOnly);
      this.observable.viewResult();
      if (paintOnly) return;
      this.publish();
      await this.presentSelection();
    } catch (error) {
      if (viewportSignal?.aborted) return;
      this.viewFailed(error);
    }
  }
  private viewFailed(error: unknown): void {
    if (this.closed) return;
    this.layout = undefined;
    this.surface.showUnavailable();
    this.observable.viewResult(error);
    this.publish();
  }
  private async applyLayout(
    query: XlsxQuery,
    layout: XlsxViewport,
    paintOnly = false,
  ) {
    this.layout = layout;
    this.scale = await applyCommittedDrawingLayout(
      this.target,
      this.client,
      query,
      layout,
      this.pointer.slicerHover,
      this.shapeText.editingId(query.sheet),
      paintOnly,
    );
    this.shapeText.update(layout, this.scale);
    if (!paintOnly) this.semantics.schedule(layout, query);
  }
  private presentSelection(): Promise<void> {
    const layout = this.layout;
    return presentGridSelection(
      this.client,
      layout,
      () => !this.closed && layout === this.layout,
      (rect) => this.applySelection(rect),
    ).catch((error: unknown) => this.viewFailed(error));
  }
  private applySelection(rect: XlsxSelectionGeometry): void {
    this.pointer.update(rect);
    this.semantics.select(this.state.selection.areas);
    this.styleInput(rect);
  }
  private styleInput(selection?: XlsxSelectionGeometry): void {
    if (!this.cellEdit.draft) this.pointer.clearReference();
    syncCellDraftUi(
      this.input,
      this.formula,
      this.cellEdit.draft,
      this.cellEdit.pending,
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
      composition: this.cellEdit.composing || this.shapeText.composing,
      dragging: this.pointer.dragging,
      draft: this.cellEdit.active || this.shapeText.active,
      busy: this.queue.pendingDocumentCommands,
      blocking: this.queue.blocking,
      paused: this.paused,
      recoveryNeeded: this.blocked,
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
    this.read(() => captureGridFormat(this.client, this.state.revision));
  private read<T>(
    action: () => Promise<T>,
    commit = true,
    nonBlocking = false,
  ): Promise<T> {
    const prepare = commit ? () => this.commitDraft() : undefined;
    return this.queue.read(action, prepare, nonBlocking);
  }
  applyFormat = (format: CopiedCellFormat) =>
    this.change(() =>
      applyCopiedGridFormat(this.client, this.state, format, this.profile),
    );
  private change(
    action: SheetEdit,
    focusGrid: boolean | "reference" = true,
    nonBlocking = false,
  ) {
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
      if (focusGrid === true) this.input.focus({ preventScroll: true });
    };
    return this.read(update, focusGrid !== "reference", nonBlocking);
  }
  showSheet = (sheet: string) =>
    this.blocked
      ? this.recovery.select(sheet)
      : this.objects.select(
          "A1",
          sheet,
          this.formula.focusForReference(this.cellEdit),
        );
  move(direction: GridDirection, extend = false): Promise<void> {
    return moveGridSelection(
      this.client,
      this.queue,
      this.input,
      { direction, extend },
      {
        revision: () => this.state.revision,
        commit: async () =>
          this.cellEdit.draft && !this.shapeText.active
            ? this.commitCellDraft(false, { direction, extend })
            : (await this.commitDraft(false), false),
        select: (state) => {
          this.state = state;
        },
        present: () => this.present(true),
        focus: () => this.focus(),
      },
    );
  }
  private readonly recovery = createWorkbookRecovery(
    () => this.client,
    this.queue,
    {
      state: () => this.state,
      blocked: () => this.blocked,
      composing: () => this.cellEdit.composing || this.shapeText.composing,
      hasDraft: () => !!this.cellEdit.draft || this.shapeText.active,
      recover: (action) => this.observable.recover(action),
      install: async (state, clearRecovery = true) => {
        this.state = state;
        if (clearRecovery) {
          this.blocked = false;
          this.input.readOnly = this.client.readOnly || this.paused;
        }
        await this.present(true);
      },
    },
  );
  readonly undo = this.recovery.undo;
  readonly redo = this.recovery.redo;
  readonly refresh = this.recovery.refresh;
  setZoom(zoom: number): Promise<void> {
    return this.queue.zoom(zoom, this.getMinimumZoom(), () => {
      this.surface.setSheetZoom(this.state, zoom);
      return this.present(true);
    });
  }
  save = this.output.save;
  exportCsv = this.output.exportCsv;
  printLayout = this.output.printLayout;
  exportPdf = this.output.exportPdf;
  clear = (mode: XlsxClearMode = "contents") =>
    this.change(() => clearGrid(this.client, this.state, this.profile, mode));
  showPrintPage = this.output.showPrintPage;
  closePrintPreview = this.output.closePrintPreview;
  dispose(): Promise<void> {
    if (this.cleanup) return this.cleanup;
    this.closed = true;
    this.container.inert = true;
    this.listeners.abort();
    this.semantics.dispose();
    this.resize.disconnect();
    this.queue.disposeViewport();
    this.shapeText.cancel();
    if (this.cellEdit.pending) this.cellEdit.clear();
    this.observable.close();
    this.cleanup = this.queue.whenIdle().finally(() => {
      this.cellEdit.clear();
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

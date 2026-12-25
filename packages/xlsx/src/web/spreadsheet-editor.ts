import { needsEditorRecovery } from "@wasmoffice/web-core/frame";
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
import { CellFormulaSession } from "@wasmoffice/web-core/cell-formula-session";
import { SpreadsheetFormula } from "./spreadsheet-formula.js";
import { SpreadsheetPointer } from "./spreadsheet-pointer.js";
import * as cellInput from "./spreadsheet-input.js";
import {
  checkFormatFonts,
  createSpreadsheetFormatting,
} from "./spreadsheet-format.js";
import type {
  EditorState,
  EditorOutput,
} from "@wasmoffice/web-core/editor-state";
import type { SheetEdit } from "./spreadsheet-host.js";
import type { XlsxClient } from "./xlsx.js";
import type {
  XlsxQuery,
  XlsxViewport,
  XlsxCellFormat,
  XlsxSelectionGeometry,
} from "../core/xlsx.js";
import type { XlsxFrameView } from "../core/xlsx-frame.js";
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import {
  RevealOverlay,
  defaultRevealHostPolicy,
  resolveRevealHostPolicy,
  sameRevealHostPolicy,
  type RevealHostPolicy,
  type RevealOptions,
} from "@wasmoffice/web-core/reveal";
import { viewOnlyError } from "@wasmoffice/web-core/view-mode";
import { XlsxRevealController } from "./spreadsheet-reveal.js";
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
  private readonly cellEdit = new CellFormulaSession<cellInput.CellDraft>();
  private committing = false;
  private closed = false;
  private readOnlyLocked = false;
  private contentVersion: string | undefined;
  private initialRevision = 0;
  private recoveredFromJournal = false;
  private revealPolicy: RevealHostPolicy = defaultRevealHostPolicy;
  private revealOverlay: RevealOverlay | undefined;
  private revealGeneration = 0;
  private revealController: XlsxRevealController | undefined;
  private readonly notifyDraftChange = () => {
    this.styleInput();
    this.publish();
  };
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
    this.initialRevision = state.revision;
    this.printView = new SpreadsheetPrint(client, profile, this.publish);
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
    const surface = this.surface;
    this.objects = createSpreadsheetObjects(client, profile, surface, host);
    this.clipboard = createSpreadsheetClipboard(client, profile, surface, host);
    this.data = createSpreadsheetData(client, host);
    const elements = createGridElements(
      root,
      this.surface,
      this.printView,
      this.listeners.signal,
      {
        refresh: () => this.queue.request(),
        resize: (change) =>
          this.handle(() => this.objects.editSheet(change, this.state.sheet)),
      },
    );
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
    cellInput.bindSpreadsheetKeys(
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
        formatSelection: (format) => {
          if (!this.hasTextSelection) return false;
          this.handle(() =>
            this.formatCells({
              [format]: this.state.formatting[format] !== true,
            }),
          );
          return true;
        },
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
        documentId: () => this.contentVersion ?? "xlsx",
        fetchPageGeometryIndex: (binding) =>
          client.execute({
            operation: "xlsxPageGeometryIndex",
            revision: binding.revision,
            sheet: this.state.sheet,
            page: binding.page,
          }),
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
        changed: this.publish,
      },
    );
    cellInput.bindGridCellInput(
      this.input,
      this.listeners.signal,
      this.cellEdit,
      this.clipboard,
      {
        start: () => this.queueDraft(),
        discard: () => this.cancelDraft(),
        changed: this.notifyDraftChange,
        canBlur: () => !this.formula.switching && !this.committing,
        blur: () =>
          this.handle(() => this.queue.run(() => this.commitCellDraft())),
        reject: this.report,
        handle: this.handle,
      },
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
      await editor.queue.run(async () => {
        await editor.present(true);
        editor.state = await client.execute({ operation: "queryXlsx" });
        editor.initialRevision = editor.state.revision;
      });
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
  restoreSavedRevision(revision: number, contentRevision: number): void {
    this.observable.restoreSavedRevision(revision, contentRevision);
  }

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
  lockReadOnly(): void {
    this.readOnlyLocked = true;
    this.setReadOnly(true);
  }
  setReadOnly(readOnly: boolean): void {
    if (this.readOnlyLocked && !readOnly) throw viewOnlyError();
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
  setContentVersion(version: string | undefined): void {
    this.contentVersion = version;
  }
  setRecoveredFromJournal(recovered: boolean): void {
    this.recoveredFromJournal = recovered;
  }
  setRevealPolicy(policy?: Partial<RevealHostPolicy>): void {
    const next = resolveRevealHostPolicy(policy);
    if (sameRevealHostPolicy(this.revealPolicy, next)) return;
    this.revealPolicy = next;
    this.revealGeneration++;
    this.revealController?.onPolicyChange();
  }
  reveal(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult> {
    if (this.closed) return Promise.reject(new Error("Editor is disposed"));
    this.revealController ??= new XlsxRevealController({
      client: this.client,
      target: this.target,
      container: this.container,
      viewport: this.viewport,
      signal: this.listeners.signal,
      profile: this.profile,
      slicerHover: this.pointer.slicerHover,
      editingShapeText: (sheet) => this.shapeText.editingId(sheet),
      assertOpen: () => {
        if (this.closed) throw new Error("Editor is disposed");
      },
      snapshot: this.getSnapshot,
      state: () => this.state,
      layout: () => this.layout,
      scale: () => this.scale,
      contentVersion: () => this.contentVersion,
      initialRevision: () => this.initialRevision,
      recoveredFromJournal: () => this.recoveredFromJournal,
      revealPolicy: () => this.revealPolicy,
      generation: () => this.revealGeneration,
      nextGeneration: () => ++this.revealGeneration,
      overlay: () => {
        if (this.closed) throw new Error("Editor is disposed");
        return (this.revealOverlay ??= new RevealOverlay(this.container));
      },
      read: (action) => this.read(action, false, true),
      commitViewport: async (query, layout, zoom) => {
        const prevState = this.state;
        const prevLayout = this.layout;
        const prevScale = this.scale;
        try {
          this.state = query;
          await this.applyLayout(query, layout, false, zoom);
          if (this.printView.visible) {
            this.printView.hide();
            this.viewport.hidden = false;
          }
          this.observable.viewResult();
          this.publish();
          await this.presentSelection();
        } catch (error) {
          this.state = prevState;
          this.layout = prevLayout;
          this.scale = prevScale;
          this.publish();
          throw error;
        }
      },
    });
    return this.revealController.reveal(location, options);
  }
  private readonly handle = (action: () => Promise<unknown>): void => {
    void action().then(() => {
      if (!this.closed && !this.blocked && !this.cellEdit.draft) {
        this.errorMessage = "";
        this.publish();
      }
    }, this.report);
  };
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
      cellInput.requireCellCompositionEnd(this.cellEdit.composing);
      if (!this.cellEdit.draft) this.beginDraft(false);
      this.formula.show(true);
      this.styleInput();
    });
  }
  private queueDraft(): boolean {
    if (this.client.readOnly || this.cellEdit.active || this.blocked)
      return false;
    cellInput.queueCellDraft(
      this.queue,
      this.cellEdit,
      this.beginDraft,
      this.handle,
    );
    return true;
  }
  private beginDraft = (replace: boolean, retainValue = false): void => {
    if (this.closed || this.paused || this.committing || this.blocked)
      throw new Error("Cell input is busy");
    if (this.client.readOnly) return;
    cellInput.beginCellDraft(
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
    this.notifyDraftChange();
  }
  private async commitDraft(
    paint = true,
    returnShapeFocus = false,
  ): Promise<void> {
    cellInput.requireCellCompositionEnd(this.cellEdit.composing);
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
    rich?: cellInput.RichDraftSelection,
  ): Promise<boolean> {
    const draft = this.cellEdit.draft;
    if (!draft) return false;
    cellInput.requireCellCompositionEnd(this.cellEdit.composing);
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
        rich,
      );
      if (updated) this.state = updated;
      this.cellEdit.clear();
      this.errorMessage = "";
      if (!rich) this.formula.show(false);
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
      this.notifyDraftChange();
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
        this.queue,
        () => !this.closed,
        force,
      );
      if (!result) return;
      await this.applyLayout(this.state, result.layout, paintOnly, result.zoom);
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
    zoom = this.surface.sheetZoom(query),
  ) {
    const scale = await applyCommittedDrawingLayout(
      this.target,
      this.client,
      query,
      layout,
      zoom,
      this.pointer.slicerHover,
      this.shapeText.editingId(query.sheet),
      paintOnly,
    );
    this.layout = layout;
    this.scale = scale;
    this.shapeText.update(layout, this.scale);
    if (!paintOnly) this.semantics.schedule(layout, query);
    this.revealController?.sync();
  }
  private presentSelection(): Promise<void> {
    const layout = this.layout;
    if (layout && layout.sheet !== this.state.selection.sheet) {
      this.applySelection({
        x: 0,
        y: 0,
        width: 0,
        height: 0,
        rects: [],
        spillRects: [],
      });
      return Promise.resolve();
    }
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
    cellInput.syncCellDraftUi(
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
  private readonly publish = (): void => {
    if (!this.observable) return;
    const cell = this.active();
    publishSpreadsheetState(this.observable, {
      state: this.state,
      layout: this.layout,
      printView: this.printView,
      zoom: this.surface.sheetZoom(this.state),
      activeAddress: cell?.address ?? "",
      activeReadOnly: cell?.richText ? "" : (cell?.readOnlyReason ?? ""),
      formulaDiagnostic: cell?.richText ? cell.readOnlyReason : undefined,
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
  };
  private readonly formatting = createSpreadsheetFormatting({
    client: () => this.client,
    state: () => this.state,
    profile: () => this.profile,
    read: (action) => this.read(action),
    change: (action) => this.change(action),
  });
  autoFit = this.formatting.autoFit;
  captureFormat = this.formatting.capture;
  applyFormat = this.formatting.apply;
  clear = this.formatting.clear;
  get hasTextSelection(): boolean {
    return !!cellInput.richDraftSelection(this.cellEdit, this.input);
  }
  formatCells = (patch: XlsxCellFormat, verify?: () => void) => {
    const rich = cellInput.richDraftSelection(this.cellEdit, this.input, patch);
    if (!rich) return this.formatting.format(patch, verify);
    return this.queue.run(async () => {
      verify?.();
      cellInput.requireRichDraft(this.cellEdit, rich);
      checkFormatFonts(patch, this.state.formatting, this.profile);
      await this.commitCellDraft(true, undefined, rich);
      this.beginDraft(false);
      this.input.setSelectionRange(rich.start, rich.end);
    });
  };
  private read<T>(
    action: () => Promise<T>,
    commit = true,
    nonBlocking = false,
  ): Promise<T> {
    const prepare = commit ? () => this.commitDraft() : undefined;
    return this.queue.read(action, prepare, nonBlocking);
  }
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
  move(direction: cellInput.GridDirection, extend = false): Promise<void> {
    return cellInput.moveGridSelection(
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
  showPrintPage = this.output.showPrintPage;
  closePrintPreview = this.output.closePrintPreview;
  dispose(): Promise<void> {
    if (this.cleanup) return this.cleanup;
    this.closed = true;
    this.revealGeneration++;
    this.container.inert = true;
    this.listeners.abort();
    this.semantics.dispose();
    this.revealController?.dispose();
    this.revealOverlay?.dispose();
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

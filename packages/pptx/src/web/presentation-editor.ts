import type { PptxPrintPaper } from "../core/pptx-output.js";
import { PresentationAppearancePreview } from "./presentation-appearance-preview.js";
import { CommandQueue } from "@wasmoffice/web-core/command-queue";
import { frameScene, needsEditorRecovery } from "@wasmoffice/web-core/frame";
import type { PptxGeometry } from "../core/pptx-objects.js";
import { createPresentationElements } from "./presentation-elements.js";
import { bindPresentationKeys } from "./presentation-keyboard.js";
import { createPresentationSearch } from "./presentation-search.js";
import {
  presentationSnapshot,
  trackSlideEdit,
  PresentationSemantics,
} from "./presentation-semantics.js";
import {
  checkSelectionSize,
  objectSelection,
} from "./presentation-selection.js";
import { PresentationNotes } from "./presentation-notes.js";
import { createPresentationSlideEdits } from "./presentation-slide-edit.js";
import {
  PresentationCanvas,
  type PreviewTarget,
} from "./presentation-canvas.js";
import {
  createPresentationOutputs,
  presentationOutputs,
} from "./presentation-output.js";
import { PresentationInputError } from "./presentation-input-error.js";
import { PresentationInput } from "./presentation-input.js";
import { PresentationPointer } from "./presentation-pointer-events.js";
import { PresentationGestures } from "./presentation-pointer.js";
import { createPresentationObjectEdits } from "./presentation-object-edit.js";
import { PresentationMediaBudget } from "./presentation-media.js";
import { createPresentationTransforms } from "./presentation-transform.js";
import { PresentationShow } from "./presentation-show.js";
export type { PresentationShowLabels } from "./presentation-show.js";
import {
  bindClipboard,
  copyPptxSelection,
  pastePptxSelection,
  pastePptxText,
} from "./clipboard.js";
import {
  EditorState,
  type EditorOutput,
} from "@wasmoffice/web-core/editor-state";
import type { PptxClient } from "./pptx.js";
import type { PptxQuery, PptxLayout, PptxSelection } from "../core/pptx.js";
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
import { PresentationRevealController } from "./presentation-reveal.js";
type SlideEdits = ReturnType<typeof createPresentationSlideEdits>;
type Transforms = ReturnType<typeof createPresentationTransforms>;
export class PresentationEditor {
  readonly editSlides: SlideEdits["editSlides"];
  readonly inspectSlides: SlideEdits["inspectSlides"];
  readonly importSlides: SlideEdits["importSlides"];
  readonly transform: Transforms["offset"];
  readonly setFrameValue: Transforms["frameValue"];
  readonly slideshow: PresentationShow;
  readonly appearancePreview: PresentationAppearancePreview;
  readonly notes: PresentationNotes;
  readonly inputLimits: ReturnType<PptxClient["inputLimits"]>;
  private readonly container: HTMLDivElement;
  private readonly viewport: HTMLDivElement;
  private readonly input: HTMLTextAreaElement;
  readonly objectList: HTMLOListElement;
  private readonly semantics: PresentationSemantics;
  readonly flushObjectList = (): void => this.semantics.flush();
  private readonly surface = new PresentationCanvas(true);
  private readonly listeners = new AbortController();
  private readonly observable: EditorState<PptxQuery>;
  private paused = false;
  private errorMessage = "";
  private cleanup: Promise<void> | undefined;
  private readonly inputEvents: PresentationInput;
  private readonly pointer: PresentationPointer;
  private state: PptxQuery;
  private drawing: PptxLayout | undefined;
  private gridVisibleValue = false;
  private contentVersion: string | undefined;
  private initialRevision = 0;
  private recoveredFromJournal = false;
  private revealPolicy: RevealHostPolicy = defaultRevealHostPolicy;
  private revealOverlay: RevealOverlay | undefined;
  private revealController: PresentationRevealController | undefined;
  private revealGeneration = 0;
  private readonly queue = new CommandQueue(
    64,
    () => new Error("Editor queue exceeds budget"),
  );
  private closed = false;
  private closing = false;
  private blocked = false;
  private readOnlyLocked = false;
  readonly editObjects: ReturnType<
    typeof createPresentationObjectEdits
  >["edit"];
  private readonly gestures: PresentationGestures;
  private readonly mediaBudget = new PresentationMediaBudget();
  private readonly output = createPresentationOutputs((...args) =>
    this.outputs(...args),
  );
  readonly save = this.output.save;
  readonly exportPdf = this.output.exportPdf;
  readonly exportPng = this.output.exportPng;
  readonly exportJpeg = this.output.exportJpeg;
  readonly exportPageImages = this.output.exportPageImages;
  private readonly search = createPresentationSearch({
    client: () => this.client,
    profile: () => this.profile,
    snapshot: () => this.getSnapshot(),
    run: (action) => this.enqueue(action),
    read: (action) => this.enqueue(action, "input"),
    select: (selection) => this.selectNow(selection),
    changed: (state) => this.changed(state),
  });
  readonly find = this.search.find;
  readonly selectMatch = this.search.selectMatch;
  readonly replaceMatches = this.search.replaceMatches;
  private constructor(
    root: HTMLElement,
    private readonly client: PptxClient,
    private readonly profile: Record<string, string>,
    state: PptxQuery,
  ) {
    const elements = createPresentationElements(this.surface);
    this.container = elements.container;
    this.viewport = elements.viewport;
    this.input = elements.input;
    this.objectList = elements.objectList;
    this.semantics = new PresentationSemantics(
      this.objectList,
      this.input,
      this,
      this.listeners.signal,
      this.fail,
    );
    this.state = state;
    this.initialRevision = state.revision;
    this.inputLimits = client.inputLimits();
    client.configurePresentation(() =>
      this.surface.viewRequest(
        this.profile,
        this.viewport,
        this.state,
        this.gridVisibleValue,
      ),
    );
    const objectEdits = createPresentationObjectEdits(
      client,
      this.surface,
      profile,
      {
        state: () => this.state,
        enqueue: (write, kind) => this.enqueue(write, kind),
        changed: (next) => this.changed(next),
      },
    );
    this.editObjects = objectEdits.edit;
    this.appearancePreview = new PresentationAppearancePreview(
      client,
      profile,
      this.queue,
      () => (this.available && !client.readOnly ? this.state : undefined),
      (drawing) => this.surface.paintAppearancePreview(client, drawing),
    );
    this.slideshow = new PresentationShow(
      client,
      profile,
      (operation) => this.enqueue(operation, false, false, true),
      () => this.state,
      async () => {
        this.state = await this.client.execute({ operation: "queryPptx" });
        await this.present();
        // Reset Chromium's text control focus after closing the modal dialog.
        this.input.blur();
        this.focus();
      },
      () => this.available,
      root,
    );
    this.observable = new EditorState("pptx", presentationSnapshot(state));
    this.notes = new PresentationNotes(client, profile, {
      state: () => this.state,
      editable: () => this.available && !client.readOnly,
      publish: () =>
        this.observable.update(this.notes.inputState(this.inputEvents?.active)),
      enqueue: (operation) => this.enqueue(operation, "input"),
      changed: (state) => this.changed(state),
    });
    ({
      editSlides: this.editSlides,
      inspectSlides: this.inspectSlides,
      importSlides: this.importSlides,
    } = createPresentationSlideEdits(client, profile, this.notes, {
      state: () => this.state,
      changed: (next) => this.changed(next),
      enqueue: (operation) => this.enqueue(operation),
    }));
    this.inputEvents = new PresentationInput(
      this.input,
      this.listeners.signal,
      client,
      {
        state: () => this.state,
        available: () => this.available,
        mayQueueText: () =>
          this.available && !client.readOnly && this.queue.pending > 0,
        enqueue: (operation, kind) =>
          this.enqueue(operation, kind === "composition" ? true : kind),
        changed: (state, relayout) =>
          this.changed(trackSlideEdit(this, this.state, state), relayout),
        history: (redo) => (redo ? this.redo() : this.undo()),
        report: this.fail,
        stop: (error) => this.fail(error),
      },
      () => this.layout.id,
      profile,
    );
    const transforms = createPresentationTransforms(client, profile, {
      state: () => this.state,
      enqueue: (operation, kind) => this.enqueue(operation, kind),
      display: (next) =>
        this.changed(trackSlideEdit(this, this.state, next), true),
      recover: async () => {
        await this.cancelNow();
        await this.present();
      },
    });
    this.transform = transforms.offset;
    this.setFrameValue = transforms.frameValue;
    bindPresentationKeys(this.input, this.listeners.signal, client, {
      pointerActive: () => this.pointer.active,
      state: () => this.state,
      available: () => this.available,
      layoutId: () => this.layout.id,
      select: (selection) =>
        this.selectNow(selection, () => selection.mode === "object"),
      enterText: (op) =>
        this.handle(() => this.inputEvents.focusForSelection(this.enqueue(op))),
      edit: objectEdits.apply,
      move: (dx, dy) => transforms.apply({ dx, dy, handle: 0 }),
      changed: (state, relayout) => this.changed(state, relayout),
      run: (op, recover = false) =>
        this.handle(() => this.enqueue(op, recover, recover)),
      cancel: () => this.cancelNow(),
    });
    for (const target of [this.input, this.objectList])
      bindClipboard(
        target,
        this.listeners.signal,
        (cut) => this.handle(() => this.copy(cut)),
        (text) =>
          this.handle(() =>
            target === this.input ? this.paste(text) : this.pasteClipboard(),
          ),
        (error) => this.fail(new PresentationInputError(error.message)),
        () => target === this.input && this.inputEvents.active,
        () => false,
        () => this.handle(() => this.pasteClipboard()),
      );
    this.gestures = new PresentationGestures(client, profile, {
      state: () => this.state,
      geometry: () => this.surface.geometry,
      layoutId: () => this.layout.id,
      scale: () => this.surface.scale,
      documentId: () => this.contentVersion ?? "pptx",
      fetchPageGeometryIndex: (binding) =>
        client.execute({
          operation: "pptxPageGeometryIndex",
          revision: binding.revision,
          page: binding.page,
        }),
      select: (selection, signal) =>
        this.selectNow(selection, () => !signal?.aborted),
      focus: () => this.input.focus({ preventScroll: true }),
      changed: (state, relayout) =>
        this.changed(trackSlideEdit(this, this.state, state), relayout),
      enqueue: (operation) => this.enqueue(operation, "pointer"),
      publish: () => this.publish(),
      setMarquee: (rect) => this.surface.setMarquee(rect),
      setPreview: (outline) => this.surface.setGesturePreview(outline),
      translateNode: (id, offset) => this.surface.translateNode(id, offset),
      canPreviewGroupRotation: () => this.surface.canPreviewGroupRotation(),
      paintNative: (preview, pictureNode) =>
        this.surface.paintPointerPreview(client, preview, pictureNode),
      fail: this.fail,
    });
    const zoom = {
      getSnapshot: this.getSnapshot,
      getMinimumZoom: () => this.surface.fitZoom(this.viewport, this.state),
      setZoom: (value: number) =>
        this.applyZoom(() => this.surface.setZoom(value, 0)),
    };
    this.pointer = new PresentationPointer(
      this.surface.canvas,
      this.listeners.signal,
      {
        viewport: this.viewport,
        zoom,
        resize: () => {
          if (this.drawing && this.available)
            this.handle(() => this.enqueue(() => this.paint(), "resize"));
        },
        available: () =>
          this.available &&
          !this.inputEvents.active &&
          !this.notes.composing &&
          !this.state.readOnlyReason,
        finishTextInput: () =>
          this.available && this.inputEvents.finishForPointer(),
        point: (event) => this.surface.point(event, this.surface.scale),
        fail: (error) => this.fail(error),
      },
      this.gestures,
      client,
      this.queue,
    );
    root.append(this.container);
  }
  static async create(
    root: HTMLElement,
    client: PptxClient,
    profile: Record<string, string>,
    signal?: AbortSignal,
  ): Promise<PresentationEditor> {
    signal?.throwIfAborted();
    const state = await client.execute({ operation: "queryPptx" });
    const editor = new PresentationEditor(root, client, { ...profile }, state);
    try {
      await editor.queue.barrier(() => editor.present(true));
      signal?.throwIfAborted();
      editor.flushObjectList();
      return editor;
    } catch (error) {
      await editor.dispose();
      throw error;
    }
  }
  prepareContextMenu(event: MouseEvent, signal: AbortSignal) {
    return this.pointer.prepareContextMenu(event, signal);
  }
  private get available(): boolean {
    return (
      !this.closing && !this.paused && !this.blocked && !this.slideshow.active
    );
  }
  get layout(): PptxLayout {
    if (!this.drawing) throw new Error("Presentation layout is unavailable");
    return this.drawing;
  }
  preview(request: PreviewTarget): Promise<ImageBitmap> {
    const signal = AbortSignal.any([request.signal, this.listeners.signal]);
    this.assertOpen();
    if (this.state.revision !== request.revision)
      return Promise.reject(new Error("Slide preview is stale"));
    return this.surface.preview(this.client, this.profile, request, signal);
  }
  get geometryIndexCache() {
    return this.gestures.geometryIndexCache;
  }
  mediaDiagnostics() {
    return this.mediaBudget.diagnostics();
  }
  async retryMedia(key: string): Promise<ImageBitmap> {
    this.assertOpen();
    const bitmap = await this.mediaBudget.retry(key);
    this.publish();
    return createImageBitmap(bitmap);
  }
  get pendingDocumentCommands(): number {
    return this.queue.pendingDocumentCommands;
  }
  get pointerPressed(): boolean {
    return this.pointer.active;
  }
  get query(): PptxQuery {
    return structuredClone(this.state);
  }
  get gridVisible(): boolean {
    return this.gridVisibleValue;
  }
  get canvasContainer(): HTMLElement {
    return this.surface.canvas.parentElement!;
  }
  readonly getSnapshot = () => this.observable.getSnapshot();
  readonly subscribe = (listener: () => void): (() => void) =>
    this.observable.subscribe(listener);
  restoreSavedRevision(revision: number, contentRevision: number): void {
    this.observable.restoreSavedRevision(revision, contentRevision);
  }

  markSaved(output: EditorOutput): void {
    this.observable.markSaved(output);
  }
  markDownloaded(output: EditorOutput): void {
    this.observable.markDownloaded(output);
  }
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
    this.assertOpen();
    this.revealController ??= new PresentationRevealController({
      client: this.client,
      signal: this.listeners.signal,
      state: () => this.state,
      snapshot: this.getSnapshot,
      contentVersion: () => this.contentVersion,
      initialRevision: this.initialRevision,
      recoveredFromJournal: () => this.recoveredFromJournal,
      revealPolicy: () => this.revealPolicy,
      dirty: () => this.notes.pending || this.inputEvents.active,
      scale: () => this.surface.scale,
      profile: () => this.profile,
      viewport: this.viewport,
      canvas: this.surface.canvas,
      overlay: () => {
        this.assertOpen();
        return (this.revealOverlay ??= new RevealOverlay(this.canvasContainer));
      },
      nextGeneration: () => ++this.revealGeneration,
      isCurrent: (g) =>
        !this.closed && !this.closing && g === this.revealGeneration,
      whenIdle: () => this.queue.whenIdle(),
      showSlide: (slide) => this.showSlide(slide, { focusCanvas: false }),
      restoreSelection: (sel) =>
        this.enqueue(() => this.selectNow(sel, () => false), true, true),
    });
    return this.revealController.reveal(location, options);
  }
  focus(): void {
    this.assertOpen();
    this.input.focus({ preventScroll: true });
  }
  setLocale(locale: string): void {
    if (this.objectList.lang === locale) return;
    this.objectList.lang = locale;
    this.slideshow.setLocale(locale);
    this.container.ariaLabel =
      locale === "zh-CN" ? "演示文稿编辑器" : "Presentation editor";
    this.updateSemantics();
    this.publish();
  }
  lockReadOnly(): void {
    this.readOnlyLocked = true;
    this.setReadOnly(true);
  }
  setReadOnly(readOnly: boolean): void {
    if (this.readOnlyLocked && !readOnly) throw viewOnlyError();
    if (readOnly === this.client.readOnly) return;
    this.client.readOnly = readOnly;
    this.updateSemantics();
    this.input.readOnly = readOnly || this.paused || this.blocked;
    this.publish();
  }
  async setPaused(paused: boolean): Promise<void> {
    this.assertOpen();
    if (paused) await this.queue.whenIdle();
    if (paused) await this.slideshow.end();
    this.paused = paused;
    this.container.inert = paused;
    this.objectList.inert = paused;
    this.input.readOnly = this.client.readOnly || paused || this.blocked;
    this.publish();
    if (paused) await this.queue.whenIdle();
  }
  private publish(): void {
    this.pointer?.clearHover();
    this.observable.update({
      ...presentationSnapshot(
        this.state,
        this.objectList.lang,
        this.mediaBudget.mergeDiagnostics(
          this.drawing?.diagnostics ?? this.state.diagnostics,
          this.surface.exportDiagnostics,
        ),
        this.errorMessage,
        this.surface.dragOffset,
      ),
      zoom: this.surface.scale * 0.75,
      autoZoom: this.surface.autoZoom,
      ...this.notes.inputState(this.inputEvents?.active),
      dragging: this.gestures?.dragging ?? false,
      busy: this.queue.pending,
      blocking: this.queue.blocking,
      paused: this.paused,
      recoveryNeeded: this.blocked,
      closed: this.closed,
    });
  }
  private assertOpen(): void {
    if (this.closed || this.closing) throw new Error("Editor is disposed");
  }
  private handle(operation: () => Promise<unknown>): void {
    void operation().catch((error: unknown) => this.fail(error));
  }
  private readonly fail = (error: unknown): void => {
    if (this.closed) return;
    if (needsEditorRecovery(error)) {
      this.blocked = true;
      this.input.readOnly = true;
      this.pointer?.reset();
      this.gestures?.reset();
    }
    const message = error instanceof Error ? error.message : String(error);
    this.errorMessage = this.blocked
      ? `${message}. Committed edits remain available. Refresh or undo to recover.`
      : message;
    this.publish();
  };
  private enqueue<T>(
    operation: () => Promise<T>,
    gesture: boolean | "input" | "pointer" | "viewport" | "resize" = false,
    recovery = false,
    output = false,
  ): Promise<T> {
    if (this.closed || this.closing)
      return Promise.reject(new Error("Editor is disposed"));
    if (this.slideshow.active && !output)
      return Promise.reject(new Error("End the slideshow before editing"));
    if (this.paused && !output)
      return Promise.reject(new Error("Editor input is paused"));
    if (this.blocked && !recovery && !output)
      return Promise.reject(new Error("Refresh or undo before editing"));
    const viewport = gesture === "resize" || gesture === "viewport";
    const needsIdle = !gesture || gesture === "input" || gesture === "viewport";
    if (
      (this.notes.composing && !viewport) ||
      (needsIdle && (this.inputEvents.active || this.pointer.active))
    )
      return Promise.reject(
        new PresentationInputError(
          "Complete or cancel composition or drag first",
        ),
      );
    return this.queue.enqueue(
      output ? () => this.notes.flush().then(operation) : operation,
      () => this.publish(),
      (result) => {
        if (output) {
          const error: unknown =
            result.status === "rejected" ? result.reason : "";
          this.errorMessage =
            error instanceof Error ? error.message : String(error);
        } else if (result.status === "rejected")
          return this.fail(result.reason);
        this.publish();
      },
      viewport ? "viewport" : typeof gesture === "string",
    );
  }
  private async changed(state: PptxQuery, relayout = false): Promise<void> {
    if (!this.blocked) this.errorMessage = "";
    const previousSlide = this.state.slide;
    const previousImagesKey = (this.drawing?.images ?? []).join("\0");
    const content =
      relayout ||
      this.state.revision !== state.revision ||
      this.state.slide !== state.slide;
    this.state = state;
    const frame = this.client.takePresentation(state);
    if (frame) {
      try {
        const presented = frameScene(frame);
        this.drawing = this.surface.applyPresentation(presented);
        if (content) this.syncSlideWindow();
        this.gestures.syncGeometryIndex(this.state, this.drawing.id);
        if (!this.gestures.dragging) this.updateSemantics();
        await this.paint("slide", presented.selection);
        if (content) {
          const slideChanged = previousSlide !== this.state.slide;
          const imagesChanged =
            previousImagesKey !== (this.drawing?.images ?? []).join("\0");
          if (slideChanged || imagesChanged) this.syncPinnedImagesIfNeeded();
        }
        return;
      } catch (error) {
        return this.viewFailed(error);
      }
    }
    if (content) return this.present();
    this.updateSemantics();
    await this.paint("selection");
  }
  private async present(initial = false): Promise<void> {
    try {
      const presentation = await this.client.presentPptx(
        this.surface.viewRequest(
          this.profile,
          this.viewport,
          this.state,
          this.gridVisibleValue,
        ),
      );
      this.drawing = this.surface.applyPresentation(presentation);
      if (
        this.drawing.revision !== this.state.revision ||
        this.drawing.slide !== this.state.slide
      )
        throw new Error("Slide changed while preparing layout");
      this.syncSlideWindow();
      this.gestures.syncGeometryIndex(this.state, this.drawing.id);
      if (!this.gestures.dragging) this.updateSemantics();
      await this.paint("slide", presentation.selection, initial);
      this.syncPinnedImagesIfNeeded();
    } catch (error) {
      if (initial) throw error;
      this.viewFailed(error);
    }
  }
  private viewFailed(error: unknown): void {
    if (this.closed || this.closing) return;
    this.pointer.reset();
    this.gestures.reset(false);
    this.drawing = undefined;
    this.surface.showUnavailable();
    this.updateSemantics();
    this.observable.viewResult(error);
    this.publish();
  }
  private async paint(
    layer: "slide" | "selection" = "slide",
    geometry?: PptxGeometry,
    initial = false,
  ): Promise<void> {
    const redraw = layer === "slide";
    try {
      await this.surface.paintEditor(
        this.client,
        this.layout,
        this.state,
        this.viewport,
        this.input,
        this.gridVisibleValue,
        redraw,
        () =>
          this.appearancePreview.drawingFor(this.state, this.layout, redraw),
        geometry,
      );
      this.observable.viewResult();
      this.publish();
      this.revealController?.sync();
    } catch (error) {
      if (initial) throw error;
      this.viewFailed(error);
    }
  }
  private syncSlideWindow(): void {
    const active = Math.max(
      0,
      this.state.slides.findIndex((item) => item.id === this.state.slide),
    );
    const neighbors = [active - 1, active + 1].filter(
      (i) => i >= 0 && i < this.state.slides.length && i !== active,
    );
    this.mediaBudget.setSlideWindow(active, neighbors);
    this.mediaBudget.setExtraPinnedKeys(this.drawing?.images ?? []);
  }
  private syncPinnedImagesIfNeeded(): void {
    if (
      (this.drawing?.images.length ?? 0) === 0 &&
      this.mediaBudget.budget.stats().pinned === 0
    ) {
      return;
    }
    void this.mediaBudget
      .syncPinnedKeys(
        () =>
          this.client
            .execute({ operation: "pptxPinnedImages" })
            .then((result) => result.keys),
        this.drawing?.images,
      )
      .catch(() => {});
  }
  private updateSemantics(): void {
    this.semantics.schedule(this.state, this.client.readOnly);
  }
  select(
    object: string,
    mode: "object" | "text" = "object",
    anchor = 0,
    focus = anchor,
    extend = false,
    { focusCanvas = true } = {},
  ): Promise<void> {
    const selecting = this.enqueue(() =>
      this.selectNow(
        objectSelection(this.state, object, extend, mode, anchor, focus),
        () => focusCanvas && mode === "object",
      ),
    );
    return mode === "text" && this.available
      ? this.inputEvents.focusForSelection(selecting)
      : selecting;
  }
  selectObjects(objects: string[], active = objects.at(-1) ?? "") {
    return this.enqueue(() =>
      this.selectNow({
        ...objectSelection(this.state, active, false),
        objects: [...objects],
      }),
    );
  }
  private async selectNow(selection: PptxSelection, takeFocus = () => true) {
    checkSelectionSize(selection);
    if (selection.slide !== this.state.slide) await this.notes.flush();
    await this.changed(
      await this.client.execute({
        operation: "selectPptx",
        revision: this.state.revision,
        ...selection,
      }),
    );
    if (takeFocus()) this.input.focus({ preventScroll: true });
  }
  showSlide(slide: string, { focusCanvas = true } = {}): Promise<void> {
    return this.enqueue(
      async () => {
        await this.cancelNow();
        const selection = { ...objectSelection(this.state, "", false), slide };
        await this.selectNow(selection, () => focusCanvas);
      },
      true,
      true,
    );
  }
  followHyperlink(): Promise<void> {
    return this.enqueue(async () => {
      await this.notes.flush();
      await this.changed(
        await this.client.execute({
          operation: "followPptxHyperlink",
          revision: this.state.revision,
        }),
      );
      this.input.focus({ preventScroll: true });
    });
  }
  setZoom(zoom: number): Promise<void> {
    return this.applyZoom(() => this.surface.setZoom(zoom, 0.25));
  }
  private applyZoom(update: () => void): Promise<void> {
    return this.enqueue(
      () => {
        update();
        return this.surface.needsLayout(this.drawing, this.viewport, this.state)
          ? this.present()
          : this.paint();
      },
      "viewport",
      true,
    );
  }
  fitToView(): Promise<void> {
    return this.applyZoom(() => this.surface.fitToView());
  }
  setGridVisible(visible: boolean): Promise<void> {
    return this.enqueue(async () => {
      if (typeof visible !== "boolean")
        throw new Error("Invalid grid visibility");
      const previous = this.gridVisibleValue;
      this.gridVisibleValue = visible;
      try {
        await this.paint("selection");
      } catch (error) {
        this.gridVisibleValue = previous;
        throw error;
      }
    }, "viewport");
  }
  private outputs(
    format: "pptx" | "pdf" | "png" | "jpeg" | "images" | "jpegs",
    outputBytes = this.inputLimits.exportBytes,
    scale = 1,
    all = true,
    hidden = false,
    paper?: PptxPrintPaper,
  ): Promise<readonly EditorOutput[]> {
    return this.enqueue(
      () =>
        presentationOutputs(
          this.client,
          this.surface,
          this.state,
          this.drawing,
          this.profile,
          format,
          all,
          hidden,
          outputBytes,
          scale,
          this.observable,
          () => this.closed || this.closing,
          paper,
        ),
      false,
      false,
      true,
    );
  }
  private async cancelNow(): Promise<void> {
    this.pointer.reset();
    this.gestures.reset();
    await this.inputEvents.cancel();
    this.state = await this.client.execute({ operation: "queryPptx" });
    if (this.state.candidateId !== null)
      this.state = await this.client.execute({
        operation: "cancelPptx",
        revision: this.state.revision,
        candidateId: this.state.candidateId,
      });
  }
  undo(verify?: () => void): Promise<void> {
    return this.history(false, verify);
  }
  redo(verify?: () => void): Promise<void> {
    return this.history(true, verify);
  }
  private history(redo: boolean, verify?: () => void): Promise<void> {
    return this.blocked
      ? this.observable.recover(() => this.recover(redo, verify))
      : this.recover(redo, verify);
  }
  refresh(): Promise<void> {
    return this.observable.recover(() => this.recover());
  }
  refreshDateFields(dateTime?: string): Promise<void> {
    return this.enqueue(async () =>
      this.changed(
        await this.client.execute({
          operation: "dateTimePptx",
          revision: this.state.revision,
          ...(dateTime === undefined ? {} : { dateTime }),
          profile: this.profile,
        }),
        true,
      ),
    );
  }
  private recover(redo?: boolean, verify?: () => void): Promise<void> {
    return this.enqueue(
      async () => {
        const capturedRevision = this.state.revision;
        this.state = await this.client.execute({ operation: "queryPptx" });
        await this.cancelNow();
        if (redo !== undefined) {
          verify?.();
          if (verify && this.state.revision !== capturedRevision) {
            throw new Error("Document target changed before command execution");
          }
          if (verify && this.notes.pending) {
            throw new Error(
              "Finish or commit the pending speaker notes draft before running history command",
            );
          }
          await this.notes.flush();
          verify?.();
          this.state = await this.client.execute({
            operation: redo ? "redoPptx" : "undoPptx",
            revision: this.state.revision,
          });
        }
        this.blocked = false;
        this.input.readOnly = this.client.readOnly || this.paused;
        this.errorMessage = "";
        await this.present();
      },
      true,
      true,
    );
  }
  copy(cut = false): Promise<void> {
    return this.enqueue(async () => {
      const state = await copyPptxSelection(
        this.client,
        this.state,
        cut,
        this.profile,
        () => this.assertOpen(),
      );
      if (state) await this.changed(state);
    });
  }
  paste(text: string): Promise<void> {
    return this.enqueue(async () =>
      this.changed(
        await pastePptxText(this.client, this.state, this.profile, text),
      ),
    );
  }
  /** Pastes native presentation formatting from the system clipboard. */
  pasteClipboard(): Promise<void> {
    return this.enqueue(async () =>
      this.changed(
        await pastePptxSelection(this.client, this.state, this.profile, () =>
          this.assertOpen(),
        ),
      ),
    );
  }
  dispose(): Promise<void> {
    if (this.cleanup) return this.cleanup;
    this.closing = true;
    this.revealGeneration++;
    this.revealController?.dispose();
    this.revealOverlay?.dispose();
    this.revealOverlay = undefined;
    this.appearancePreview.dispose();
    this.mediaBudget.dispose();
    this.gestures.invalidateGeometryIndex();
    this.semantics.dispose();
    this.listeners.abort();
    this.pointer.reset();
    this.gestures.reset(false);
    this.observable.close();
    this.cleanup = (async () => {
      try {
        await this.queue.whenIdle();
        await this.slideshow.dispose();
        await this.cancelNow();
      } finally {
        this.closed = true;
        this.surface.dispose();
        this.drawing = undefined;
        this.objectList.remove();
        this.container.remove();
      }
    })();
    return this.cleanup;
  }
}

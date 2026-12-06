import { PresentationAppearancePreview } from "./presentation-appearance-preview.js";
import { CommandQueue } from "@open-document/web-core/command-queue";
import { createPresentationElements } from "./presentation-elements.js";
import { bindPresentationKeys } from "./presentation-keyboard.js";
import {
  presentationMatchSelection,
  findPresentation,
  replacePresentationMatches,
  type PresentationSearchResult,
} from "./presentation-search.js";
import {
  presentationSnapshot,
  trackSlideEdit,
  updatePresentationObjects,
} from "./presentation-semantics.js";
import {
  checkSelectionSize,
  objectSelection,
} from "./presentation-selection.js";
import { PresentationNotes } from "./presentation-notes.js";
import {
  PresentationCanvas,
  type PreviewTarget,
} from "./presentation-canvas.js";
import { presentationOutputs } from "./presentation-output.js";
import {
  PresentationInputError,
  isPresentationInputError,
} from "./presentation-input-error.js";
import { PresentationInput } from "./presentation-input.js";
import {
  PresentationPointer,
  PresentationGestures,
} from "./presentation-pointer.js";
import { createPresentationObjectEdits } from "./presentation-object-edit.js";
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
} from "@open-document/web-core/editor-state";
import type { PptxClient } from "./pptx.js";
import type {
  PptxFindOptions,
  PptxQuery,
  PptxLayout,
  PptxSelection,
  PptxSlideEdit,
  PptxImportInfo,
} from "../core/pptx.js";
export class PresentationEditor {
  readonly transform: ReturnType<typeof createPresentationTransforms>["offset"];
  readonly setFrameValue: ReturnType<
    typeof createPresentationTransforms
  >["frameValue"];
  readonly slideshow: PresentationShow;
  readonly appearancePreview: PresentationAppearancePreview;
  readonly notes: PresentationNotes;
  readonly inputLimits: ReturnType<PptxClient["inputLimits"]>;
  private readonly container: HTMLDivElement;
  private readonly viewport: HTMLDivElement;
  private readonly input: HTMLTextAreaElement;
  readonly objectList: HTMLOListElement;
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
  private readonly queue = new CommandQueue(
    64,
    () => new Error("Editor queue exceeds budget"),
  );
  private closed = false;
  private closing = false;
  private blocked = false;
  readonly editObjects: ReturnType<
    typeof createPresentationObjectEdits
  >["edit"];
  private readonly gestures: PresentationGestures;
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
    this.state = state;
    this.inputLimits = client.inputLimits();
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
      (drawing) => this.surface.paintAppearancePreview(drawing),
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
      select: (selection, signal) =>
        this.selectNow(selection, () => !signal?.aborted),
      focus: () => this.input.focus({ preventScroll: true }),
      changed: (state, relayout) =>
        this.changed(trackSlideEdit(this, this.state, state), relayout),
      enqueue: (operation) => this.enqueue(operation, "pointer"),
      setMarquee: (rect) => this.surface.setMarquee(rect),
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
      await editor.queue.barrier(() => editor.present());
      signal?.throwIfAborted();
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
  preview(request: PreviewTarget): Promise<Blob> {
    const signal = AbortSignal.any([request.signal, this.listeners.signal]);
    const target = { ...request, signal };
    return this.surface.preview(this.client, this.profile, target, (read) =>
      this.queue.barrier(() => {
        this.assertOpen();
        if (this.state.revision !== target.revision)
          throw new Error("Slide preview is stale");
        return read();
      }),
    );
  }
  get pendingDocumentCommands(): number {
    return this.queue.pendingDocumentCommands;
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
  markSaved(output: EditorOutput): void {
    this.observable.markSaved(output);
  }
  markDownloaded(output: EditorOutput): void {
    this.observable.markDownloaded(output);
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
  setReadOnly(readOnly: boolean): void {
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
        this.drawing?.diagnostics ?? this.state.diagnostics,
        this.errorMessage,
      ),
      zoom: this.surface.scale * 0.75,
      autoZoom: this.surface.autoZoom,
      ...this.notes.inputState(this.inputEvents?.active),
      dragging: this.pointer?.active || this.gestures?.dragging || false,
      busy: this.queue.pending,
      blocking: this.queue.blocking,
      paused: this.paused,
      stopped: this.blocked,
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
    if (this.closed || this.blocked) return;
    this.blocked = !isPresentationInputError(error);
    if (this.blocked) {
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
        if (output && !this.blocked) {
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
    const content =
      relayout ||
      this.state.revision !== state.revision ||
      this.state.slide !== state.slide;
    this.state = state;
    if (content) return this.present();
    this.updateSemantics();
    await this.paint("selection");
  }
  private async present(): Promise<void> {
    this.drawing = await this.surface.prepareLayout(
      this.client,
      this.profile,
      this.state,
    );
    if (!this.gestures.dragging) this.updateSemantics();
    await this.paint();
  }
  private async paint(layer: "slide" | "selection" = "slide"): Promise<void> {
    const redraw = layer === "slide";
    await this.surface.paintEditor(
      this.client,
      this.layout,
      this.state,
      this.viewport,
      this.input,
      this.gridVisibleValue,
      redraw,
      () => this.appearancePreview.drawingFor(this.state, this.layout, redraw),
    );
    this.publish();
  }
  private updateSemantics(): void {
    updatePresentationObjects(
      this,
      this.input,
      this.state,
      this.listeners.signal,
      this.client.readOnly,
      this.fail,
    );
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
    return this.enqueue(async () => {
      await this.cancelNow();
      const selection = { ...objectSelection(this.state, "", false), slide };
      await this.selectNow(selection, () => focusCanvas);
    }, true);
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
    return this.enqueue(() => {
      update();
      return this.paint();
    }, "viewport");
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
  async save(): Promise<EditorOutput> {
    return (await this.outputs("pptx"))[0]!;
  }
  async exportPdf(
    all = true,
    hidden = false,
    outputBytes?: number,
  ): Promise<EditorOutput> {
    return (await this.outputs("pdf", outputBytes, 1, all, hidden))[0]!;
  }
  async exportPng(scale = 1, outputBytes?: number): Promise<EditorOutput> {
    return (await this.outputs("png", outputBytes, scale))[0]!;
  }
  async exportJpeg(scale = 1, outputBytes?: number): Promise<EditorOutput> {
    return (await this.outputs("jpeg", outputBytes, scale))[0]!;
  }
  /** Exports visible slides in order at one revision, with a shared byte budget. */
  exportPageImages(
    scale = 1,
    outputBytes?: number,
    hidden = false,
    format: "png" | "jpeg" = "png",
  ): Promise<readonly EditorOutput[]> {
    if (format !== "png" && format !== "jpeg")
      return Promise.reject(new Error("Unsupported image output format"));
    const kind = format === "jpeg" ? "jpegs" : "images";
    return this.outputs(kind, outputBytes, scale, true, hidden);
  }
  private outputs(
    format: "pptx" | "pdf" | "png" | "jpeg" | "images" | "jpegs",
    outputBytes = this.inputLimits.exportBytes,
    scale = 1,
    all = true,
    hidden = false,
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
  undo(): Promise<void> {
    return this.recover(false);
  }
  redo(): Promise<void> {
    return this.recover(true);
  }
  refresh(): Promise<void> {
    return this.recover();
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
  private recover(redo?: boolean): Promise<void> {
    return this.enqueue(
      async () => {
        await this.cancelNow();
        if (redo !== undefined) {
          await this.notes.flush();
          this.state = await this.client.execute({
            operation: redo ? "redoPptx" : "undoPptx",
            revision: this.state.revision,
          });
        }
        this.blocked = false;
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
  find(text: string, options: PptxFindOptions = {}) {
    return this.enqueue(() =>
      findPresentation(
        this.client,
        this.state,
        this.getSnapshot().documentId,
        text,
        options,
      ),
    );
  }
  selectMatch(result: PresentationSearchResult, index: number) {
    return this.enqueue(() =>
      this.selectNow(
        presentationMatchSelection(result, this.getSnapshot(), index),
      ),
    );
  }
  replaceMatches(
    result: PresentationSearchResult,
    replacement: string,
    index?: number,
  ): Promise<void> {
    return this.enqueue(async () =>
      this.changed(
        await replacePresentationMatches(
          this.client,
          result,
          this.getSnapshot(),
          this.profile,
          replacement,
          index,
        ),
      ),
    );
  }
  editSlides(change: PptxSlideEdit, slide?: string, revision?: number) {
    const current = slide === this.state.slide ? slide : undefined;
    return this.enqueue(async () =>
      this.changed(
        await this.client.execute({
          operation: "editPptxSlides",
          revision: await this.notes.flushRevision(
            revision,
            change.action,
            current,
          ),
          slide: slide ?? this.state.slide,
          change,
          profile: this.profile,
        }),
      ),
    );
  }
  inspectSlides(bytes: Uint8Array): Promise<PptxImportInfo> {
    const input = new Uint8Array(bytes);
    return this.enqueue(() =>
      this.client.execute({
        operation: "inspectPptxSlides",
        revision: this.state.revision,
        bytes: input,
        indices: [],
      }),
    );
  }
  importSlides(bytes: Uint8Array, indices: number[]) {
    const input = new Uint8Array(bytes),
      selected = [...indices],
      { revision, slide: after } = this.state;
    return this.enqueue(async () =>
      this.changed(
        await this.client.execute({
          operation: "importPptxSlides",
          revision: await this.notes.flushRevision(revision),
          bytes: input,
          indices: selected,
          after,
          profile: this.profile,
        }),
      ),
    );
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
    this.appearancePreview.dispose();
    this.listeners.abort();
    this.pointer.reset();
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

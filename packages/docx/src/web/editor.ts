import {
  assertDocumentEnqueueable,
  createDocumentState,
  createDocumentSubsystems,
  loadDocxSelectionView,
  openDocumentSurface,
  publishDocumentState,
} from "./document-host.js";
import { bindDocumentViewport } from "./document-wheel.js";
import { viewOnlyError } from "@open-document/web-core/view-mode";
import { docxOutputs, downloadDocxOutput } from "./document-output.js";
export type * from "./document-types.js";
import {
  createDocumentElements,
  fitDocumentWidth,
  positionDocumentInput,
  docxPageText,
} from "./document-elements.js";
import type { FoundationClient } from "./foundation.js";
import type { PageCanvas } from "./page-canvas.js";
import {
  recoverDocxState,
  isRecoverableDocxCommandError,
  cancelDocxDrawingGesture,
} from "./document-recovery.js";
import { revealInput } from "@open-document/web-core/pointer-selection";
import { DocumentPointer } from "./document-pointer.js";
import { TextInput } from "./text-input.js";

import { copyDocxSelection, pasteDocxSelection } from "./clipboard-input.js";
import type {
  EditorState,
  EditorOutput,
  EditorSnapshot,
} from "@open-document/web-core/editor-state";
import type { PageLayout } from "../core/preview.js";
import type { DocxSelectionView } from "../core/docx-hit.js";
import {
  docxSelectionDescription,
  docxSelectionRequest,
  selectFirstDocxPosition,
  docxInputReadOnly,
} from "./document-selection.js";
import type {
  DocxSelection,
  EditState,
  DocxSelectionGeometry,
} from "../core/foundation.js";
import { CommandQueue } from "@open-document/web-core/command-queue";
const fitZoom = Symbol("fit zoom");
type Subsystems = ReturnType<typeof createDocumentSubsystems>;
export class DocumentEditor {
  readonly review: Subsystems["review"];
  readonly sources: Subsystems["sources"];
  readonly pages: Subsystems["pages"];
  readonly objects: Subsystems["objects"];
  readonly clipboard: Subsystems["clipboard"];
  readonly tables: Subsystems["tables"];
  readonly search: Subsystems["search"];
  readonly formatting: Subsystems["formatting"];
  private readonly container: HTMLDivElement;
  private readonly viewport: HTMLDivElement;
  private readonly input: HTMLTextAreaElement;
  private readonly text: HTMLPreElement;
  readonly setLocale: ReturnType<typeof createDocumentElements>["setLocale"];
  private readonly observable: EditorState<EditState>;
  private paused = false;
  private readonly listeners = new AbortController();
  private readonly queue = new CommandQueue(64, () => {
    const error = new Error("Input queue is full");
    this.stop(error);
    return error;
  });
  private blocked: Error | undefined;
  private outputError = "";
  private closed = false;
  private resuming = false;
  private layoutDirty = false;
  private page = 0;
  private manualZoom: number | undefined;
  private shownRevision: string | undefined;
  private cssScale = 96 / 72;
  private readonly inputEvents: TextInput;
  private cleanup: Promise<void> | undefined;
  private readonly pointerSelection: DocumentPointer;
  private selectionDescription = "Focus document text input to start editing";
  readonly inputLimits: ReturnType<FoundationClient["inputLimits"]>;
  private constructor(
    private readonly root: HTMLElement,
    private readonly client: FoundationClient,
    private readonly profile: Record<string, string>,
    private readonly surface: PageCanvas,
    private currentLayout: PageLayout,
    private state: EditState,
  ) {
    this.inputLimits = client.inputLimits();
    const host = {
      state: () => this.state,
      selection: () => this.selection(),
      endGroup: () => this.inputEvents.endGroup(),
      read: <T>(operation: () => Promise<T>) =>
        this.enqueue(operation, false, "non-blocking"),
      write: <T>(operation: () => Promise<T>) => this.enqueue(operation),
      edit: (
        operation: () => Promise<EditState | undefined>,
        focus?: boolean,
      ) => this.format(operation, focus),
      changed: (state: EditState) => this.changed(state),
      snapshot: () => this.getSnapshot(),
      layout: () => this.currentLayout,
      shownRevision: () => this.shownRevision,
      showRevisionGeometry: (id: string, geometry: DocxSelectionGeometry) =>
        this.showRevisionGeometry(id, geometry),
      paste: (text: string) => this.paste(text),
    };
    ({
      formatting: this.formatting,
      review: this.review,
      sources: this.sources,
      pages: this.pages,
      objects: this.objects,
      clipboard: this.clipboard,
      tables: this.tables,
      search: this.search,
    } = createDocumentSubsystems(client, profile, host));
    const elements = createDocumentElements(
      surface.canvas,
      surface.overlay,
      this.selectionDescription,
    );
    ({
      container: this.container,
      viewport: this.viewport,
      input: this.input,
      text: this.text,
    } = elements);
    this.setLocale = (locale) => {
      elements.setLocale(locale);
      this.pointerSelection.setLocale(locale);
    };
    this.observable = createDocumentState(
      state,
      currentLayout,
      this.selectionDescription,
    );
    bindDocumentViewport(
      root,
      this.viewport,
      this.input,
      this.listeners.signal,
      {
        getSnapshot: this.getSnapshot,
        getMinimumZoom: () => this.fittedZoom(),
        setZoom: (zoom) => this.changeZoom(zoom, Number.MIN_VALUE),
        stop: (error) => this.stop(error),
        finishPointer: (cancelled) => this.pointerSelection.finish(cancelled),
        onResize: () => {
          if (this.available && !this.pointerSelection.active)
            void this.enqueue(
              () => this.presentSelection(false),
              true,
              "resize",
            ).catch(() => {});
        },
        available: () =>
          this.available &&
          !this.pointerSelection.active &&
          !this.inputEvents.active,
        busy: () => this.queue.pending > 0,
        page: () => this.page,
        pageCount: () => this.currentLayout.regions.length,
        goToPage: (index, edge) => this.goToPage(index, edge),
        readOnly: () => client.readOnly,
        copy: (cut) => this.copy(cut),
        paste: (text) => this.paste(text),
        pasteRich: () =>
          void pasteDocxSelection(this).catch((error: unknown) => {
            this.observable.update({
              error: error instanceof Error ? error.message : String(error),
            });
          }),
        composing: () => this.inputEvents.active,
        onBlur: () => {
          this.inputEvents.endGroup();
          this.pointerSelection.finishText();
        },
        onFocus: () => {
          if (
            this.state.selection ||
            this.blocked ||
            this.resuming ||
            this.pointerSelection.active
          )
            return;
          this.handle(async () => {
            if (this.state.selection) return;
            this.state = await selectFirstDocxPosition(
              this.client,
              this.state,
              this.currentLayout,
              this.page,
            );
            await this.presentSelection();
          });
        },
      },
    );
    this.pointerSelection = new DocumentPointer(
      this.surface,
      this.viewport,
      this.client,
      this.listeners.signal,
      {
        assertOpen: () => this.assertOpen(),
        ink: () => ({
          options: this.objects.inkOptions,
          profile: this.profile,
        }),
        available: () => this.available && !this.inputEvents.active,
        finishComposition: () =>
          this.available && this.inputEvents.finishForPointer(),
        current: () => ({
          state: this.state,
          layout: this.currentLayout,
          page: this.page,
          scale: this.cssScale,
        }),
        run: (operation) => this.enqueue(operation, true),
        input: () => {
          this.inputEvents.endGroup();
          this.input.focus({ preventScroll: true });
        },
        selected: (state) => this.changed(state, false, false),
        paint: (page) => {
          this.page = page;
          this.paint();
        },
        settle: () => this.enqueue(() => this.presentSelection(), true),
        openComment: (id) => this.review.editComment({ action: "goTo", id }),
        gesture: (change) => {
          this.inputEvents.endGroup();
          return this.enqueue(async () => {
            const state = await this.client.execute({
              operation: "drawingGesture",
              revision: this.state.revision,
              change: change(),
              profile: this.profile,
            });
            await this.changed(state, true, false);
          }, true);
        },
      },
    );

    this.inputEvents = new TextInput(
      this.input,
      this.listeners.signal,
      this.client,
      {
        state: () => this.state,
        layoutId: () => this.currentLayout.id,
        available: () => this.available,
        enqueue: (operation, kind) =>
          this.enqueue(
            operation,
            false,
            kind === "composition" ? true : "non-blocking",
          ),
        changed: this.changed.bind(this),
        history: (redo) => this.history(redo),
        stop: (error) => this.stop(error),
      },
    );
    root.append(this.container);
    this.paint();
  }
  static async create(
    root: HTMLElement,
    client: FoundationClient,
    profile: Record<string, string>,
    signal?: AbortSignal,
  ): Promise<DocumentEditor> {
    const { surface, layout, state } = await openDocumentSurface(
      client,
      profile,
      signal,
    );
    const editor = new DocumentEditor(
      root,
      client,
      { ...profile },
      surface,
      layout,
      state,
    );
    try {
      if (state.selection) await editor.presentSelection();
      signal?.throwIfAborted();
      return editor;
    } catch (error) {
      await editor.dispose();
      throw error;
    }
  }
  get layout(): PageLayout {
    return this.currentLayout;
  }
  get pictureSelected(): boolean {
    return this.pointerSelection.pictureSelected;
  }
  readonly getSnapshot = (): EditorSnapshot<EditState> =>
    this.observable.getSnapshot();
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
  setReadOnly(readOnly: boolean): void {
    if (readOnly === this.client.readOnly) return;
    this.client.readOnly = readOnly;
    this.paint();
  }
  async setPaused(paused: boolean): Promise<void> {
    this.assertOpen();
    if (paused) this.pointerSelection.finish();
    this.paused = paused;
    this.container.inert = paused;
    this.input.readOnly = this.inputReadOnly;
    this.publish();
    if (paused) await this.queue.whenIdle();
    else await this.enqueue(() => this.presentSelection(false), true);
  }
  undo(): Promise<void> {
    return this.history(false);
  }
  redo(): Promise<void> {
    return this.history(true);
  }
  goToPage(index: number, edge?: "top" | "bottom"): Promise<void> {
    return this.enqueue(
      () => this.showPage(index, edge),
      false,
      "non-blocking",
    );
  }
  copy(cut = false, mode?: "cells"): Promise<void> {
    if (cut && this.client.readOnly) return Promise.reject(viewOnlyError());
    return this.enqueue(async () => {
      const state = await copyDocxSelection(
        this.client,
        this.state,
        cut,
        () => this.assertOpen(),
        mode,
      );
      if (state) await this.changed(state);
    });
  }
  private get available(): boolean {
    return !this.closed && !this.paused && !this.blocked && !this.resuming;
  }
  private get inputReadOnly(): boolean {
    return (
      this.client.readOnly ||
      !this.available ||
      docxInputReadOnly(this.state, this.currentLayout)
    );
  }
  private assertOpen(): void {
    if (this.closed) throw new Error("Editor is disposed");
  }
  private stop(error: Error, cancelQueued = false): void {
    if (this.closed) return;
    this.pointerSelection.cancel();
    this.blocked = error;
    this.layoutDirty = false;
    this.inputEvents.endGroup();
    if (cancelQueued) this.queue.invalidate();
    this.input.value = "";
    this.input.readOnly = true;
    this.selectionDescription =
      "Selection unavailable while editing is stopped";
    this.input.setAttribute("aria-description", this.selectionDescription);
    this.publish();
  }
  private enqueue<T>(
    operation: () => Promise<T>,
    pointer = false,
    composition: boolean | "non-blocking" | "resize" = false,
    output: false | EditorOutput["format"] | "images" = false,
  ): Promise<T> {
    if (!pointer) this.pointerSelection.finish();
    try {
      assertDocumentEnqueueable({
        closed: this.closed,
        paused: this.paused,
        blocked: this.blocked,
        resuming: this.resuming,
        composing: this.inputEvents.active,
        composition,
        output: !!output,
      });
    } catch (error) {
      return Promise.reject(error);
    }
    const generation = this.queue.generation;
    return this.queue.enqueue(
      async () => {
        this.assertOpen();
        if (generation !== this.queue.generation)
          throw new Error("Queued input was cancelled");
        try {
          const value = await operation();
          this.assertOpen();
          if (generation !== this.queue.generation)
            throw new Error(
              "Input was interrupted; reload the current document",
            );
          if (!this.blocked) this.outputError = "";
          return value;
        } catch (error) {
          if (
            output &&
            output !== "pdf" &&
            output !== "docx" &&
            !this.blocked
          ) {
            this.outputError =
              error instanceof Error ? error.message : String(error);
            throw error;
          }
          if (isRecoverableDocxCommandError(error)) {
            this.observable.update({ error: error.message });
            await this.flushDeferredLayout();
          } else if (generation === this.queue.generation)
            this.stop(
              error instanceof Error ? error : new Error(String(error)),
              true,
            );
          throw error;
        }
      },
      () => this.publish(),
      () => this.publish(),
      composition === "non-blocking" || composition === "resize",
    );
  }
  private handle(operation: () => Promise<void>): void {
    this.inputEvents.endGroup();
    void this.enqueue(operation).catch(() => {});
  }
  private history(redo: boolean): Promise<void> {
    if (this.client.readOnly) return Promise.reject(viewOnlyError());
    this.inputEvents.endGroup();
    if (this.blocked && !redo) return this.recover(true);
    return this.enqueue(async () =>
      this.changed(
        await this.client.execute({
          operation: redo ? "redoDocx" : "undoDocx",
          revision: this.state.revision,
        }),
      ),
    );
  }
  async whenIdle(): Promise<void> {
    this.pointerSelection.flush();
    await this.queue.whenIdle();
    this.assertOpen();
    if (this.blocked) throw this.blocked;
  }
  /** Cancels old intents and reloads core state after an input error or external conflict. */
  async resume(): Promise<void> {
    return this.recover(false);
  }
  private async recover(undo: boolean): Promise<void> {
    this.assertOpen();
    if (!this.blocked || this.resuming)
      throw new Error("Resume is only available after editing stops");
    this.resuming = true;
    this.publish();
    return this.queue.barrier(async () => {
      try {
        this.assertOpen();
        await this.inputEvents.cancel();
        this.assertOpen();
        this.state = await recoverDocxState(
          this.client,
          this.state.revision,
          undo,
          () => this.assertOpen(),
        );
        this.layoutDirty = false;
        this.currentLayout = await this.surface.layout(this.profile);
        this.assertOpen();
        this.blocked = undefined;
        await this.presentSelection();
      } catch (error) {
        this.stop(
          error instanceof Error ? error : new Error(String(error)),
          true,
        );
        throw error;
      } finally {
        this.resuming = false;
        this.input.readOnly = this.inputReadOnly;
        this.publish();
      }
    });
  }
  private selection(): DocxSelection {
    const selection = this.state.selection;
    if (!selection) throw new Error("Click a document position first");
    return selection;
  }
  private format(
    operation: () => Promise<EditState | undefined>,
    focus = true,
  ): Promise<void> {
    if (this.client.readOnly) return Promise.reject(viewOnlyError());
    this.inputEvents.endGroup();
    return this.enqueue(
      async () => {
        const state = await operation();
        if (!state) return;
        await this.changed(state);
        if (focus && this.state.selection) this.focus();
      },
      false,
      // A blur commit must leave the control receiving the click enabled.
      focus ? false : "non-blocking",
    );
  }
  private async relayoutSelection(next: EditState) {
    this.layoutDirty = false;
    const { selectionView, ...layout } = await this.surface.layout(
      this.profile,
      docxSelectionRequest(next),
    );
    this.currentLayout = layout;
    return selectionView;
  }
  private async flushDeferredLayout(): Promise<void> {
    if (
      !this.layoutDirty ||
      this.blocked ||
      this.closed ||
      this.inputEvents.hasPendingText
    )
      return;
    await this.presentSelection(true, await this.relayoutSelection(this.state));
  }
  private async changed(
    state: EditState & { selectionView?: DocxSelectionView },
    relayout = false,
    reveal = true,
  ): Promise<void> {
    this.assertOpen();
    const revision = this.state.revision;
    const { selectionView, ...next } = state;
    this.state = next;
    const needsLayout =
      relayout || this.layoutDirty || state.revision !== revision;
    if (needsLayout && !relayout && this.inputEvents.hasPendingText) {
      this.layoutDirty = true;
      this.publish();
      return;
    }
    const view = needsLayout
      ? await this.relayoutSelection(next)
      : selectionView;
    this.assertOpen();
    await this.presentSelection(reveal, view);
  }
  paste(text: string): Promise<void> {
    if (this.client.readOnly) return Promise.reject(viewOnlyError());
    this.inputEvents.endGroup();
    if (text.length > this.state.commandLimit) {
      const error = new Error("Paste exceeds command budget");
      this.stop(error);
      return Promise.reject(error);
    }
    const normalized = text.replace(/\r\n?/g, "\n");
    return this.enqueue(async () => {
      if (normalized.length === 0) return;
      await this.changed(
        await this.client.execute({
          operation: "replaceRange",
          revision: this.state.revision,
          selection: this.selection(),
          text: normalized,
        }),
      );
    });
  }
  private async presentSelection(
    reveal = true,
    existing?: DocxSelectionView,
  ): Promise<void> {
    this.assertOpen();
    const view = await loadDocxSelectionView(
      this.client,
      this.state,
      this.currentLayout,
      existing,
      () => this.assertOpen(),
      () => this.currentLayout,
    );
    if (view?.formatting)
      this.state = { ...this.state, formatting: view.formatting };
    const caret = view?.caret,
      geometry = view?.geometry;
    if (caret && reveal) this.page = caret.page;
    const description = docxSelectionDescription(
      this.state,
      this.page,
      !!this.blocked,
      view,
    );
    this.assertOpen();
    this.selectionDescription = description;
    this.input.setAttribute("aria-description", description);
    this.paint();
    this.surface.drawSelection(this.page, this.cssScale, geometry, caret);
    await this.pointerSelection.refresh(geometry);
    const visibleCaret = caret?.page === this.page ? caret : undefined;
    positionDocumentInput(this.input, this.cssScale, visibleCaret);
    if (visibleCaret && reveal) revealInput(this.input, this.viewport);
  }
  private fittedZoom(): number {
    const { regions } = this.currentLayout;
    const page = regions[Math.min(this.page, regions.length - 1)]!;
    return fitDocumentWidth(this.root, this.viewport, page.width);
  }
  private paint(): void {
    this.shownRevision = undefined;
    const layout = this.currentLayout;
    this.page = Math.min(this.page, layout.regions.length - 1);
    const zoom = this.manualZoom ?? this.fittedZoom();
    this.cssScale = this.surface.draw(layout, this.page, zoom);
    this.surface.setComments(layout.comments, this.page, this.cssScale);
    this.input.readOnly = this.inputReadOnly;
    this.text.textContent = docxPageText(this.currentLayout, this.page);
    this.publish();
  }
  private publish(): void {
    publishDocumentState(this.observable, {
      state: this.state,
      layout: this.currentLayout,
      page: this.page,
      cssScale: this.cssScale,
      autoZoom: this.manualZoom === undefined,
      selection: this.selectionDescription,
      composition: this.inputEvents?.active ?? false,
      dragging: this.pointerSelection?.active ?? false,
      busy: this.queue.pending,
      blocking: this.queue.blocking,
      paused: this.paused,
      stopped: !!this.blocked || this.resuming,
      closed: this.closed,
      error: this.blocked?.message ?? this.outputError,
    });
  }
  private async showPage(
    index: number,
    edge?: "top" | "bottom",
  ): Promise<void> {
    const lastPage = this.currentLayout.regions.length - 1;
    this.page = Math.max(0, Math.min(lastPage, index));
    this.paint();
    if (edge === "top") this.viewport.scrollTop = 0;
    else if (edge === "bottom")
      this.viewport.scrollTop = Math.max(
        0,
        this.viewport.scrollHeight - this.viewport.clientHeight,
      );
    this.surface.clearOverlay(this.cssScale);
    positionDocumentInput(this.input, this.cssScale);
    await this.pointerSelection.refresh(undefined);
  }
  readonly setZoom = (zoom: number) => this.changeZoom(zoom);
  readonly fitToView = () => this.changeZoom(fitZoom);
  private changeZoom(zoom: number | typeof fitZoom, minimum = 0.25) {
    return this.enqueue(
      async () => {
        const valid = typeof zoom === "number" && zoom >= minimum && zoom <= 4;
        if (zoom !== fitZoom && !valid) throw new Error("Invalid zoom");
        const previousZoom = this.manualZoom;
        this.manualZoom = zoom === fitZoom ? undefined : zoom;
        try {
          await this.presentSelection(false);
        } catch (error) {
          this.manualZoom = previousZoom;
          throw error;
        }
      },
      false,
      "non-blocking",
    );
  }
  async downloadPdf(filename = "document.pdf", outputBytes?: number) {
    this.downloadOutput(await this.exportPdf(outputBytes), filename);
  }
  async downloadDocx(filename = "document.docx") {
    this.downloadOutput(await this.saveDocx(), filename);
  }
  /** A barrier: later input cannot change the returned revision or bytes. */
  async saveDocx(): Promise<EditorOutput> {
    return (await this.outputs("docx"))[0]!;
  }
  async exportPdf(outputBytes?: number): Promise<EditorOutput> {
    return (await this.outputs("pdf", outputBytes))[0]!;
  }
  async exportHtml(outputBytes?: number): Promise<EditorOutput> {
    return (await this.outputs("html", outputBytes))[0]!;
  }
  async exportMarkdown(outputBytes?: number): Promise<EditorOutput> {
    return (await this.outputs("markdown", outputBytes))[0]!;
  }
  /** Exports the current page at pixels per point, independent of preview zoom and DPR. */
  async exportPng(scale = 1, outputBytes?: number): Promise<EditorOutput> {
    return (await this.outputs("png", outputBytes, scale))[0]!;
  }
  /** Exports all pages in order at one revision, with a shared byte budget. */
  exportPageImages(scale = 1, outputBytes?: number) {
    return this.outputs("images", outputBytes, scale);
  }
  private outputs(
    format: "docx" | "pdf" | "png" | "images" | "html" | "markdown",
    outputBytes = this.inputLimits.exportBytes,
    scale = 1,
  ): Promise<readonly EditorOutput[]> {
    this.inputEvents.endGroup();
    return this.enqueue(
      async () => {
        const outputs = await docxOutputs(
          this.client,
          this.state.revision,
          this.currentLayout,
          this.surface,
          this.page,
          format,
          outputBytes,
          scale,
          this.observable,
          () => this.assertOpen(),
        );
        this.publish();
        return outputs;
      },
      false,
      false,
      format,
    );
  }
  private async showRevisionGeometry(
    id: string,
    geometry: DocxSelectionGeometry,
  ) {
    await this.showPage(geometry.rects[0]!.page);
    this.surface.drawRevision(
      geometry,
      this.page,
      this.cssScale,
      this.viewport,
    );
    this.shownRevision = id;
  }
  private downloadOutput(output: EditorOutput, filename: string): void {
    this.assertOpen();
    downloadDocxOutput(output, filename, this.observable, !this.blocked);
  }
  /** Stop input; await accepted work and cancellation before closing the caller's client. */
  dispose(): Promise<void> {
    if (this.cleanup) return this.cleanup;
    this.closed = true;
    this.layoutDirty = false;
    this.inputEvents.clearPendingText();
    this.queue.invalidate();
    this.listeners.abort();
    this.selectionDescription = "";
    this.input.removeAttribute("aria-description");
    this.observable.close();
    this.container.remove();
    this.cleanup = this.queue
      .whenIdle()
      .then(async () => {
        await this.inputEvents.cancel();
        await cancelDocxDrawingGesture(this.client);
      })
      .finally(() => this.surface.dispose());
    return this.cleanup;
  }
}

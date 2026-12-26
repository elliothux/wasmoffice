import { DocumentError } from "@wasmoffice/wasm/abi/session";
import {
  assertDocumentEnqueueable,
  createDocumentState,
  createDocumentSubsystems,
  loadDocxSelectionView,
  openDocumentSurface,
  publishDocumentState,
  type DocumentSubsystemHost,
} from "./document-host.js";
import { bindDocumentViewport, scrollDocxPageEdge } from "./document-wheel.js";
import { viewOnlyError } from "@wasmoffice/web-core/view-mode";
import { createDocxOutputs } from "./document-output.js";
export type * from "./document-types.js";
import {
  createDocumentElements,
  fitDocumentWidth,
} from "./document-elements.js";
import type { FoundationClient } from "./foundation.js";
import type { PageCanvas } from "./page-canvas.js";
import {
  recoverDocxState,
  isRecoverableDocxCommandError,
  cancelDocxDrawingGesture,
} from "./document-recovery.js";
import { DocumentPointer } from "./document-pointer.js";
import { TextInput } from "./text-input.js";
import {
  createDocxClipboardInput,
  pasteDocxSelection,
} from "./clipboard-input.js";
import type {
  EditorState,
  EditorOutput,
  EditorSnapshot,
} from "@wasmoffice/web-core/editor-state";
import type { PageLayout } from "../core/preview.js";
import {
  frameScene,
  needsEditorRecovery,
  ViewFailure,
} from "@wasmoffice/web-core/frame";
import { docxSelectionRequest } from "../core/docx-frame.js";
import type { DocxSelectionView } from "../core/docx-hit.js";
import {
  docxSelectionDescription,
  selectFirstDocxPosition,
  docxInputReadOnly,
  requireDocxSelection,
} from "./document-selection.js";
import type { EditState } from "../core/foundation.js";
import { CommandQueue } from "@wasmoffice/web-core/command-queue";
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import {
  RevealOverlay,
  defaultRevealHostPolicy,
  resolveRevealHostPolicy,
  sameRevealHostPolicy,
  type RevealHostPolicy,
  type RevealOptions,
} from "@wasmoffice/web-core/reveal";
import { DocxRevealController } from "./document-reveal.js";
import {
  createDocxProofingCitation,
  type DocxHostProviders,
} from "./proofing-citation.js";
export type {
  DocxHostProviders,
  DocxPendingStaticCitation,
  DocxProofingRunOptions,
  DocxProofingState,
  DocxProviderCitationResult,
  DocxProviderCitationsState,
} from "./proofing-citation.js";
const fitZoom = Symbol("fit zoom");
type Subsystems = ReturnType<typeof createDocumentSubsystems>;
type ProofingCitationSubsystems = ReturnType<typeof createDocxProofingCitation>;
export class DocumentEditor {
  readonly review: Subsystems["review"];
  readonly sources: Subsystems["sources"];
  readonly pages: Subsystems["pages"];
  readonly objects: Subsystems["objects"];
  readonly clipboard: Subsystems["clipboard"];
  readonly tables: Subsystems["tables"];
  readonly search: Subsystems["search"];
  readonly formatting: Subsystems["formatting"];
  readonly proofing: ProofingCitationSubsystems["proofing"];
  readonly citations: ProofingCitationSubsystems["citations"];
  private readonly proofingCitation: ProofingCitationSubsystems;
  private lastSelectionKey = "";
  private readonly container: HTMLDivElement;
  private readonly viewport: HTMLDivElement;
  private readonly input: HTMLTextAreaElement;
  private readonly semantics: ReturnType<
    typeof createDocumentElements
  >["semantics"];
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
  private readOnlyLocked = false;
  private resuming = false;
  private layoutDirty = false;
  private page = 0;
  private manualZoom: number | undefined;
  private shownRevision: string | undefined;
  private cssScale = 96 / 72;
  private readonly inputEvents: TextInput;
  private cleanup: Promise<void> | undefined;
  private readonly pointerSelection: DocumentPointer;
  private readonly selectionViews = new WeakMap<EditState, DocxSelectionView>();
  private contentVersion: string | undefined;
  private initialRevision = 0;
  private recoveredFromJournal = false;
  private revealPolicy: RevealHostPolicy = defaultRevealHostPolicy;
  private revealOverlay: RevealOverlay | undefined;
  private revealGeneration = 0;
  private revealController: DocxRevealController | undefined;
  private readonly output = createDocxOutputs(
    () => this.client,
    () => this.surface,
    () => this.observable,
    () => this.assertOpen(),
    () => this.inputEvents.endGroup(),
    () => ({
      revision: this.state.revision,
      layout: this.currentLayout,
      page: this.page,
    }),
    (operation, format) => this.enqueue(operation, false, false, format),
    () => !this.blocked,
  );
  readonly saveDocx = this.output.saveDocx;
  readonly exportPdf = this.output.exportPdf;
  readonly exportHtml = this.output.exportHtml;
  readonly exportMarkdown = this.output.exportMarkdown;
  readonly exportPng = this.output.exportPng;
  readonly exportPageImages = this.output.exportPageImages;
  readonly downloadPdf = this.output.downloadPdf;
  readonly downloadDocx = this.output.downloadDocx;
  private selectionDescription = "Focus document text input to start editing";
  readonly inputLimits: ReturnType<FoundationClient["inputLimits"]>;
  private readonly clipboardInput = createDocxClipboardInput(
    () => this.client,
    {
      state: () => this.state,
      assertOpen: () => this.assertOpen(),
      endGroup: () => this.inputEvents.endGroup(),
      run: (action) => this.enqueue(action),
      changed: (state) => this.changed(state),
      report: (error) => this.report(error),
      stop: (error) => this.stop(error, true),
    },
  );
  readonly copy = this.clipboardInput.copy;
  readonly paste = this.clipboardInput.paste;
  private constructor(
    private readonly root: HTMLElement,
    private readonly client: FoundationClient,
    private readonly profile: Record<string, string>,
    private readonly surface: PageCanvas,
    private currentLayout: PageLayout,
    private state: EditState,
  ) {
    this.initialRevision = state.revision;
    this.inputLimits = client.inputLimits();
    client.configurePresentation(() => ({
      profile: this.profile,
      knownImages: surface.knownImagesForScale(
        this.cssScale * window.devicePixelRatio,
      ),
      imageScale: this.cssScale * window.devicePixelRatio,
      viewPage: this.page,
    }));
    const host: DocumentSubsystemHost = {
      state: () => this.state,
      selection: () => this.selection(),
      endGroup: () => this.inputEvents.endGroup(),
      read: <T>(operation: () => Promise<T>) =>
        this.enqueue(operation, false, "non-blocking"),
      write: <T>(operation: () => Promise<T>) => this.enqueue(operation),
      edit: (operation, focus) => this.format(operation, focus),
      changed: (state) => this.changed(state),
      snapshot: () => this.getSnapshot(),
      layout: () => this.currentLayout,
      shownRevision: () => this.shownRevision,
      showRevisionGeometry: async (id, geometry) => {
        await this.showPage(geometry.rects[0]!.page);
        this.surface.drawRevision(
          geometry,
          this.page,
          this.cssScale,
          this.viewport,
        );
        this.shownRevision = id;
      },
      paste: (text) => this.paste(text),
      subscribe: (listener) => this.subscribe(listener),
      setZoom: (zoom) => this.setZoom(zoom),
      restoreFocus: () => this.focus(),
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
      semantics: this.semantics,
    } = elements);
    this.input.addEventListener("focus", this.semantics.flush, {
      signal: this.listeners.signal,
    });
    this.setLocale = (locale) => {
      elements.setLocale(locale);
      this.pointerSelection.setLocale(locale);
    };
    this.observable = createDocumentState(
      state,
      currentLayout,
      this.selectionDescription,
    );
    this.proofingCitation = createDocxProofingCitation(client, profile, {
      snapshot: () => this.getSnapshot(),
      read: host.read,
      write: host.write,
      edit: host.edit,
      changed: host.changed,
      undo: () => this.undo(),
    });
    this.proofing = this.proofingCitation.proofing;
    this.citations = this.proofingCitation.citations;
    bindDocumentViewport(
      root,
      this.viewport,
      this.input,
      this.listeners.signal,
      {
        getSnapshot: this.getSnapshot,
        getMinimumZoom: () => {
          const { regions } = this.currentLayout;
          const page = regions[Math.min(this.page, regions.length - 1)]!;
          return fitDocumentWidth(root, this.viewport, page.width);
        },
        setZoom: (zoom) => this.changeZoom(zoom, Number.MIN_VALUE),
        stop: (error) => this.report(error),
        finishPointer: (cancelled) => this.pointerSelection.finish(cancelled),
        onResize: () => {
          if (this.available && !this.pointerSelection.active)
            void this.enqueue(
              () =>
                this.presentSelection(
                  false,
                  this.selectionViews.get(this.state),
                ),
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
      this.input,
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
        documentId: () => this.contentVersion ?? "docx",
        fetchPageGeometryIndex: (binding) =>
          this.client.execute({
            operation: "docxPageGeometryIndex",
            revision: binding.revision,
            layoutId: binding.layoutId,
            page: binding.page,
          }),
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
          return this.paint();
        },
        settle: () => this.enqueue(() => this.presentSelection(), true),
        changed: () => this.publish(),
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
        report: (error) => this.report(error),
        stop: (error) => this.stop(error, true),
      },
    );
    root.append(this.container);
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
      else await editor.paint();
      signal?.throwIfAborted();
      return editor;
    } catch (error) {
      await editor.dispose().catch(() => {});
      throw error;
    }
  }
  get layout(): PageLayout {
    return this.currentLayout;
  }
  get pictureSelected(): boolean {
    return this.pointerSelection.pictureSelected;
  }
  get geometryIndexCache() {
    return this.pointerSelection.geometryIndexCache;
  }
  ensurePageGeometryIndex(page?: number) {
    return this.pointerSelection.ensurePageGeometryIndex(page);
  }
  readonly getSnapshot = (): EditorSnapshot<EditState> =>
    this.observable.getSnapshot();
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
  focus(): void {
    this.assertOpen();
    this.input.focus({ preventScroll: true });
  }
  lockReadOnly(): void {
    this.readOnlyLocked = true;
    this.setReadOnly(true);
  }
  setReadOnly(readOnly: boolean): void {
    if (this.readOnlyLocked && !readOnly) throw viewOnlyError();
    if (readOnly === this.client.readOnly) return;
    this.client.readOnly = readOnly;
    void this.paint().catch((error: unknown) => this.viewFailed(error));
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
  undo(verify?: () => void): Promise<void> {
    return this.history(false, verify);
  }
  redo(verify?: () => void): Promise<void> {
    return this.history(true, verify);
  }
  goToPage(index: number, edge?: "top" | "bottom"): Promise<void> {
    return this.enqueue(
      () => this.showPage(index, edge),
      false,
      "non-blocking",
      false,
      true,
    );
  }
  setContentVersion(version: string | undefined): void {
    this.contentVersion = version;
    this.proofingCitation.setContentVersion(version);
  }
  configureProviders(providers: DocxHostProviders | undefined): void {
    this.proofingCitation.configure(providers);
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
    this.revealController ??= new DocxRevealController({
      client: this.client,
      surface: this.surface,
      container: this.container,
      viewport: this.viewport,
      signal: this.listeners.signal,
      assertOpen: () => this.assertOpen(),
      snapshot: this.getSnapshot,
      state: () => this.state,
      layout: () => this.currentLayout,
      layoutDirty: () => this.layoutDirty,
      page: () => this.page,
      cssScale: () => this.cssScale,
      contentVersion: () => this.contentVersion,
      initialRevision: () => this.initialRevision,
      recoveredFromJournal: () => this.recoveredFromJournal,
      revealPolicy: () => this.revealPolicy,
      generation: () => this.revealGeneration,
      nextGeneration: () => ++this.revealGeneration,
      overlay: () => {
        this.assertOpen();
        if (!this.container.style.position)
          this.container.style.position = "relative";
        return (this.revealOverlay ??= new RevealOverlay(this.container));
      },
      read: (op) => this.enqueue(op, false, "non-blocking", false, true),
      showPage: (page) => this.showPage(page),
    });
    return this.revealController.reveal(location, options);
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
  private report(error: unknown): void {
    this.outputError = error instanceof Error ? error.message : String(error);
    this.publish();
  }
  private viewFailed(error: unknown): ViewFailure {
    const failure =
      error instanceof ViewFailure ? error : new ViewFailure(error);
    if (!this.closed) {
      this.surface.showUnavailable();
      this.observable.viewResult(failure);
      this.publish();
    }
    return failure;
  }
  private enqueue<T>(
    operation: () => Promise<T>,
    pointer = false,
    composition: boolean | "non-blocking" | "resize" = false,
    output: false | EditorOutput["format"] | "images" = false,
    navigation = false,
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
        navigation,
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
          if (isRecoverableDocxCommandError(error)) {
            this.observable.update({ error: error.message });
            await this.flushDeferredLayout();
          } else if (
            (!output ||
              (error instanceof DocumentError &&
                error.code === "revision-conflict")) &&
            !(error instanceof ViewFailure) &&
            (composition === true ||
              needsEditorRecovery(error) ||
              (pointer &&
                error instanceof DocumentError &&
                error.code === "protected-content")) &&
            generation === this.queue.generation
          )
            this.stop(
              error instanceof Error ? error : new Error(String(error)),
              true,
            );
          else if (!(error instanceof ViewFailure)) this.report(error);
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
  private history(redo: boolean, verify?: () => void): Promise<void> {
    if (this.client.readOnly) return Promise.reject(viewOnlyError());
    this.inputEvents.endGroup();
    if (this.blocked)
      return this.observable.recover(() =>
        this.recover(redo ? "redo" : "undo", verify),
      );
    return this.enqueue(async () => {
      verify?.();
      return this.changed(
        await this.client.execute({
          operation: redo ? "redoDocx" : "undoDocx",
          revision: this.state.revision,
        }),
      );
    });
  }
  async whenIdle(): Promise<void> {
    this.pointerSelection.flush();
    await this.queue.whenIdle();
    this.assertOpen();
    if (this.blocked) throw this.blocked;
  }
  /** Cancels old intents and reloads core state after an input error or external conflict. */
  async resume(): Promise<void> {
    return this.observable.recover(() => this.recover());
  }
  private async recover(
    history?: "undo" | "redo",
    verify?: () => void,
  ): Promise<void> {
    this.assertOpen();
    if (this.resuming) throw new Error("Recovery is already in progress");
    this.resuming = true;
    this.publish();
    return this.queue.barrier(async () => {
      try {
        this.assertOpen();
        await this.inputEvents.cancel();
        this.assertOpen();
        if (history) verify?.();
        this.state = await recoverDocxState(
          this.client,
          this.state.revision,
          history,
          () => this.assertOpen(),
          verify,
        );
        this.blocked = undefined;
        this.layoutDirty = true;
        try {
          await this.presentSelection(
            true,
            await this.relayoutSelection(this.state),
          );
        } catch (error) {
          this.assertOpen();
          this.viewFailed(error);
        }
      } catch (error) {
        if (needsEditorRecovery(error))
          this.stop(
            error instanceof Error ? error : new Error(String(error)),
            true,
          );
        else this.report(error);
        throw error;
      } finally {
        this.resuming = false;
        this.input.readOnly = this.inputReadOnly;
        this.publish();
      }
    });
  }
  private selection = () => requireDocxSelection(this.state);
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
    const { selectionView, ...layout } = await this.surface.layout(
      this.profile,
      docxSelectionRequest(next),
      this.page,
    );
    this.currentLayout = layout;
    this.layoutDirty = false;
    this.pointerSelection.syncGeometryIndex(layout, this.page);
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
    try {
      const frame = this.client.takePresentation(state);
      if (frame) {
        const layout = this.surface.applyPresentation(frameScene(frame));
        this.currentLayout = layout;
        this.layoutDirty = false;
        this.pointerSelection.syncGeometryIndex(layout, this.page);
        await this.presentSelection(reveal, layout.selectionView);
        return;
      }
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
    } catch (error) {
      this.layoutDirty = true;
      this.viewFailed(error);
    }
  }
  private async presentSelection(
    reveal = true,
    existing?: DocxSelectionView,
  ): Promise<void> {
    try {
      this.assertOpen();
      if (this.layoutDirty) existing = await this.relayoutSelection(this.state);
      const view = await loadDocxSelectionView(
        this.client,
        this.state,
        this.currentLayout,
        existing,
        () => this.assertOpen(),
        () => this.currentLayout,
      );
      if (view) {
        if (view.formatting && view.formatting !== this.state.formatting)
          this.state = { ...this.state, formatting: view.formatting };
        this.selectionViews.set(this.state, view);
      }
      if (view?.caret && reveal) this.page = view.caret.page;
      this.selectionDescription = docxSelectionDescription(
        this.state,
        this.page,
        !!this.blocked,
        view,
      );
      this.input.setAttribute("aria-description", this.selectionDescription);
      await this.paint();
      await this.pointerSelection.drawSelection(view, reveal);
    } catch (error) {
      throw this.viewFailed(error);
    }
  }
  private async paint(): Promise<void> {
    const current = this.currentLayout;
    this.page = Math.min(this.page, current.regions.length - 1);
    const { width } = current.regions[this.page]!;
    const zoom =
      this.manualZoom ?? fitDocumentWidth(this.root, this.viewport, width);
    const layout = await this.surface.preparePage(current, this.page, zoom);
    this.assertOpen();
    this.currentLayout = layout;
    this.pointerSelection.syncGeometryIndex(layout, this.page);
    this.cssScale = await this.surface.drawRetained(
      this.client,
      layout,
      this.page,
      zoom,
    );
    this.shownRevision = undefined;
    this.surface.setComments(layout.comments, this.page, this.cssScale);
    this.input.readOnly = this.inputReadOnly;
    this.semantics.schedule(layout.semantics[this.page]);
    this.observable.viewResult();
    this.publish();
    this.revealController?.sync();
  }
  private publish(): void {
    const sel = this.state.selection;
    const selectionKey = sel
      ? `${sel.anchor.paragraph}:${sel.anchor.offset}-${sel.focus.paragraph}:${sel.focus.offset}`
      : "";
    if (selectionKey !== this.lastSelectionKey) {
      this.lastSelectionKey = selectionKey;
      this.proofingCitation?.onSelectionChanged();
    }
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
      recoveryNeeded: !!this.blocked,
      closed: this.closed,
      error: this.blocked?.message ?? this.outputError,
    });
  }
  private async showPage(index: number, edge?: "top" | "bottom") {
    const prevPage = this.page;
    this.page = Math.max(0, index);
    try {
      if (this.layoutDirty && !this.blocked)
        await this.relayoutSelection(this.state);
      await this.paint();
      scrollDocxPageEdge(this.viewport, edge);
      await this.pointerSelection.drawSelection();
    } catch (error) {
      this.page = prevPage;
      throw this.viewFailed(error);
    }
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
      false,
      true,
    );
  }
  /** Stop input; await accepted work and cancellation before closing the caller's client. */
  dispose(): Promise<void> {
    if (this.cleanup) return this.cleanup;
    this.closed = true;
    this.revealGeneration++;
    this.layoutDirty = false;
    this.inputEvents.clearPendingText();
    this.queue.invalidate();
    this.listeners.abort();
    this.semantics.dispose();
    this.proofingCitation.dispose();
    this.revealController?.dispose();
    this.revealOverlay?.dispose();
    this.pointerSelection.invalidateGeometryIndex();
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

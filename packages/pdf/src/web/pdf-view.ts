import { observeViewportSize } from "@wasmoffice/web-core/viewport-zoom";
import { CommandQueue } from "@wasmoffice/web-core/command-queue";
import {
  needsEditorRecovery,
  type FramePresentation,
} from "@wasmoffice/web-core/frame";
import type { PdfFramePresentation } from "../core/pdf-frame.js";
import { paintPdfView, type PdfViewPaintHost } from "./pdf-view-paint.js";
import { PdfBitmapCache } from "./pdf-bitmap-cache.js";
import { PdfSearchRunner } from "./pdf-search-runner.js";
import type {
  PdfLayout,
  PdfQuery,
  PdfSelection,
  PdfRangeSelection,
} from "../core/pdf.js";
import type { PdfClient } from "./pdf.js";
import {
  bindPdfViewInput,
  createPdfViewElements,
  fitPdfWidth,
  pdfAvailableWidth,
  isPdfAnnotationHit,
  protectedPdfInput,
} from "./pdf-view-elements.js";
import { PdfCanvas } from "./pdf-canvas.js";
import { PdfReading, readingPoint, type ReadingPage } from "./pdf-reading.js";
import { readPdfNavigation, readPdfSelection } from "./pdf-keyboard.js";
import {
  type EditorOutput,
  type EditorSnapshot,
} from "@wasmoffice/web-core/editor-state";
import {
  buildPdfSnapshotUpdate,
  createPdfEditorState,
  idlePdfInput,
  layoutState,
  type PdfMatch,
  type PdfEditorData,
  type PdfViewHooks,
} from "./pdf-viewer-state.js";
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import {
  defaultRevealHostPolicy,
  resolveRevealHostPolicy,
  sameRevealHostPolicy,
  type RevealHostPolicy,
  type RevealOptions,
  type RevealOverlay,
} from "@wasmoffice/web-core/reveal";
import { acquireRevealOverlay, PdfRevealController } from "./pdf-reveal.js";
const fitZoom = Symbol("fit zoom");
export class PdfView {
  private singleSurface = new PdfCanvas();
  surface = this.singleSurface;
  private reading: PdfReading | undefined;
  private readingMode: "single" | "continuous" | "double" = "single";
  private rangeSelection: PdfRangeSelection | undefined;
  private anchorPage = "";
  state: PdfQuery;
  layout: PdfLayout | undefined;
  readonly profile: Record<string, string>;
  closing = false;
  closed = false;
  recoveryNeeded = false;
  scale = 1;
  paused = false;
  readonly observable: ReturnType<typeof createPdfEditorState>;
  errorMessage = "";
  pageDiagnostics: readonly string[] = [];
  private cleanup: Promise<void> | undefined;
  private zoom = 1;
  private autoZoom = true;
  private readonly elements = createPdfViewElements(this.surface);
  readonly setLocale = this.elements.setLocale;
  readonly element = this.elements.element;
  readonly viewport = this.elements.viewport;
  private readonly semantics = this.elements.semantics;
  private readonly events = new AbortController();
  private readonly queue = new CommandQueue(
    128,
    () => new Error("PDF input queue exceeds budget"),
  );
  private readonly searchRunner = new PdfSearchRunner();
  private readonly singleBitmapCache = new PdfBitmapCache();
  private selection = { anchor: 0, focus: 0 };
  private gesture = 0;
  private anchor = 0;
  private dragging = false;
  private moving = false;
  private latestPoint:
    (ReturnType<typeof readingPoint> & { clickRevision?: number }) | undefined;
  private contentVersion: string | undefined;
  private readonly initialRevision: number;
  private recoveredFromJournal = false;
  private revealPolicy: RevealHostPolicy = defaultRevealHostPolicy;
  private revealOverlay: RevealOverlay | undefined;
  private revealController: PdfRevealController | undefined;
  private revealGeneration = 0;
  constructor(
    readonly client: PdfClient,
    state: PdfQuery,
    private readonly root: HTMLElement,
    profile: Record<string, string>,
    private readonly hooks: PdfViewHooks = {},
  ) {
    this.state = state;
    this.initialRevision = state.revision;
    this.profile = profile;
    this.observable = createPdfEditorState(state);
    this.paintHost = {
      client: this.client,
      profile: this.profile,
      singleBitmapCache: this.singleBitmapCache,
      semantics: this.semantics,
      reading: () => this.reading,
      surface: () => this.surface,
      isStopped: () => this.closing || this.closed,
      autoZoom: () => this.autoZoom,
      state: () => this.state,
      setState: (value) => {
        this.state = value;
      },
      layout: () => this.layout,
      setLayout: (value) => {
        this.layout = value;
      },
      scale: () => this.scale,
      setScale: (value) => {
        this.scale = value;
      },
      zoom: () => this.zoom,
      setZoom: (value) => {
        this.zoom = value;
      },
      selection: () => this.selection,
      hasRangeSelection: () => Boolean(this.rangeSelection),
      fittedZoom: () => this.fittedZoom(),
      clearInteraction: () => {
        this.rangeSelection = undefined;
        this.gesture++;
        this.dragging = false;
        this.latestPoint = undefined;
        this.selection = { anchor: 0, focus: 0 };
      },
      useReadingPage: (p) => this.useReadingPage(p),
      paintReadingPage: (p, selected) => this.paintReadingPage(p, selected),
      restoreReadingSelection: async (hadRange, prevSel) => {
        if (hadRange && this.rangeSelection)
          this.reading?.selection(this.rangeSelection.pages);
        else if (prevSel.anchor !== prevSel.focus)
          await this.updateSelection(prevSel.anchor, prevSel.focus).catch(
            () => {},
          );
      },
      updateSelection: (anchor, focus) => this.updateSelection(anchor, focus),
      onCommittedView: (diagnostics) => {
        this.pageDiagnostics = diagnostics;
        this.errorMessage = "";
        this.observable.viewResult();
        this.stateChanged();
        this.revealController?.sync();
      },
      viewFailed: (p, error) => this.viewFailed(p, error),
    };
    root.append(this.element);
    observeViewportSize(root, this.events.signal, () => {
      if (this.layout && this.autoZoom && !this.paused && !this.closing)
        this.perform(() =>
          this.enqueue(() => this.resize(), false, "viewport"),
        );
    });
    this.bindInput();
  }
  readonly getSnapshot = (): EditorSnapshot<PdfEditorData> =>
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
    if (this.closed || this.closing)
      return Promise.reject(new Error("PDF viewer is closed"));
    this.revealController ??= new PdfRevealController({
      client: this.client,
      signal: this.events.signal,
      state: () => this.state,
      layout: () => this.layout,
      snapshot: this.getSnapshot,
      contentVersion: () => this.contentVersion,
      initialRevision: this.initialRevision,
      recoveredFromJournal: () => this.recoveredFromJournal,
      revealPolicy: () => this.revealPolicy,
      dirty: () =>
        Boolean(
          this.hooks.inputState?.().draft ||
          this.hooks.inputState?.().composition,
        ),
      scale: () => this.scale,
      viewport: this.viewport,
      element: this.element,
      canvas: () => this.surface.canvas,
      reading: () => this.reading,
      overlayFor: (c) => {
        if (this.closed || this.closing)
          throw new Error("PDF viewer is closed");
        return acquireRevealOverlay(this.revealOverlay, c, (next) => {
          this.revealOverlay = next;
        });
      },
      nextGeneration: () => ++this.revealGeneration,
      isCurrent: (g) =>
        !this.closed && !this.closing && g === this.revealGeneration,
      whenIdle: () => this.queue.whenIdle(),
      paintPage: (pageId, shouldRun) =>
        this.enqueue(async () => {
          if (!shouldRun()) return false;
          let committed = false;
          await this.paint(
            pageId,
            true,
            undefined,
            false,
            true,
            shouldRun,
            () => {
              committed = true;
            },
          );
          return committed;
        }),
    });
    return this.revealController.reveal(location, options);
  }
  focus(): void {
    if (this.closed || this.closing) throw new Error("Editor is disposed");
    this.viewport.focus({ preventScroll: true });
  }
  async setPaused(paused: boolean): Promise<void> {
    if (this.closed || this.closing) throw new Error("Editor is disposed");
    this.paused = paused;
    this.element.inert = paused;
    if (paused) this.cancelSearch();
    this.hooks.pauseChanged?.();
    this.publish();
    if (paused) await this.queue.whenIdle();
    else if (this.autoZoom && this.layout)
      await this.enqueue(() => this.resize());
  }
  inputState() {
    return { ...idlePdfInput };
  }
  get readingView(): PdfReading | undefined {
    return this.reading;
  }
  fieldPage(id: string) {
    if (this.reading) {
      const page = this.reading.get(id);
      if (page) return { canvas: page.surface.canvas, scale: page.scale };
    } else if (this.layout?.page === id) {
      return { canvas: this.surface.canvas, scale: this.scale };
    }
  }
  publish(): void {
    const sr = this.searchRunner;
    this.observable.update(
      buildPdfSnapshotUpdate({
        old: this.observable.getSnapshot().data,
        state: this.state,
        readingMode: this.readingMode,
        matches: sr.matches,
        searchQuery: sr.searchQuery,
        matchIndex: sr.matchIndex,
        searching: sr.searching,
        searchPage: sr.searchPage,
        input: this.hooks.inputState?.() ?? this.inputState(),
        zoom: this.zoom,
        autoZoom: this.autoZoom,
        hasRangeSelection: Boolean(this.rangeSelection),
        selection: this.selection,
        dragging: this.dragging,
        blocking: this.queue.blocking,
        paused: this.paused,
        recoveryNeeded: this.recoveryNeeded,
        closed: this.closed,
        errorMessage: this.errorMessage,
        diagnostics: this.pageDiagnostics,
      }),
    );
  }
  get snapshot(): Readonly<PdfQuery> {
    return this.state;
  }
  get displayedPage(): Readonly<PdfLayout> | undefined {
    return this.layout;
  }
  perform(action: () => Promise<unknown>): void {
    void action().catch(this.report);
  }
  readonly report = (error: unknown): void => {
    if (this.closed || this.closing) return;
    this.errorMessage = error instanceof Error ? error.message : String(error);
    this.publish();
  };
  enqueue<T>(
    action: () => Promise<T>,
    output = false,
    background: boolean | "viewport" = false,
  ): Promise<T> {
    if (this.closed || this.closing)
      return Promise.reject(new Error("PDF viewer is closed"));
    if (this.paused && !output)
      return Promise.reject(new Error("Editor input is paused"));
    return this.queue.enqueue(
      action,
      () => {
        this.publish();
        this.element.setAttribute("aria-busy", String(this.queue.blocking > 0));
      },
      (result) => {
        if (background !== true && result.status === "rejected") {
          const error: unknown = result.reason;
          this.errorMessage =
            error instanceof Error ? error.message : String(error);
        }
        this.publish();
        if (!this.closed)
          this.element.setAttribute(
            "aria-busy",
            String(this.queue.blocking > 0),
          );
      },
      background,
    );
  }
  checkDraft(): void {
    this.hooks.checkDraft?.();
  }
  checkClose(): void {
    if (this.hooks.checkClose) this.hooks.checkClose();
    else this.checkDraft();
  }
  stateChanged(): void {
    if (this.hooks.stateChanged) this.hooks.stateChanged();
    else this.publish();
  }
  async authoritative<T>(action: () => Promise<T>): Promise<T> {
    try {
      return await action();
    } catch (error) {
      if (needsEditorRecovery(error)) this.recoveryNeeded = true;
      throw error;
    }
  }
  retainSearch(): void {
    this.singleBitmapCache.clear();
    this.searchRunner.retain(this.state.pages, () => this.publish());
  }
  private useReadingPage({ layout, surface, scale }: ReadingPage): void {
    this.layout = layout;
    this.surface = surface;
    this.scale = scale;
    this.state = layoutState(this.state, layout);
  }
  private async paintReadingPage(
    page: ReadingPage,
    selected = false,
  ): Promise<void> {
    this.useReadingPage(page);
    if (selected) this.surface.selection([], this.scale);
    else await this.updateSelection(0, 0);
    this.semantics.textContent = page.layout.text;
    this.pageDiagnostics = [
      ...page.layout.diagnostics,
      ...(this.reading?.diagnostics ?? []),
    ];
    this.observable.viewResult();
    this.errorMessage = "";
    this.stateChanged();
    this.revealController?.sync();
  }
  activateFieldPage(id: string): void {
    if (id === this.state.page) return;
    this.perform(() =>
      this.enqueue(async () => {
        const page = this.reading?.get(id);
        if (page && page.layout.page !== this.state.page)
          await this.paintReadingPage(page);
      }),
    );
  }
  private readonly paintHost: PdfViewPaintHost;
  async paint(
    page = this.state.page,
    navigate = true,
    presentation?: FramePresentation<PdfFramePresentation>,
    initial = false,
    rethrow = false,
    shouldRun?: () => boolean,
    onCommit?: () => void,
  ): Promise<void> {
    return paintPdfView(
      this.paintHost,
      page,
      navigate,
      presentation,
      initial,
      rethrow,
      shouldRun,
      onCommit,
    );
  }
  private viewFailed(page: string, error: unknown): void {
    if (this.closed || this.closing) return;
    if (this.state.pages.some(({ id }) => id === page))
      this.state = { ...this.state, page };
    this.layout = undefined;
    if (this.reading) this.reading.showUnavailable(page);
    else this.surface.showUnavailable();
    this.semantics.textContent = "";
    this.observable.viewResult(error);
    this.stateChanged();
  }
  async refresh(initial = false): Promise<void> {
    this.checkDraft();
    return this.observable.recover(() =>
      this.enqueue(async () => {
        const state = await this.authoritative(() =>
          this.client.execute({ operation: "queryPdf" }),
        );
        if (state.revision !== this.state.revision) {
          this.singleBitmapCache.clear();
          this.searchRunner.reset(() => this.publish());
        }
        this.state = state;
        this.recoveryNeeded = false;
        await this.paint(this.state.page, true, undefined, initial);
      }),
    );
  }
  async goToPage(page: string): Promise<void> {
    this.checkDraft();
    return this.enqueue(() => this.paint(page));
  }
  async navigatePage(delta: number): Promise<void> {
    this.checkDraft();
    return this.enqueue(async () => {
      const { pages, page } = this.state;
      const index = pages.findIndex(({ id }) => id === page);
      const target = Math.max(0, Math.min(pages.length - 1, index + delta));
      const next = pages[target];
      if (next) await this.paint(next.id);
    });
  }
  readonly setZoom = (zoom: number) => this.changeZoom(zoom);
  readonly fitToView = () => this.changeZoom(fitZoom);
  private async changeZoom(value: number | typeof fitZoom, minimum = 0.25) {
    const valid = typeof value === "number" && value >= minimum && value <= 4;
    if (value !== fitZoom && !valid) throw new Error("Invalid PDF zoom");
    return this.enqueue(async () => {
      const zoom = value === fitZoom ? this.fittedZoom() : value;
      await this.applyZoom(zoom, value === fitZoom);
    });
  }
  private fittedZoom = () => fitPdfWidth(this, this.root, this.readingMode);
  private async resize(): Promise<void> {
    if (!this.autoZoom || !this.layout || this.paused) return;
    const zoom = this.fittedZoom();
    if (zoom !== this.zoom) await this.applyZoom(zoom);
  }
  private async applyZoom(zoom: number, autoZoom = this.autoZoom) {
    const layout = this.layout;
    if (!layout) {
      this.zoom = zoom;
      this.autoZoom = autoZoom;
      return this.paint();
    }
    const draw = async (factor: number) => {
      if (this.reading) {
        this.useReadingPage(await this.reading.zoomSpread(this.state, factor));
      } else {
        this.singleBitmapCache.clear();
        if (layout.images.length > 0)
          await this.surface.prepare(this.client, layout, factor);
        this.scale = await this.surface.drawRetained(
          this.client,
          layout,
          0,
          factor,
        );
      }
      await this.updateSelection();
    };
    try {
      await draw(zoom);
    } catch (error) {
      try {
        await draw(this.zoom);
        this.report(error);
      } catch {
        this.viewFailed(this.state.page, error);
      }
      return;
    }
    this.zoom = zoom;
    this.autoZoom = autoZoom;
    this.observable.viewResult();
    this.errorMessage = "";
    this.publish();
    this.revealController?.sync();
  }
  async updateSelection(
    anchor?: number,
    focus?: number,
  ): Promise<PdfSelection> {
    this.rangeSelection = undefined;
    const layout = this.layout;
    if (!layout) throw new Error("PDF page is not displayed");
    const selection = await this.client.execute({
      operation: "selectPdf",
      layoutId: layout.id,
      anchor: anchor ?? this.selection.anchor,
      focus: focus ?? this.selection.focus,
    });
    if (!this.closed && !this.closing && this.layout?.id === layout.id) {
      this.selection = { anchor: selection.anchor, focus: selection.focus };
      this.surface.selection(selection.quads, this.scale);
    }
    return selection;
  }
  async selectText(anchor: number, focus: number): Promise<PdfSelection> {
    return this.enqueue(() => this.updateSelection(anchor, focus));
  }
  async selectedText(): Promise<string> {
    return this.enqueue(() => readPdfSelection(this, !!this.rangeSelection));
  }
  async extractText(page = this.state.page) {
    return this.enqueue(() =>
      this.client.execute({
        operation: "extractPdfText",
        revision: this.state.revision,
        page,
        profile: this.profile,
      }),
    );
  }
  navigation = (page?: string) => readPdfNavigation(this, page);
  async setReadingMode(
    mode: "single" | "continuous" | "double",
  ): Promise<void> {
    this.checkDraft();
    if (!["single", "continuous", "double"].includes(mode))
      throw new Error("Unknown PDF reading mode");
    return this.enqueue(async () => {
      if (mode === this.readingMode) return;
      try {
        await this.mountReadingMode(mode);
        await this.paint();
      } catch (error) {
        this.viewFailed(this.state.page, error);
      }
    });
  }
  private async mountReadingMode(mode: "single" | "continuous" | "double") {
    this.singleBitmapCache.clear();
    await this.reading?.dispose();
    if (this.readingMode === "single") this.singleSurface.dispose();
    this.reading = undefined;
    this.readingMode = mode;
    if (mode === "single") {
      this.singleSurface = new PdfCanvas();
      this.surface = this.singleSurface;
      this.viewport.replaceChildren(this.surface.canvas, this.surface.overlay);
    } else {
      this.reading = new PdfReading(
        this.client,
        this.viewport,
        this.profile,
        mode,
        () => pdfAvailableWidth(this.root, this.viewport),
        (action) =>
          this.enqueue(
            async () => {
              const page = await action(
                !this.dragging &&
                  !this.rangeSelection &&
                  this.selection.anchor === this.selection.focus &&
                  !this.hooks.inputState?.().draft,
              );
              if (page && this.layout?.id !== page.layout.id)
                await this.paintReadingPage(page);
            },
            false,
            "viewport",
          ).catch((error: unknown) => this.viewFailed(this.state.page, error)),
      );
    }
  }
  async selectRange(
    anchorPage: string,
    anchor: number,
    focusPage: string,
    focus: number,
  ): Promise<PdfRangeSelection> {
    return this.enqueue(() =>
      this.rangeNow(anchorPage, anchor, focusPage, focus),
    );
  }
  private async rangeNow(
    anchorPage: string,
    anchor: number,
    focusPage: string,
    focus: number,
  ): Promise<PdfRangeSelection> {
    const result = await this.client.execute({
      operation: "selectPdfRange",
      revision: this.state.revision,
      anchorPage,
      anchor,
      focusPage,
      focus,
      profile: this.profile,
    });
    this.rangeSelection = result;
    this.reading?.selection(result.pages);
    this.publish();
    return result;
  }
  cancelSearch(): void {
    this.searchRunner.cancel(() => this.publish());
  }
  async search(
    query: string,
  ): Promise<{ complete: boolean; matches: PdfMatch[] }> {
    return this.searchRunner.run(
      {
        getState: () => this.state,
        isStopped: () => this.closing || this.closed,
        searchPage: (revision, page, text, signal) =>
          this.client.execute(
            {
              operation: "searchPdfPage",
              revision,
              page,
              query: text,
              profile: this.profile,
            },
            { lane: "background", signal },
          ),
        publish: () => this.publish(),
      },
      query,
    );
  }
  async nextMatch(delta = 1): Promise<void> {
    return this.navigateMatch(
      () =>
        (this.searchRunner.matchIndex +
          delta +
          this.searchRunner.matches.length) %
        this.searchRunner.matches.length,
      true,
    );
  }
  async showMatch(index: number): Promise<void> {
    return this.navigateMatch(() => index, false);
  }
  private async navigateMatch(
    index: () => number,
    focus: boolean,
  ): Promise<void> {
    this.checkDraft();
    const search = this.searchRunner.searchId;
    return this.enqueue(async () => {
      const target = index();
      const match = this.searchRunner.matches[target];
      if (search !== this.searchRunner.searchId || !match) return;
      this.searchRunner.matchIndex = target;
      if (match.page !== this.state.page) await this.paint(match.page);
      await this.updateSelection(match.start, match.end);
      if (focus) this.viewport.focus();
    });
  }
  private point(event: PointerEvent) {
    return readingPoint(
      this.reading,
      this.layout,
      this.surface,
      this.scale,
      this.gesture,
      event,
    );
  }
  private movePointer(): void {
    if (this.moving) return;
    this.moving = true;
    this.perform(() =>
      this.enqueue(async () => {
        while (this.latestPoint) {
          const point = this.latestPoint;
          this.latestPoint = undefined;
          const layout = this.layout;
          if (!layout || point.gesture !== this.gesture) continue;
          const hit = await this.client.execute({
            operation: "hitTestPdf",
            layoutId: point.layoutId ?? layout.id,
            x: point.x,
            y: point.y,
          });
          if (point.gesture !== this.gesture) continue;
          if (
            point.page &&
            (point.page !== this.anchorPage || this.rangeSelection)
          )
            await this.rangeNow(
              this.anchorPage,
              this.anchor,
              point.page,
              hit.offset,
            );
          else {
            await this.updateSelection(this.anchor, hit.offset);
            if (
              point.gesture === this.gesture &&
              hit.revision === point.clickRevision &&
              hit.layoutId === point.layoutId &&
              this.hooks.annotationClick &&
              !protectedPdfInput(this.hooks) &&
              isPdfAnnotationHit(this, hit)
            )
              await this.hooks.annotationClick(hit.annotation);
          }
        }
      }).finally(() => {
        this.moving = false;
      }),
    );
  }
  private bindInput(): void {
    let clickLayout: PdfLayout | undefined;
    bindPdfViewInput(
      this,
      {
        getSnapshot: this.getSnapshot,
        getMinimumZoom: this.fittedZoom,
        setZoom: (zoom) => this.changeZoom(zoom, Number.MIN_VALUE),
      },
      this.events.signal,
      (event) => {
        const page = this.reading?.at(event.clientX, event.clientY);
        if (page) this.useReadingPage(page);
        if (
          event.button !== 0 ||
          !this.layout ||
          this.paused ||
          this.recoveryNeeded ||
          this.hooks.marqueeActive?.() ||
          event.target !== this.surface.canvas
        )
          return false;
        event.preventDefault();
        const protectedInput = protectedPdfInput(this.hooks);
        if (!protectedInput) this.viewport.focus();
        clickLayout = protectedInput ? undefined : this.layout;
        this.gesture++;
        this.dragging = true;
        const point = this.point(event);
        this.perform(() =>
          this.enqueue(async () => {
            if (!this.layout || point.gesture !== this.gesture) return;
            const hit = await this.client.execute({
              operation: "hitTestPdf",
              layoutId: this.layout.id,
              x: point.x,
              y: point.y,
            });
            if (point.gesture !== this.gesture) return;
            this.anchor = hit.offset;
            this.anchorPage = this.layout.page;
            await this.updateSelection(hit.offset, hit.offset);
          }),
        );
        return true;
      },
      (event, released, click) => {
        if (!this.dragging) return;
        this.dragging = !released;
        const point = this.point(event);
        if (point.layoutId !== clickLayout?.id) clickLayout = undefined;
        this.latestPoint =
          click && clickLayout
            ? { ...point, clickRevision: clickLayout.revision }
            : point;
        this.movePointer();
      },
      () => {
        this.dragging = false;
        this.latestPoint = undefined;
        this.gesture++;
      },
    );
  }
  async close(): Promise<void> {
    if (this.closed) return;
    this.checkClose();
    this.closing = true;
    this.cancelSearch();
    await this.queue.whenIdle();
    try {
      this.checkClose();
    } catch (error) {
      this.closing = false;
      throw error;
    }
    await this.dispose();
  }
  copy(): Promise<void> {
    return this.enqueue(async () =>
      navigator.clipboard.writeText(
        await readPdfSelection(this, !!this.rangeSelection),
      ),
    );
  }
  dispose(): Promise<void> {
    if (this.cleanup) return this.cleanup;
    this.closed = true;
    this.closing = true;
    this.revealGeneration++;
    this.cancelSearch();
    this.revealController?.dispose();
    this.revealOverlay?.dispose();
    this.revealOverlay = undefined;
    this.gesture++;
    this.events.abort();
    this.observable.close();
    this.cleanup = this.queue.whenIdle().finally(async () => {
      this.singleBitmapCache.clear();
      await this.reading?.dispose();
      this.singleSurface.dispose();
      this.element.remove();
      this.layout = undefined;
      this.searchRunner.matches = [];
      this.searchRunner.invalidate();
    });
    return this.cleanup;
  }
}

import { observeViewportSize } from "@open-document/web-core/viewport-zoom";
import { CommandQueue } from "@open-document/web-core/command-queue";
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
import { copyPdfSelection } from "./pdf-keyboard.js";
import {
  type EditorOutput,
  type EditorSnapshot,
} from "@open-document/web-core/editor-state";
import {
  createPdfEditorState,
  idlePdfInput,
  type PdfMatch,
  type PdfEditorData,
  type PdfViewHooks,
} from "./pdf-viewer-state.js";
const fitZoom = Symbol("fit zoom");
/** Bounded reading views, with text and geometry supplied by the core. */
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
  stopped = false;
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
  constructor(
    readonly client: PdfClient,
    state: PdfQuery,
    private readonly root: HTMLElement,
    profile: Record<string, string>,
    private readonly hooks: PdfViewHooks = {},
  ) {
    this.state = state;
    this.profile = profile;
    this.observable = createPdfEditorState(state);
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
  markSaved(output: EditorOutput): void {
    this.observable.markSaved(output);
  }
  markDownloaded(output: EditorOutput): void {
    this.observable.markDownloaded(output);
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
    const input = this.hooks.inputState?.() ?? this.inputState();
    const marqueeMode = input.marqueeMode ?? null;
    const sr = this.searchRunner;
    const old = this.observable.getSnapshot().data;
    const data =
      old.query === this.state &&
      old.readingMode === this.readingMode &&
      old.matches === sr.matches &&
      old.searchQuery === sr.searchQuery &&
      old.matchIndex === sr.matchIndex &&
      old.searching === sr.searching &&
      old.searchPage === sr.searchPage &&
      old.property === input.property &&
      old.propertyReason === input.propertyReason &&
      old.applying === input.applying &&
      old.marqueeMode === marqueeMode
        ? old
        : {
            readingMode: this.readingMode,
            query: this.state,
            matches: sr.matches,
            searchQuery: sr.searchQuery,
            matchIndex: sr.matchIndex,
            searching: sr.searching,
            searchPage: sr.searchPage,
            property: input.property,
            propertyReason: input.propertyReason,
            applying: input.applying,
            marqueeMode,
          };
    this.observable.update({
      revision: this.state.revision,
      contentRevision: this.state.contentRevision,
      canUndo: this.state.canUndo && !input.draft && !input.applying,
      canRedo: this.state.canRedo && !input.draft && !input.applying,
      page: this.state.pages.findIndex((page) => page.id === this.state.page),
      pageCount: this.state.pages.length,
      zoom: this.zoom,
      autoZoom: this.autoZoom,
      selection: this.rangeSelection
        ? "pages"
        : this.selection.anchor === this.selection.focus
          ? ""
          : `${this.selection.anchor}:${this.selection.focus}`,
      composition: input.composition,
      dragging: this.dragging || input.dragging === true,
      draft: input.draft,
      busy: Math.max(this.queue.blocking, input.applying ? 1 : 0),
      paused: this.paused,
      stopped: this.stopped,
      closed: this.closed,
      error: this.errorMessage,
      readOnlyReason: this.state.readOnlyReason,
      diagnostics: this.pageDiagnostics,
      data,
    });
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
  retainSearch(): void {
    this.singleBitmapCache.clear();
    this.searchRunner.retain(this.state.pages, () => this.publish());
  }
  private useReadingPage({ layout, surface, scale }: ReadingPage): void {
    this.layout = layout;
    this.surface = surface;
    this.scale = scale;
    this.state = { ...this.state, page: layout.page };
  }
  private async paintReadingPage(page: ReadingPage): Promise<void> {
    this.useReadingPage(page);
    await this.updateSelection(0, 0);
    this.semantics.textContent = page.layout.text;
    this.pageDiagnostics = page.layout.diagnostics;
    this.stopped = false;
    this.errorMessage = "";
    this.stateChanged();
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
  async paint(page = this.state.page, navigate = true): Promise<void> {
    this.rangeSelection = undefined;
    this.gesture++;
    this.dragging = false;
    this.latestPoint = undefined;
    this.selection = { anchor: 0, focus: 0 };
    try {
      if (this.reading) {
        if (this.autoZoom) this.zoom = this.fittedZoom();
        await this.paintReadingPage(
          await this.reading.update(this.state, page, this.zoom, navigate),
        );
        return;
      }
      const previous = this.layout;
      const dpr = window.devicePixelRatio;
      if (previous && previous.page !== page) {
        if (
          previous.images.length > 0 &&
          previous.revision === this.state.revision
        ) {
          this.singleBitmapCache.store(
            this.singleBitmapCache.key(
              previous.revision,
              previous.page,
              this.zoom,
              dpr,
            ),
            this.surface.canvas,
            this.scale,
          );
        }
        await this.client.execute({
          operation: "releasePdfView",
          layoutId: previous.id,
        });
      }
      const layout = await this.client.execute({
        operation: "renderPdfPage",
        revision: this.state.revision,
        page,
        profile: this.profile,
      });
      if (this.closing || this.closed) return;
      this.state = { ...this.state, page: layout.page };
      this.layout = layout;
      if (this.autoZoom) this.zoom = this.fittedZoom();
      const cachedBitmap =
        layout.images.length > 0
          ? this.singleBitmapCache.get(
              this.singleBitmapCache.key(
                this.state.revision,
                layout.page,
                this.zoom,
                dpr,
              ),
            )
          : undefined;
      if (cachedBitmap) {
        this.scale = this.surface.blitCached(cachedBitmap);
      } else {
        await this.surface.prepare(this.client, layout);
        if (this.closing || this.closed) return;
        this.scale = this.surface.draw(layout, 0, this.zoom);
      }
      this.stopped = false;
      this.semantics.textContent = layout.text;
      this.pageDiagnostics = [
        ...new Set([...this.state.diagnostics, ...layout.diagnostics]),
      ];
      this.errorMessage = "";
      this.stateChanged();
    } catch (error) {
      this.layout = undefined;
      this.stopped = true;
      if (!this.closed && !this.closing) {
        if (!this.reading)
          this.surface.canvas.width = this.surface.overlay.width = 0;
        this.semantics.textContent = "";
        this.errorMessage =
          "Page presentation stopped. Refresh the page or undo; committed changes remain available for saving.";
      }
      throw error;
    }
  }
  async refresh(): Promise<void> {
    this.checkDraft();
    return this.enqueue(async () => {
      const state = await this.client.execute({ operation: "queryPdf" });
      if (state.revision !== this.state.revision) {
        this.singleBitmapCache.clear();
        this.searchRunner.reset(() => this.publish());
      }
      this.state = state;
      await this.paint();
    });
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
    if (!this.autoZoom || !this.layout || this.paused || this.stopped) return;
    const zoom = this.fittedZoom();
    if (zoom !== this.zoom) await this.applyZoom(zoom);
  }
  private async applyZoom(zoom: number, autoZoom = this.autoZoom) {
    const layout = this.layout;
    if (!layout) throw new Error("PDF page is not displayed");
    const { scrollLeft, scrollTop } = this.viewport;
    const draw = async (factor: number) => {
      if (this.reading) {
        this.useReadingPage(
          await this.reading.update(this.state, this.state.page, factor),
        );
      } else {
        this.singleBitmapCache.clear();
        if (layout.images.length > 0)
          await this.surface.prepare(this.client, layout);
        this.scale = this.surface.draw(layout, 0, factor);
      }
      await this.updateSelection();
    };
    try {
      await draw(zoom);
    } catch (error) {
      await draw(this.zoom);
      this.viewport.scrollLeft = scrollLeft;
      this.viewport.scrollTop = scrollTop;
      throw error;
    }
    this.zoom = zoom;
    this.autoZoom = autoZoom;
    this.errorMessage = "";
    this.publish();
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
    return this.enqueue(async () => {
      if (this.rangeSelection)
        return (
          await this.client.execute({
            operation: "selectedPdfRange",
            revision: this.state.revision,
            profile: this.profile,
          })
        ).text;
      if (!this.layout) throw new Error("PDF page is not displayed");
      return (
        await this.client.execute({
          operation: "selectedPdfText",
          layoutId: this.layout.id,
        })
      ).text;
    });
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
  async navigation(page?: string) {
    const request = {
      operation: "pdfNavigation",
      ...(page === undefined ? {} : { page }),
    } as const;
    return this.enqueue(() => this.client.execute(request), false, true);
  }
  async setReadingMode(
    mode: "single" | "continuous" | "double",
  ): Promise<void> {
    this.checkDraft();
    if (!["single", "continuous", "double"].includes(mode))
      throw new Error("Unknown PDF reading mode");
    return this.enqueue(async () => {
      if (mode === this.readingMode) return;
      const previous = this.readingMode;
      const zoom = this.zoom;
      const { scrollLeft, scrollTop } = this.viewport;
      await this.mountReadingMode(mode);
      try {
        await this.paint();
      } catch (error) {
        await this.mountReadingMode(previous);
        this.zoom = zoom;
        await this.paint();
        this.viewport.scrollLeft = scrollLeft;
        this.viewport.scrollTop = scrollTop;
        throw error;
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
          ),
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
        searchPage: (revision, page, text) =>
          this.enqueue(
            () =>
              this.client.execute({
                operation: "searchPdfPage",
                revision,
                page,
                query: text,
                profile: this.profile,
              }),
            false,
            true,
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
          this.stopped ||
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
    return this.enqueue(() => copyPdfSelection(this, !!this.rangeSelection));
  }
  dispose(): Promise<void> {
    if (this.cleanup) return this.cleanup;
    this.closed = true;
    this.closing = true;
    this.cancelSearch();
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

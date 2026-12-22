import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { closeSurfaceBitmaps } from "@wasmoffice/web-core/image";
import type {
  PdfFramePresentation,
  PdfPresentation,
} from "../core/pdf-frame.js";
import type { PdfLayout, PdfQuery } from "../core/pdf.js";
import type { PdfClient } from "./pdf.js";
import { PdfBitmapCache } from "./pdf-bitmap-cache.js";
import { PdfCanvas } from "./pdf-canvas.js";

const pageGap = 16;
const gridPadding = 8;
// Each page has an RGBA content canvas and an RGBA overlay.
const readingPixels = (64 * 1024 * 1024) / 8;

function backingPixels(page: ReadingPage): number {
  return page.surface.canvas.width * page.surface.canvas.height;
}

function readingSpacing(available: number) {
  const padding = Math.min(gridPadding, available / 4);
  const inner = available - 2 * padding;
  return { padding, gap: Math.min(pageGap, inner / 2), inner };
}

export function readingWidth(
  pages: PdfQuery["pages"],
  mode: "continuous" | "double",
  available: number,
): number {
  let first = 0;
  let second = 0;
  for (const [index, page] of pages.entries()) {
    if (mode === "double" && index % 2) second = Math.max(second, page.width);
    else first = Math.max(first, page.width);
  }
  const width = ((first + second) * 96) / 72;
  const { inner, gap } = readingSpacing(available);
  return width ? Math.min(1, (inner - (second ? gap : 0)) / width) : 1;
}

export interface ReadingPage {
  layout: PdfLayout;
  surface: PdfCanvas;
  scale: number;
  host: HTMLElement;
}

export interface ReadingCandidate {
  readonly page: ReadingPage;
  commit(): void;
  rollback(): Promise<void>;
}

export function readingPoint(
  reading: PdfReading | undefined,
  layout: PdfLayout | undefined,
  surface: PdfCanvas,
  scale: number,
  gesture: number,
  event: PointerEvent,
) {
  const page = reading?.at(event.clientX, event.clientY);
  const bounds = (page?.surface ?? surface).canvas.getBoundingClientRect();
  const factor = page?.scale ?? scale;
  return {
    x: (event.clientX - bounds.left) / factor,
    y: (event.clientY - bounds.top) / factor,
    gesture,
    page: page?.layout.page ?? layout?.page ?? "",
    layoutId: page?.layout.id ?? layout?.id ?? 0,
  };
}

export function pdfPageLabel(lang: string, page: number): string {
  return lang === "zh-CN" ? `PDF 第 ${page} 页` : `PDF page ${page}`;
}

/** Visible page canvases share the existing renderer and bounded core views. */
export class PdfReading {
  private state: PdfQuery | undefined;
  private zoom = 1;
  private dpr = 0;
  private readonly hosts = new Map<string, HTMLElement>();
  private readonly rendered = new Map<string, ReadingPage>();
  private readonly limited = new Set<string>();
  private readonly failures = new Map<string, string>();
  private readonly bitmapCache = new PdfBitmapCache();
  private pending = false;
  private disposed = false;
  private readonly events = new AbortController();

  constructor(
    private readonly client: PdfClient,
    private readonly viewport: HTMLElement,
    private readonly profile: Record<string, string>,
    private readonly mode: "continuous" | "double",
    private readonly availableWidth: () => number,
    private readonly request: (
      action: (canSwitchPage: boolean) => Promise<ReadingPage | undefined>,
    ) => Promise<void>,
  ) {
    viewport.addEventListener("scroll", () => this.schedule(), {
      signal: this.events.signal,
    });
  }

  get diagnostics(): readonly string[] {
    return [...this.failures].map(
      ([page, detail]) => `Page ${page}: ${detail}`,
    );
  }

  private pageFailed(page: string, error: unknown): void {
    this.failures.set(
      page,
      error instanceof Error ? error.message : String(error),
    );
    this.showUnavailable(page);
  }

  private schedule(): void {
    if (this.pending || this.disposed || !this.state) return;
    this.pending = true;
    requestAnimationFrame(() => {
      const scrollPosition = () =>
        `${this.viewport.scrollTop}:${this.viewport.scrollLeft}`;
      let position = scrollPosition();
      void this.request(async (canSwitchPage) => {
        position = scrollPosition();
        if (this.state && !this.disposed)
          return this.update(
            this.state,
            this.state.page,
            this.zoom,
            false,
            canSwitchPage,
          );
      })
        .finally(() => {
          this.pending = false;
          if (position !== scrollPosition()) this.schedule();
        })
        .catch(() => {});
    });
  }

  private async release(
    id: string,
    page: ReadingPage,
    cacheBitmap = false,
    releaseCore = true,
  ): Promise<void> {
    if (
      cacheBitmap &&
      this.state &&
      page.layout.images.length > 0 &&
      page.layout.revision === this.state.revision
    ) {
      const key = this.bitmapCache.key(
        this.state.revision,
        id,
        this.zoom,
        this.dpr,
      );
      this.bitmapCache.store(key, page.surface.canvas, page.scale);
    }
    page.surface.dispose();
    page.host.replaceChildren();
    this.rendered.delete(id);
    if (releaseCore)
      await this.client.execute({
        operation: "releasePdfView",
        layoutId: page.layout.id,
      });
  }

  private async clear(releaseCore = true): Promise<void> {
    this.bitmapCache.clear();
    for (const [id, page] of this.rendered)
      await this.release(id, page, false, releaseCore);
    this.hosts.clear();
    this.limited.clear();
    this.viewport.replaceChildren();
  }

  showUnavailable(id: string): void {
    const host = this.hosts.get(id);
    if (!host) return;
    host.dataset.viewDegraded = "true";
    const page = this.rendered.get(id);
    if (page) {
      page.surface.showUnavailable();
      return;
    }
    host.style.background = "#f1f5f9";
  }

  private visiblePages(pages: PdfQuery["pages"]): number[] {
    const bounds = this.viewport.getBoundingClientRect();
    const columns = this.mode === "double" ? 2 : 1;
    const rect = (index: number) =>
      this.hosts.get(pages[index]!.id)!.getBoundingClientRect();
    let start = 0,
      end = Math.ceil(pages.length / columns);
    // Grid rows have increasing bottom edges, even when the two pages differ in height.
    while (start < end) {
      const middle = Math.floor((start + end) / 2),
        index = middle * columns;
      const bottom =
        columns === 2 && index + 1 < pages.length
          ? Math.max(rect(index).bottom, rect(index + 1).bottom)
          : rect(index).bottom;
      if (bottom <= bounds.top) start = middle + 1;
      else end = middle;
    }
    const visible: number[] = [];
    for (
      let index = start * columns;
      index < pages.length && visible.length < 6;
      index++
    ) {
      const page = rect(index);
      if (page.top >= bounds.bottom) break;
      if (
        page.bottom > bounds.top &&
        page.right > bounds.left &&
        page.left < bounds.right
      )
        visible.push(index);
    }
    return visible;
  }

  async update(
    state: PdfQuery,
    active: string,
    zoom: number,
    navigate = true,
    canSwitchPage = false,
    prepared?: Map<string, PdfPresentation>,
    limitedPages: readonly string[] = [],
    requireSpread = false,
  ): Promise<ReadingPage> {
    const result = await this.renderWindow(
      state,
      active,
      zoom,
      navigate,
      canSwitchPage,
      prepared,
      limitedPages,
      requireSpread,
    );
    if (!result) throw new Error("Active PDF page is unavailable");
    return result.page;
  }

  async prepareCandidate(
    state: PdfQuery,
    active: string,
    zoom: number,
    navigate: boolean,
    shouldAbort: () => boolean,
    frame?: PdfFramePresentation,
  ): Promise<ReadingCandidate | undefined> {
    if (!frame) {
      return this.renderWindow(
        state,
        active,
        zoom,
        navigate,
        false,
        undefined,
        [],
        false,
        shouldAbort,
      );
    }
    return this.withPreparedFrame(frame, (prepared) =>
      this.renderWindow(
        state,
        active,
        zoom,
        navigate,
        false,
        prepared,
        frame.limitedPages,
        false,
        shouldAbort,
      ),
    );
  }

  private async renderWindow(
    state: PdfQuery,
    active: string,
    zoom: number,
    navigate = true,
    canSwitchPage = false,
    prepared?: Map<string, PdfPresentation>,
    limitedPages: readonly string[] = [],
    requireSpread = false,
    shouldAbort?: () => boolean,
  ): Promise<ReadingCandidate | undefined> {
    if (this.disposed) throw new Error("PDF reading view is disposed");
    const candidate = shouldAbort !== undefined;
    if (candidate && shouldAbort()) return undefined;
    const prevState = this.state;
    const prevZoom = this.zoom;
    const prevRenderedIds = new Set(this.rendered.keys());
    let rebuilt = false;
    let evictedPrev = false;
    let committed = false;
    let rolledBack = false;
    const rollback = async (): Promise<void> => {
      if (committed || rolledBack || this.disposed) return;
      rolledBack = true;
      for (const [id, page] of this.rendered) {
        if (!prevRenderedIds.has(id) && !(prevState && id === prevState.page))
          await this.release(id, page, false).catch(() => {});
      }
      if (prevState && (rebuilt || evictedPrev)) {
        this.state = prevState;
        await this.update(prevState, prevState.page, prevZoom, false).catch(
          () => {},
        );
      } else if (prevState) {
        this.state = prevState;
      }
    };
    const dpr = window.devicePixelRatio;
    if (
      this.state?.revision !== state.revision ||
      this.zoom !== zoom ||
      this.dpr !== dpr
    ) {
      rebuilt = true;
      const { scrollLeft, scrollTop } = this.viewport;
      const { padding, gap } = readingSpacing(this.availableWidth());
      await this.clear(this.state?.revision === state.revision);
      this.failures.clear();
      this.state =
        candidate && prevState ? { ...state, page: prevState.page } : state;
      this.zoom = zoom;
      this.dpr = dpr;
      const content = document.createElement("div");
      Object.assign(content.style, {
        display: "grid",
        gridTemplateColumns:
          this.mode === "double" ? "max-content max-content" : "max-content",
        rowGap: `${pageGap}px`,
        columnGap: `${gap}px`,
        padding: `${gridPadding}px ${padding}px`,
        alignItems: "start",
      });
      for (const [index, page] of state.pages.entries()) {
        const host = document.createElement("section");
        host.dataset.pdfPage = page.id;
        host.setAttribute(
          "aria-label",
          pdfPageLabel(this.viewport.lang, index + 1),
        );
        Object.assign(host.style, {
          position: "relative",
          width: `${(page.width * zoom * 96) / 72}px`,
          height: `${(page.height * zoom * 96) / 72}px`,
          background: "white",
          boxShadow: "0 1px 4px #0003",
        });
        this.hosts.set(page.id, host);
        content.append(host);
      }
      this.viewport.append(content);
      if (!navigate) this.viewport.scrollTo(scrollLeft, scrollTop);
      if (candidate && shouldAbort()) {
        await rollback();
        return undefined;
      }
    }
    const limited = candidate
      ? prevState?.page !== active
        ? new Set<string>()
        : new Set(this.limited)
      : this.limited;
    if (!candidate) {
      if (this.state?.page !== active) limited.clear();
      this.state = { ...state, page: active };
      if (navigate)
        this.hosts
          .get(active)
          ?.scrollIntoView({ block: "nearest", inline: "nearest" });
    }
    const { visibleIds, keep, partnerId } = this.pageWindow(state, active);
    for (const id of limitedPages) limited.add(id);
    const canPromote =
      !candidate &&
      !navigate &&
      canSwitchPage &&
      !visibleIds.has(active) &&
      !(partnerId && visibleIds.has(partnerId));
    try {
      const offscreen = [...this.rendered].filter(
        ([id]) =>
          !keep.has(id) && !(candidate && prevState && id === prevState.page),
      );
      const spare = Math.min(2, 8 - keep.size);
      // Leave the engine's shared image budget available for incoming pages.
      const cached = new Map(
        spare > 0
          ? offscreen
              .filter(([, page]) => !page.layout.images.length)
              .slice(-spare)
          : [],
      );
      // Reserve the whole working set before any canvas is resized or drawn.
      const density = (zoom * 96 * dpr) / 72;
      const requested = new Map(
        state.pages
          .filter((page) => keep.has(page.id))
          .map((page) => [
            page.id,
            Math.ceil(page.width * density) * Math.ceil(page.height * density),
          ]),
      );
      const total = [...requested.values()].reduce(
        (sum, pixels) => sum + pixels,
        0,
      );
      const limits = new Map(
        [...requested].map(([id, pixels]) => [
          id,
          total > readingPixels
            ? 1 +
              Math.floor((pixels / total) * (readingPixels - requested.size))
            : pixels,
        ]),
      );
      let available = readingPixels;
      for (const limit of limits.values()) available -= limit;
      if (candidate && shouldAbort()) {
        await rollback();
        return undefined;
      }
      for (const [id, page] of offscreen) {
        const pixels = backingPixels(page);
        if (cached.has(id) && pixels <= available) available -= pixels;
        else await this.release(id, page, true);
      }
      for (const [id, limit] of limits) {
        const page = this.rendered.get(id);
        if (
          page &&
          !(
            candidate &&
            prevState &&
            id === prevState.page &&
            !page.host.dataset.viewDegraded
          ) &&
          (page.host.dataset.viewDegraded || backingPixels(page) > limit)
        )
          await this.release(id, page, false);
      }
      for (const id of keep) {
        if (candidate && shouldAbort()) {
          await rollback();
          return undefined;
        }
        if (this.rendered.has(id)) continue;
        const required = id === active || (requireSpread && id === partnerId);
        const promote =
          canPromote && visibleIds.has(id) && !visibleIds.has(active);
        if (id !== active && limited.has(id) && !promote) continue;
        if (id !== active && !promote && this.failures.has(id)) continue;
        const render = () =>
          this.client.execute({
            operation: "renderPdfPage",
            revision: state.revision,
            page: id,
            profile: this.profile,
            activate: false,
            reuse: true,
          });
        let layout: PdfLayout;
        const frame = prepared?.get(id);
        try {
          layout = frame?.layout ?? (await render());
        } catch (error) {
          if (candidate && shouldAbort()) {
            await rollback();
            return undefined;
          }
          if (
            !(error instanceof DocumentError) ||
            error.code !== "limit-exceeded" ||
            !error.message.startsWith("Release PDF views")
          ) {
            if (required) throw error;
            this.pageFailed(id, error);
            continue;
          }
          if (id !== active && !promote) {
            limited.add(id);
            continue;
          }
          const images = [...this.rendered].filter(
            ([, page]) => page.layout.images.length,
          );
          if (!images.length) throw error;
          if (candidate && shouldAbort()) {
            await rollback();
            return undefined;
          }
          for (const [previous, page] of images) {
            if (candidate && prevState && previous === prevState.page)
              evictedPrev = true;
            await this.release(previous, page, true);
          }
          layout = await render();
          if (candidate && shouldAbort()) {
            await this.client
              .execute({ operation: "releasePdfView", layoutId: layout.id })
              .catch(() => {});
            await rollback();
            return undefined;
          }
          limited.clear();
          active = id;
          if (!candidate) this.state = { ...state, page: id };
        }
        if (candidate && shouldAbort()) {
          if (!frame)
            await this.client
              .execute({ operation: "releasePdfView", layoutId: layout.id })
              .catch(() => {});
          await rollback();
          return undefined;
        }
        const surface = new PdfCanvas();
        const host = this.hosts.get(id)!;
        try {
          const cacheKey = this.bitmapCache.key(state.revision, id, zoom, dpr);
          const cachedBitmap =
            layout.images.length > 0
              ? this.bitmapCache.get(cacheKey)
              : undefined;
          const limit = limits.get(id) ?? Infinity;
          let scale: number;
          if (frame) {
            surface.useBitmaps(frame.bitmaps);
            prepared?.delete(id);
            host.append(surface.canvas, surface.overlay);
            scale = surface.draw(layout, 0, zoom, undefined, limit);
          } else if (
            cachedBitmap &&
            cachedBitmap.width * cachedBitmap.height <= limit
          ) {
            host.append(surface.canvas, surface.overlay);
            scale = surface.blitCached(cachedBitmap);
          } else {
            await surface.prepare(this.client, layout, zoom);
            if (candidate && shouldAbort()) {
              surface.dispose();
              await this.client
                .execute({ operation: "releasePdfView", layoutId: layout.id })
                .catch(() => {});
              await rollback();
              return undefined;
            }
            host.append(surface.canvas, surface.overlay);
            scale = surface.draw(layout, 0, zoom, undefined, limit);
          }
          this.rendered.set(id, { layout, surface, scale, host });
          this.failures.delete(id);
          delete host.dataset.viewDegraded;
          host.style.background = "white";
        } catch (error) {
          surface.dispose();
          host.replaceChildren();
          await this.client
            .execute({ operation: "releasePdfView", layoutId: layout.id })
            .catch(() => {});
          if (candidate && shouldAbort()) {
            await rollback();
            return undefined;
          }
          if (required) throw error;
          this.pageFailed(id, error);
        }
      }
      if (canPromote && !visibleIds.has(active)) {
        const currentIds = this.visiblePages(state.pages).map(
          (index) => state.pages[index]!.id,
        );
        if (
          !currentIds.includes(active) &&
          !(partnerId && currentIds.includes(partnerId))
        ) {
          const id = currentIds.find((id) => this.rendered.has(id));
          if (id) {
            limited.clear();
            this.state = { ...state, page: id };
            active = id;
          }
        }
      }
      if (candidate && shouldAbort()) {
        await rollback();
        return undefined;
      }
      const page = this.rendered.get(active);
      if (!page) throw new Error("Active PDF page is unavailable");
      const commit = (): void => {
        if (committed || rolledBack || this.disposed) return;
        committed = true;
        if (candidate) {
          this.limited.clear();
          for (const id of limited) this.limited.add(id);
          this.state = { ...state, page: active };
          if (navigate)
            this.hosts
              .get(active)
              ?.scrollIntoView({ block: "nearest", inline: "nearest" });
        }
      };
      if (!candidate) commit();
      return { page, commit, rollback };
    } catch (error) {
      if (candidate) await rollback();
      throw error;
    }
  }

  private pageWindow(state: PdfQuery, active: string) {
    const visible = this.visiblePages(state.pages);
    const visibleIds = new Set(visible.map((index) => state.pages[index]!.id));
    const keep = new Set([active, ...visibleIds]);
    let partnerId: string | undefined;
    if (this.mode === "double") {
      const index = state.pages.findIndex((page) => page.id === active);
      partnerId = state.pages[index % 2 ? index - 1 : index + 1]?.id;
      if (partnerId) keep.add(partnerId);
    }
    const last = visible.at(-1);
    const neighbor = last === undefined ? undefined : state.pages[last + 1];
    if (neighbor && keep.size < 8) keep.add(neighbor.id);
    return { visibleIds, keep, partnerId };
  }

  framePages(state: PdfQuery): string[] {
    return [...this.pageWindow(state, state.page).keep];
  }

  async zoomSpread(state: PdfQuery, zoom: number): Promise<ReadingPage> {
    return this.update(
      state,
      state.page,
      zoom,
      true,
      false,
      undefined,
      [],
      true,
    );
  }

  private async withPreparedFrame<T>(
    frame: PdfFramePresentation,
    run: (prepared: Map<string, PdfPresentation>) => Promise<T>,
  ): Promise<T> {
    const prepared = new Map(
      [frame, ...frame.views].map((view) => [view.layout.page, view]),
    );
    try {
      return await run(prepared);
    } finally {
      for (const view of prepared.values()) {
        closeSurfaceBitmaps(view.bitmaps);
        if (!view.layout.reused && !this.disposed)
          await this.client.execute({
            operation: "releasePdfView",
            layoutId: view.layout.id,
          });
      }
    }
  }

  async updateFrame(
    state: PdfQuery,
    page: string,
    zoom: number,
    navigate: boolean,
    frame: PdfFramePresentation,
  ): Promise<ReadingPage> {
    return this.withPreparedFrame(frame, (prepared) =>
      this.update(
        state,
        page,
        zoom,
        navigate,
        false,
        prepared,
        frame.limitedPages,
      ),
    );
  }

  at(x: number, y: number): ReadingPage | undefined {
    return [...this.rendered.values()].find((page) => {
      const box = page.host.getBoundingClientRect();
      return x >= box.left && x <= box.right && y >= box.top && y <= box.bottom;
    });
  }

  get(page: string): ReadingPage | undefined {
    return this.rendered.get(page);
  }

  selection(pages: { page: string; quads: number[][] }[]): void {
    for (const [id, page] of this.rendered)
      page.surface.selection(
        pages.find((item) => item.page === id)?.quads ?? [],
        page.scale,
      );
  }

  async dispose(): Promise<void> {
    this.disposed = true;
    this.events.abort();
    await this.clear();
  }
}

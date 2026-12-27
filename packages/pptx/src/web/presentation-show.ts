import { pptxReason } from "./presentation-messages.js";
import type { PptxQuery } from "../core/pptx.js";
import type {
  PptxShowAction,
  PptxShowLayout,
  PptxShowState,
  PptxShowInkChange,
  PptxShowMediaChange,
} from "../core/pptx.js";
import type { PptxClient } from "./pptx.js";
import type { CanvasSurface } from "@wasmoffice/web-core/canvas-surface";
import { PresentationCanvas } from "./presentation-canvas.js";
import { PresentationShowInk } from "./presentation-show-ink.js";
import { PresentationShowMedia } from "./presentation-show-media.js";
import { PresentationShowView } from "./presentation-show-view.js";
import { PresentationShowDisplay } from "./presentation-show-display.js";
import {
  drawShowSlide,
  ShowLaser,
  showPoint,
  type ShowPoint,
} from "./presentation-show-viewport.js";
import {
  english,
  type PresentationShowLabels,
} from "./presentation-show-labels.js";

export type { PresentationShowLabels } from "./presentation-show-labels.js";

/** Core navigation and drawing remain bound to the editor's committed revision. */
export class PresentationShow {
  private current: PptxShowState | undefined;
  private starting = false;
  private navigation: Promise<void> | undefined;
  private view: PresentationShowView | undefined;
  private displays: PresentationShowDisplay | undefined;
  private surfaces: [PresentationCanvas, CanvasSurface] | undefined;
  private drawing: PptxShowLayout | undefined;
  private timer = 0;
  private errorReason = "";
  private startPending: Promise<void> | undefined;
  private resizeFrame = 0;
  private resizeViewport: Window | undefined;
  private revision = 0;
  private closed = false;
  private cancelFrame: (() => void) | undefined;
  private framePending = false;
  private started = 0;
  private pausedAt: number | undefined;
  private pausedMs = 0;
  private labels: PresentationShowLabels = english;
  private hostLocale: string | undefined;
  private inkInput: PresentationShowInk | undefined;
  private mediaInput: PresentationShowMedia | undefined;
  private laser: ShowLaser | undefined;
  private laserEnabled = false;
  private laserPoint: ShowPoint | undefined;
  constructor(
    private readonly client: PptxClient,
    private readonly profile: Record<string, string>,
    private readonly run: (operation: () => Promise<void>) => Promise<void>,
    private readonly query: () => PptxQuery,
    private readonly restore: () => Promise<void>,
    private readonly canStart: () => boolean,
    private readonly root: HTMLElement,
  ) {}
  get active(): boolean {
    return this.starting || this.current?.active === true;
  }
  get state(): PptxShowState | undefined {
    return structuredClone(this.current);
  }
  private get locale(): string | undefined {
    return this.hostLocale ?? this.labels.locale;
  }
  setLocale(locale: string): void {
    this.hostLocale = locale;
    this.renderFeedback();
    this.mediaInput?.refreshReasons();
    if (this.current && this.view)
      this.view.update(this.current, this.query(), this.locale);
    if (this.drawing) this.view?.updateLinks(this.drawing.links, this.locale);
  }
  start(
    from:
      | "settings"
      | "first"
      | "current"
      | "rehearsal"
      | { show: string } = "settings",
    labels: PresentationShowLabels = english,
    options: { dualScreen?: boolean } = {},
  ): Promise<void> {
    if (this.closed || this.active || !this.canStart())
      return Promise.reject(
        new Error("Slideshow is already active or disposed"),
      );
    if (
      from !== "settings" &&
      from !== "first" &&
      from !== "current" &&
      from !== "rehearsal" &&
      (typeof from !== "object" ||
        from === null ||
        Object.keys(from).length !== 1 ||
        typeof from.show !== "string")
    )
      return Promise.reject(new Error("Invalid slideshow start"));
    this.starting = true;
    this.startPending = this.run(async () => {
      const query = this.query();
      this.revision = query.revision;
      this.started = performance.now();
      try {
        this.current = await this.client.execute({
          operation: "controlShowPptx",
          time: this.time(),
          revision: this.revision,
          action:
            from === "rehearsal"
              ? "rehearseStart"
              : from === "settings"
                ? "startSettings"
                : "start",
          slide: from === "current" ? query.slide : "",
          ...(typeof from === "object" ? { custom: from.show } : {}),
        });
        this.createView(labels, query);
        if (options.dualScreen) this.view?.openDisplays();
        await this.paint();
      } catch (error) {
        try {
          if (this.current?.active)
            await this.client.execute({
              operation: "controlShowPptx",
              time: this.time(),
              revision: this.revision,
              action: "end",
              slide: "",
            });
        } finally {
          await this.release();
          await this.restore();
        }
        throw error;
      }
    }).finally(() => {
      this.starting = false;
      this.startPending = undefined;
    });
    return this.startPending;
  }
  navigate(
    action: Exclude<
      PptxShowAction,
      "start" | "startSettings" | "rehearseStart" | "followLink"
    >,
    slide = "",
  ): Promise<void> {
    return this.control(action, slide);
  }
  click(x: number, y: number): Promise<void> {
    return this.control("click", "", { x, y });
  }
  followLink(id: string): Promise<void> {
    return this.control("followLink", id);
  }
  ink(change: PptxShowInkChange, layoutId = this.drawing?.id): Promise<void> {
    if (this.closed || !this.current?.active || !layoutId)
      return Promise.reject(new Error("Slideshow frame is unavailable"));
    if (change.action === "cancel" || change.action === "clear")
      this.inkInput?.reset();
    return this.run(async () => {
      if (!this.current?.active)
        throw new Error("Slideshow ended before ink input");
      this.current = await this.client.execute({
        operation: "inkShowPptx",
        revision: this.revision,
        time: this.time(),
        layoutId,
        change,
      });
      await this.paintFrame();
      this.scheduleFrame();
    });
  }
  media(change: PptxShowMediaChange): Promise<void> {
    const feedback = ["ended", "paused", "blocked", "error"].includes(
      change.action,
    );
    const layoutId = this.drawing?.id;
    if (this.closed || !this.current?.active || (!feedback && !layoutId))
      return Promise.reject(new Error("Slideshow frame is unavailable"));
    return this.run(async () => {
      if (!this.current?.active)
        throw new Error("Slideshow ended before media input");
      const next = await this.client.execute({
        operation: "mediaShowPptx",
        revision: this.revision,
        time: this.time(),
        change,
        ...(!feedback ? { layoutId: layoutId! } : {}),
      });
      if (!this.closed && this.current?.active) {
        await this.mediaInput?.update(next);
      }
      this.current = next;
      await this.paintFrame();
      this.scheduleFrame();
    });
  }
  private control(
    action: Exclude<
      PptxShowAction,
      "start" | "startSettings" | "rehearseStart"
    >,
    slide: string,
    point?: { x: number; y: number },
  ): Promise<void> {
    if (this.closed || !this.current?.active || this.navigation)
      return Promise.reject(new Error("Slideshow is inactive or busy"));
    this.inkInput?.reset();
    this.showLaser(undefined);
    const frame = this.drawing;
    this.navigation = this.run(async () => {
      if (this.current?.ink.drawing && this.drawing)
        this.current = await this.client.execute({
          operation: "inkShowPptx",
          revision: this.revision,
          time: this.time(),
          layoutId: this.drawing.id,
          change: { action: "cancel" },
        });
      if ((point || action === "followLink") && !frame)
        throw new Error("Slideshow frame is unavailable");
      const state = await this.client.execute({
        operation: "controlShowPptx",
        time: this.time(),
        revision: this.revision,
        action,
        slide,
        ...((point || action === "followLink") && frame
          ? { layoutId: frame.id }
          : {}),
        ...point,
      });
      if (state.external)
        this.root.ownerDocument.defaultView?.open(
          state.external,
          "_blank",
          "noopener,noreferrer",
        );
      this.current = state;
      if (state.active) await this.paint();
      else {
        await this.release();
        await this.restore();
      }
    }).finally(() => {
      this.navigation = undefined;
    });
    return this.navigation;
  }
  async end(): Promise<void> {
    await this.startPending?.catch(() => {});
    while (this.navigation) await this.navigation.catch(() => {});
    return this.active ? this.navigate("end") : Promise.resolve();
  }
  async saveInk(): Promise<void> {
    await this.inkInput?.settle();
    return this.navigate("saveInk");
  }
  private handle(
    action: () => Promise<void>,
    allowDuringNavigation = false,
  ): void {
    if (this.navigation && !allowDuringNavigation) return;
    void action().catch(this.report);
  }
  private readonly report = (error: unknown): void => {
    this.errorReason = error instanceof Error ? error.message : String(error);
    this.renderFeedback();
  };
  private renderFeedback(): void {
    const message = this.errorReason
      ? pptxReason(this.locale, this.errorReason)
      : (this.drawing?.diagnostics ?? [])
          .map((reason) => pptxReason(this.locale, reason))
          .join("; ");
    this.view?.setFeedback(message);
  }
  private createView(labels: PresentationShowLabels, query: PptxQuery): void {
    this.labels = labels;
    const current = new PresentationCanvas(),
      next = current.createImageView(this.root.ownerDocument);
    this.surfaces = [current, next];
    const view = new PresentationShowView(
      this.root,
      [current.canvas, next.canvas],
      labels,
      this.current?.rehearsing === true,
      {
        navigate: (action, slide = "") => {
          if (action === "followLink")
            this.handle(() => this.followLink(slide));
          else this.handle(() => this.navigate(action, slide));
        },
        end: () => this.handle(() => this.end(), true),
        saveInk: () => this.handle(() => this.saveInk()),
        resize: this.queueResize,
        blackout: () => this.displays?.blackoutProjection(),
        laser: this.toggleLaser,
        connected: () => !!this.displays?.audience,
        hidePresenter: () => this.displays?.hidePresenter(),
      },
    );
    this.view = view;
    const { stage, events, viewport } = view.host;
    const canvas = current.canvas;
    this.laser = new ShowLaser(canvas);
    this.displays = new PresentationShowDisplay(
      view.host,
      view.displays,
      current,
      labels,
      {
        changed: (presenter, connected, blank) => {
          const wasPresenter = stage.hasAttribute("data-presenter");
          view.setDisplayMode(presenter, connected, blank);
          if (wasPresenter && !stage.hasAttribute("data-presenter"))
            next.showUnavailable();
          this.showLaser(undefined);
          this.queueResize();
        },
        navigate: (direction) => this.handle(() => this.navigate(direction)),
        click: (point, layout) => {
          if (layout === this.drawing?.id) this.clickProjection(point);
        },
        laser: this.showLaser,
        reschedule: this.reschedule,
        end: () => this.handle(() => this.end(), true),
      },
    );
    canvas.addEventListener(
      "pointermove",
      (event) => {
        this.showLaser(showPoint(canvas, event));
      },
      { signal: events.signal },
    );
    canvas.addEventListener("pointerleave", () => this.showLaser(undefined), {
      signal: events.signal,
    });
    canvas.addEventListener(
      "click",
      (event) => {
        if (this.inkInput?.consumeClick()) return;
        const point = showPoint(canvas, event);
        if (point) this.clickProjection(point);
      },
      { signal: events.signal },
    );
    this.inkInput = new PresentationShowInk(
      canvas,
      view.pen,
      view.ink,
      stage,
      events.signal,
      labels,
      () => {
        const page = this.drawing?.regions[0],
          slide = this.current?.slide;
        return page && slide && this.drawing
          ? {
              id: this.drawing.id,
              slide,
              width: page.width,
              height: page.height,
            }
          : undefined;
      },
      (change, layoutId) => this.ink(change, layoutId),
      this.report,
      (preview) => {
        const display = this.displays,
          audience = display?.audience;
        if (!audience) return;
        if (!preview || !display.projecting) audience.ink.clear();
        else
          audience.ink.paint(
            preview.points,
            [],
            audience.surface.canvas.clientWidth / preview.width,
            preview.color,
            2.25,
          );
      },
    );
    view.pen.addEventListener(
      "click",
      () => {
        if (this.laserEnabled) this.toggleLaser();
      },
      { signal: events.signal },
    );
    this.mediaInput = new PresentationShowMedia(
      this.client,
      view.media,
      events.signal,
      labels,
      () => this.locale,
      (change) => this.media(change),
      () => {
        this.queueResize();
        this.scheduleFrame();
      },
    );
    if (this.current) view.update(this.current, query, this.locale);
    view.host.open();
    viewport.document.addEventListener("visibilitychange", this.reschedule, {
      signal: events.signal,
    });
    view.reveal();
    this.updateClock();
    this.timer = viewport.setInterval(() => {
      if (
        !this.current?.rehearsing ||
        this.navigation ||
        this.framePending ||
        this.drawing?.animating ||
        this.current.paused
      ) {
        this.updateClock();
        return;
      }
      void this.run(async () => {
        if (this.closed || this.navigation || !this.current?.active) return;
        this.current = await this.tick();
        if (this.current.active) this.updateClock();
        else {
          await this.release();
          await this.restore();
        }
      }).catch(this.report);
    }, 1000);
  }

  private clickProjection({ x, y }: ShowPoint): void {
    const page = this.drawing?.regions[0];
    if (!page || this.laserEnabled || this.inkInput?.enabled) return;
    this.handle(() => this.click(x * page.width, y * page.height));
  }

  private readonly toggleLaser = (): void => {
    this.laserEnabled = !this.laserEnabled;
    this.view?.laser.setAttribute("aria-pressed", String(this.laserEnabled));
    if (this.laserEnabled) this.inkInput?.disable();
    this.showLaser(undefined);
  };

  private readonly showLaser = (point: ShowPoint | undefined): void => {
    if (!this.laserEnabled && point) return;
    this.laserPoint = point;
    this.laser?.draw(point);
    if (this.displays?.projecting) this.displays.audience?.laser.draw(point);
  };

  private updateClock(): void {
    if (!this.current) return;
    const now = this.time();
    if (this.current.paused) this.pausedAt ??= now;
    else if (this.pausedAt !== undefined) {
      this.pausedMs += now - this.pausedAt;
      this.pausedAt = undefined;
    }
    this.view?.updateClock(
      this.current.rehearsing
        ? this.current.rehearsalMs
        : (this.pausedAt ?? now) - this.pausedMs,
    );
  }

  private async paint(): Promise<void> {
    await this.surfaces?.[0].prepareShow(this.client);
    await this.paintFrame();
    this.scheduleFrame();
  }
  private time(): number {
    return Math.min(1000000000, Math.max(0, performance.now() - this.started));
  }
  private tick(): Promise<PptxShowState> {
    return this.client.execute({
      operation: "controlShowPptx",
      time: this.time(),
      revision: this.revision,
      action: "tick",
      slide: "",
    });
  }
  private async paintFrame(): Promise<void> {
    const previous = this.current;
    const state = await this.tick();
    this.inkInput?.update(state);
    if (!state.active) {
      await this.release();
      await this.restore();
      return;
    }
    if (
      state.slide !== previous?.slide ||
      state.position !== previous?.position ||
      state.nextSlide !== previous?.nextSlide
    ) {
      this.showLaser(undefined);
      await this.surfaces?.[0].prepareShow(this.client);
    }
    this.drawing = await this.client.execute({
      operation: "layoutShowPptx",
      time: this.time(),
      revision: this.revision,
      profile: this.profile,
    });
    if (
      this.closed ||
      !this.current?.active ||
      this.drawing.revision !== this.revision
    )
      throw new Error("Slideshow changed before drawing");
    await this.mediaInput?.update(state);
    this.current = state;
    this.view?.update(this.current, this.query(), this.locale);
    this.view?.updateLinks(this.drawing.links, this.locale);
    this.updateClock();
    this.errorReason = "";
    this.renderFeedback();
    this.resize();
  }
  private scheduleFrame(): void {
    if (
      this.cancelFrame ||
      this.closed ||
      this.view?.host.events.signal.aborted ||
      !this.current?.active ||
      (!this.drawing?.animating && !this.mediaInput?.animating)
    )
      return;
    const host = this.view?.host.viewport;
    if (!host) return;
    const viewport = this.visibleViewport();
    const run = () => {
      this.cancelFrame = undefined;
      if (this.navigation || this.framePending) {
        this.scheduleFrame();
        return;
      }
      this.framePending = true;
      void this.run(async () => {
        if (!this.navigation && this.current?.active) {
          if (this.drawing?.animating) await this.paintFrame();
          else this.resize();
        }
      })
        .catch((error) => {
          this.report(error);
          this.drawing = undefined;
        })
        .finally(() => {
          this.framePending = false;
          this.scheduleFrame();
        });
    };
    if (viewport) {
      const id = viewport.requestAnimationFrame(run);
      this.cancelFrame = () => viewport.cancelAnimationFrame(id);
    } else {
      const id = host.setTimeout(run, 120);
      this.cancelFrame = () => host.clearTimeout(id);
    }
  }
  private visibleViewport(): Window | undefined {
    const audience = this.displays?.audience?.viewport;
    if (audience?.document.visibilityState === "visible") return audience;
    const host = this.view?.host.viewport;
    return host?.document.visibilityState === "visible" ? host : undefined;
  }

  private readonly reschedule = (): void => {
    this.cancelFrame?.();
    this.cancelFrame = undefined;
    this.resizeViewport?.cancelAnimationFrame(this.resizeFrame);
    this.resizeFrame = 0;
    this.resizeViewport = undefined;
    this.queueResize();
    this.scheduleFrame();
  };

  private readonly queueResize = (): void => {
    const viewport = this.visibleViewport();
    if (!viewport || this.resizeFrame) return;
    this.resizeViewport = viewport;
    this.resizeFrame = viewport.requestAnimationFrame(() => {
      this.resizeFrame = 0;
      this.resizeViewport = undefined;
      try {
        this.resize();
      } catch (error) {
        this.report(error);
      }
    });
  };

  private resize(): void {
    const { drawing, view, surfaces, displays } = this;
    if (!drawing || !view || !surfaces) return;
    displays?.poll();
    const live = this.mediaInput?.sources(drawing);
    const audience = displays?.audience;
    if (audience && displays.projecting) {
      try {
        drawShowSlide(audience.surface, audience.holder, drawing, 0, live);
        audience.showFrame(drawing.id);
      } catch {
        displays.projectionFailed();
      }
    }
    if (
      !view.host.viewport.document.hidden &&
      !view.host.stage.hasAttribute("data-blank")
    ) {
      const previewPixels =
        audience && view.host.stage.hasAttribute("data-presenter")
          ? 1048576
          : undefined;
      for (const [index, surface] of surfaces.entries()) {
        if (index === 1) view.setNextAvailable(!!drawing.regions[1]);
        drawShowSlide(
          surface,
          view.holders[index]!,
          drawing,
          index,
          index === 0 ? live : undefined,
          previewPixels,
        );
      }
    }
    if (this.laserPoint) this.showLaser(this.laserPoint);
  }

  private async release(): Promise<void> {
    const view = this.view;
    this.view = undefined;
    this.displays?.dispose();
    this.displays = undefined;
    this.cancelFrame?.();
    this.cancelFrame = undefined;
    this.resizeViewport?.cancelAnimationFrame(this.resizeFrame);
    this.resizeViewport = undefined;
    if (view) {
      const { viewport } = view.host;
      viewport.clearInterval(this.timer);
    }
    this.resizeFrame = this.timer = 0;
    this.laser = this.laserPoint = undefined;
    this.laserEnabled = false;
    this.inkInput = undefined;
    this.mediaInput = undefined;
    this.errorReason = "";
    this.pausedAt = undefined;
    this.pausedMs = 0;
    this.drawing = undefined;
    this.current = undefined;
    const closing = view?.host.close();
    this.surfaces?.[1].dispose();
    this.surfaces?.[0].dispose();
    this.surfaces = undefined;
    await closing;
  }

  async dispose(): Promise<void> {
    this.closed = true;
    try {
      if (this.current?.active)
        await this.client.execute({
          operation: "controlShowPptx",
          time: this.time(),
          revision: this.revision,
          action: "end",
          slide: "",
        });
    } finally {
      await this.release();
    }
  }
}

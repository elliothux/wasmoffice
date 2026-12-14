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
import { PresentationCanvas } from "./presentation-canvas.js";
import { PresentationShowInk } from "./presentation-show-ink.js";
import { PresentationShowMedia } from "./presentation-show-media.js";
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
  private dialog: HTMLDialogElement | undefined;
  private stage: HTMLDivElement | undefined;
  private surfaces: PresentationCanvas[] = [];
  private drawing: PptxShowLayout | undefined;
  private listeners: AbortController | undefined;
  private timer: number | undefined;
  private count: HTMLElement | undefined;
  private notes: HTMLElement | undefined;
  private text: HTMLElement | undefined;
  private error: HTMLElement | undefined;
  private errorReason = "";
  private jump: HTMLSelectElement | undefined;
  private presenter = false;
  private revision = 0;
  private closed = false;
  private frame = 0;
  private framePending = false;
  private started = 0;
  private pause: HTMLButtonElement | undefined;
  private labels: PresentationShowLabels = english;
  private hostLocale: string | undefined;
  private links: HTMLDivElement | undefined;
  private linksKey = "";
  private routeKey = "";
  private inkInput: PresentationShowInk | undefined;
  private mediaInput: PresentationShowMedia | undefined;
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
    if (this.drawing && this.links) this.updateLinks();
  }
  start(
    from:
      | "settings"
      | "first"
      | "current"
      | "rehearsal"
      | { show: string } = "settings",
    labels: PresentationShowLabels = english,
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
    return this.run(async () => {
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
        this.createDialog(labels, query);
        await this.paint();
      } catch (error) {
        if (this.current?.active)
          await this.client.execute({
            operation: "controlShowPptx",
            time: this.time(),
            revision: this.revision,
            action: "end",
            slide: "",
          });
        this.release();
        await this.restore();
        throw error;
      }
    }).finally(() => {
      this.starting = false;
    });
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
      this.current = await this.client.execute({
        operation: "mediaShowPptx",
        revision: this.revision,
        time: this.time(),
        change,
        ...(!feedback ? { layoutId: layoutId! } : {}),
      });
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
        window.open(state.external, "_blank", "noopener,noreferrer");
      this.current = state;
      if (state.active) await this.paint();
      else {
        this.release();
        await this.restore();
      }
    }).finally(() => {
      this.navigation = undefined;
    });
    return this.navigation;
  }
  async end(): Promise<void> {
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
    if (this.notes && this.current)
      this.notes.textContent =
        pptxReason(this.locale, this.current.notes.reason) ||
        this.current.notes.text;
    if (!this.error) return;
    const message = this.errorReason
      ? pptxReason(this.locale, this.errorReason)
      : (this.drawing?.diagnostics ?? [])
          .map((reason) => pptxReason(this.locale, reason))
          .join("; ");
    if (this.error.textContent !== message) this.error.textContent = message;
  }
  private createDialog(labels: PresentationShowLabels, query: PptxQuery): void {
    this.labels = labels;
    const dialog = document.createElement("dialog"),
      stage = document.createElement("div"),
      events = new AbortController();
    this.dialog = dialog;
    this.stage = stage;
    this.listeners = events;
    dialog.setAttribute("aria-label", labels.title);
    Object.assign(dialog.style, {
      width: "96vw",
      maxWidth: "none",
      maxHeight: "96vh",
      padding: "12px",
      background: "#111827",
      color: "#ffffff",
    });
    const heading = document.createElement("h2"),
      count = document.createElement("p"),
      error = document.createElement("p");
    heading.textContent = labels.title;
    count.setAttribute("aria-live", "polite");
    error.setAttribute("role", "alert");
    this.count = count;
    this.error = error;
    dialog.append(heading, count, error);
    const controls = document.createElement("div");
    const button = (
      label: string,
      action: () => Promise<void>,
      allowDuringNavigation = false,
    ) => {
      const element = document.createElement("button");
      element.type = "button";
      element.textContent = label;
      element.addEventListener(
        "click",
        () => this.handle(action, allowDuringNavigation),
        {
          signal: events.signal,
        },
      );
      controls.append(element);
      return element;
    };
    for (const [label, action] of [
      [labels.first, "first"],
      [labels.previous, "previous"],
      [labels.next, "next"],
      [labels.last, "last"],
    ] as const)
      button(label, () => this.navigate(action));
    const jump = document.createElement("select");
    jump.setAttribute("aria-label", labels.jump);
    this.jump = jump;
    this.updateJump(query);
    jump.addEventListener(
      "change",
      () => this.handle(() => this.navigate("gotoPosition", jump.value)),
      { signal: events.signal },
    );
    controls.append(jump);
    button(labels.fullscreen, async () => {
      try {
        if (stage.matches(":fullscreen")) await document.exitFullscreen();
        else await stage.requestFullscreen();
      } catch (error) {
        throw new Error(`Fullscreen change failed: ${String(error)}`, {
          cause: error,
        });
      }
    });
    const presenter = button(labels.presenter, async () => {
      this.presenter = !this.presenter;
      presenter.setAttribute("aria-pressed", String(this.presenter));
      this.resize();
    });
    presenter.setAttribute("aria-pressed", "false");
    this.pause = button(labels.pause, () =>
      this.navigate(this.current?.paused ? "resume" : "pause"),
    );
    const rehearsing = this.current?.rehearsing === true;
    const chinese = labels.locale === "zh-CN";
    if (rehearsing) {
      button(
        chinese ? "\u91CD\u5F55\u5F53\u524D\u9875" : "Rerecord this slide",
        () => this.navigate("rehearseClear"),
      );
      button(
        chinese
          ? "\u4FDD\u5B58\u6392\u7EC3\u8BA1\u65F6"
          : "Save rehearsed timings",
        () => this.navigate("rehearseSave"),
      );
      button(
        chinese
          ? "\u653E\u5F03\u6392\u7EC3\u8BA1\u65F6"
          : "Discard rehearsed timings",
        () => this.end(),
        true,
      );
    } else {
      button(labels.end, () => this.end(), true);
      button(labels.saveInk, () => this.saveInk());
    }
    const elapsed = document.createElement("p"),
      started = performance.now();
    const tick = () => {
      const seconds = Math.floor(
        (rehearsing
          ? (this.current?.rehearsalMs ?? 0)
          : performance.now() - started) / 1000,
      );
      elapsed.textContent = `${labels.elapsed}: ${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
    };
    tick();
    this.timer = window.setInterval(() => {
      if (
        !rehearsing ||
        this.navigation ||
        this.framePending ||
        this.drawing?.animating ||
        this.current?.paused
      ) {
        tick();
        return;
      }
      void this.run(async () => {
        if (this.closed || this.navigation || !this.current?.active) return;
        this.current = await this.tick();
        tick();
      }).catch(this.report);
    }, 1000);
    const pages = document.createElement("div");
    Object.assign(pages.style, {
      display: "flex",
      gap: "12px",
      alignItems: "start",
    });
    for (const label of [labels.current, labels.next]) {
      const surface = new PresentationCanvas(),
        section = document.createElement("section"),
        title = document.createElement("h3");
      section.setAttribute("aria-label", label);
      section.style.minWidth = "0";
      section.style.flex = "1";
      title.textContent = label;
      section.append(title, surface.canvas);
      pages.append(section);
      this.surfaces.push(surface);
    }
    const text = document.createElement("p"),
      notes = document.createElement("pre");
    Object.assign(text.style, {
      position: "absolute",
      width: "1px",
      height: "1px",
      overflow: "hidden",
      clipPath: "inset(50%)",
    });
    text.setAttribute("aria-label", labels.current);
    notes.setAttribute("aria-label", labels.notes);
    notes.style.whiteSpace = "pre-wrap";
    this.text = text;
    this.notes = notes;
    this.links = document.createElement("div");
    dialog.append(controls, elapsed, pages, text, this.links, notes);
    stage.append(dialog);
    this.root.append(stage);
    dialog.addEventListener(
      "cancel",
      (event) => {
        event.preventDefault();
        this.handle(() => this.end(), true);
      },
      { signal: events.signal },
    );
    dialog.addEventListener(
      "keydown",
      (event) => {
        if (
          event.target instanceof HTMLSelectElement ||
          event.target instanceof HTMLInputElement ||
          event.altKey ||
          event.ctrlKey ||
          event.metaKey
        )
          return;
        const actions: Partial<
          Record<
            string,
            Exclude<
              PptxShowAction,
              "start" | "startSettings" | "rehearseStart" | "followLink"
            >
          >
        > = {
          ArrowRight: "next",
          ArrowDown: "next",
          PageDown: "next",
          ArrowLeft: "previous",
          ArrowUp: "previous",
          PageUp: "previous",
          Home: "first",
          End: "last",
        };
        const action = actions[event.key];
        if (action) {
          event.preventDefault();
          this.handle(() => this.navigate(action));
        } else if (
          (event.key === " " || event.key === "Enter") &&
          event.target === dialog
        ) {
          event.preventDefault();
          this.handle(() => this.navigate("next"));
        }
      },
      { signal: events.signal },
    );
    this.surfaces[0]!.canvas.addEventListener(
      "click",
      (event) => {
        if (this.inkInput?.consumeClick()) return;
        const canvas = this.surfaces[0]!.canvas,
          rect = canvas.getBoundingClientRect(),
          page = this.drawing?.regions[0];
        if (!page || rect.width <= 0 || rect.height <= 0) return;
        this.handle(() =>
          this.click(
            ((event.clientX - rect.left) * page.width) / rect.width,
            ((event.clientY - rect.top) * page.height) / rect.height,
          ),
        );
      },
      { signal: events.signal },
    );
    this.inkInput = new PresentationShowInk(
      this.surfaces[0]!.canvas,
      controls,
      dialog,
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
    );
    this.mediaInput = new PresentationShowMedia(
      this.client,
      controls,
      events.signal,
      labels,
      () => this.locale,
      (change) => this.media(change),
      () => {
        this.resize();
        this.scheduleFrame();
      },
    );
    window.addEventListener("resize", () => this.resize(), {
      signal: events.signal,
    });
    dialog.showModal();
    dialog.tabIndex = -1;
    dialog.focus();
  }
  private async paint(): Promise<void> {
    for (const surface of this.surfaces)
      surface.canvas.parentElement!.hidden = true;
    for (const surface of this.surfaces) await surface.prepareShow(this.client);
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
    const state = await this.tick();
    const changed = state.slide !== this.current?.slide;
    this.current = state;
    this.inkInput?.update(state);
    if (!state.active) {
      this.release();
      await this.restore();
      return;
    }
    if (changed)
      for (const surface of this.surfaces)
        await surface.prepareShow(this.client);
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
    await this.mediaInput?.update(this.current);
    this.count!.textContent = `${this.current.position + 1} / ${this.current.order.length}`;
    this.text!.textContent = this.current.text;
    this.updateJump(this.query());
    this.updateLinks();
    this.jump!.value = String(this.current.position);
    this.pause!.textContent = this.current.paused
      ? this.labels.resume
      : this.labels.pause;
    this.errorReason = "";
    this.renderFeedback();
    this.resize();
    if (!this.drawing.animating)
      for (const surface of this.surfaces)
        await surface.prepareShow(this.client);
  }
  private updateJump(query: PptxQuery): void {
    const key = JSON.stringify(this.current!.order);
    if (this.routeKey === key) return;
    this.routeKey = key;
    this.jump!.replaceChildren(
      ...this.current!.order.map((id, index) => {
        const option = document.createElement("option");
        option.value = String(index);
        option.textContent = `${index + 1}. ${query.slides.find((slide) => slide.id === id)!.title}`;
        return option;
      }),
    );
  }
  private updateLinks(): void {
    const links = this.drawing!.links,
      key = JSON.stringify([this.locale, links]);
    if (this.linksKey === key) return;
    this.linksKey = key;
    const focused = document.activeElement;
    const active =
      focused instanceof HTMLElement && this.links!.contains(focused)
        ? focused.dataset.linkId
        : undefined;
    this.links!.replaceChildren(
      ...links.map((link) => {
        if (link.external && !link.reason) {
          const anchor = document.createElement("a");
          anchor.href = link.external;
          anchor.target = "_blank";
          anchor.rel = "noopener noreferrer";
          anchor.textContent = link.label;
          anchor.dataset.linkId = link.id;
          return anchor;
        }
        const button = document.createElement("button");
        button.type = "button";
        button.textContent = link.label;
        button.disabled = !!link.reason;
        button.title = pptxReason(this.locale, link.reason);
        button.dataset.linkId = link.id;
        button.addEventListener("click", () =>
          this.handle(() => this.followLink(link.id)),
        );
        return button;
      }),
    );
    if (active !== undefined)
      (
        Array.from(this.links!.children).find(
          (node): node is HTMLElement =>
            node instanceof HTMLElement && node.dataset.linkId === active,
        ) ?? this.dialog
      )?.focus();
  }
  private scheduleFrame(): void {
    if (
      this.frame ||
      this.closed ||
      !this.current?.active ||
      (!this.drawing?.animating && !this.mediaInput?.animating)
    )
      return;
    this.frame = requestAnimationFrame(() => {
      this.frame = 0;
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
    });
  }
  private resize(): void {
    if (!this.drawing || !this.dialog) return;
    for (const [index, surface] of this.surfaces.entries()) {
      const holder = surface.canvas.parentElement!,
        page = this.drawing.regions[index];
      holder.hidden = !page || (index === 1 && !this.presenter);
      if (!page || holder.hidden) continue;
      const zoom = Math.max(
        0.25,
        Math.min(
          2,
          (holder.clientWidth * 72) / (96 * page.width),
          ((window.innerHeight - 240) * 72) / (96 * page.height),
        ),
      );
      surface.draw(
        this.drawing,
        index,
        zoom,
        index === 0 ? this.mediaInput?.sources(this.drawing) : undefined,
      );
      surface.canvas.style.maxWidth = "100%";
      surface.canvas.style.height = "auto";
    }
    this.notes!.hidden = !this.presenter;
  }
  private release(): void {
    cancelAnimationFrame(this.frame);
    this.frame = 0;
    this.listeners?.abort();
    this.inkInput = undefined;
    this.mediaInput = undefined;
    this.listeners = undefined;
    if (this.timer !== undefined) window.clearInterval(this.timer);
    this.timer = undefined;
    this.dialog?.close();
    this.dialog?.remove();
    this.dialog = undefined;
    this.error = undefined;
    this.errorReason = "";
    this.stage?.remove();
    this.stage = undefined;
    for (const surface of this.surfaces) surface.dispose();
    this.surfaces = [];
    this.drawing = undefined;
    this.current = undefined;
    this.links = undefined;
    this.linksKey = "";
    this.routeKey = "";
    this.presenter = false;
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
      this.release();
    }
  }
}

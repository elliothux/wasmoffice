import type { CanvasSurface } from "@wasmoffice/web-core/canvas-surface";
import { InkStrokeOverlay } from "@wasmoffice/web-core/marquee-ink-session";
import type { PresentationShowLabels } from "./presentation-show-labels.js";
import {
  ShowLaser,
  showNavigationKeys,
  showPoint,
  type ShowDirection,
  type ShowPoint,
} from "./presentation-show-viewport.js";

const audienceStyle = `
  :root { color-scheme: dark; background: #000; color: #eef0f5; font: 14px/1.45 system-ui, sans-serif; }
  body { margin: 0; overflow: hidden; }
  main, .projection { position: absolute; inset: 0; background: #000; }
  main:focus { outline: none; }
  main:fullscreen { width: 100%; height: 100%; }
  .projection { display: grid; place-items: center; overflow: hidden; }
  .projection > canvas { max-width: 100%; max-height: 100%; }
  [hidden] { display: none !important; }
  main[data-blank] .projection { visibility: hidden; }
  .controls { position: absolute; inset: auto 12px 12px; display: flex; justify-content: center; gap: 8px; }
  main:not([data-controls]) :is(.controls, .status),
  main[data-blank] :is(.controls, .status) { display: none; }
  .controls button, .status { border: 1px solid #373c48; border-radius: 8px; background: #1b1e25; color: inherit; }
  .controls button { min-height: 44px; padding: 6px 12px; font: inherit; cursor: pointer; }
  .controls button:hover { background: #2e3440; }
  .controls button:focus-visible { outline: 2px solid #a6c4ff; }
  .status { position: absolute; inset: 12px 12px auto; margin: 0 auto; width: fit-content; padding: 6px 12px; }
  .status:empty { display: none; }
`;

interface AudienceActions {
  closed(): void;
  changed(): void;
  navigate(direction: ShowDirection): void;
  click(point: ShowPoint): void;
  laser(point: ShowPoint | undefined): void;
  blackout(): void;
  poll(): void;
}

/** The popup has no script entry point, opener, worker, or document model. */
export class PresentationShowAudience {
  readonly surface: CanvasSurface;
  readonly holder: HTMLDivElement;
  readonly laser: ShowLaser;
  readonly ink: InkStrokeOverlay;
  readonly viewport: Window & typeof globalThis;
  private readonly document: Document;
  private readonly stage: HTMLElement;
  private readonly status: HTMLElement;
  private readonly events = new AbortController();
  private controlsTimer: number | undefined;
  private fullscreenPending = false;
  renderedLayout: number | undefined;

  constructor(
    popup: Window,
    source: CanvasSurface,
    labels: PresentationShowLabels,
    private readonly actions: AudienceActions,
  ) {
    const document = popup.document;
    const viewport = document.defaultView;
    if (!viewport || !document.body || popup.opener === null)
      throw new Error("Audience window is unavailable");
    popup.opener = null;
    this.document = document;
    this.viewport = viewport;
    document.documentElement.lang = labels.locale ?? "en";
    const policy = document.createElement("meta");
    policy.httpEquiv = "Content-Security-Policy";
    policy.content =
      "script-src 'none'; object-src 'none'; connect-src 'none'; base-uri 'none'; form-action 'none'";
    const title = document.createElement("title");
    const zh = labels.locale === "zh-CN";
    title.textContent = zh ? "观众放映窗口" : "Audience slideshow";
    document.head.replaceChildren(policy, title);
    const sheet = new viewport.CSSStyleSheet();
    sheet.replaceSync(audienceStyle);
    document.adoptedStyleSheets = [sheet];
    this.stage = document.createElement("main");
    this.stage.tabIndex = -1;
    this.stage.setAttribute("aria-label", title.textContent);
    this.stage.setAttribute("data-blank", "");
    this.holder = document.createElement("div");
    this.holder.className = "projection";
    this.surface = source.createImageView(document);
    const canvas = this.surface.canvas;
    canvas.hidden = true;
    this.holder.append(canvas);
    this.laser = new ShowLaser(canvas);
    this.ink = new InkStrokeOverlay(canvas);
    const controls = document.createElement("div");
    controls.className = "controls";
    const status = document.createElement("p");
    this.status = status;
    status.className = "status";
    status.setAttribute("role", "status");
    const fullscreen = document.createElement("button");
    fullscreen.type = "button";
    fullscreen.textContent = labels.fullscreen;
    controls.append(fullscreen);
    this.stage.append(this.holder, controls, status);
    document.body.replaceChildren(this.stage);
    this.stage.focus({ preventScroll: true });

    const { signal } = this.events;
    const options = { signal };
    const trusted = (event: Event) => event.isTrusted && this.valid;
    const toggleFullscreen = async () => {
      if (this.fullscreenPending) return;
      this.fullscreenPending = true;
      status.textContent = "";
      try {
        if (this.fullscreen) await this.leaveFullscreen();
        else await this.stage.requestFullscreen({ navigationUI: "hide" });
      } catch {
        if (this.valid) {
          status.textContent =
            labels.fullscreenUnavailable ??
            (zh
              ? "浏览器未允许全屏，可继续在窗口中放映。"
              : "Fullscreen is unavailable. You can continue in this window.");
          this.revealControls();
        }
      } finally {
        if (this.valid) this.stage.focus({ preventScroll: true });
        this.fullscreenPending = false;
      }
    };
    fullscreen.addEventListener(
      "click",
      (event) => {
        if (trusted(event)) void toggleFullscreen();
      },
      options,
    );
    fullscreen.addEventListener(
      "blur",
      () => {
        if (!this.fullscreenPending) this.revealControls();
      },
      options,
    );
    document.addEventListener(
      "fullscreenchange",
      () => {
        fullscreen.textContent = this.fullscreen
          ? (labels.exitFullscreen ?? (zh ? "退出全屏" : "Exit fullscreen"))
          : labels.fullscreen;
        if (this.fullscreen) this.hideControls();
        else this.revealControls();
        actions.changed();
      },
      options,
    );
    canvas.addEventListener(
      "click",
      (event) => {
        if (!trusted(event) || this.stage.hasAttribute("data-blank")) return;
        const point = showPoint(canvas, event);
        if (point) actions.click(point);
      },
      options,
    );
    this.stage.addEventListener(
      "pointermove",
      (event) => {
        if (
          trusted(event) &&
          (!this.fullscreen || event.clientY >= viewport.innerHeight - 72)
        )
          this.revealControls();
      },
      options,
    );
    canvas.addEventListener(
      "pointermove",
      (event) => {
        if (trusted(event) && !this.stage.hasAttribute("data-blank"))
          actions.laser(showPoint(canvas, event));
      },
      options,
    );
    canvas.addEventListener(
      "pointerleave",
      () => actions.laser(undefined),
      options,
    );
    document.addEventListener(
      "keydown",
      (event) => {
        if (!trusted(event) || event.altKey || event.ctrlKey || event.metaKey)
          return;
        const key = event.key.toLowerCase();
        if (key === "tab") this.revealControls();
        const direction =
          showNavigationKeys[event.key] ??
          (event.target === this.stage && (key === " " || key === "enter")
            ? "next"
            : undefined);
        if (direction) {
          event.preventDefault();
          actions.navigate(direction);
        } else if (key === "b" || key === "f") {
          event.preventDefault();
          if (key === "b") actions.blackout();
          else void toggleFullscreen();
        }
      },
      options,
    );
    viewport.addEventListener("pagehide", actions.closed, options);
    viewport.addEventListener("resize", actions.changed, options);
    document.addEventListener("visibilitychange", actions.changed, options);
    let dpr = viewport.devicePixelRatio;
    const monitor = viewport.setInterval(() => {
      if (this.valid && dpr !== viewport.devicePixelRatio) {
        dpr = viewport.devicePixelRatio;
        actions.changed();
      } else actions.poll();
    }, 120);
    signal.addEventListener("abort", () => viewport.clearInterval(monitor), {
      once: true,
    });
  }

  get valid(): boolean {
    if (this.events.signal.aborted || this.viewport.closed) return false;
    try {
      return this.viewport.document === this.document && this.stage.isConnected;
    } catch {
      return false;
    }
  }

  get fullscreen(): boolean {
    return this.document.fullscreenElement === this.stage;
  }

  leaveFullscreen(): Promise<void> {
    return this.fullscreen ? this.document.exitFullscreen() : Promise.resolve();
  }

  private revealControls(): void {
    if (this.stage.hasAttribute("data-blank")) return;
    this.stage.setAttribute("data-controls", "");
    this.viewport.clearTimeout(this.controlsTimer);
    this.controlsTimer = this.viewport.setTimeout(() => {
      if (
        !this.document.activeElement?.matches(".controls button:focus-visible")
      )
        this.hideControls();
    }, 2200);
  }

  private hideControls(): void {
    this.viewport.clearTimeout(this.controlsTimer);
    this.controlsTimer = undefined;
    this.stage.removeAttribute("data-controls");
    this.status.textContent = "";
  }

  blank(value: boolean): void {
    const wasBlank = this.stage.hasAttribute("data-blank");
    this.stage.toggleAttribute("data-blank", value);
    if (value) {
      this.hideControls();
      this.renderedLayout = undefined;
      this.laser.draw(undefined);
      this.ink.clear();
    } else if (wasBlank && !this.fullscreen) this.revealControls();
  }

  showFrame(id: number): void {
    this.renderedLayout = id;
    this.blank(false);
  }

  close(): void {
    const close = this.valid;
    this.events.abort();
    this.blank(true);
    this.surface.dispose();
    if (close) this.viewport.close();
  }
}

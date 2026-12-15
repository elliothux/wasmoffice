import type { CanvasSurface } from "@wasmoffice/web-core/canvas-surface";
import { PresentationShowAudience } from "./presentation-show-audience.js";
import type { PresentationShowHost } from "./presentation-show-host.js";
import type { PresentationShowLabels } from "./presentation-show-labels.js";
import type { ShowDirection, ShowPoint } from "./presentation-show-viewport.js";

interface DetailedScreen extends Screen, EventTarget {
  left: number;
  top: number;
  availLeft: number;
  availTop: number;
  devicePixelRatio: number;
  label: string;
}

interface ScreenDetails extends EventTarget {
  screens: readonly DetailedScreen[];
  currentScreen: DetailedScreen;
}

interface WindowManagement {
  getScreenDetails?: () => Promise<ScreenDetails>;
}

interface DisplayActions {
  changed(presenter: boolean, connected: boolean, localBlank: boolean): void;
  navigate(direction: ShowDirection): void;
  click(point: ShowPoint, layout: number | undefined): void;
  laser(point: ShowPoint | undefined): void;
  reschedule(): void;
  end(): void;
}

function box(view: Window) {
  const {
    screenX: x,
    screenY: y,
    outerWidth: width,
    outerHeight: height,
  } = view;
  return { x, y, width, height, right: x + width, bottom: y + height };
}

function onScreen(view: Window, screen: DetailedScreen): boolean {
  const b = box(view);
  const tolerance = 2;
  return (
    b.width > 0 &&
    b.height > 0 &&
    b.x >= screen.left - tolerance &&
    b.y >= screen.top - tolerance &&
    b.right <= screen.left + screen.width + tolerance &&
    b.bottom <= screen.top + screen.height + tolerance
  );
}

function screenGeometry(screen: DetailedScreen): string {
  const { left, top, width, height, devicePixelRatio, orientation } = screen;
  return [left, top, width, height, devicePixelRatio, orientation.angle].join(
    ",",
  );
}

function disjoint(a: Window, b: Window): boolean {
  const first = box(a),
    second = box(b);
  return (
    first.width > 0 &&
    first.height > 0 &&
    second.width > 0 &&
    second.height > 0 &&
    (first.right <= second.x ||
      second.right <= first.x ||
      first.bottom <= second.y ||
      second.bottom <= first.y)
  );
}

function placement(screen: DetailedScreen) {
  const width = Math.max(100, Math.floor(screen.availWidth * 0.84));
  const height = Math.max(100, Math.floor(screen.availHeight * 0.82));
  return {
    left: screen.availLeft + Math.floor((screen.availWidth - width) / 2),
    top: screen.availTop + Math.floor((screen.availHeight - height) / 2),
    width,
    height,
  };
}

function move(view: Window, screen: DetailedScreen): void {
  const { left, top, width, height } = placement(screen);
  view.resizeTo(width, height);
  view.moveTo(left, top);
}

/** Retains private presenter content only while the observed placement is valid. */
export class PresentationShowDisplay {
  private popup: PresentationShowAudience | undefined;
  private details: ScreenDetails | undefined;
  private screenEvents: AbortController | undefined;
  private pair: readonly [DetailedScreen, DetailedScreen] | undefined;
  private manual: string | undefined;
  private moving = false;
  private curtain = false;
  private black = false;
  private disposed = false;
  private readonly detect: HTMLButtonElement;
  private readonly select: HTMLSelectElement;
  private readonly open: HTMLButtonElement;
  private readonly swap: HTMLButtonElement;
  private readonly reveal: HTMLButtonElement;
  private readonly unblank: HTMLButtonElement;
  private readonly close: HTMLButtonElement;
  private readonly blackout: HTMLButtonElement;
  private readonly status: HTMLElement;
  private readonly zh: boolean;
  private readonly view: Window & WindowManagement;

  constructor(
    private readonly host: PresentationShowHost,
    panel: HTMLElement,
    private readonly source: CanvasSurface,
    private readonly labels: PresentationShowLabels,
    private readonly actions: DisplayActions,
  ) {
    this.view = host.viewport;
    this.zh = labels.locale === "zh-CN";
    const doc = panel.ownerDocument;
    const { signal } = host.events;
    const t = this.t.bind(this);
    const heading = doc.createElement("h2");
    heading.textContent = t("双屏放映", "Dual-screen slideshow");
    const controls = doc.createElement("div");
    controls.className = "show-panel-actions";
    const button = (text: string, action: () => void) => {
      const element = doc.createElement("button");
      element.type = "button";
      element.textContent = text;
      element.addEventListener("click", action, { signal });
      controls.append(element);
      return element;
    };
    this.detect = button(
      t("选择显示器", "Detect displays"),
      () => void this.detectScreens(),
    );
    this.detect.hidden = !this.view.getScreenDetails;
    this.select = doc.createElement("select");
    this.select.hidden = true;
    this.select.setAttribute("aria-label", t("观众显示器", "Audience display"));
    controls.append(this.select);
    this.open = button("", () => {
      if (this.popup) void this.place();
      else this.openAudience();
    });
    this.swap = button(
      t("交换显示器", "Swap displays"),
      () => void this.swapDisplays(),
    );
    this.reveal = button(
      t(
        "确认位置并显示演讲者视图",
        "Confirm placement and show presenter view",
      ),
      () => this.confirmPlacement(),
    );
    this.unblank = button(
      t("恢复观众画面", "Resume audience projection"),
      () => {
        this.curtain = false;
        this.refresh();
      },
    );
    this.close = button(t("关闭观众窗口", "Close audience window"), () =>
      this.disconnect(),
    );
    this.blackout = button("", this.toggleBlackout);
    this.blackout.setAttribute("aria-keyshortcuts", "B");
    this.status = doc.createElement("p");
    this.status.className = "show-display-status";
    this.status.setAttribute("role", "status");
    panel.append(heading, controls, this.status);
    const timer = host.viewport.setInterval(this.poll, 120);
    host.viewport.addEventListener(
      "pagehide",
      () => {
        this.dispose();
        actions.end();
      },
      { signal },
    );
    signal.addEventListener(
      "abort",
      () => {
        host.viewport.clearInterval(timer);
        this.dispose();
      },
      { once: true },
    );
    this.refresh();
  }

  get audience(): PresentationShowAudience | undefined {
    return this.popup?.valid ? this.popup : undefined;
  }

  get projecting(): boolean {
    return !!this.audience && !this.curtain && !this.black;
  }

  private t(zh: string, en: string): string {
    return this.zh ? zh : en;
  }

  private note(zh: string, en: string): void {
    this.status.textContent = this.t(zh, en);
  }

  private refresh(): void {
    const open = !!this.popup;
    this.open.textContent = open
      ? this.t("移至所选显示器", "Move to selected display")
      : this.t("打开观众窗口", "Open audience window");
    this.open.hidden = open && this.select.hidden;
    this.open.disabled = this.moving;
    this.select.disabled = this.moving;
    this.swap.hidden = !open || !this.pair;
    this.swap.disabled = this.moving;
    this.reveal.hidden = !open || !!this.pair || !!this.manual;
    this.reveal.disabled = this.moving;
    this.unblank.hidden = !this.curtain || this.moving;
    this.close.hidden = !open;
    this.blackout.textContent = this.black
      ? this.t("恢复画面", "Resume projection")
      : this.t("黑屏", "Black screen");
    this.blackout.setAttribute("aria-pressed", String(this.black));
    if (this.curtain || this.black) this.popup?.blank(true);
    this.actions.changed(
      !!this.pair || !!this.manual,
      open,
      this.curtain || (!open && this.black),
    );
  }

  private selectedScreen(): DetailedScreen | undefined {
    return this.details?.screens.find(
      (screen, index) =>
        String(index) === this.select.value &&
        screen !== this.details?.currentScreen,
    );
  }

  private updateScreens(): void {
    const selected = this.selectedScreen();
    const { ownerDocument: doc } = this.select;
    const screens = this.details?.screens ?? [];
    this.select.replaceChildren(
      ...screens.flatMap((screen, index) => {
        if (screen === this.details?.currentScreen) return [];
        const label =
          screen.label || `${this.t("显示器", "Display")} ${index + 1}`;
        const option = doc.createElement("option");
        option.value = String(index);
        option.textContent = `${label} · ${screen.width} × ${screen.height}`;
        option.selected = screen === selected;
        return [option];
      }),
    );
    this.select.hidden = !this.select.options.length;
  }

  private async detectScreens(): Promise<void> {
    if (!this.view.getScreenDetails || this.detect.disabled) return;
    this.detect.disabled = true;
    try {
      const details = await this.view.getScreenDetails();
      if (this.disposed) return;
      this.details = details;
      this.screenEvents?.abort();
      this.screenEvents = new AbortController();
      const options = { signal: this.screenEvents.signal };
      const observed = () =>
        new Map(
          details.screens.map((screen) => [screen, screenGeometry(screen)]),
        );
      let geometry = observed();
      let current = details.currentScreen;
      const change = () => {
        const next = observed();
        // Fullscreen can hide the Dock without changing either window's display.
        const moved =
          current !== details.currentScreen ||
          next.size !== geometry.size ||
          [...next].some(([screen, bounds]) => geometry.get(screen) !== bounds);
        geometry = next;
        current = details.currentScreen;
        this.updateScreens();
        if (this.popup && !this.moving) {
          if (moved) this.protect();
          else this.poll();
        } else this.refresh();
      };
      const listen = () => {
        for (const screen of details.screens)
          screen.addEventListener("change", change, options);
      };
      listen();
      details.addEventListener("currentscreenchange", change, options);
      details.addEventListener(
        "screenschange",
        () => {
          listen();
          change();
        },
        options,
      );
      this.updateScreens();
      this.note(
        this.select.hidden
          ? "只有一个显示器。可继续单屏放映，或手动打开观众窗口。"
          : "选择观众显示器，再打开或移动观众窗口。",
        this.select.hidden
          ? "One display is available. You can present on this display or open an audience window manually."
          : "Choose the audience display, then open or move the audience window.",
      );
      this.poll();
    } catch {
      if (!this.disposed)
        this.note(
          "浏览器未允许选择显示器。仍可打开并手动拖动观众窗口。",
          "Display access is unavailable. You can still open and drag the audience window.",
        );
    } finally {
      this.detect.disabled = false;
      if (!this.disposed) this.refresh();
    }
  }

  private openAudience(): void {
    if (this.disposed || this.popup) return;
    const screen = this.selectedScreen();
    const bounds = screen ? placement(screen) : undefined;
    const features = bounds
      ? Object.entries(bounds)
          .map(([key, value]) => `${key}=${value}`)
          .join(",")
      : "width=960,height=640";
    let child: Window | null = null;
    try {
      child = this.view.open("about:blank", "_blank", `popup,${features}`);
      if (!child) throw new Error("Popup blocked");
      const audience: PresentationShowAudience = new PresentationShowAudience(
        child,
        this.source,
        this.labels,
        {
          closed: () => {
            if (this.popup === audience) this.disconnect();
          },
          changed: () => {
            if (this.popup !== audience) return;
            this.poll();
            this.actions.reschedule();
          },
          navigate: (direction) => {
            if (this.audience === audience && !this.curtain)
              this.actions.navigate(direction);
          },
          click: (point) => {
            if (this.audience === audience && !this.curtain && !this.black)
              this.actions.click(point, audience.renderedLayout);
          },
          laser: (point) => {
            if (this.audience === audience && !this.curtain && !this.black)
              this.actions.laser(point);
          },
          blackout: () => {
            if (this.audience === audience && !this.curtain)
              this.toggleBlackout();
          },
          poll: () => {
            if (this.popup === audience) this.poll();
          },
        },
      );
      this.popup = audience;
      this.actions.reschedule();
      if (screen) void this.place();
      else {
        this.note(
          "将观众窗口拖到另一台显示器。确认位置后可显示备注。",
          "Drag the audience window to another display. Confirm its placement to show notes.",
        );
        this.refresh();
      }
    } catch {
      child?.close();
      this.note(
        "无法打开观众窗口。检查弹窗和嵌入权限，或继续单屏放映。",
        "Could not open the audience window. Check popup and embed permissions or continue on one screen.",
      );
      this.refresh();
    }
  }

  private readonly toggleBlackout = (): void => {
    if (this.disposed) return;
    this.black = !this.black;
    this.refresh();
  };

  blackoutProjection(): void {
    this.toggleBlackout();
  }

  hidePresenter(): void {
    this.pair = this.manual = undefined;
    this.refresh();
  }

  private protect(): void {
    if (this.curtain) return;
    this.pair = this.manual = undefined;
    this.curtain = true;
    this.refresh();
    this.note(
      "显示器位置已改变。画面已遮黑，备注已隐藏。请重新放置或确认窗口位置。",
      "Display placement changed. Projection is blank and notes are hidden. Move the window or confirm placement.",
    );
  }

  private matches(
    audience: PresentationShowAudience,
    pair: readonly [DetailedScreen, DetailedScreen],
  ): boolean {
    return (
      this.details?.currentScreen === pair[0] &&
      pair.every((screen) => this.details?.screens.includes(screen)) &&
      // On macOS, screenX and outerWidth can still describe the window behind fullscreen.
      (this.host.ownsFullscreen || onScreen(this.view, pair[0])) &&
      onScreen(audience.viewport, pair[1])
    );
  }

  private positionKey(audience: PresentationShowAudience): string {
    return JSON.stringify([box(this.view), box(audience.viewport)]);
  }

  readonly poll = (): void => {
    if (this.disposed || !this.popup) return;
    const audience = this.audience;
    if (!audience) {
      this.disconnect();
      return;
    }
    if (
      !this.moving &&
      ((this.pair && !this.matches(audience, this.pair)) ||
        (this.manual && this.manual !== this.positionKey(audience)))
    )
      this.protect();
  };

  private confirmPlacement(): void {
    const audience = this.audience;
    if (!audience || this.moving) return;
    const host = this.details?.currentScreen;
    const target = this.details?.screens.find(
      (screen) => screen !== host && onScreen(audience.viewport, screen),
    );
    if (host && target && this.matches(audience, [host, target]))
      this.pair = [host, target];
    else if (!this.details && disjoint(this.view, audience.viewport))
      this.manual = this.positionKey(audience);
    else {
      this.note(
        "请把两个窗口完整放在不同的显示器上，再确认位置。",
        "Place both windows fully on separate displays, then confirm placement.",
      );
      return;
    }
    this.curtain = false;
    this.note("观众窗口已连接。", "Audience window connected.");
    this.refresh();
  }

  private beginMove(): void {
    this.moving = true;
    this.pair = this.manual = undefined;
    this.curtain = true;
    this.refresh();
  }

  private async finishMove(
    audience: PresentationShowAudience,
    pair: readonly [DetailedScreen, DetailedScreen],
  ): Promise<boolean> {
    let position: string | undefined;
    let stable = 0;
    for (
      let attempt = 0;
      attempt < 22 && this.audience === audience;
      attempt++
    ) {
      // Leaving a fullscreen Space can restore the old popup bounds after moveTo.
      if (!onScreen(audience.viewport, pair[1]))
        move(audience.viewport, pair[1]);
      if (this.matches(audience, pair)) {
        const next = this.positionKey(audience);
        stable = next === position ? stable + 1 : 0;
        position = next;
        if (stable >= 3) {
          this.pair = pair;
          this.curtain = false;
          return true;
        }
      } else stable = 0;
      await new Promise<void>((resolve) =>
        this.host.viewport.setTimeout(resolve, 120),
      );
    }
    return false;
  }

  private moveFailed(): void {
    this.note(
      "浏览器未能将窗口放到所选显示器。请手动放置观众窗口，再确认位置。",
      "The browser could not place the windows. Move the audience window manually and confirm placement.",
    );
  }

  private async place(): Promise<void> {
    const screen = this.selectedScreen(),
      host = this.details?.currentScreen,
      audience = this.audience;
    if (!screen || !host || !audience || this.moving) return;
    this.beginMove();
    try {
      await audience.leaveFullscreen();
      if (this.audience !== audience) return;
      move(audience.viewport, screen);
      if (await this.finishMove(audience, [host, screen]))
        this.note("观众窗口已连接。", "Audience window connected.");
      else if (this.audience === audience) this.moveFailed();
    } catch {
      if (this.audience === audience) this.moveFailed();
    } finally {
      if (this.audience === audience) {
        this.moving = false;
        this.refresh();
      }
    }
  }

  private async swapDisplays(): Promise<void> {
    const pair = this.pair,
      audience = this.audience;
    if (!pair || !audience || this.moving) return;
    this.beginMove();
    try {
      await audience.leaveFullscreen();
      if (this.audience !== audience) return;
      move(audience.viewport, pair[0]);
      await this.host.fullscreenOn(pair[1]);
      if (await this.finishMove(audience, [pair[1], pair[0]]))
        this.note("已交换显示器。", "Displays swapped.");
    } catch {
      // Some browsers ignore the target screen even while reporting fullscreen.
    } finally {
      if (this.audience === audience) {
        if (!this.pair) {
          if (this.host.ownsFullscreen) await this.host.toggleFullscreen();
          this.note(
            "请将演讲者窗口拖到原观众屏幕，再确认两个窗口的位置。",
            "Drag the presenter window to the former audience display, then confirm both window positions.",
          );
        }
        this.moving = false;
        this.refresh();
      }
    }
  }

  private disconnect(): void {
    const audience = this.popup;
    this.popup = undefined;
    this.pair = this.manual = undefined;
    this.moving = this.curtain = false;
    audience?.close();
    if (this.disposed) return;
    this.note(
      "观众窗口已关闭，可重新打开。",
      "Audience window closed. You can reopen it.",
    );
    this.refresh();
    this.actions.reschedule();
  }

  dispose(): void {
    if (this.disposed) return;
    this.disposed = true;
    this.screenEvents?.abort();
    this.disconnect();
  }

  projectionFailed(): void {
    this.protect();
    this.note(
      "观众画面绘制失败。可恢复画面，或关闭后重新打开观众窗口。",
      "Could not draw the audience projection. Resume projection or reopen the audience window.",
    );
  }
}

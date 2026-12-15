import type {
  PptxQuery,
  PptxShowAction,
  PptxShowLayout,
  PptxShowState,
} from "../core/pptx.js";
import { pptxReason } from "./presentation-messages.js";
import {
  setShowButton,
  showIcon,
  type ShowIcon,
} from "./presentation-show-controls.js";
import { PresentationShowHost } from "./presentation-show-host.js";
import type { PresentationShowLabels } from "./presentation-show-labels.js";
import { showStyles } from "./presentation-show-style.js";
import { showNavigationKeys } from "./presentation-show-viewport.js";

type ViewAction = Exclude<
  PptxShowAction,
  "start" | "startSettings" | "rehearseStart"
>;

interface ViewActions {
  navigate(action: ViewAction, argument?: string): void;
  end(): void;
  saveInk(): void;
  resize(): void;
  blackout(): void;
  laser(): void;
  connected(): boolean;
  hidePresenter(): void;
}

interface ShowPanel {
  section: HTMLElement;
  trigger: HTMLButtonElement;
}

function setText(element: HTMLElement, value: string): void {
  if (element.textContent !== value) element.textContent = value;
}

export class PresentationShowView {
  readonly host: PresentationShowHost;
  readonly ink: HTMLDivElement;
  readonly media: HTMLDivElement;
  readonly holders: HTMLDivElement[] = [];
  readonly pen: HTMLButtonElement;
  readonly displays: HTMLElement;
  readonly laser: HTMLButtonElement;
  readonly openDisplays: () => void;
  readonly setDisplayMode: (
    presenter: boolean,
    connected: boolean,
    blank: boolean,
  ) => void;
  private readonly fullscreen: HTMLButtonElement;
  private readonly count: HTMLElement;
  private readonly presenterCount: HTMLElement;
  private readonly jumpList: HTMLElement;
  private readonly jump: ShowPanel;
  private activePanel: ShowPanel | undefined;
  private readonly pause: HTMLButtonElement;
  private readonly elapsed: HTMLElement;
  private readonly reading: HTMLElement;
  private readonly notes: HTMLElement;
  private readonly noNext: HTMLElement;
  private readonly feedback: HTMLElement;
  private readonly fullscreenFeedback: HTMLElement;
  private readonly links: HTMLDivElement;
  private readonly rail: HTMLElement;
  private readonly animationStatus: HTMLElement;
  private routeKey = "";
  private linksKey = "";
  private hide = 0;
  private noticeTimer = 0;
  private paused = false;
  private presenting = false;
  private position = -1;
  private noteText = "";

  constructor(
    root: HTMLElement,
    canvases: readonly [HTMLCanvasElement, HTMLCanvasElement],
    private readonly labels: PresentationShowLabels,
    rehearsing: boolean,
    private readonly actions: ViewActions,
  ) {
    const document = root.ownerDocument;
    const element = <K extends keyof HTMLElementTagNameMap>(
      tag: K,
      name?: string,
    ) => {
      const node = document.createElement(tag);
      if (name) node.className = name;
      return node;
    };
    const zh = labels.locale === "zh-CN";
    const projection =
      labels.projection ?? (zh ? "返回投影" : "Back to projection");
    const more =
      labels.more ?? (zh ? "更多放映操作" : "More slideshow actions");
    const jumpHint =
      labels.jumpHint ??
      (zh
        ? "右键单击可打开跳页面板"
        : "Right-click to open the slide navigator");
    const exitFullscreen =
      labels.exitFullscreen ?? (zh ? "退出全屏" : "Exit fullscreen");
    const fullscreenUnavailable =
      labels.fullscreenUnavailable ??
      (zh
        ? "浏览器未允许全屏。你可以继续放映，或检查窗口和嵌入权限后重试。"
        : "Fullscreen is unavailable. Continue presenting, or check the window and embed permissions and try again.");
    this.host = new PresentationShowHost(
      root,
      labels.title,
      showStyles,
      actions.end,
      (active) => {
        const label = active ? exitFullscreen : labels.fullscreen;
        setShowButton(
          this.fullscreen,
          label,
          active ? "windowed" : "fullscreen",
        );
        this.fullscreen.dataset.tip = label;
        this.fullscreen.setAttribute("aria-pressed", String(active));
        if (active) this.fullscreenFeedback.textContent = "";
        actions.resize();
      },
      () => {
        this.fullscreenFeedback.textContent = "";
        this.notify(this.fullscreenFeedback, fullscreenUnavailable);
      },
      actions.connected,
    );
    const { content, stage, events } = this.host;
    const options = { signal: events.signal };
    stage.toggleAttribute("data-rehearsing", rehearsing);

    const header = element("header", "show-header");
    const identity = element("div", "show-presenter-identity");
    const title = element("h2");
    title.textContent = labels.presenter;
    title.hidden = rehearsing;
    const visibility = element("p", "show-presenter-hint");
    visibility.id = "show-presenter-visibility";
    visibility.textContent =
      labels.presenterVisibility ??
      (zh
        ? "备注会显示在当前屏幕上"
        : "Speaker notes are visible on this screen");
    visibility.hidden = true;
    identity.append(title, visibility);
    const clock = element("div", "show-clock");
    const elapsedLabel = element("span");
    elapsedLabel.textContent = labels.elapsed;
    this.elapsed = element("span", "show-clock-value");
    clock.append(elapsedLabel, this.elapsed);
    header.append(identity, clock);
    this.reading = element("p", "show-reading");
    this.reading.setAttribute("aria-label", labels.current);

    const workspace = element("div", "show-workspace");
    const sidebar = element("div", "show-sidebar");
    sidebar.hidden = true;
    const slide = (
      index: number,
      label: string,
      name: string,
      position?: HTMLElement,
    ) => {
      const section = element("section", name);
      const caption = element("div", "show-slide-caption");
      const heading = element("h2");
      heading.textContent = label;
      caption.append(heading);
      if (position) caption.append(position);
      section.setAttribute("aria-label", label);
      const fit = element("div", "slide-fit");
      const canvas = canvases[index]!;
      canvas.hidden = true;
      fit.append(canvas);
      section.append(caption, fit);
      this.holders.push(fit);
      return section;
    };
    this.presenterCount = element("span", "show-presenter-count");
    const current = slide(
      0,
      labels.current,
      "show-current",
      this.presenterCount,
    );
    current.title = jumpHint;
    const next = slide(1, labels.next, "show-next");
    this.noNext = element("p");
    this.noNext.textContent =
      labels.noNext ?? (zh ? "没有下一页" : "No next slide");
    this.holders[1]!.append(this.noNext);
    const notes = element("section", "show-notes");
    const notesHeader = element("div", "show-slide-caption");
    const notesTitle = element("h2");
    notesTitle.textContent = labels.notes;
    const notesSize = element("select");
    const notesSizeLabel = zh ? "备注字号" : "Speaker notes text size";
    notesSize.setAttribute("aria-label", notesSizeLabel);
    notesSize.title = notesSizeLabel;
    for (const size of ["", "16px", "20px", "24px", "28px"]) {
      const option = element("option");
      option.value = size;
      option.textContent = size || (zh ? "自动" : "Auto");
      notesSize.append(option);
    }
    this.notes = element("pre");
    this.notes.setAttribute("aria-label", labels.notes);
    this.notes.tabIndex = 0;
    notesSize.addEventListener(
      "change",
      () => (this.notes.style.fontSize = notesSize.value),
      options,
    );
    notesHeader.append(notesTitle, notesSize);
    notes.append(notesHeader, this.notes);
    sidebar.append(next, notes);
    workspace.append(current, sidebar);

    this.rail = element("div", "show-rail");
    const main = element("div", "show-toolbar");
    main.setAttribute("role", "group");
    main.setAttribute("aria-label", labels.title);
    const navigation = element("div", "show-control-group");
    const tools = element("div", "show-control-group");
    this.ink = element("div", "show-ink-controls");
    this.media = element("div", "show-media");
    this.links = element("div", "show-links");
    this.feedback = element("p", "show-feedback");
    this.feedback.setAttribute("role", "alert");
    this.fullscreenFeedback = element("p", "show-feedback");
    this.fullscreenFeedback.setAttribute("role", "status");
    this.animationStatus = element("p", "show-feedback");
    this.animationStatus.setAttribute("role", "status");
    const notices = element("div", "show-notices");
    notices.append(
      this.fullscreenFeedback,
      this.animationStatus,
      this.feedback,
    );
    main.append(navigation, tools);
    this.rail.append(main);
    const button = (
      holder: HTMLElement,
      label: string,
      invoke: () => void,
      name?: string,
      icon?: ShowIcon,
      text?: string,
    ) => {
      const button = element("button", name);
      button.type = "button";
      setShowButton(button, label, icon, text);
      if (icon && !text && holder.className === "show-control-group")
        button.dataset.tip = label;
      button.addEventListener("click", invoke, options);
      holder.append(button);
      return button;
    };
    const panel = (
      id: string,
      label: string,
      modifier: string,
      trigger: HTMLButtonElement,
    ) => {
      const section = element("section", `show-panel ${modifier}`);
      section.id = id;
      section.setAttribute("aria-label", label);
      section.hidden = true;
      trigger.setAttribute("aria-expanded", "false");
      trigger.setAttribute("aria-controls", id);
      this.rail.append(section);
      return { section, trigger };
    };
    const previous = button(
      navigation,
      labels.previous,
      () => {
        this.closePanel(false);
        actions.navigate("previous");
      },
      "show-icon-button",
      "previous",
    );
    previous.dataset.tip = `${labels.previous} (←, ↑, Page Up)`;
    previous.setAttribute("aria-keyshortcuts", "ArrowLeft ArrowUp PageUp");
    this.count = element("span", "show-count-value");
    this.count.setAttribute("aria-live", "polite");
    const jumpTrigger = button(
      navigation,
      labels.jump,
      () => {
        if (this.activePanel === this.jump) this.closePanel();
        else this.openJump();
      },
      "show-counter",
    );
    jumpTrigger.dataset.tip = labels.jump;
    jumpTrigger.replaceChildren(this.count, showIcon(document, "up"));
    this.jump = panel("show-jump", labels.jump, "show-jump", jumpTrigger);
    const jumpHeader = element("header", "show-panel-header");
    const jumpTitle = element("h2");
    jumpTitle.textContent = labels.jump;
    const endpoints = element("div", "show-endpoints");
    const move = (action: ViewAction, argument?: string) => {
      this.closePanel();
      actions.navigate(action, argument);
    };
    button(endpoints, labels.first, () => move("first"));
    button(endpoints, labels.last, () => move("last"));
    jumpHeader.append(jumpTitle, endpoints);
    this.jumpList = element("ul", "show-slide-list");
    this.jumpList.addEventListener(
      "click",
      (event) => {
        const target = event.target;
        if (!(target instanceof Element)) return;
        const position =
          target.closest<HTMLButtonElement>("button")?.dataset.position;
        if (position !== undefined) move("gotoPosition", position);
      },
      options,
    );
    this.jump.section.append(jumpHeader, this.jumpList);
    const nextSlide = button(
      navigation,
      labels.next,
      () => {
        this.closePanel(false);
        actions.navigate("next");
      },
      "show-icon-button",
      "next",
    );
    nextSlide.dataset.tip = `${labels.next} (→, ↓, Page Down)`;
    nextSlide.setAttribute(
      "aria-keyshortcuts",
      "ArrowRight ArrowDown PageDown",
    );
    this.pen = button(
      tools,
      labels.pen,
      () => this.closePanel(false),
      "show-icon-button",
      "pen",
    );
    this.fullscreen = button(
      tools,
      labels.fullscreen,
      () => {
        this.closePanel(false);
        void this.host.toggleFullscreen();
      },
      "show-icon-button",
      "fullscreen",
    );
    this.fullscreen.setAttribute("aria-pressed", "false");
    const moreTrigger = button(
      tools,
      more,
      () => {
        if (this.activePanel === morePanel) this.closePanel();
        else this.openPanel(morePanel, this.pause);
      },
      "show-icon-button",
      "more",
    );
    const morePanel = panel("show-more", more, "show-more", moreTrigger);
    let connected = false;
    const applyPresenter = (presenter: boolean) => {
      this.presenting = presenter;
      stage.toggleAttribute("data-presenter", presenter);
      title.hidden = rehearsing && !presenter;
      visibility.hidden = !presenter;
      sidebar.hidden = !presenter;
      returnToProjection.hidden = !presenter;
      presenterEntry.hidden = presenter || connected;
      setText(this.notes, presenter ? this.noteText : "");
      this.notes.scrollTop = 0;
    };
    const updatePresenter = (presenter: boolean) => {
      this.closePanel(false);
      applyPresenter(presenter);
      (presenter ? returnToProjection : moreTrigger).focus({
        preventScroll: true,
      });
      this.reveal();
      actions.resize();
    };
    const returnToProjection = button(
      header,
      projection,
      () => {
        if (connected) actions.hidePresenter();
        updatePresenter(false);
      },
      "show-return",
      "projection",
      projection,
    );
    returnToProjection.hidden = true;
    button(
      main,
      rehearsing
        ? zh
          ? "放弃排练计时"
          : "Discard rehearsed timings"
        : labels.end,
      actions.end,
      "show-end",
      "stop",
      rehearsing
        ? zh
          ? "放弃"
          : "Discard"
        : (labels.endShort ?? (zh ? "结束" : "End show")),
    );
    const commands = element("div", "show-panel-actions");
    this.pause = button(
      commands,
      labels.pause,
      () => actions.navigate(this.paused ? "resume" : "pause"),
      undefined,
      "pause",
      labels.pause,
    );
    const presenterEntry = button(
      commands,
      labels.presenter,
      () => updatePresenter(true),
      undefined,
      "presenter",
      labels.presenter,
    );
    presenterEntry.setAttribute("aria-describedby", visibility.id);
    presenterEntry.title = visibility.textContent;
    const inkSection = element("section", "show-panel-section");
    const inkTitle = element("h2");
    inkTitle.textContent = labels.inkOptions ?? (zh ? "墨迹" : "Ink");
    inkSection.append(inkTitle, this.ink);
    this.laser = button(commands, zh ? "激光笔" : "Laser pointer", () => {
      actions.laser();
      this.closePanel();
    });
    this.laser.setAttribute("aria-pressed", "false");
    this.laser.setAttribute("aria-keyshortcuts", "L");
    this.displays = element("section", "show-panel-section");
    this.openDisplays = () => {
      const first = this.displays.querySelector<HTMLElement>(
        "button:not([hidden])",
      );
      this.openPanel(morePanel, first ?? this.pause);
      first?.scrollIntoView({ block: "nearest" });
    };
    this.setDisplayMode = (presenter, open, blank) => {
      const wasConnected = connected;
      connected = open;
      if ((open || wasConnected) && presenter !== this.presenting)
        applyPresenter(presenter);
      presenterEntry.hidden = connected || this.presenting;
      stage.toggleAttribute("data-blank", blank);
      if (blank && this.activePanel === this.jump) this.closePanel(false);
    };
    if (rehearsing) {
      button(commands, zh ? "重录当前页" : "Rerecord this slide", () =>
        actions.navigate("rehearseClear"),
      );
      button(commands, zh ? "保存排练计时" : "Save rehearsed timings", () =>
        actions.navigate("rehearseSave"),
      );
    } else button(this.ink, labels.saveInk, actions.saveInk);
    const linkSection = element(
      "section",
      "show-panel-section show-link-section",
    );
    const linkTitle = element("h2");
    linkTitle.textContent = labels.links ?? (zh ? "幻灯片链接" : "Slide links");
    linkSection.append(linkTitle, this.links);
    morePanel.section.append(
      commands,
      this.displays,
      inkSection,
      this.media,
      linkSection,
    );
    content.append(header, workspace, this.reading, notices, this.rail);

    stage.addEventListener("pointermove", this.reveal, options);
    stage.addEventListener("pointerdown", this.reveal, options);
    stage.addEventListener("focusin", this.reveal, options);
    stage.addEventListener("focusout", this.reveal, options);
    this.rail.addEventListener("pointerleave", this.reveal, options);
    current.addEventListener(
      "contextmenu",
      (event) => {
        event.preventDefault();
        this.openJump();
      },
      options,
    );
    stage.addEventListener(
      "pointerdown",
      (event) => {
        if (
          this.activePanel &&
          event.button === 0 &&
          event.composedPath().includes(workspace)
        ) {
          event.preventDefault();
          event.stopPropagation();
        }
      },
      { capture: true, signal: events.signal },
    );
    stage.addEventListener(
      "click",
      (event) => {
        if (this.activePanel && event.composedPath().includes(workspace)) {
          this.closePanel();
          event.preventDefault();
          event.stopPropagation();
        }
      },
      { capture: true, signal: events.signal },
    );
    stage.addEventListener(
      "keydown",
      (event) => {
        this.reveal();
        if (
          this.activePanel &&
          event.key === "Escape" &&
          !event.defaultPrevented
        ) {
          this.closePanel();
          event.preventDefault();
          return;
        }
        if (
          event.defaultPrevented ||
          event.altKey ||
          event.ctrlKey ||
          event.metaKey
        )
          return;
        if (
          event.key === "ContextMenu" ||
          (event.shiftKey && event.key === "F10")
        ) {
          event.preventDefault();
          this.openJump();
          return;
        }
        const target = event.composedPath()[0];
        if (
          target instanceof Element &&
          target.closest("input,select,textarea,pre,.show-panel")
        )
          return;
        const key = event.key.toLowerCase();
        if (key === "b" || key === "l") {
          event.preventDefault();
          if (key === "b") actions.blackout();
          else actions.laser();
          return;
        }
        const action =
          showNavigationKeys[event.key] ??
          ((event.key === " " || event.key === "Enter") &&
          !(target instanceof Element && target.closest("button,a"))
            ? "next"
            : undefined);
        if (action) {
          event.preventDefault();
          actions.navigate(action);
        }
      },
      { capture: true, signal: events.signal },
    );
    const observer = new ResizeObserver(actions.resize);
    for (const holder of this.holders) observer.observe(holder);
    this.host.viewport.addEventListener("resize", actions.resize, options);
    events.signal.addEventListener(
      "abort",
      () => {
        this.host.viewport.clearTimeout(this.hide);
        this.host.viewport.clearTimeout(this.noticeTimer);
        observer.disconnect();
      },
      { once: true },
    );
  }

  private openPanel(panel: ShowPanel, focus: HTMLElement): void {
    this.closePanel(false);
    this.activePanel = panel;
    panel.section.hidden = false;
    panel.trigger.setAttribute("aria-expanded", "true");
    focus.focus();
    this.reveal();
  }

  private openJump(): void {
    const position = this.jumpList.querySelector<HTMLElement>(
      "[aria-current=true]",
    );
    this.openPanel(
      this.jump,
      position ?? this.jump.section.querySelector("button")!,
    );
  }

  private closePanel(restore = true): void {
    const panel = this.activePanel;
    if (!panel) return;
    this.activePanel = undefined;
    panel.section.hidden = true;
    panel.trigger.setAttribute("aria-expanded", "false");
    if (restore) panel.trigger.focus({ preventScroll: true });
    this.reveal();
  }

  readonly reveal = (): void => {
    const { stage, viewport } = this.host;
    stage.setAttribute("data-controls", "");
    viewport.clearTimeout(this.hide);
    this.hide = viewport.setTimeout(() => {
      if (this.activePanel || this.rail.matches(":hover, :has(:focus-visible)"))
        return;
      stage.removeAttribute("data-controls");
    }, 3500);
  };

  update(state: PptxShowState, query: PptxQuery, locale?: string): void {
    const route = JSON.stringify(state.order);
    const routeChanged = route !== this.routeKey;
    if (routeChanged) {
      this.routeKey = route;
      const titles = new Map(query.slides.map(({ id, title }) => [id, title]));
      const document = this.jumpList.ownerDocument;
      const moveFocus = this.jumpList.contains(this.host.content.activeElement);
      this.jumpList.replaceChildren(
        ...state.order.map((id, index) => {
          const item = document.createElement("li");
          const button = document.createElement("button");
          const number = document.createElement("span");
          const title = document.createElement("span");
          button.type = "button";
          button.dataset.position = String(index);
          number.textContent = `${index + 1}`;
          title.textContent = titles.get(id) ?? "";
          title.title = title.textContent;
          button.append(number, title);
          item.append(button);
          return item;
        }),
      );
      if (moveFocus) {
        (this.slideEntry(state.position) ?? this.jump.trigger).focus();
      }
    }
    if (routeChanged || this.position !== state.position) {
      this.slideEntry(this.position)?.removeAttribute("aria-current");
      this.slideEntry(state.position)?.setAttribute("aria-current", "true");
      this.position = state.position;
      this.notes.scrollTop = 0;
    }
    const count = `${state.position + 1} / ${state.order.length}`;
    setText(this.count, count);
    setText(
      this.presenterCount,
      locale === "zh-CN"
        ? `第 ${state.position + 1} 页 / 共 ${state.order.length} 页`
        : `Slide ${state.position + 1} of ${state.order.length}`,
    );
    setText(this.reading, state.text);
    const animationStatus = state.animationsSkipped
      ? (this.labels.animationsSkipped ??
        (locale === "zh-CN"
          ? "此页部分效果以静态方式显示。"
          : "Some effects on this slide are shown without animation."))
      : "";
    this.notify(this.animationStatus, animationStatus);
    if (this.paused !== state.paused) {
      this.paused = state.paused;
      const label = this.paused ? this.labels.resume : this.labels.pause;
      setShowButton(this.pause, label, this.paused ? "play" : "pause", label);
    }
    const empty =
      this.labels.noNotes ??
      (locale === "zh-CN" ? "没有演讲者备注" : "No speaker notes");
    this.noteText =
      pptxReason(locale, state.notes.reason) || state.notes.text || empty;
    if (this.presenting) setText(this.notes, this.noteText);
  }

  private slideEntry(index: number): HTMLButtonElement | null | undefined {
    return this.jumpList.children[index]?.querySelector("button");
  }

  updateClock(ms: number): void {
    const seconds = Math.floor(ms / 1000);
    setText(
      this.elapsed,
      `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`,
    );
  }

  setFeedback(message: string): void {
    this.notify(this.feedback, message);
  }

  private notify(node: HTMLElement, message: string): void {
    if (node.textContent === message) return;
    node.textContent = message;
    if (!message) return;
    const { stage, viewport } = this.host;
    stage.setAttribute("data-notices", "");
    viewport.clearTimeout(this.noticeTimer);
    this.noticeTimer = viewport.setTimeout(
      () => stage.removeAttribute("data-notices"),
      3200,
    );
  }

  updateLinks(links: PptxShowLayout["links"], locale?: string): void {
    const key = JSON.stringify([locale, links]);
    if (key === this.linksKey) return;
    this.linksKey = key;
    const focused = this.host.content.activeElement;
    const active = this.links.contains(focused)
      ? focused?.getAttribute("data-link-id")
      : null;
    const document = this.links.ownerDocument;
    this.links.replaceChildren(
      ...links.map((link) => {
        let control: HTMLElement;
        if (link.external && !link.reason) {
          const anchor = document.createElement("a");
          anchor.href = link.external;
          anchor.target = "_blank";
          anchor.rel = "noopener noreferrer";
          control = anchor;
        } else {
          const button = document.createElement("button");
          button.type = "button";
          button.disabled = !!link.reason;
          button.title = pptxReason(locale, link.reason);
          button.addEventListener("click", () =>
            this.actions.navigate("followLink", link.id),
          );
          control = button;
        }
        control.dataset.linkId = link.id;
        control.textContent = link.label;
        return control;
      }),
    );
    if (active)
      (
        Array.from(
          this.links.querySelectorAll<HTMLElement>("[data-link-id]"),
        ).find((control) => control.dataset.linkId === active) ??
        this.host.stage
      ).focus();
  }

  setNextAvailable(available: boolean): void {
    this.noNext.hidden = available;
  }
}

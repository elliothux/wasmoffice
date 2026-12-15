/** Keeps the show in the editor's document and outside host clipping and stacking. */
export class PresentationShowHost {
  readonly stage: HTMLDivElement;
  readonly content: ShadowRoot;
  readonly viewport: Window & typeof globalThis;
  readonly events = new AbortController();
  private readonly layer: HTMLDivElement;
  private readonly document: Document;
  private readonly isolated = new Set<Element>();
  private observer: MutationObserver | undefined;
  private previous: HTMLElement | null = null;
  private restoreScroll: (() => void) | undefined;
  private fullscreen = false;
  private changing = false;
  private exiting = false;

  constructor(
    private readonly root: HTMLElement,
    title: string,
    styles: string,
    private readonly end: () => void,
    private readonly fullscreenChanged: (active: boolean) => void,
    private readonly fullscreenFailed: () => void,
    private readonly retainOnFullscreenExit: () => boolean,
  ) {
    const document = root.ownerDocument;
    const view = document.defaultView;
    if (!view || !root.isConnected)
      throw new Error("Slideshow host is unavailable");
    this.document = document;
    this.viewport = view;
    this.layer = document.createElement("div");
    this.layer.popover = "manual";
    Object.assign(this.layer.style, {
      position: "fixed",
      inset: "0",
      margin: "0",
      padding: "0",
      border: "0",
      overflow: "hidden",
      width: "auto",
      height: "auto",
      maxWidth: "none",
      maxHeight: "none",
      background: "#08090b",
    });
    const stage = document.createElement("div");
    stage.setAttribute("role", "dialog");
    stage.setAttribute("aria-modal", "true");
    stage.setAttribute("aria-label", title);
    stage.tabIndex = -1;
    this.stage = stage;
    this.content = stage.attachShadow({ mode: "open" });
    const sheet = new view.CSSStyleSheet();
    sheet.replaceSync(styles);
    this.content.adoptedStyleSheets = [sheet];
    this.layer.append(stage);
  }

  get ownsFullscreen(): boolean {
    const tree = this.stage.getRootNode();
    return (
      this.document.fullscreenElement !== null &&
      "fullscreenElement" in tree &&
      tree.fullscreenElement === this.stage
    );
  }

  open(): void {
    const { signal } = this.events;
    let active = this.document.activeElement;
    while (active?.shadowRoot?.activeElement)
      active = active.shadowRoot.activeElement;
    if (active instanceof this.viewport.HTMLElement) this.previous = active;
    this.root.append(this.layer);
    this.layer.showPopover();
    const style = this.document.documentElement.style;
    const overflow = ["overflow-x", "overflow-y"].map((axis) => ({
      axis,
      value: style.getPropertyValue(axis),
      priority: style.getPropertyPriority(axis),
    }));
    for (const { axis } of overflow)
      style.setProperty(axis, "hidden", "important");
    this.restoreScroll = () => {
      for (const { axis, value, priority } of overflow)
        if (
          style.getPropertyValue(axis) === "hidden" &&
          style.getPropertyPriority(axis) === "important"
        )
          style.setProperty(axis, value, priority);
    };
    this.isolate();
    this.stage.focus({ preventScroll: true });

    this.document.addEventListener("fullscreenchange", this.syncFullscreen, {
      signal,
    });
    this.document.addEventListener(
      "focusin",
      (event) => {
        if (
          !this.content.activeElement &&
          !event.composedPath().includes(this.stage)
        )
          this.stage.focus({ preventScroll: true });
      },
      { signal },
    );
    this.stage.addEventListener(
      "keydown",
      (event) => {
        if (event.defaultPrevented) return;
        if (event.key === "Escape") {
          event.preventDefault();
          this.end();
        } else if (event.key === "Tab") {
          const controls = Array.from(
            this.content.querySelectorAll<HTMLElement>(
              "button,select,input,a[href],[tabindex]",
            ),
          ).filter(
            (control) =>
              control.tabIndex >= 0 &&
              !control.matches(":disabled") &&
              control.getClientRects().length > 0,
          );
          const current = controls.findIndex(
            (control) => control === this.content.activeElement,
          );
          const boundary = event.shiftKey ? 0 : controls.length - 1;
          if (current < 0 || current === boundary) {
            event.preventDefault();
            (controls.at(event.shiftKey ? -1 : 0) ?? this.stage).focus();
          }
        }
      },
      { signal },
    );
  }

  private isolate(): void {
    this.observer ??= new MutationObserver(() => this.isolate());
    // Follow every shadow boundary so sibling hosts are inert as well.
    for (let node: Element = this.layer; ;) {
      const parent = node.parentNode;
      if (!parent || !("children" in parent)) break;
      this.observer.observe(parent, { childList: true });
      for (const sibling of parent.children)
        if (sibling !== node && !sibling.hasAttribute("inert")) {
          sibling.setAttribute("inert", "");
          this.isolated.add(sibling);
        }
      if (parent instanceof this.viewport.Element) node = parent;
      else if (parent instanceof this.viewport.ShadowRoot) node = parent.host;
      else break;
    }
  }

  private readonly syncFullscreen = (): void => {
    const active = this.ownsFullscreen;
    const left = this.fullscreen && !active;
    this.fullscreen = active;
    this.fullscreenChanged(active);
    if (left && !this.exiting && !this.retainOnFullscreenExit()) this.end();
  };

  async fullscreenOn(screen: Screen): Promise<void> {
    if (this.changing || this.events.signal.aborted)
      throw new Error("Slideshow fullscreen is unavailable");
    const options = { navigationUI: "hide", screen } as const;
    this.changing = this.exiting = true;
    try {
      await this.stage.requestFullscreen(options);
      if (!this.ownsFullscreen)
        throw new Error("Slideshow fullscreen is unavailable");
    } finally {
      this.changing = this.exiting = false;
    }
  }

  async toggleFullscreen(): Promise<void> {
    if (this.changing || this.events.signal.aborted) return;
    this.changing = true;
    this.exiting = this.ownsFullscreen;
    try {
      if (this.exiting) await this.document.exitFullscreen();
      else await this.stage.requestFullscreen({ navigationUI: "hide" });
      if (!this.events.signal.aborted) this.syncFullscreen();
    } catch {
      if (!this.events.signal.aborted) this.fullscreenFailed();
    } finally {
      this.changing = this.exiting = false;
    }
  }

  async close(): Promise<void> {
    this.events.abort();
    this.observer?.disconnect();
    try {
      if (this.ownsFullscreen) await this.document.exitFullscreen();
    } catch {
      // Removing an owned fullscreen element also exits fullscreen.
    } finally {
      this.layer.remove();
      this.restoreScroll?.();
      this.restoreScroll = undefined;
      for (const sibling of this.isolated) sibling.removeAttribute("inert");
      this.isolated.clear();
      this.previous?.focus({ preventScroll: true });
      this.previous = null;
    }
  }
}

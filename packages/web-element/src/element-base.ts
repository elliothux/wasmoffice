import { SHADOW_STYLES } from "./element-styles.js";
import {
  FORWARDED_CSS_VARS,
  OBSERVED_ATTRIBUTES,
  SLOT_NAMES,
  isEditorFormat,
  isEditorMode,
  isElementLocale,
  isElementTheme,
  isEngineMode,
  normalizeLocale,
  type CommandState,
  type CreateEditableCopyHandler,
  type EditorCommandApi,
  type EditorFormat,
  type EditorMode,
  type EditorResourceInput,
  type ElementDocumentInput,
  type ElementLocale,
  type ElementPluginsInput,
  type ElementSnapshot,
  type ElementTheme,
  type EngineMode,
  type ExternalImportNotice,
  type Locale,
  type MountAdapterOptions,
  type MountedAdapter,
  type OpenDocumentOptions,
  type RecoveryScope,
  type SavedDocument,
  type SlotName,
  type Theme,
  type WasmOfficeBeforeLeaveDetail,
  type WasmOfficeChangeDetail,
  type WasmOfficeCommandDetail,
  type WasmOfficeErrorDetail,
  type WasmOfficeImportDetail,
  type WasmOfficeReadyDetail,
} from "./types.js";

const TRACKED_COMMANDS = ["save", "undo", "redo", "copy"] as const;

function resolveErrorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

/**
 * Custom Element wrapping wasmoffice editors behind a single open ShadowRoot.
 * Scalar configuration travels via HTML attributes; files, resources, plugins,
 * recovery scopes, and callbacks travel via JS properties.
 */
export abstract class WasmOfficeEditorElementBase extends HTMLElement {
  protected defaultFormat(): EditorFormat {
    return "docx";
  }

  protected lockedFormat(): EditorFormat | undefined {
    return undefined;
  }

  protected abstract loadAdapter(
    options: MountAdapterOptions,
  ): Promise<MountedAdapter>;

  static readonly observedAttributes = OBSERVED_ATTRIBUTES;

  private readonly shadow: ShadowRoot;
  private readonly hostShell: HTMLDivElement;
  private readonly editorMount: HTMLDivElement;
  private readonly shadowStyle: HTMLStyleElement;
  private readonly slotElements = new Map<SlotName, HTMLSlotElement>();
  private readonly slotWrappers = new Map<SlotName, HTMLElement>();

  private documentValue: ElementDocumentInput | undefined;
  private resourcesValue: EditorResourceInput | undefined;
  private pluginsValue: ElementPluginsInput | undefined;
  private recoveryValue: RecoveryScope | undefined;
  private importNoticeValue: ExternalImportNotice | undefined;
  private showImportNoticeValue = true;
  private onCreateEditableCopyValue: CreateEditableCopyHandler | undefined;

  onSave: ((document: SavedDocument) => Promise<void> | void) | undefined;
  onError: ((error: unknown) => void) | undefined;
  onReady: ((instance: WasmOfficeEditorElementBase) => void) | undefined;
  onChange: ((snapshot: ElementSnapshot) => void) | undefined;
  onImport: ((notice: ExternalImportNotice) => void) | undefined;

  private mounted: MountedAdapter | undefined;
  private mountPromise: Promise<void> | undefined;
  private mountAbort: AbortController | undefined;
  private mountGeneration = 0;
  private mountedFormat: EditorFormat | undefined;
  private mountedEngineMode: EngineMode | undefined;
  private lastSnapshot: ElementSnapshot | undefined;
  private explicitlyDisposed = false;

  private disconnectToken = 0;
  private remountQueued = false;

  private mediaQuery: MediaQueryList | undefined;
  private mediaListener: ((event: MediaQueryListEvent) => void) | undefined;

  private readonly slotCleanups: (() => void)[] = [];
  private readonly adapterCleanups: (() => void)[] = [];
  private readonly snapshotListeners = new Set<() => void>();
  private trackedSubscriptionCount = 0;

  constructor() {
    super();
    this.shadow = this.shadowRoot ?? this.attachShadow({ mode: "open" });

    this.shadowStyle = this.ownerDocument.createElement("style");
    const nonce = this.getAttribute("style-nonce");
    if (nonce) this.shadowStyle.nonce = nonce;
    this.shadowStyle.textContent = SHADOW_STYLES;

    this.hostShell = this.ownerDocument.createElement("div");
    this.hostShell.className = "host-shell";
    this.hostShell.setAttribute("part", "shell");

    const toolbar = this.createSlotArea("div", "toolbar");
    const actions = this.createSlotArea("div", "actions");
    const middle = this.ownerDocument.createElement("div");
    middle.className = "host-middle";
    const navigation = this.createSlotArea("aside", "navigation");

    this.editorMount = this.ownerDocument.createElement("div");
    this.editorMount.className = "editor-mount";
    this.editorMount.setAttribute("part", "editor");

    const properties = this.createSlotArea("aside", "properties");
    const status = this.createSlotArea("footer", "status");

    middle.append(navigation, this.editorMount, properties);
    this.hostShell.append(toolbar, actions, middle, status);
    this.shadow.replaceChildren(this.shadowStyle, this.hostShell);
  }

  private createSlotArea(
    tagName: "div" | "aside" | "footer",
    name: SlotName,
  ): HTMLElement {
    const wrapper = this.ownerDocument.createElement(tagName);
    wrapper.className = `slot-area slot-${name}`;
    wrapper.setAttribute("part", name);
    wrapper.hidden = true;
    const slot = this.ownerDocument.createElement("slot");
    slot.name = name;
    wrapper.append(slot);
    this.slotElements.set(name, slot);
    this.slotWrappers.set(name, wrapper);
    return wrapper;
  }

  get activeSubscriptionCount(): number {
    return this.trackedSubscriptionCount;
  }

  get commands(): EditorCommandApi | undefined {
    return this.mounted?.commands;
  }

  get format(): EditorFormat {
    const locked = this.lockedFormat();
    if (locked) return locked;
    const raw = this.getAttribute("format");
    return raw && isEditorFormat(raw) ? raw : this.defaultFormat();
  }
  set format(value: EditorFormat) {
    const locked = this.lockedFormat();
    if (locked && value !== locked) {
      this.reportError(
        new Error(
          `This element is locked to format "${locked}" and cannot switch to "${value}".`,
        ),
      );
      return;
    }
    this.setAttribute("format", value);
  }

  get theme(): ElementTheme {
    const raw = this.getAttribute("theme");
    return raw && isElementTheme(raw) ? raw : "light";
  }
  set theme(value: ElementTheme) {
    this.setAttribute("theme", value);
  }

  get locale(): ElementLocale {
    const raw = this.getAttribute("locale");
    return raw && isElementLocale(raw) ? raw : "en";
  }
  set locale(value: ElementLocale) {
    this.setAttribute("locale", value);
  }

  get mode(): EditorMode {
    const raw = this.getAttribute("mode");
    return raw && isEditorMode(raw) ? raw : "edit";
  }
  set mode(value: EditorMode) {
    this.setAttribute("mode", value);
  }

  get engineMode(): EngineMode {
    const raw = this.getAttribute("engine-mode");
    return raw && isEngineMode(raw) ? raw : "react";
  }
  set engineMode(value: EngineMode) {
    this.setAttribute("engine-mode", value);
  }

  get styleNonce(): string | undefined {
    return this.getAttribute("style-nonce") ?? undefined;
  }
  set styleNonce(value: string | undefined) {
    if (value === undefined) this.removeAttribute("style-nonce");
    else this.setAttribute("style-nonce", value);
  }

  get document(): ElementDocumentInput | undefined {
    return this.documentValue;
  }
  set document(value: ElementDocumentInput | undefined) {
    if (this.documentValue === value) return;
    this.documentValue = value;
    this.explicitlyDisposed = false;
    if (!value) {
      if (this.mounted) void this.close();
      return;
    }
    if (this.isConnected) {
      if (this.mounted) {
        void this.open(value);
      } else {
        void this.startMount();
      }
    }
  }

  get resources(): EditorResourceInput | undefined {
    return this.resourcesValue;
  }
  set resources(value: EditorResourceInput | undefined) {
    this.resourcesValue = value;
  }

  get plugins(): ElementPluginsInput | undefined {
    return this.pluginsValue;
  }
  set plugins(value: ElementPluginsInput | undefined) {
    this.pluginsValue = value;
  }

  get recovery(): RecoveryScope | undefined {
    return this.recoveryValue;
  }
  set recovery(value: RecoveryScope | undefined) {
    this.recoveryValue = value;
  }

  get importNotice(): ExternalImportNotice | undefined {
    return this.importNoticeValue;
  }

  get onCreateEditableCopy(): CreateEditableCopyHandler | undefined {
    return this.onCreateEditableCopyValue;
  }
  set onCreateEditableCopy(value: CreateEditableCopyHandler | undefined) {
    this.onCreateEditableCopyValue = value;
  }

  get showImportNotice(): boolean {
    return this.showImportNoticeValue;
  }
  set showImportNotice(value: boolean) {
    this.showImportNoticeValue = Boolean(value);
  }

  connectedCallback(): void {
    // Cancel any pending microtask teardown caused by synchronous DOM reparenting.
    this.disconnectToken++;
    this.attachSlotListeners();
    this.syncStyleNonce();
    this.syncForwardedCssVars();
    this.syncTheme(false);
    this.syncLocale(false);
    this.syncMode(false);
    this.refreshSlotVisibility();

    if (this.mounted) {
      this.syncPresentationInPlace();
      return;
    }
    if (this.documentValue && !this.explicitlyDisposed && !this.mountPromise) {
      void this.startMount();
    }
  }

  disconnectedCallback(): void {
    const token = ++this.disconnectToken;
    queueMicrotask(() => {
      if (this.isConnected || token !== this.disconnectToken) return;
      void this.teardownSession(false);
    });
  }

  attributeChangedCallback(
    name: string,
    oldValue: string | null,
    newValue: string | null,
  ): void {
    if (oldValue === newValue) return;
    switch (name) {
      case "theme":
        this.syncTheme(true);
        break;
      case "locale":
        this.syncLocale(true);
        break;
      case "mode":
        this.syncMode(true);
        break;
      case "style-nonce":
        this.syncStyleNonce();
        break;
      case "style":
        this.syncForwardedCssVars();
        break;
      case "format": {
        const locked = this.lockedFormat();
        if (locked && newValue !== null && newValue !== locked) {
          this.reportError(
            new Error(
              `This element is locked to format "${locked}" and rejects format="${newValue}".`,
            ),
          );
          break;
        }
        if (this.isConnected && (this.mounted || this.mountPromise)) {
          if (this.format !== this.mountedFormat) {
            this.queueRemountForEngineChange();
          }
        }
        break;
      }
      case "engine-mode":
        if (this.isConnected && (this.mounted || this.mountPromise)) {
          const nextFormat = this.format;
          const nextEngineMode = this.engineMode;
          if (
            nextFormat !== this.mountedFormat ||
            nextEngineMode !== this.mountedEngineMode
          ) {
            this.queueRemountForEngineChange();
          }
        }
        break;
    }
  }

  getSnapshot(): ElementSnapshot | undefined {
    return this.mounted ? this.mounted.getSnapshot() : this.lastSnapshot;
  }

  subscribe(listener: () => void): () => void {
    if (this.explicitlyDisposed && !this.mounted) return () => {};
    if (!this.snapshotListeners.has(listener)) {
      this.snapshotListeners.add(listener);
      this.trackedSubscriptionCount++;
    }
    let active = true;
    return () => {
      if (!active) return;
      active = false;
      if (this.snapshotListeners.delete(listener)) {
        this.trackedSubscriptionCount--;
      }
    };
  }

  async open(
    document: ElementDocumentInput,
    options?: OpenDocumentOptions,
  ): Promise<boolean> {
    this.documentValue = document;
    this.explicitlyDisposed = false;
    if (!this.mounted) {
      if (!this.isConnected) return false;
      await this.startMount();
      return this.mounted !== undefined;
    }
    try {
      const opened = await this.mounted.open(document, options);
      if (opened) {
        this.syncPresentationInPlace();
        const nextNotice = this.mounted.getImportNotice?.();
        if (nextNotice !== this.importNoticeValue) {
          this.setImportNoticeState(nextNotice);
        }
        const snap = this.mounted.getSnapshot();
        this.lastSnapshot = snap;
        this.emitEvent<WasmOfficeReadyDetail>("wasmoffice-ready", {
          format: this.mounted.format,
          engineMode: this.mounted.engineMode,
          snapshot: snap,
        });
        this.onReady?.(this);
      }
      return opened;
    } catch (error) {
      this.reportError(error);
      throw error;
    }
  }

  async save(): Promise<SavedDocument> {
    if (!this.mounted) throw new Error("Editor is not mounted");
    try {
      const saved = await this.mounted.save();
      this.emitCommandEvent("save", this.mounted.commands.getSnapshot("save"));
      return saved;
    } catch (error) {
      this.reportError(error);
      throw error;
    }
  }

  confirmLeave(signal?: AbortSignal): Promise<boolean> {
    if (!this.mounted) return Promise.resolve(true);
    return this.mounted.confirmLeave(signal);
  }

  async close(signal?: AbortSignal): Promise<boolean> {
    if (!this.mounted) return true;
    const closed = await this.mounted.close(signal);
    if (!closed) return false;
    this.explicitlyDisposed = true;
    this.detachMediaListener();
    this.detachSlotListeners();
    this.detachAdapterCleanups();
    this.clearSnapshotListeners();
    this.mounted = undefined;
    this.mountedFormat = undefined;
    this.mountedEngineMode = undefined;
    this.setImportNoticeState(undefined);
    this.editorMount.replaceChildren();
    return true;
  }

  async dispose(): Promise<void> {
    this.explicitlyDisposed = true;
    this.disconnectToken++;
    await this.teardownSession(true);
  }

  private async teardownSession(
    clearExternalListeners: boolean,
  ): Promise<void> {
    this.mountGeneration++;
    this.mountAbort?.abort();
    this.mountAbort = undefined;
    this.mountPromise = undefined;

    this.detachMediaListener();
    this.detachSlotListeners();
    this.detachAdapterCleanups();
    if (clearExternalListeners || !this.isConnected) {
      this.clearSnapshotListeners();
    }

    const active = this.mounted;
    this.mounted = undefined;
    this.mountedFormat = undefined;
    this.mountedEngineMode = undefined;
    this.setImportNoticeState(undefined);
    if (active) {
      try {
        await active.dispose();
      } catch (error) {
        this.reportError(error);
      }
    }
    this.editorMount.replaceChildren();
  }

  private attachSlotListeners(): void {
    if (this.slotCleanups.length > 0) return;
    for (const slot of this.slotElements.values()) {
      const onSlotChange = () => {
        this.refreshSlotVisibility();
      };
      slot.addEventListener("slotchange", onSlotChange);
      this.trackedSubscriptionCount++;
      let active = true;
      this.slotCleanups.push(() => {
        if (!active) return;
        active = false;
        slot.removeEventListener("slotchange", onSlotChange);
        this.trackedSubscriptionCount--;
      });
    }
  }

  private detachSlotListeners(): void {
    while (this.slotCleanups.length > 0) {
      this.slotCleanups.pop()?.();
    }
  }

  private detachAdapterCleanups(): void {
    while (this.adapterCleanups.length > 0) {
      this.adapterCleanups.pop()?.();
    }
  }

  private clearSnapshotListeners(): void {
    this.trackedSubscriptionCount -= this.snapshotListeners.size;
    this.snapshotListeners.clear();
  }

  private detachMediaListener(): void {
    if (this.mediaQuery && this.mediaListener) {
      this.mediaQuery.removeEventListener("change", this.mediaListener);
      this.trackedSubscriptionCount--;
    }
    this.mediaQuery = undefined;
    this.mediaListener = undefined;
  }

  private getAssignedSlots(): Set<SlotName> {
    const assigned = new Set<SlotName>();
    for (const name of SLOT_NAMES) {
      const slot = this.slotElements.get(name);
      if (
        slot &&
        slot
          .assignedNodes({ flatten: true })
          .some(
            (node) =>
              node.nodeType === Node.ELEMENT_NODE ||
              (node.nodeType === Node.TEXT_NODE &&
                (node.textContent ?? "").trim().length > 0),
          )
      ) {
        assigned.add(name);
      }
    }
    return assigned;
  }

  private refreshSlotVisibility(): void {
    const assigned = this.getAssignedSlots();
    const datasetKeys: Readonly<Record<SlotName, string>> = {
      toolbar: "slottedToolbar",
      navigation: "slottedNavigation",
      properties: "slottedProperties",
      status: "slottedStatus",
      actions: "slottedActions",
    };
    for (const name of SLOT_NAMES) {
      const wrapper = this.slotWrappers.get(name);
      if (!wrapper) continue;
      const isAssigned = assigned.has(name);
      wrapper.hidden = !isAssigned;
      const key = datasetKeys[name];
      if (isAssigned) {
        wrapper.dataset.assigned = "true";
        this.dataset[key] = "true";
      } else {
        delete wrapper.dataset.assigned;
        delete this.dataset[key];
      }
    }
  }

  private resolveTheme(): Theme {
    const raw = this.getAttribute("theme");
    if (raw === "dark") return "dark";
    if (raw === "light") return "light";
    if (raw === "system") {
      if (
        typeof window !== "undefined" &&
        typeof window.matchMedia === "function"
      ) {
        return window.matchMedia("(prefers-color-scheme: dark)").matches
          ? "dark"
          : "light";
      }
    }
    return "light";
  }

  private syncTheme(applyToMounted: boolean): void {
    const raw = this.getAttribute("theme");
    if (raw === "system") {
      if (
        !this.mediaListener &&
        typeof window !== "undefined" &&
        typeof window.matchMedia === "function"
      ) {
        const query = window.matchMedia("(prefers-color-scheme: dark)");
        const listener = () => {
          const resolved = this.resolveTheme();
          this.applyThemeAttribute(resolved);
          this.mounted?.setTheme(resolved);
        };
        query.addEventListener("change", listener);
        this.mediaQuery = query;
        this.mediaListener = listener;
        this.trackedSubscriptionCount++;
      }
    } else {
      this.detachMediaListener();
    }
    const resolved = this.resolveTheme();
    this.applyThemeAttribute(resolved);
    if (applyToMounted && this.mounted) {
      this.mounted.setTheme(resolved);
    }
  }

  private applyThemeAttribute(theme: Theme): void {
    this.dataset.theme = theme;
    this.editorMount.dataset.theme = theme;
  }

  private syncLocale(applyToMounted: boolean): void {
    const locale = normalizeLocale(this.getAttribute("locale"));
    this.editorMount.lang = locale;
    if (applyToMounted && this.mounted) {
      this.mounted.setLocale(locale);
    }
  }

  private syncMode(applyToMounted: boolean): void {
    const raw = this.getAttribute("mode");
    const mode: EditorMode = raw && isEditorMode(raw) ? raw : "edit";
    if (applyToMounted && this.mounted) {
      try {
        this.mounted.setMode(mode);
      } catch (error) {
        this.reportError(error);
      }
    }
  }

  private syncStyleNonce(): void {
    const nonce = this.getAttribute("style-nonce");
    if (nonce) this.shadowStyle.nonce = nonce;
    else this.shadowStyle.removeAttribute("nonce");
  }

  private syncForwardedCssVars(): void {
    for (const name of FORWARDED_CSS_VARS) {
      const value = this.style.getPropertyValue(name).trim();
      if (value) this.editorMount.style.setProperty(name, value);
      else this.editorMount.style.removeProperty(name);
    }
  }

  private syncPresentationInPlace(): void {
    this.syncForwardedCssVars();
    this.syncTheme(true);
    this.syncLocale(true);
    this.syncMode(true);
  }

  private queueRemountForEngineChange(): void {
    if (this.remountQueued) return;
    this.remountQueued = true;
    queueMicrotask(async () => {
      this.remountQueued = false;
      if (!this.isConnected || !this.documentValue) return;
      if (this.mounted) {
        const previousFormat = this.mountedFormat;
        const previousEngineMode = this.mountedEngineMode;
        const allowed = await this.mounted.confirmLeave();
        if (!allowed) {
          if (
            previousFormat &&
            this.getAttribute("format") !== previousFormat
          ) {
            this.setAttribute("format", previousFormat);
          }
          if (
            previousEngineMode &&
            this.getAttribute("engine-mode") !== previousEngineMode
          ) {
            this.setAttribute("engine-mode", previousEngineMode);
          }
          return;
        }
        await this.teardownSession(false);
      }
      if (this.isConnected && this.documentValue) {
        this.attachSlotListeners();
        this.syncTheme(false);
        await this.startMount();
      }
    });
  }

  private async startMount(): Promise<void> {
    if (this.mountPromise) return this.mountPromise;
    const document = this.documentValue;
    if (!document) return;

    const rawFormat = this.getAttribute("format");
    const locked = this.lockedFormat();
    if (rawFormat !== null && !isEditorFormat(rawFormat)) {
      this.reportError(new Error(`Unsupported format attribute: ${rawFormat}`));
      return;
    }
    if (locked && rawFormat !== null && rawFormat !== locked) {
      this.reportError(
        new Error(
          `This element is locked to format "${locked}" and rejects format="${rawFormat}".`,
        ),
      );
      return;
    }
    const rawEngineMode = this.getAttribute("engine-mode");
    if (rawEngineMode !== null && !isEngineMode(rawEngineMode)) {
      this.reportError(
        new Error(`Unsupported engine-mode attribute: ${rawEngineMode}`),
      );
      return;
    }

    const format = this.format;
    const engineMode = this.engineMode;
    const myGeneration = ++this.mountGeneration;
    const abort = new AbortController();
    this.mountAbort = abort;

    const assignedSlots = this.getAssignedSlots();
    this.refreshSlotVisibility();
    const theme = this.resolveTheme();
    const locale: Locale = normalizeLocale(this.getAttribute("locale"));
    const mode = this.mode;
    const styleNonce = this.styleNonce;

    const pending = (async () => {
      try {
        const adapter = await this.loadAdapter({
          format,
          engineMode,
          container: this.editorMount,
          document,
          theme,
          locale,
          mode,
          assignedSlots,
          signal: abort.signal,
          ...(this.resourcesValue !== undefined
            ? { resources: this.resourcesValue }
            : {}),
          ...(this.recoveryValue !== undefined
            ? { recovery: this.recoveryValue }
            : {}),
          ...(this.pluginsValue !== undefined
            ? { plugins: this.pluginsValue }
            : {}),
          ...(styleNonce !== undefined ? { styleNonce } : {}),
          ...(this.onSave !== undefined ? { onSave: this.onSave } : {}),
          ...(this.onCreateEditableCopyValue !== undefined
            ? { onCreateEditableCopy: this.onCreateEditableCopyValue }
            : {}),
          showImportNotice: this.showImportNoticeValue,
          onImport: (notice) => {
            if (
              myGeneration !== this.mountGeneration ||
              abort.signal.aborted ||
              !this.isConnected ||
              this.explicitlyDisposed
            ) {
              return;
            }
            this.handleImportNotice(notice, notice.targetFormat, engineMode);
          },
          onBeforeLeave: (snapshot) => {
            const event = new CustomEvent<WasmOfficeBeforeLeaveDetail>(
              "wasmoffice-before-leave",
              {
                bubbles: false,
                composed: false,
                cancelable: true,
                detail: { format, engineMode, snapshot },
              },
            );
            return this.dispatchEvent(event);
          },
        });

        if (
          myGeneration !== this.mountGeneration ||
          abort.signal.aborted ||
          !this.isConnected ||
          this.explicitlyDisposed
        ) {
          await adapter.dispose();
          return;
        }

        this.mounted = adapter;
        this.mountedFormat = adapter.format;
        this.mountedEngineMode = engineMode;
        this.attachAdapterSubscriptions(adapter);
        this.syncPresentationInPlace();

        const snapshot = adapter.getSnapshot();
        this.lastSnapshot = snapshot;
        this.emitEvent<WasmOfficeReadyDetail>("wasmoffice-ready", {
          format: adapter.format,
          engineMode,
          snapshot,
        });
        this.onReady?.(this);
      } catch (error) {
        if (
          myGeneration === this.mountGeneration &&
          !abort.signal.aborted &&
          !this.explicitlyDisposed
        ) {
          this.reportError(error);
        }
      } finally {
        if (this.mountGeneration === myGeneration) {
          this.mountPromise = undefined;
        }
        if (this.mountAbort === abort) {
          this.mountAbort = undefined;
        }
      }
    })();

    this.mountPromise = pending;
    return pending;
  }

  private attachAdapterSubscriptions(adapter: MountedAdapter): void {
    this.detachAdapterCleanups();
    let previous = adapter.getSnapshot();
    const unsubSnapshot = adapter.subscribe(() => {
      if (this.mounted !== adapter) return;
      const next = adapter.getSnapshot();
      this.lastSnapshot = next;
      if (next !== previous) {
        previous = next;
        this.emitEvent<WasmOfficeChangeDetail>("wasmoffice-change", {
          format: adapter.format,
          engineMode: adapter.engineMode,
          snapshot: next,
        });
        this.onChange?.(next);
      }
      for (const listener of this.snapshotListeners) {
        try {
          listener();
        } catch {
          /* External subscribers cannot break editor state delivery. */
        }
      }
    });
    this.trackAdapterCleanup(unsubSnapshot);

    const subscribeCmd = adapter.commands.subscribeCommand;
    if (subscribeCmd) {
      for (const id of TRACKED_COMMANDS) {
        const unsubCmd = subscribeCmd(id, () => {
          if (this.mounted !== adapter) return;
          this.emitCommandEvent(id, adapter.commands.getSnapshot(id));
        });
        this.trackAdapterCleanup(unsubCmd);
      }
    }
  }

  private trackAdapterCleanup(cleanup: () => void): void {
    this.trackedSubscriptionCount++;
    let active = true;
    this.adapterCleanups.push(() => {
      if (!active) return;
      active = false;
      this.trackedSubscriptionCount--;
      cleanup();
    });
  }

  private setImportNoticeState(notice: ExternalImportNotice | undefined): void {
    this.importNoticeValue = notice;
  }

  private handleImportNotice(
    notice: ExternalImportNotice,
    format: EditorFormat,
    engineMode: EngineMode,
  ): void {
    this.setImportNoticeState(notice);
    this.emitEvent<WasmOfficeImportDetail>("wasmoffice-import", {
      format,
      engineMode,
      notice,
    });
    this.onImport?.(notice);
  }

  private emitCommandEvent(
    commandId: string,
    state: CommandState | undefined,
  ): void {
    if (!this.mounted) return;
    this.emitEvent<WasmOfficeCommandDetail>("wasmoffice-command", {
      format: this.mounted.format,
      engineMode: this.mounted.engineMode,
      commandId,
      state,
    });
  }

  private reportError(error: unknown): void {
    const message = resolveErrorMessage(error);
    this.emitEvent<WasmOfficeErrorDetail>("wasmoffice-error", {
      format: this.mounted?.format ?? this.format,
      engineMode: this.mounted?.engineMode ?? this.engineMode,
      error,
      message,
    });
    this.onError?.(error);
  }

  private emitEvent<T>(name: string, detail: T): void {
    this.dispatchEvent(
      new CustomEvent<T>(name, {
        detail,
        bubbles: false,
        composed: false,
      }),
    );
  }
}

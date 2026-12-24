import { useSyncExternalStore, type ReactNode } from "react";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import {
  eventShortcut,
  type CommandDefinition as BaseCommandDefinition,
} from "@wasmoffice/web-core/editor-commands";
import type {
  EditorFormat,
  EditorOutput,
} from "@wasmoffice/web-core/editor-state";
import {
  PluginHost,
  type PluginErrorHandler,
  type PluginHookName,
  type PluginMenuItem,
  type PluginTarget,
  type PluginTeardown,
  type WebPluginContext,
} from "@wasmoffice/web-core/plugins";
import type { CommandDefinition, EditorCommandApi } from "./commands.js";
import type { EditorController } from "./controller.js";
import type { IconName } from "./icons.js";
import {
  REACT_PLUGIN_CAPABILITIES,
  type ReactEditorPlugin,
  type ReactPluginOverlayContext,
  type ReactPluginPanelDef,
  type ReactPluginWidgetContext,
} from "./plugin-react.js";
import type { EditorHost, Locale, OwnedFile } from "./types.js";

export const PLUGIN_PANEL_PREFIX = "plugin-panel:";
const RESERVED_BUILT_IN_TASKS = new Set([
  "find",
  "search",
  "replace",
  "comment",
  "comments",
  "outline",
  "styles",
  "page",
  "pages",
  "properties",
  "format",
  "table",
  "picture",
  "image",
  "chart",
  "shape",
  "shapes",
  "drawing",
  "header-footer",
  "encrypted-save",
  "show",
  "view",
  "annotations",
  "forms",
  "links",
  "hyperlink",
  "names",
  "validation",
  "conditional",
  "pivot",
  "sort",
  "filter",
  "subtotal",
  "consolidate",
  "sparkline",
  "protection",
  "print",
  "signature",
  "bookmarks",
  "toc",
  "footnotes",
  "citations",
  "watermark",
  "background",
  "layout",
  "transitions",
  "animations",
  "master",
  "notes",
  "metadata",
  "history",
]);
const KNOWN_PLUGIN_ICONS = new Map<string, IconName>(
  (
    [
      "adjust",
      "arrow-right",
      "bold",
      "bookmark",
      "brush",
      "calculator",
      "calendar",
      "chart",
      "check",
      "close",
      "comment-count",
      "copy",
      "crop",
      "cut",
      "download",
      "eraser",
      "eye",
      "file-plus",
      "file-preview",
      "file-spreadsheet",
      "file-stack",
      "filter",
      "folder-open",
      "grid",
      "highlighter",
      "image",
      "inspector-panel",
      "italic",
      "layers",
      "list-checks",
      "list-nested",
      "list-ordered",
      "list-sort",
      "lock",
      "more-horizontal",
      "move",
      "note",
      "palette",
      "paste",
      "pen",
      "play",
      "plus",
      "presentation",
      "printer",
      "redo",
      "refresh",
      "ruler",
      "save",
      "search",
      "settings",
      "shapes",
      "sparkles",
      "strikethrough",
      "table-cells",
      "table-of-contents",
      "table-plus",
      "text",
      "trash",
      "underline",
      "undo",
      "upload",
    ] satisfies readonly IconName[]
  ).map((name) => [name, name]),
);
export const resolvePluginIcon = (
  name: string | undefined,
): IconName | undefined => (name ? KNOWN_PLUGIN_ICONS.get(name) : undefined);
const normalizePluginCommand = (
  cmd: BaseCommandDefinition,
): BaseCommandDefinition => {
  const icon = resolvePluginIcon(cmd.icon);
  const { icon: _raw, ...rest } = cmd;
  return icon ? { ...rest, icon } : rest;
};
const throwPluginError = (code: string, message: string): never => {
  throw new DocumentError(code, message, "", -1);
};

interface PluginConfigLike {
  readonly plugins?: readonly ReactEditorPlugin[] | undefined;
  readonly onPluginError?: PluginErrorHandler | undefined;
}
export interface PluginPanelEntry {
  readonly pluginId: string;
  readonly def: ReactPluginPanelDef;
  readonly webCtx: WebPluginContext;
}
export interface PluginWidgetEntry {
  readonly id: string;
  readonly pluginId: string;
  readonly render: (ctx: ReactPluginWidgetContext) => ReactNode;
  readonly webCtx: WebPluginContext;
}
export interface PluginOverlayEntry {
  readonly pluginId: string;
  readonly render: (ctx: ReactPluginOverlayContext) => ReactNode;
  readonly webCtx: WebPluginContext;
}
export interface PluginRuntimeSnapshot {
  readonly version: number;
  readonly file: OwnedFile | undefined;
  readonly signal: AbortSignal | undefined;
  readonly panels: ReadonlyMap<string, PluginPanelEntry>;
  readonly widgets: readonly PluginWidgetEntry[];
  readonly canvasOverlays: readonly PluginOverlayEntry[];
  readonly ribbonMenus: readonly PluginMenuItem[];
  readonly contextMenus: readonly PluginMenuItem[];
}
interface PluginDocState {
  readonly documentId: string;
  readonly revision: number;
  readonly savedRevision: number;
  readonly modified: boolean;
  readonly selection: string;
  readonly closed: boolean;
  readonly composition: boolean;
  readonly dragging: boolean;
  readonly paused: boolean;
}
interface PluginControllerAdapter {
  readonly format: EditorFormat;
  readonly reservedCommandIds: readonly string[];
  readonly reservedCommandShortcuts: readonly string[];
  getOptions(): PluginConfigLike & {
    readonly commands?: readonly CommandDefinition[];
  };
  getFile(): OwnedFile | undefined;
  getDocument(): PluginDocState | undefined;
  getLocale(): Locale;
  getSelection(file: OwnedFile): string;
  readonly commands: EditorCommandApi & {
    assertCanRegister(
      def: BaseCommandDefinition,
      ignoreIds?: ReadonlySet<string>,
    ): void;
  };
  subscribe(listener: () => void): () => void;
  showTask(id?: string): void;
  report(error: unknown): void;
}

export const EMPTY_SNAPSHOT: PluginRuntimeSnapshot = Object.freeze({
  version: 0,
  file: undefined,
  signal: undefined,
  panels: new Map(),
  widgets: Object.freeze([]),
  canvasOverlays: Object.freeze([]),
  ribbonMenus: Object.freeze([]),
  contextMenus: Object.freeze([]),
});
export const OVERLAY_LAYER_STYLE = {
  position: "absolute",
  inset: 0,
  pointerEvents: "none",
  overflow: "hidden",
} as const;
const runtimes = new WeakMap<object, UiPluginRuntime>();
export const runtimesByOptions = new WeakMap<object, UiPluginRuntime>();
const hostsByFile = new WeakMap<OwnedFile, PluginHost>();

export function reportPluginError(
  onError: PluginErrorHandler | undefined,
  adapter: PluginControllerAdapter,
  pluginId: string,
  hook: PluginHookName,
  error: unknown,
): void {
  if (onError) {
    try {
      onError({ pluginId, hook, error });
    } catch {
      /* Isolate reporter errors. */
    }
  }
  adapter.report(error);
}

function samePluginList(
  a: readonly ReactEditorPlugin[] | undefined,
  b: readonly ReactEditorPlugin[] | undefined,
): boolean {
  if (a === b) return true;
  return !!a && !!b && a.length === b.length && a.every((p, i) => p === b[i]);
}

function findOffendingPluginId(
  plugins: readonly ReactEditorPlugin[],
  error: unknown,
): string {
  const match = /plugin "([^"]+)"/i.exec(
    error instanceof Error ? error.message : String(error),
  );
  return match?.[1] ?? (plugins.length === 1 ? (plugins[0]?.id ?? "") : "");
}

function safeInvokeTeardown(
  teardown: PluginTeardown | undefined,
  getOnError: () => PluginErrorHandler | undefined,
  adapter: PluginControllerAdapter,
): void {
  if (!teardown) return;
  try {
    void Promise.resolve(teardown()).catch((err: unknown) =>
      reportPluginError(getOnError(), adapter, "", "dispose", err),
    );
  } catch (err) {
    reportPluginError(getOnError(), adapter, "", "dispose", err);
  }
}

function runTeardownsReverse(
  teardowns: readonly (() => void)[],
  getOnError: () => PluginErrorHandler | undefined,
  adapter: PluginControllerAdapter,
): void {
  for (let i = teardowns.length - 1; i >= 0; i--) {
    try {
      teardowns[i]?.();
    } catch (err) {
      reportPluginError(getOnError(), adapter, "", "dispose", err);
    }
  }
}

function validateReactAdditions(plugins: readonly ReactEditorPlugin[]): void {
  const seenPanels = new Set<string>();
  const seenWidgets = new Set<string>();
  for (const plugin of plugins) {
    const react = plugin.react;
    if (!react) continue;
    for (const panel of react.panels ?? []) {
      if (
        typeof panel.id !== "string" ||
        !panel.id.trim() ||
        typeof panel.title !== "string" ||
        !panel.title.trim() ||
        typeof panel.render !== "function"
      ) {
        throwPluginError(
          "invalid-operation",
          `Plugin "${plugin.id}" defines an invalid panel entry`,
        );
      }
      if (seenPanels.has(panel.id)) {
        throwPluginError(
          "duplicate-panel",
          `Panel "${panel.id}" from plugin "${plugin.id}" conflicts with an existing panel`,
        );
      }
      seenPanels.add(panel.id);
    }
    for (const [id, render] of Object.entries(react.ribbonWidgets ?? {})) {
      if (!id.trim() || typeof render !== "function") {
        throwPluginError(
          "invalid-operation",
          `Plugin "${plugin.id}" defines an invalid ribbon widget "${id}"`,
        );
      }
      if (seenWidgets.has(id)) {
        throwPluginError(
          "duplicate-widget",
          `Ribbon widget "${id}" from plugin "${plugin.id}" conflicts with an existing widget`,
        );
      }
      seenWidgets.add(id);
    }
    if (
      react.canvasOverlay !== undefined &&
      typeof react.canvasOverlay !== "function"
    ) {
      throwPluginError(
        "invalid-operation",
        `Plugin "${plugin.id}" canvasOverlay must be a function`,
      );
    }
  }
}

class UiPluginRuntime {
  host: PluginHost | undefined;
  private file: OwnedFile | undefined;
  private documentId = "";
  private lastAttemptedPlugins: readonly ReactEditorPlugin[] | undefined;
  private lastFailed:
    | {
        readonly file: OwnedFile;
        readonly documentId: string;
        readonly plugins: readonly ReactEditorPlugin[];
      }
    | undefined;
  private overlayContainer: HTMLElement | undefined;
  private mountedOverlayContainer: HTMLElement | undefined;
  private abortController: AbortController | undefined;
  private teardowns: Array<() => void> = [];
  private registeredCommandIds = new Set<string>();
  private onErrorHandler: PluginErrorHandler | undefined;
  private snapshot: PluginRuntimeSnapshot = EMPTY_SNAPSHOT;
  private version = 0;
  private generation = 0;
  private active = false;
  private readonly listeners = new Set<() => void>();

  constructor(private readonly adapter: PluginControllerAdapter) {}

  readonly subscribe = (listener: () => void): (() => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };
  readonly getSnapshot = (): PluginRuntimeSnapshot => this.snapshot;

  activate(container: HTMLElement | null): void {
    this.active = true;
    this.overlayContainer = container ?? undefined;
  }

  reportHookError(
    pluginId: string,
    hook: PluginHookName,
    error: unknown,
  ): void {
    reportPluginError(this.onErrorHandler, this.adapter, pluginId, hook, error);
  }

  private notify(): void {
    for (const listener of this.listeners) {
      try {
        listener();
      } catch {
        /* Isolate subscriber errors. */
      }
    }
  }

  private emitSelectionIfCurrent(
    targetHost: PluginHost,
    file: OwnedFile,
  ): void {
    const doc = this.adapter.getDocument();
    if (!doc || this.adapter.getFile() !== file) return;
    targetHost.emitSelection({
      documentId: doc.documentId,
      revision: doc.revision,
      selection: this.adapter.getSelection(file),
    });
  }

  private createCandidateHost(
    file: OwnedFile,
    onError: PluginErrorHandler | undefined,
  ): PluginHost {
    const declarative = this.adapter.getOptions().commands ?? [];
    const activeDoc = () =>
      this.adapter.getFile() === file ? this.adapter.getDocument() : undefined;
    const queryReadOnly = file.queryReadOnly;
    const previewTransaction = file.previewTransaction;
    const commitPreview = file.commitPreview;
    const reveal = file.editor.reveal?.bind(file.editor);
    return new PluginHost({
      format: this.adapter.format,
      tier: "react",
      supportedCapabilities: REACT_PLUGIN_CAPABILITIES,
      reservedCommandIds: [
        "save",
        "undo",
        "redo",
        "copy",
        ...this.adapter.reservedCommandIds,
        ...declarative.map((c) => c.id),
      ],
      reservedShortcuts: [
        "S",
        "Z",
        "Shift+Z",
        ...this.adapter.reservedCommandShortcuts,
        ...declarative.flatMap((c) => (c.shortcut ? [c.shortcut] : [])),
      ],
      isReplaying: () => file.isReplaying?.() === true,
      getDocumentId: () => activeDoc()?.documentId ?? "",
      getRevision: () => activeDoc()?.revision ?? 0,
      getSelection: () => this.adapter.getSelection(file),
      getTarget: () =>
        this.adapter.getFile() === file
          ? this.adapter.commands.captureTarget()
          : undefined,
      ...(queryReadOnly ? { queryReadOnly } : {}),
      ...(previewTransaction ? { previewTransaction } : {}),
      ...(commitPreview ? { commitPreview } : {}),
      ...(reveal ? { reveal } : {}),
      undo: (verify) => file.editor.undo(verify),
      getSavedRevision: () => activeDoc()?.savedRevision ?? 0,
      isModified: () => activeDoc()?.modified ?? false,
      subscribeState: (listener) => this.adapter.subscribe(listener),
      ...(onError !== undefined ? { onError } : {}),
    });
  }

  refresh(): void {
    if (!this.active) return;
    const { plugins, onPluginError: onError } = this.adapter.getOptions();
    const file = this.adapter.getFile();
    const doc = this.adapter.getDocument();
    const documentId = doc?.documentId ?? "";
    this.onErrorHandler = onError;

    if (
      this.lastFailed &&
      this.lastFailed.file === file &&
      this.lastFailed.documentId === documentId &&
      samePluginList(this.lastFailed.plugins, plugins)
    ) {
      this.host?.setErrorHandler(onError);
      return;
    }
    if (
      file === this.file &&
      documentId === this.documentId &&
      samePluginList(this.lastAttemptedPlugins, plugins)
    ) {
      this.lastFailed = undefined;
      this.host?.setErrorHandler(onError);
      if (
        file &&
        this.host &&
        this.overlayContainer &&
        this.overlayContainer !== this.mountedOverlayContainer
      ) {
        try {
          this.teardowns.push(this.host.mountOverlays(this.overlayContainer));
          this.mountedOverlayContainer = this.overlayContainer;
        } catch (error) {
          this.reportHookError("", "mountDomOverlay", error);
        }
      }
      if (file && this.host) this.emitSelectionIfCurrent(this.host, file);
      return;
    }
    if (!file || !doc || !plugins?.length) {
      this.generation++;
      this.teardownActiveBatch();
      this.file = file && doc ? file : undefined;
      this.documentId = file && doc ? documentId : "";
      this.lastAttemptedPlugins = file && doc ? plugins : undefined;
      this.lastFailed = undefined;
      return;
    }
    const candidateHost = this.createCandidateHost(file, onError);
    try {
      candidateHost.validate(plugins);
      for (const plugin of plugins) {
        for (const cmd of plugin.commands ?? []) {
          this.adapter.commands.assertCanRegister(
            cmd,
            this.registeredCommandIds,
          );
        }
      }
      validateReactAdditions(plugins);
    } catch (error) {
      this.lastFailed = { file, documentId, plugins };
      this.reportHookError(
        findOffendingPluginId(plugins, error),
        "install",
        error,
      );
      return;
    }
    this.lastFailed = undefined;
    const myGen = ++this.generation;
    this.teardownActiveBatch();
    this.file = file;
    this.documentId = documentId;
    this.lastAttemptedPlugins = plugins;
    void this.installBatch(myGen, candidateHost, file, plugins);
  }

  private async installBatch(
    myGen: number,
    candidateHost: PluginHost,
    file: OwnedFile,
    plugins: readonly ReactEditorPlugin[],
  ): Promise<void> {
    const batchAbort = new AbortController();
    const localTeardowns: Array<() => void> = [];
    const nextCommandIds = new Set<string>();
    const getOnError = () => this.onErrorHandler;
    let uninstall: PluginTeardown | undefined;
    try {
      uninstall = await candidateHost.install(plugins);
      if (!this.active || this.generation !== myGen) {
        batchAbort.abort();
        safeInvokeTeardown(uninstall, getOnError, this.adapter);
        candidateHost.dispose();
        return;
      }
      if (this.overlayContainer) {
        localTeardowns.push(candidateHost.mountOverlays(this.overlayContainer));
        this.mountedOverlayContainer = this.overlayContainer;
      }
      for (const cmd of candidateHost.commands()) {
        localTeardowns.push(
          this.adapter.commands.register(normalizePluginCommand(cmd)),
        );
        nextCommandIds.add(cmd.id);
      }
      const detachBridge = file.attachPluginBridge?.(candidateHost);
      if (detachBridge) localTeardowns.push(detachBridge);
      hostsByFile.set(file, candidateHost);
      localTeardowns.push(() => {
        if (hostsByFile.get(file) === candidateHost) hostsByFile.delete(file);
      });
      this.host = candidateHost;
      this.abortController = batchAbort;
      this.registeredCommandIds = nextCommandIds;
      this.teardowns = [
        () => safeInvokeTeardown(uninstall, getOnError, this.adapter),
        ...localTeardowns,
      ];
      this.snapshot = this.buildSnapshot(
        candidateHost,
        file,
        batchAbort.signal,
        plugins,
      );
      this.notify();
      this.emitSelectionIfCurrent(candidateHost, file);
    } catch (error) {
      batchAbort.abort();
      this.mountedOverlayContainer = undefined;
      runTeardownsReverse(localTeardowns, getOnError, this.adapter);
      safeInvokeTeardown(uninstall, getOnError, this.adapter);
      candidateHost.dispose();
      if (this.active && this.generation === myGen) {
        this.host = undefined;
        this.abortController = undefined;
        this.registeredCommandIds.clear();
        this.teardowns = [];
        this.snapshot = EMPTY_SNAPSHOT;
        this.notify();
        this.reportHookError(
          findOffendingPluginId(plugins, error),
          "install",
          error,
        );
      }
    }
  }

  private buildSnapshot(
    candidateHost: PluginHost,
    file: OwnedFile,
    signal: AbortSignal,
    plugins: readonly ReactEditorPlugin[],
  ): PluginRuntimeSnapshot {
    const panels = new Map<string, PluginPanelEntry>();
    const widgets: PluginWidgetEntry[] = [];
    const canvasOverlays: PluginOverlayEntry[] = [];
    const activeDoc = () =>
      this.adapter.getFile() === file ? this.adapter.getDocument() : undefined;
    for (const plugin of plugins) {
      const react = plugin.react;
      if (!react) continue;
      const webCtx: WebPluginContext =
        candidateHost.getWebContext(plugin.id) ??
        Object.freeze({
          pluginId: plugin.id,
          format: this.adapter.format,
          tier: "react" as const,
          capabilities: new Set(plugin.capabilities),
          isReplaying: () => file.isReplaying?.() === true,
          getRevision: () => activeDoc()?.revision ?? 0,
          getDocumentId: () => activeDoc()?.documentId ?? "",
          getSelection: () => this.adapter.getSelection(file),
          getSelectionGeneration: () =>
            candidateHost.captureTarget()?.generation ?? 0,
          getTarget: () => candidateHost.captureTarget(),
          verifyTarget: (target: PluginTarget | undefined) =>
            candidateHost.verifyTarget(target),
        });
      for (const def of react.panels ?? [])
        panels.set(def.id, { pluginId: plugin.id, def, webCtx });
      for (const [id, render] of Object.entries(react.ribbonWidgets ?? {}))
        widgets.push({ id, pluginId: plugin.id, render, webCtx });
      if (react.canvasOverlay)
        canvasOverlays.push({
          pluginId: plugin.id,
          render: react.canvasOverlay,
          webCtx,
        });
    }
    const menus = candidateHost.menus();
    return Object.freeze({
      version: ++this.version,
      file,
      signal,
      panels,
      widgets: Object.freeze(widgets),
      canvasOverlays: Object.freeze(canvasOverlays),
      ribbonMenus: menus.ribbon,
      contextMenus: menus.contextMenu,
    });
  }

  private teardownActiveBatch(): void {
    const abort = this.abortController;
    this.abortController = undefined;
    abort?.abort();
    const activeHost = this.host;
    this.host = undefined;
    this.mountedOverlayContainer = undefined;
    this.registeredCommandIds.clear();
    const teardowns = this.teardowns;
    this.teardowns = [];
    runTeardownsReverse(teardowns, () => this.onErrorHandler, this.adapter);
    activeHost?.dispose();
    if (this.snapshot !== EMPTY_SNAPSHOT) {
      this.snapshot = EMPTY_SNAPSHOT;
      this.notify();
    }
  }

  deactivate(): void {
    if (!this.active) return;
    this.active = false;
    this.generation++;
    this.teardownActiveBatch();
    this.overlayContainer = undefined;
    this.file = undefined;
    this.documentId = "";
    this.lastAttemptedPlugins = undefined;
    this.lastFailed = undefined;
  }
}

export function getOrCreateRuntime<E extends EditorHost>(
  controller: EditorController<E>,
): UiPluginRuntime {
  const existing = runtimes.get(controller);
  if (existing) return existing;
  const runtime = new UiPluginRuntime({
    format: controller.product.format,
    reservedCommandIds: controller.product.reservedCommandIds ?? [],
    reservedCommandShortcuts: controller.product.reservedCommandShortcuts ?? [],
    getOptions: () => controller.options,
    getFile: () => controller.getUiSnapshot().file,
    getDocument: () => controller.getUiSnapshot().document,
    getLocale: () => controller.getUiSnapshot().locale,
    getSelection: (file) => {
      const state = controller.getUiSnapshot();
      if (
        state.file &&
        state.file === file &&
        controller.product.selectionKey
      ) {
        return controller.product.selectionKey(state.file.editor);
      }
      return state.file === file ? (state.document?.selection ?? "") : "";
    },
    commands: controller.commands,
    subscribe: (listener) => controller.subscribe(listener),
    showTask: (id) => controller.showTask(id),
    report: (error) => controller.report(error),
  });
  runtimes.set(controller, runtime);
  return runtime;
}

/** Keeps the runtime linked when `controller-options.ts` produces a new options object. */
export function syncPluginConfigLink(
  previous: PluginConfigLike,
  next: PluginConfigLike,
): void {
  const runtime = runtimesByOptions.get(previous);
  if (!runtime) return;
  runtimesByOptions.set(next, runtime);
  if (
    !samePluginList(previous.plugins, next.plugins) ||
    previous.onPluginError !== next.onPluginError
  ) {
    queueMicrotask(() => runtime.refresh());
  }
}

/** Runs `beforeSave` hooks on an isolated byte copy before delivering original output. */
export async function runUiBeforeSave(
  file: OwnedFile,
  output: EditorOutput,
): Promise<EditorOutput> {
  if (output.stream || output.blob || file.isReplaying?.() === true)
    return output;
  const host = hostsByFile.get(file);
  if (!host || !host.hasBeforeSave) return output;
  const nextBytes = await host.runBeforeSave(output.bytes);
  return nextBytes === output.bytes ? output : { ...output, bytes: nextBytes };
}

/** Handles standalone plugin `shortcuts` on the editor root keydown event. */
export function dispatchPluginShortcut<E extends EditorHost>(
  controller: EditorController<E>,
  event: KeyboardEvent,
): boolean {
  if (event.defaultPrevented || event.isComposing || event.keyCode === 229)
    return false;
  const { file, document: doc } = controller.getUiSnapshot();
  if (
    !file ||
    !doc ||
    doc.closed ||
    doc.composition ||
    doc.dragging ||
    doc.paused
  )
    return false;
  const target = event.composedPath()[0];
  if (!(target instanceof HTMLElement) || target.closest('[role="dialog"]'))
    return false;
  if (
    !target.hasAttribute("data-wasmoffice-canvas-input") &&
    target.matches("input,textarea,select,[contenteditable=true]")
  ) {
    return false;
  }
  const chord = eventShortcut(event);
  const shortcut = chord
    ? runtimes.get(controller)?.host?.shortcuts().get(chord)
    : undefined;
  if (
    !shortcut ||
    !controller.commands.getSnapshot(shortcut.commandId)?.enabled
  )
    return false;
  event.preventDefault();
  event.stopPropagation();
  void controller.commands
    .execute(shortcut.commandId, controller.commands.captureTarget())
    .catch(() => {});
  return true;
}

const emptySnapshot = () => EMPTY_SNAPSHOT;
export function usePluginSnapshot<E extends EditorHost>(
  controller: EditorController<E>,
): PluginRuntimeSnapshot {
  const runtime = getOrCreateRuntime(controller);
  return useSyncExternalStore(
    runtime.subscribe,
    runtime.getSnapshot,
    emptySnapshot,
  );
}
export function resolvePanelEntry(
  snapshot: PluginRuntimeSnapshot,
  taskId: string,
): PluginPanelEntry | undefined {
  if (taskId.startsWith(PLUGIN_PANEL_PREFIX))
    return snapshot.panels.get(taskId.slice(PLUGIN_PANEL_PREFIX.length));
  return RESERVED_BUILT_IN_TASKS.has(taskId)
    ? undefined
    : snapshot.panels.get(taskId);
}
export function useHasMatchingPluginPanel<E extends EditorHost>(
  controller: EditorController<E>,
  taskId: string,
): boolean {
  return resolvePanelEntry(usePluginSnapshot(controller), taskId) !== undefined;
}

import { DocumentError, type EngineHandle } from "@wasmoffice/wasm";
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import type { EditorOutput, EditorSnapshot } from "./editor-state.js";
import type { RevealOptions } from "./reveal.js";
import {
  EditorCommandRegistry,
  eventShortcut,
  type CommandDefinition,
  type EditorCommandApi,
} from "./editor-commands.js";
import {
  PluginHost,
  type PluginErrorHandler,
  type PluginFormat,
  type PluginQueryOptions,
  type PluginTransactionOptions,
  type WebHostPlugin,
} from "./plugins.js";
import {
  BATCH_LIMITS,
  assertValidBatchWireCommand,
  type TransactionBuilder,
  type TransactionCommitMeta,
  type TransactionPreview,
  type TransactionResult,
  type TransactionWireCommand,
} from "./transaction.js";

export interface WebEditorResources {
  readonly engine: EngineHandle;
  readonly workerUrl: URL;
  readonly fonts?: readonly {
    readonly identity: string;
    readonly bytes: Uint8Array;
  }[];
  readonly profile?: Readonly<Record<string, string>>;
}

export interface WebEditorMountOptions<DocumentInput> {
  readonly document: DocumentInput;
  readonly resources?:
    WebEditorResources | { readonly directory: string | URL };
  readonly commands?: readonly CommandDefinition[];
  readonly plugins?: readonly WebHostPlugin[];
  readonly onPluginError?: PluginErrorHandler;
  readonly signal?: AbortSignal;
}

export interface WebHostTransactionHooks extends PluginTransactionOptions {
  readonly onBeforeCommand?: (
    command: TransactionWireCommand,
  ) => TransactionWireCommand | Promise<TransactionWireCommand>;
  readonly onCommit?: (
    result: TransactionResult,
    meta: TransactionCommitMeta,
  ) => void;
}

export interface MountedWebEditor<Host, DocumentInput> {
  readonly editor: Host;
  readonly commands: EditorCommandApi;
  readonly plugins: PluginHost;
  getSnapshot(): EditorSnapshot;
  subscribe(listener: () => void): () => void;
  open(document: DocumentInput): Promise<boolean>;
  save(): Promise<EditorOutput>;
  transaction?(
    label: string,
    fn: (tx: TransactionBuilder) => void,
    options?: PluginTransactionOptions,
  ): Promise<TransactionResult>;
  previewTransaction?(
    label: string,
    fn: (tx: TransactionBuilder) => void,
    options?: PluginTransactionOptions,
  ): Promise<TransactionPreview>;
  commitPreview?(preview: TransactionPreview): Promise<TransactionResult>;
  dispose(): Promise<void>;
}

export interface PreparedWebHost<Host> {
  editor: Host;
  getSnapshot(): EditorSnapshot;
  subscribe(listener: () => void): () => void;
  save(): Promise<EditorOutput>;
  undo(verify?: () => void): Promise<unknown>;
  redo(verify?: () => void): Promise<unknown>;
  copy(): Promise<void>;
  dispose(): Promise<void>;
  isReplaying?(): boolean;
  queryReadOnly?<R = unknown>(
    command: Readonly<Record<string, unknown>>,
    options?: PluginQueryOptions,
  ): Promise<R>;
  reveal?(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult>;
  transaction?(
    label: string,
    fn: (tx: TransactionBuilder) => void,
    hooks?: WebHostTransactionHooks,
  ): Promise<TransactionResult>;
  previewTransaction?(
    label: string,
    fn: (tx: TransactionBuilder) => void,
    hooks?: WebHostTransactionHooks,
  ): Promise<TransactionPreview>;
  commitPreview?(
    preview: TransactionPreview,
    hooks?: WebHostTransactionHooks,
  ): Promise<TransactionResult>;
}

export interface WebHostDriver<Host, DocumentInput> {
  readonly format: PluginFormat;
  prepare(
    document: DocumentInput,
    surface: HTMLElement,
    signal: AbortSignal,
  ): Promise<PreparedWebHost<Host>>;
}

const RESERVED_COMMAND_IDS = ["save", "undo", "redo", "copy"] as const;
const RESERVED_SHORTCUTS = ["S", "Z", "Shift+Z"] as const;

function reverseRun(cleanups: (() => void)[]): void {
  for (let i = cleanups.length - 1; i >= 0; i--) {
    cleanups[i]?.();
  }
  cleanups.length = 0;
}

/** Framework-free mount lifecycle shared by all four format web entrypoints. */
export async function mountWebHost<Host, DocumentInput>(
  container: HTMLElement,
  options: WebEditorMountOptions<DocumentInput>,
  driver: WebHostDriver<Host, DocumentInput>,
): Promise<MountedWebEditor<Host, DocumentInput>> {
  options.signal?.throwIfAborted();

  let active: PreparedWebHost<Host> | undefined;
  let commandsRef: EditorCommandRegistry | undefined;

  const pluginHost = new PluginHost({
    format: driver.format,
    tier: "web",
    reservedCommandIds: RESERVED_COMMAND_IDS,
    reservedShortcuts: RESERVED_SHORTCUTS,
    isReplaying: () => active?.isReplaying?.() ?? false,
    getDocumentId: () => active?.getSnapshot().documentId ?? "",
    getRevision: () => active?.getSnapshot().revision ?? 0,
    getSelection: () => active?.getSnapshot().selection ?? "",
    getTarget: () => commandsRef?.captureTarget(),
    queryReadOnly: async <R = unknown>(
      command: Readonly<Record<string, unknown>>,
      queryOptions?: PluginQueryOptions,
    ): Promise<R> => {
      if (disposed) throw new Error("Editor is disposed");
      const run = currentActive().queryReadOnly;
      if (!run) {
        throw new DocumentError(
          "unavailable",
          "Read-only queries are not supported by this editor",
          "",
          -1,
        );
      }
      return run<R>(command, queryOptions);
    },
    previewTransaction: (label, fn, txOptions) => {
      if (disposed) return Promise.reject(new Error("Editor is disposed"));
      const preview = currentActive().previewTransaction;
      if (!preview) {
        return Promise.reject(
          new DocumentError(
            "unavailable",
            "Transaction previews are not supported by this editor",
            "",
            -1,
          ),
        );
      }
      return preview(label, fn, { ...buildTxHooks(), ...txOptions });
    },
    commitPreview: (preview) => {
      if (disposed) return Promise.reject(new Error("Editor is disposed"));
      const commit = currentActive().commitPreview;
      if (!commit) {
        return Promise.reject(
          new DocumentError(
            "unavailable",
            "Transaction preview commits are not supported by this editor",
            "",
            -1,
          ),
        );
      }
      return commit(preview, buildTxHooks());
    },
    reveal: (location, revealOptions) => {
      if (disposed) return Promise.reject(new Error("Editor is disposed"));
      const run = currentActive().reveal;
      if (!run) {
        return Promise.reject(
          new DocumentError(
            "unavailable",
            "Reveal is not supported by this editor",
            "",
            -1,
          ),
        );
      }
      return run(location, revealOptions);
    },
    undo: (verify) => currentActive().undo(verify),
    getSavedRevision: () => active?.getSnapshot().savedRevision ?? 0,
    isModified: () => active?.getSnapshot().modified ?? false,
    subscribeState: (listener) => {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    ...(options.onPluginError ? { onError: options.onPluginError } : {}),
  });

  if (options.plugins?.length) {
    const extraCommandIds = (options.commands ?? []).map((item) => item.id);
    const extraShortcuts = (options.commands ?? [])
      .map((item) => item.shortcut)
      .filter((value): value is string => value !== undefined);
    pluginHost.validate(options.plugins, {
      commandIds: extraCommandIds,
      shortcuts: extraShortcuts,
    });
  }

  const root = container.ownerDocument.createElement("div");
  root.className = "wasmoffice-web-host";
  root.style.height = "100%";
  root.style.position = "relative";
  container.append(root);

  let disposed = false;
  let generation = 0;
  let pendingOpenAbort: AbortController | undefined;
  let activeSurface = container.ownerDocument.createElement("div");
  activeSurface.style.height = "100%";
  root.append(activeSurface);
  const overlayRoot = container.ownerDocument.createElement("div");
  overlayRoot.className = "wasmoffice-plugin-overlays";
  overlayRoot.style.position = "relative";
  root.append(overlayRoot);

  try {
    active = await driver.prepare(
      options.document,
      activeSurface,
      options.signal ?? new AbortController().signal,
    );
  } catch (error) {
    overlayRoot.remove();
    activeSurface.remove();
    root.remove();
    throw error;
  }

  const currentActive = () => {
    if (!active) throw new Error("Editor is disposed");
    return active;
  };

  const listeners = new Set<() => void>();
  let unsubscribe = currentActive().subscribe(() => notify());

  const saveWithPlugins = async (): Promise<EditorOutput> => {
    if (disposed) throw new Error("Editor is disposed");
    const output = await currentActive().save();
    if (output.stream || output.blob || !pluginHost.hasBeforeSave) {
      return output;
    }
    const nextBytes = await pluginHost.runBeforeSave(output.bytes);
    return nextBytes === output.bytes
      ? output
      : Object.freeze({ ...output, bytes: nextBytes });
  };

  const commands = new EditorCommandRegistry({
    get stateToken() {
      return currentActive().getSnapshot();
    },
    get active() {
      return !disposed && !currentActive().getSnapshot().closed;
    },
    get composition() {
      return currentActive().getSnapshot().composition;
    },
    get dragging() {
      return currentActive().getSnapshot().dragging;
    },
    get paused() {
      return currentActive().getSnapshot().paused;
    },
    unavailableMessage: "Command is unavailable",
    targetChangedMessage: "Document target changed before command execution",
    reservedIds: RESERVED_COMMAND_IDS,
    reservedShortcuts: RESERVED_SHORTCUTS,
    subscribe: (listener) => {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    builtInDefinitions: () => {
      const target = currentActive();
      const snap = target.getSnapshot();
      const blocked = snap.paused || snap.composition || snap.dragging;
      return [
        {
          id: "save",
          label: "Save",
          shortcut: "S",
          ...(blocked ? { disabledReason: "Command is unavailable" } : {}),
          run: () => saveWithPlugins(),
        },
        {
          id: "undo",
          label: "Undo",
          shortcut: "Z",
          ...(blocked || !snap.canUndo
            ? { disabledReason: "Command is unavailable" }
            : {}),
          run: (verify) => target.undo(verify),
        },
        {
          id: "redo",
          label: "Redo",
          shortcut: "Shift+Z",
          ...(blocked || !snap.canRedo
            ? { disabledReason: "Command is unavailable" }
            : {}),
          run: (verify) => target.redo(verify),
        },
        {
          id: "copy",
          label: "Copy",
          ...(blocked ? { disabledReason: "Command is unavailable" } : {}),
          run: () => target.copy(),
        },
      ];
    },
    captureTarget: () => {
      const snap = currentActive().getSnapshot();
      return {
        documentId: snap.documentId,
        revision: snap.revision,
        selection: snap.selection,
      };
    },
    reportError: () => {},
  });
  commandsRef = commands;

  const detachKeys = commands.attachRoot(root);
  const onPluginShortcut = (event: Event) => {
    if (!(event instanceof KeyboardEvent)) return;
    const snap = currentActive().getSnapshot();
    if (
      event.defaultPrevented ||
      event.isComposing ||
      event.keyCode === 229 ||
      snap.composition ||
      snap.dragging ||
      snap.paused
    ) {
      return;
    }
    const target = event.target;
    if (
      target instanceof HTMLElement &&
      !target.hasAttribute("data-wasmoffice-canvas-input") &&
      (target.tagName === "INPUT" ||
        target.tagName === "TEXTAREA" ||
        target.tagName === "SELECT" ||
        target.isContentEditable)
    ) {
      return;
    }
    const key = eventShortcut(event);
    if (!key) return;
    const shortcut = pluginHost.shortcuts().get(key);
    if (!shortcut) return;
    const state = commands.getSnapshot(shortcut.commandId);
    if (!state?.enabled) return;
    event.preventDefault();
    event.stopPropagation();
    void commands
      .execute(shortcut.commandId, commands.captureTarget())
      .catch(() => {});
  };
  root.addEventListener("keydown", onPluginShortcut);

  const unregisterDeclarative: (() => void)[] = [];
  const unregisterPluginCommands: (() => void)[] = [];
  let unmountOverlays: () => void = () => {};

  const installConfiguredPlugins = async (): Promise<void> => {
    if (!options.plugins?.length) return;
    const extraCommandIds = (options.commands ?? []).map((item) => item.id);
    const extraShortcuts = (options.commands ?? [])
      .map((item) => item.shortcut)
      .filter((value): value is string => value !== undefined);
    await pluginHost.install(options.plugins, {
      commandIds: extraCommandIds,
      shortcuts: extraShortcuts,
    });
    for (const definition of pluginHost.commands()) {
      unregisterPluginCommands.push(commands.register(definition));
    }
    unmountOverlays = pluginHost.mountOverlays(overlayRoot);
  };

  const teardownPlugins = (): void => {
    reverseRun(unregisterPluginCommands);
    const unmount = unmountOverlays;
    unmountOverlays = () => {};
    unmount();
    pluginHost.dispose();
  };

  try {
    if (options.commands) {
      for (const definition of options.commands) {
        unregisterDeclarative.push(commands.register(definition));
      }
    }
    await installConfiguredPlugins();
  } catch (error) {
    teardownPlugins();
    reverseRun(unregisterDeclarative);
    root.removeEventListener("keydown", onPluginShortcut);
    detachKeys();
    commands.dispose();
    unsubscribe();
    try {
      await currentActive().dispose();
    } catch {
      // Preserve original registration/install error.
    } finally {
      overlayRoot.remove();
      activeSurface.remove();
      root.remove();
    }
    throw error;
  }

  pluginHost.emitSelection(currentActive().getSnapshot());

  function notify() {
    commands.publish();
    pluginHost.emitSelection(currentActive().getSnapshot());
    for (const listener of listeners) {
      try {
        listener();
      } catch {
        /* Observers cannot mutate document state. */
      }
    }
  }

  const buildTxHooks = (): WebHostTransactionHooks => ({
    onBeforeCommand: async (wire) => {
      const decision = await pluginHost.runBeforeCommand(
        { ...wire },
        (rewritten) => ({
          ...assertValidBatchWireCommand(driver.format, rewritten),
        }),
      );
      if (decision.action === "reject") {
        throw new DocumentError("forbidden-operation", decision.reason, "", -1);
      }
      return assertValidBatchWireCommand(driver.format, decision.command);
    },
    onCommit: (result, meta) => {
      pluginHost.emitCommit({
        format: meta.format,
        operation: BATCH_LIMITS[meta.format].wireOperation,
        revision: result.revision,
        contentRevision: result.contentRevision,
        changed: result.changed,
        label: meta.label,
        summary: result.summary,
        source: "transaction",
      });
    },
  });

  const mounted: MountedWebEditor<Host, DocumentInput> = {
    get editor() {
      if (disposed) throw new Error("Editor is disposed");
      return currentActive().editor;
    },
    commands,
    plugins: pluginHost,
    getSnapshot: () => currentActive().getSnapshot(),
    subscribe(listener) {
      if (disposed) return () => {};
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    async open(document) {
      if (disposed) throw new Error("Editor is disposed");
      pendingOpenAbort?.abort();
      const myGen = ++generation;
      const myAbort = new AbortController();
      pendingOpenAbort = myAbort;
      const candidateSurface = container.ownerDocument.createElement("div");
      candidateSurface.style.height = "100%";
      candidateSurface.style.display = "none";
      root.insertBefore(candidateSurface, overlayRoot);
      let next: PreparedWebHost<Host>;
      try {
        next = await driver.prepare(document, candidateSurface, myAbort.signal);
        if (disposed || myGen !== generation) {
          await next.dispose();
          candidateSurface.remove();
          return false;
        }
      } catch (error) {
        candidateSurface.remove();
        if (myGen !== generation || disposed) {
          return false;
        }
        throw error;
      } finally {
        if (pendingOpenAbort === myAbort) {
          pendingOpenAbort = undefined;
        }
      }
      // Post-commit cleanup must never remove the newly active candidate surface.
      const previous = currentActive();
      const previousSurface = activeSurface;
      unsubscribe();
      teardownPlugins();
      active = next;
      activeSurface = candidateSurface;
      candidateSurface.style.display = "";
      unsubscribe = active.subscribe(() => notify());
      previousSurface.remove();
      let disposeError: unknown;
      let hasDisposeError = false;
      try {
        await previous.dispose();
      } catch (error) {
        disposeError = error;
        hasDisposeError = true;
      }
      if (!disposed) {
        try {
          await installConfiguredPlugins();
        } catch (error) {
          teardownPlugins();
          notify();
          throw error;
        }
        notify();
      }
      if (hasDisposeError) throw disposeError;
      return true;
    },
    save: saveWithPlugins,
    async dispose() {
      if (disposed) return;
      disposed = true;
      generation++;
      pendingOpenAbort?.abort();
      pendingOpenAbort = undefined;
      root.removeEventListener("keydown", onPluginShortcut);
      teardownPlugins();
      reverseRun(unregisterDeclarative);
      detachKeys();
      commands.dispose();
      unsubscribe();
      listeners.clear();
      try {
        await currentActive().dispose();
      } finally {
        overlayRoot.remove();
        activeSurface.remove();
        root.remove();
      }
    },
  };

  if (
    currentActive().transaction &&
    currentActive().previewTransaction &&
    currentActive().commitPreview
  ) {
    mounted.transaction = (label, fn, txOptions) => {
      if (disposed) return Promise.reject(new Error("Editor is disposed"));
      const run = currentActive().transaction;
      if (!run) {
        return Promise.reject(
          new DocumentError(
            "unavailable",
            "Transactions are not supported by this editor",
            "",
            -1,
          ),
        );
      }
      return run(label, fn, { ...buildTxHooks(), ...txOptions });
    };
    mounted.previewTransaction = (label, fn, txOptions) => {
      if (disposed) return Promise.reject(new Error("Editor is disposed"));
      const preview = currentActive().previewTransaction;
      if (!preview) {
        return Promise.reject(
          new DocumentError(
            "unavailable",
            "Transaction previews are not supported by this editor",
            "",
            -1,
          ),
        );
      }
      return preview(label, fn, { ...buildTxHooks(), ...txOptions });
    };
    mounted.commitPreview = (preview) => {
      if (disposed) return Promise.reject(new Error("Editor is disposed"));
      const commit = currentActive().commitPreview;
      if (!commit) {
        return Promise.reject(
          new DocumentError(
            "unavailable",
            "Transaction preview commits are not supported by this editor",
            "",
            -1,
          ),
        );
      }
      return commit(preview, buildTxHooks());
    };
  }

  return mounted;
}

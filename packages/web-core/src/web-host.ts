import type { EngineHandle } from "@wasmoffice/wasm";
import type { EditorOutput, EditorSnapshot } from "./editor-state.js";
import {
  EditorCommandRegistry,
  type CommandDefinition,
  type EditorCommandApi,
} from "./editor-commands.js";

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
  readonly signal?: AbortSignal;
}

export interface MountedWebEditor<Host, DocumentInput> {
  readonly editor: Host;
  readonly commands: EditorCommandApi;
  getSnapshot(): EditorSnapshot;
  subscribe(listener: () => void): () => void;
  open(document: DocumentInput): Promise<boolean>;
  save(): Promise<EditorOutput>;
  dispose(): Promise<void>;
}

export interface WebHostDriver<Host, DocumentInput> {
  prepare(
    document: DocumentInput,
    surface: HTMLElement,
    signal: AbortSignal,
  ): Promise<{
    editor: Host;
    getSnapshot(): EditorSnapshot;
    subscribe(listener: () => void): () => void;
    save(): Promise<EditorOutput>;
    undo(verify?: () => void): Promise<unknown>;
    redo(verify?: () => void): Promise<unknown>;
    copy(): Promise<void>;
    dispose(): Promise<void>;
  }>;
}

/** Framework-free mount lifecycle shared by all four format web entrypoints. */
export async function mountWebHost<Host, DocumentInput>(
  container: HTMLElement,
  options: WebEditorMountOptions<DocumentInput>,
  driver: WebHostDriver<Host, DocumentInput>,
): Promise<MountedWebEditor<Host, DocumentInput>> {
  options.signal?.throwIfAborted();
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
  let active: Awaited<
    ReturnType<WebHostDriver<Host, DocumentInput>["prepare"]>
  >;
  try {
    active = await driver.prepare(
      options.document,
      activeSurface,
      options.signal ?? new AbortController().signal,
    );
  } catch (error) {
    activeSurface.remove();
    root.remove();
    throw error;
  }
  const listeners = new Set<() => void>();
  let unsubscribe = active.subscribe(() => notify());

  const commands = new EditorCommandRegistry({
    get stateToken() {
      return active.getSnapshot();
    },
    get active() {
      return !disposed && !active.getSnapshot().closed;
    },
    get composition() {
      return active.getSnapshot().composition;
    },
    get dragging() {
      return active.getSnapshot().dragging;
    },
    get paused() {
      return active.getSnapshot().paused;
    },
    unavailableMessage: "Command is unavailable",
    targetChangedMessage: "Document target changed before command execution",
    reservedIds: ["save", "undo", "redo", "copy"],
    reservedShortcuts: ["S", "Z", "Shift+Z"],
    subscribe: (listener) => {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    builtInDefinitions: () => {
      const snap = active.getSnapshot();
      const blocked = snap.paused || snap.composition || snap.dragging;
      return [
        {
          id: "save",
          label: "Save",
          shortcut: "S",
          ...(blocked ? { disabledReason: "Command is unavailable" } : {}),
          run: () => active.save(),
        },
        {
          id: "undo",
          label: "Undo",
          shortcut: "Z",
          ...(blocked || !snap.canUndo
            ? { disabledReason: "Command is unavailable" }
            : {}),
          run: (verify) => active.undo(verify),
        },
        {
          id: "redo",
          label: "Redo",
          shortcut: "Shift+Z",
          ...(blocked || !snap.canRedo
            ? { disabledReason: "Command is unavailable" }
            : {}),
          run: (verify) => active.redo(verify),
        },
        {
          id: "copy",
          label: "Copy",
          ...(blocked ? { disabledReason: "Command is unavailable" } : {}),
          run: () => active.copy(),
        },
      ];
    },
    captureTarget: () => {
      const snap = active.getSnapshot();
      return {
        documentId: snap.documentId,
        revision: snap.revision,
        selection: snap.selection,
      };
    },
    reportError: () => {},
  });

  const detachKeys = commands.attachRoot(root);
  const unregisterDeclarative: (() => void)[] = [];
  if (options.commands) {
    try {
      for (const definition of options.commands)
        unregisterDeclarative.push(commands.register(definition));
    } catch (error) {
      for (const dispose of unregisterDeclarative.reverse()) dispose();
      detachKeys();
      commands.dispose();
      unsubscribe();
      try {
        await active.dispose();
      } catch {
        // Preserve original command registration error.
      } finally {
        activeSurface.remove();
        root.remove();
      }
      throw error;
    }
  }

  function notify() {
    commands.publish();
    for (const listener of listeners) {
      try {
        listener();
      } catch {
        /* Observers cannot mutate document state. */
      }
    }
  }

  return {
    get editor() {
      if (disposed) throw new Error("Editor is disposed");
      return active.editor;
    },
    commands,
    getSnapshot: () => active.getSnapshot(),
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
      root.append(candidateSurface);
      let next: Awaited<ReturnType<typeof driver.prepare>>;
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
      const previous = active;
      const previousSurface = activeSurface;
      unsubscribe();
      active = next;
      activeSurface = candidateSurface;
      candidateSurface.style.display = "";
      unsubscribe = active.subscribe(() => notify());
      previousSurface.remove();
      try {
        await previous.dispose();
      } finally {
        notify();
      }
      return true;
    },
    save: () => {
      if (disposed) return Promise.reject(new Error("Editor is disposed"));
      return active.save();
    },
    async dispose() {
      if (disposed) return;
      disposed = true;
      generation++;
      pendingOpenAbort?.abort();
      pendingOpenAbort = undefined;
      for (const unregister of unregisterDeclarative.reverse()) unregister();
      detachKeys();
      commands.dispose();
      unsubscribe();
      listeners.clear();
      try {
        await active.dispose();
      } finally {
        activeSurface.remove();
        root.remove();
      }
    },
  };
}

import type {
  CommandState,
  EditorMode,
  ElementLocale,
  ElementSnapshot,
  ElementTheme,
  WasmOfficeCommandDetail,
  WasmOfficeErrorDetail,
  WasmOfficeReadyDetail,
} from "@wasmoffice/web-element";
import type { WasmOfficeEditorElement } from "@wasmoffice/web-element";

/**
 * Self-contained offline Svelte Store contract implementation.
 * Exposes exact Readable/Writable store semantics (subscribe invoked immediately
 * and on every update, returning an unsubscribe function). Zero CDN fetches.
 */

export type Subscriber<T> = (value: T) => void;
export type Unsubscriber = () => void;

export interface Readable<T> {
  subscribe(run: Subscriber<T>): Unsubscriber;
}

export interface Writable<T> extends Readable<T> {
  set(value: T): void;
  update(updater: (value: T) => T): void;
}

export function writable<T>(initialValue: T): Writable<T> {
  let value = initialValue;
  const subscribers = new Set<Subscriber<T>>();

  function set(next: T): void {
    if (Object.is(value, next)) return;
    value = next;
    for (const run of Array.from(subscribers)) {
      run(value);
    }
  }

  return {
    set,
    update(updater) {
      set(updater(value));
    },
    subscribe(run) {
      subscribers.add(run);
      run(value);
      return () => {
        subscribers.delete(run);
      };
    },
  };
}

export function readable<T>(
  initialValue: T,
  start?: (set: (value: T) => void) => Unsubscriber | void,
): Readable<T> {
  const store = writable(initialValue);
  let subscribersCount = 0;
  let stop: Unsubscriber | undefined;
  return {
    subscribe(run) {
      if (subscribersCount === 0 && start) {
        const cleanup = start((next) => store.set(next));
        stop = typeof cleanup === "function" ? cleanup : undefined;
      }
      subscribersCount++;
      const unsub = store.subscribe(run);
      return () => {
        unsub();
        subscribersCount--;
        if (subscribersCount === 0 && stop) {
          const currentStop = stop;
          stop = undefined;
          currentStop();
        }
      };
    },
  };
}

export interface SvelteEditorEventEntry {
  readonly type: string;
  readonly summary: string;
  readonly timestamp: number;
}

export interface SvelteEditorBindings {
  readonly theme: Writable<ElementTheme>;
  readonly locale: Writable<ElementLocale>;
  readonly mode: Writable<EditorMode>;
  readonly snapshot: Readable<ElementSnapshot | undefined>;
  readonly saveCommand: Readable<CommandState | undefined>;
  readonly undoCommand: Readable<CommandState | undefined>;
  readonly redoCommand: Readable<CommandState | undefined>;
  readonly events: Readable<readonly SvelteEditorEventEntry[]>;
  readonly readyCount: Readable<number>;
  readonly destroy: () => void;
}

/**
 * Svelte-style store binding for a single <wasmoffice-editor> instance.
 * Each binding listens only to its own element (events are non-composed and
 * non-bubbling) so side-by-side instances stay strictly isolated.
 */
export function bindSvelteEditor(
  element: WasmOfficeEditorElement,
  initial: {
    readonly theme?: ElementTheme;
    readonly locale?: ElementLocale;
    readonly mode?: EditorMode;
  } = {},
): SvelteEditorBindings {
  const theme = writable<ElementTheme>(initial.theme ?? element.theme);
  const locale = writable<ElementLocale>(initial.locale ?? element.locale);
  const mode = writable<EditorMode>(initial.mode ?? element.mode);
  const snapshotStore = writable<ElementSnapshot | undefined>(
    element.getSnapshot(),
  );
  const saveStore = writable<CommandState | undefined>(undefined);
  const undoStore = writable<CommandState | undefined>(undefined);
  const redoStore = writable<CommandState | undefined>(undefined);
  const eventsStore = writable<readonly SvelteEditorEventEntry[]>([]);
  const readyCountStore = writable<number>(0);

  const cleanups: Unsubscriber[] = [];
  let commandCleanups: Unsubscriber[] = [];

  const pushEvent = (type: string, summary: string) => {
    eventsStore.update((list) =>
      [{ type, summary, timestamp: Date.now() }, ...list].slice(0, 12),
    );
  };

  const syncCommandStores = () => {
    const api = element.commands;
    saveStore.set(api?.getSnapshot("save"));
    undoStore.set(api?.getSnapshot("undo"));
    redoStore.set(api?.getSnapshot("redo"));
  };

  const attachCommands = () => {
    while (commandCleanups.length > 0) {
      commandCleanups.pop()?.();
    }
    const api = element.commands;
    if (!api?.subscribeCommand) return;
    const entries: readonly (readonly [
      string,
      Writable<CommandState | undefined>,
    ])[] = [
      ["save", saveStore],
      ["undo", undoStore],
      ["redo", redoStore],
    ];
    for (const [id, target] of entries) {
      target.set(api.getSnapshot(id));
      commandCleanups.push(
        api.subscribeCommand(id, () => {
          target.set(api.getSnapshot(id));
        }),
      );
    }
  };

  cleanups.push(theme.subscribe((next) => element.setAttribute("theme", next)));
  cleanups.push(
    locale.subscribe((next) => element.setAttribute("locale", next)),
  );
  cleanups.push(mode.subscribe((next) => element.setAttribute("mode", next)));

  const onReady = (event: Event) => {
    if (event instanceof CustomEvent) {
      const detail = event.detail as WasmOfficeReadyDetail;
      snapshotStore.set(detail.snapshot);
      readyCountStore.update((count) => count + 1);
      attachCommands();
      pushEvent(
        "ready",
        `${detail.format}/${detail.engineMode} id=${detail.snapshot.documentId.slice(0, 8)}`,
      );
    }
  };
  const onChange = () => {
    const snap = element.getSnapshot();
    snapshotStore.set(snap);
    syncCommandStores();
    if (snap) {
      pushEvent("change", `rev=${snap.revision} mod=${String(snap.modified)}`);
    }
  };
  const onCommand = (event: Event) => {
    if (event instanceof CustomEvent) {
      const detail = event.detail as WasmOfficeCommandDetail;
      if (detail.commandId === "save") saveStore.set(detail.state);
      if (detail.commandId === "undo") undoStore.set(detail.state);
      if (detail.commandId === "redo") redoStore.set(detail.state);
      pushEvent(
        "command",
        `${detail.commandId} enabled=${String(detail.state?.enabled ?? false)}`,
      );
    }
  };
  const onError = (event: Event) => {
    if (event instanceof CustomEvent) {
      const detail = event.detail as WasmOfficeErrorDetail;
      pushEvent("error", detail.message);
    }
  };

  element.addEventListener("wasmoffice-ready", onReady);
  element.addEventListener("wasmoffice-change", onChange);
  element.addEventListener("wasmoffice-command", onCommand);
  element.addEventListener("wasmoffice-error", onError);
  cleanups.push(() => {
    element.removeEventListener("wasmoffice-ready", onReady);
    element.removeEventListener("wasmoffice-change", onChange);
    element.removeEventListener("wasmoffice-command", onCommand);
    element.removeEventListener("wasmoffice-error", onError);
  });

  cleanups.push(
    element.subscribe(() => {
      snapshotStore.set(element.getSnapshot());
      syncCommandStores();
    }),
  );

  if (element.commands) attachCommands();

  return {
    theme,
    locale,
    mode,
    snapshot: { subscribe: snapshotStore.subscribe },
    saveCommand: { subscribe: saveStore.subscribe },
    undoCommand: { subscribe: undoStore.subscribe },
    redoCommand: { subscribe: redoStore.subscribe },
    events: { subscribe: eventsStore.subscribe },
    readyCount: { subscribe: readyCountStore.subscribe },
    destroy() {
      while (commandCleanups.length > 0) {
        commandCleanups.pop()?.();
      }
      while (cleanups.length > 0) {
        cleanups.pop()?.();
      }
    },
  };
}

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
 * Self-contained offline Vue 3 Composition API-compatible reactivity helper.
 * Preserves ref/computed/watch/onMounted/onBeforeUnmount contracts with zero
 * CDN fetches. Real Vue 3 hosts import these primitives directly from "vue"
 * and set compilerOptions.isCustomElement = (tag) => tag === "wasmoffice-editor".
 */

type Subscriber = () => void;

const trackerStack: Subscriber[] = [];

export interface Ref<T> {
  value: T;
  subscribe(listener: Subscriber): () => void;
}

export interface ComputedRef<T> {
  readonly value: T;
  subscribe(listener: Subscriber): () => void;
}

export function ref<T>(initialValue: T): Ref<T> {
  let current = initialValue;
  const subscribers = new Set<Subscriber>();

  return {
    get value(): T {
      const active = trackerStack.at(-1);
      if (active) subscribers.add(active);
      return current;
    },
    set value(next: T) {
      if (Object.is(current, next)) return;
      current = next;
      for (const listener of Array.from(subscribers)) {
        listener();
      }
    },
    subscribe(listener: Subscriber): () => void {
      subscribers.add(listener);
      return () => {
        subscribers.delete(listener);
      };
    },
  };
}

export function computed<T>(getter: () => T): ComputedRef<T> {
  return {
    get value(): T {
      return getter();
    },
    subscribe(listener: Subscriber): () => void {
      let dirty = false;
      const run = () => {
        if (dirty) return;
        dirty = true;
        queueMicrotask(() => {
          dirty = false;
          listener();
        });
      };
      trackerStack.push(run);
      try {
        getter();
      } finally {
        trackerStack.pop();
      }
      return () => {
        dirty = true;
      };
    },
  };
}

export function watch<T>(
  source: Ref<T>,
  callback: (next: T, prev: T) => void,
  options?: { readonly immediate?: boolean },
): () => void {
  let previous = source.value;
  if (options?.immediate) {
    callback(previous, previous);
  }
  return source.subscribe(() => {
    const next = source.value;
    const prev = previous;
    previous = next;
    callback(next, prev);
  });
}

export interface VueScope {
  onMounted(hook: () => void): void;
  onBeforeUnmount(hook: () => void): void;
  mount(): void;
  unmount(): void;
}

export function createVueScope(): VueScope {
  const mountedHooks: (() => void)[] = [];
  const unmountHooks: (() => void)[] = [];
  let mounted = false;
  return {
    onMounted(hook) {
      mountedHooks.push(hook);
    },
    onBeforeUnmount(hook) {
      unmountHooks.push(hook);
    },
    mount() {
      if (mounted) return;
      mounted = true;
      for (const hook of mountedHooks) hook();
    },
    unmount() {
      if (!mounted) return;
      mounted = false;
      while (unmountHooks.length > 0) {
        unmountHooks.pop()?.();
      }
    },
  };
}

export interface VueEditorBindings {
  readonly theme: Ref<ElementTheme>;
  readonly locale: Ref<ElementLocale>;
  readonly mode: Ref<EditorMode>;
  readonly snapshot: Ref<ElementSnapshot | undefined>;
  readonly saveCommand: Ref<CommandState | undefined>;
  readonly undoCommand: Ref<CommandState | undefined>;
  readonly redoCommand: Ref<CommandState | undefined>;
  readonly openCount: Ref<number>;
  readonly lastError: Ref<string>;
  readonly unmount: () => void;
}

/**
 * Bind Vue-compatible scalar refs to <wasmoffice-editor> attributes.
 * Updating theme/locale/mode mutates HTML attributes in-place so the
 * custom element never reopens or discards an unsaved document.
 */
export function bindVueEditor(
  element: WasmOfficeEditorElement,
  initial: {
    readonly theme?: ElementTheme;
    readonly locale?: ElementLocale;
    readonly mode?: EditorMode;
  } = {},
): VueEditorBindings {
  const scope = createVueScope();
  const theme = ref<ElementTheme>(initial.theme ?? element.theme);
  const locale = ref<ElementLocale>(initial.locale ?? element.locale);
  const mode = ref<EditorMode>(initial.mode ?? element.mode);
  const snapshot = ref<ElementSnapshot | undefined>(element.getSnapshot());
  const saveCommand = ref<CommandState | undefined>(undefined);
  const undoCommand = ref<CommandState | undefined>(undefined);
  const redoCommand = ref<CommandState | undefined>(undefined);
  const openCount = ref(0);
  const lastError = ref("");

  const cleanups: (() => void)[] = [];
  let commandCleanups: (() => void)[] = [];

  const syncCommandRefs = () => {
    const api = element.commands;
    saveCommand.value = api?.getSnapshot("save");
    undoCommand.value = api?.getSnapshot("undo");
    redoCommand.value = api?.getSnapshot("redo");
  };

  const attachCommandSubscriptions = () => {
    while (commandCleanups.length > 0) {
      commandCleanups.pop()?.();
    }
    const api = element.commands;
    if (!api?.subscribeCommand) return;
    const targets: readonly (readonly [
      string,
      Ref<CommandState | undefined>,
    ])[] = [
      ["save", saveCommand],
      ["undo", undoCommand],
      ["redo", redoCommand],
    ];
    for (const [id, target] of targets) {
      target.value = api.getSnapshot(id);
      const unsub = api.subscribeCommand(id, () => {
        target.value = api.getSnapshot(id);
      });
      commandCleanups.push(unsub);
    }
  };

  scope.onMounted(() => {
    cleanups.push(
      watch(
        theme,
        (next) => {
          element.setAttribute("theme", next);
        },
        { immediate: true },
      ),
    );
    cleanups.push(
      watch(
        locale,
        (next) => {
          element.setAttribute("locale", next);
        },
        { immediate: true },
      ),
    );
    cleanups.push(
      watch(
        mode,
        (next) => {
          element.setAttribute("mode", next);
        },
        { immediate: true },
      ),
    );

    const onReady = (event: Event) => {
      if (event instanceof CustomEvent) {
        const detail = event.detail as WasmOfficeReadyDetail;
        snapshot.value = detail.snapshot;
        openCount.value += 1;
        attachCommandSubscriptions();
      }
    };
    const onChange = () => {
      snapshot.value = element.getSnapshot();
      syncCommandRefs();
    };
    const onCommand = (event: Event) => {
      if (event instanceof CustomEvent) {
        const detail = event.detail as WasmOfficeCommandDetail;
        if (detail.commandId === "save") saveCommand.value = detail.state;
        if (detail.commandId === "undo") undoCommand.value = detail.state;
        if (detail.commandId === "redo") redoCommand.value = detail.state;
      }
    };
    const onError = (event: Event) => {
      if (event instanceof CustomEvent) {
        const detail = event.detail as WasmOfficeErrorDetail;
        lastError.value = detail.message;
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

    const unsubSnapshot = element.subscribe(() => {
      snapshot.value = element.getSnapshot();
      syncCommandRefs();
    });
    cleanups.push(unsubSnapshot);

    if (element.commands) {
      attachCommandSubscriptions();
    }
  });

  scope.onBeforeUnmount(() => {
    while (commandCleanups.length > 0) {
      commandCleanups.pop()?.();
    }
    while (cleanups.length > 0) {
      cleanups.pop()?.();
    }
  });

  scope.mount();

  return {
    theme,
    locale,
    mode,
    snapshot,
    saveCommand,
    undoCommand,
    redoCommand,
    openCount,
    lastError,
    unmount: () => scope.unmount(),
  };
}

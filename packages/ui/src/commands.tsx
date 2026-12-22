import "./singleton.js";
import {
  createContext,
  memo,
  startTransition,
  useCallback,
  useContext,
  useOptimistic,
  useRef,
  useState,
  useSyncExternalStore,
  type ReactNode,
} from "react";
import { focusedElement } from "@wasmoffice/web-core/editor-state";
import {
  CommandUnavailable,
  EditorCommandRegistry,
  type CommandDefinition as BaseCommandDefinition,
  type CommandState as BaseCommandState,
  type CommandTarget,
  type EditorCommandApi,
} from "@wasmoffice/web-core/editor-commands";
import type { EditorController } from "./controller.js";
import type { EditorHost } from "./types.js";
import { Icon, type IconName } from "./icons.js";
import { messages } from "./messages.js";

export { CommandUnavailable, type CommandTarget, type EditorCommandApi };

export interface CommandState extends BaseCommandState {
  readonly icon?: IconName;
}

export type CommandDefinition = Omit<CommandState, "available" | "enabled"> & {
  run(verify?: () => void): unknown | Promise<unknown>;
};

export class EditorCommands<E extends EditorHost> implements EditorCommandApi {
  private readonly registry: EditorCommandRegistry;

  constructor(private readonly controller: EditorController<E>) {
    this.registry = new EditorCommandRegistry({
      get stateToken() {
        return controller.getUiSnapshot();
      },
      get active() {
        const { file, document } = controller.getUiSnapshot();
        return !!file && !!document && !document.closed;
      },
      get composition() {
        return !!controller.getUiSnapshot().document?.composition;
      },
      get dragging() {
        return !!controller.getUiSnapshot().document?.dragging;
      },
      get paused() {
        return !!controller.getUiSnapshot().document?.paused;
      },
      get unavailableMessage() {
        return messages(controller.getUiSnapshot().locale).commandUnavailable;
      },
      get targetChangedMessage() {
        return messages(controller.getUiSnapshot().locale).targetChanged;
      },
      reservedIds: [
        "save",
        "undo",
        "redo",
        "copy",
        ...(controller.product.reservedCommandIds ?? []),
      ],
      reservedShortcuts: [
        "S",
        "Z",
        "Shift+Z",
        ...(controller.product.reservedCommandShortcuts ?? []),
      ],
      subscribe: (listener) => controller.subscribe(listener),
      builtInDefinitions: () => this.builtInDefinitions(),
      captureTarget: () => {
        const { document: doc, file } = controller.getUiSnapshot();
        return (
          doc && {
            documentId: doc.documentId,
            revision: doc.revision,
            selection:
              (file && controller.product.selectionKey?.(file.editor)) ??
              doc.selection,
          }
        );
      },
      reportError: (error) => controller.report(error),
    });
  }

  private builtInDefinitions(): readonly BaseCommandDefinition[] {
    const state = this.controller.getUiSnapshot();
    const { file, document } = state;
    if (!file || !document || document.closed) return [];
    const t = messages(state.locale);
    const unavailable =
      state.loading ||
      document.paused ||
      document.composition ||
      document.dragging;
    const blocked = unavailable || document.recoveryNeeded;
    const disabledReason = blocked
      ? document.error || t.commandUnavailable
      : undefined;
    const viewReason = state.mode === "view" ? t.viewOnly : undefined;
    const historyReason = (unavailable && t.commandUnavailable) || viewReason;
    const saveReason =
      state.loading || state.saving || document.composition || document.dragging
        ? t.commandUnavailable
        : viewReason;
    const copyReason =
      disabledReason ||
      (file.clipboard().canCopy ? undefined : t.commandUnavailable);
    return [
      {
        id: "save",
        label: state.saving ? t.saving : t.save,
        icon: "save",
        shortcut: "S",
        ...(saveReason ? { disabledReason: saveReason } : {}),
        run: this.controller.save,
      },
      {
        id: "undo",
        label: t.undo,
        icon: "undo",
        shortcut: "Z",
        ...(historyReason || !document.canUndo
          ? { disabledReason: historyReason || t.commandUnavailable }
          : {}),
        run: (verify) => file.editor.undo(verify),
      },
      {
        id: "redo",
        label: t.redo,
        icon: "redo",
        shortcut: "Shift+Z",
        ...(historyReason || !document.canRedo
          ? { disabledReason: historyReason || t.commandUnavailable }
          : {}),
        run: (verify) => file.editor.redo(verify),
      },
      {
        id: "copy",
        label: t.copy,
        icon: "copy",
        ...(copyReason ? { disabledReason: copyReason } : {}),
        run: () => file.editor.copy(),
      },
      ...(this.controller.product.commands?.({
        controller: this.controller,
        state,
        file,
        disabled: blocked || state.mode === "view",
      }) ?? []),
    ];
  }

  attachRoot(root: ShadowRoot | HTMLElement): () => void {
    return this.registry.attachRoot(root);
  }

  dispose(): void {
    this.registry.dispose();
  }

  readonly subscribe = (listener: () => void) =>
    this.registry.subscribe(listener);

  readonly subscribeCommand = (id: string, listener: () => void) =>
    this.registry.subscribeCommand(id, listener);

  assertCanRegister(
    definition: BaseCommandDefinition,
    ignoreIds?: ReadonlySet<string>,
  ): void {
    this.registry.assertCanRegister(definition, ignoreIds);
  }

  readonly register = (definition: BaseCommandDefinition) =>
    this.registry.register(definition);

  publish(): void {
    this.registry.publish();
  }

  readonly getSnapshot = (id: string): CommandState | undefined =>
    this.registry.getSnapshot(id) as CommandState | undefined;

  readonly captureTarget = (): CommandTarget | undefined =>
    this.registry.captureTarget();

  assertTarget(target: CommandTarget): void {
    this.registry.assertTarget(target);
  }

  readonly execute = (id: string, target?: CommandTarget): Promise<void> =>
    this.registry.execute(id, target);

  /** Report whether document commands are currently in flight. */
  isBusy(): boolean {
    return (this.controller.getUiSnapshot().document?.busy ?? 0) > 0;
  }

  /** Wait for an in-flight blur commit triggered by clicking a history button to settle. */
  waitForIdle(): Promise<boolean> {
    const snap = this.controller.getUiSnapshot().document;
    if (!snap || snap.busy === 0) return Promise.resolve(true);
    const startError = snap.error;
    return new Promise((resolve) => {
      const check = () => {
        const next = this.controller.getUiSnapshot().document;
        if (!next || next.closed) {
          unsubscribe();
          resolve(false);
        } else if (next.busy === 0) {
          unsubscribe();
          resolve(
            !next.recoveryNeeded && (!next.error || next.error === startError),
          );
        }
      };
      const unsubscribe = this.controller.subscribe(check);
      check();
    });
  }
}

const CommandContext = createContext<EditorCommandApi | undefined>(undefined);
const idleSubscribe = () => () => {};
const emptySnapshot = () => undefined;

export function EditorCommandProvider({
  commands,
  children,
}: {
  commands: EditorCommandApi;
  children: ReactNode;
}) {
  return (
    <CommandContext.Provider value={commands}>
      {children}
    </CommandContext.Provider>
  );
}

export function useEditorCommand(
  id: string,
  commands?: EditorCommandApi,
): CommandState | undefined {
  const provided = useContext(CommandContext);
  const api = commands ?? provided;
  const subscribe = useCallback(
    (listener: () => void) =>
      api?.subscribeCommand?.(id, listener) ??
      api?.subscribe(listener) ??
      idleSubscribe(),
    [api, id],
  );
  return useSyncExternalStore(
    subscribe,
    () => api?.getSnapshot(id) as CommandState | undefined,
    emptySnapshot,
  );
}

export const EditorCommandButton = memo(function EditorCommandButton({
  id,
  commands,
  iconOnly = false,
  children,
}: {
  id: string;
  commands?: EditorCommandApi;
  /** Show only the icon; the label stays as the accessible name and tooltip. */
  iconOnly?: boolean;
  children?: ReactNode;
}) {
  const provided = useContext(CommandContext);
  const api = commands ?? provided;
  const state = useEditorCommand(id, api);
  const [pressed, setPressed] = useOptimistic(state?.pressed);
  const history = id === "undo" || id === "redo";
  const [focused, setFocused] = useState(false);
  const blurredControl = useRef(false);
  // Native disabling discards focus when the last history entry is consumed.
  const keepDisabledFocus = history && focused && !state?.enabled;
  return (
    <button
      type="button"
      className={
        iconOnly && state?.icon
          ? "wasmoffice-command wasmoffice-command-icon"
          : "wasmoffice-command"
      }
      title={state?.disabledReason ?? state?.label}
      aria-description={state?.disabledReason}
      aria-pressed={pressed}
      disabled={!state?.enabled && !keepDisabledFocus}
      aria-disabled={keepDisabledFocus || undefined}
      data-disabled={keepDisabledFocus || undefined}
      tabIndex={keepDisabledFocus ? -1 : undefined}
      onFocus={history ? () => setFocused(true) : undefined}
      onBlur={history ? () => setFocused(false) : undefined}
      onMouseDown={(event) => {
        blurredControl.current = false;
        if (event.button !== 0 || api !== provided || !history) return;
        const button = event.currentTarget;
        const root = button.closest(".wasmoffice-root");
        const active = focusedElement(button);
        if (
          root &&
          active?.hasAttribute("data-wasmoffice-canvas-input") &&
          active.closest(".wasmoffice-root") === root
        )
          event.preventDefault();
        else if (
          root &&
          (active instanceof HTMLInputElement ||
            active instanceof HTMLTextAreaElement ||
            active instanceof HTMLSelectElement) &&
          active.closest(".wasmoffice-root") === root
        )
          blurredControl.current = true;
      }}
      onClick={() => {
        const waitBlur = blurredControl.current;
        blurredControl.current = false;
        if (!state?.enabled || !api) return;
        const run = () => {
          if (pressed === undefined) {
            void api.execute(id).catch(() => {});
            return;
          }
          startTransition(async () => {
            setPressed(pressed !== true);
            await api.execute(id).catch(() => {});
          });
        };
        if (waitBlur && api instanceof EditorCommands && api.isBusy()) {
          void api.waitForIdle().then((ok) => {
            if (ok) run();
          });
          return;
        }
        run();
      }}
    >
      {state?.icon && <Icon name={state.icon} />}
      <span>{children ?? state?.label ?? id}</span>
    </button>
  );
});

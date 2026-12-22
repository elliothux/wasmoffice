import { DocumentError } from "@wasmoffice/wasm";
import { shallowEqual } from "./editor-store.js";

export interface CommandState {
  readonly id: string;
  readonly label: string;
  readonly icon?: string;
  readonly shortcut?: string;
  readonly available: boolean;
  readonly enabled: boolean;
  readonly pressed?: boolean | "mixed";
  readonly value?: string | number;
  readonly disabledReason?: string;
}

export type CommandDefinition = Omit<CommandState, "available" | "enabled"> & {
  run(verify?: () => void): unknown | Promise<unknown>;
};

export interface CommandTarget {
  readonly documentId: string;
  readonly revision: number;
  readonly selection: string;
}

export interface EditorCommandApi {
  subscribe(listener: () => void): () => void;
  subscribeCommand?(id: string, listener: () => void): () => void;
  getSnapshot(id: string): CommandState | undefined;
  captureTarget(): CommandTarget | undefined;
  assertTarget(target: CommandTarget): void;
  execute(id: string, target?: CommandTarget): Promise<void>;
  register(definition: CommandDefinition): () => void;
}

export class CommandUnavailable extends DocumentError {
  constructor(
    code:
      | "unavailable"
      | "disabled"
      | "target-changed"
      | "duplicate-command"
      | "shortcut-conflict",
    message: string,
  ) {
    super(code, message, "", -1);
    this.name = "CommandUnavailable";
  }
}

export function normalizeShortcut(shortcut: string): string {
  const parts = shortcut
    .split("+")
    .map((part) => part.trim())
    .filter(Boolean);
  if (!parts.length) return "";
  const modifiers = new Set<string>();
  let key = "";
  for (const part of parts) {
    const lower = part.toLowerCase();
    if (lower === "mod" || lower === "ctrl" || lower === "meta") {
      modifiers.add("mod");
    } else if (lower === "shift") {
      modifiers.add("shift");
    } else if (lower === "alt" || lower === "option") {
      modifiers.add("alt");
    } else {
      key = lower;
    }
  }
  if (!key) return "";
  // Single-letter built-in shortcuts like "S" or "Shift+Z" implicitly require Mod.
  if (!modifiers.has("mod") && !modifiers.has("alt")) modifiers.add("mod");
  const ordered = ["mod", "shift", "alt"].filter((m) => modifiers.has(m));
  return [...ordered, key].join("+");
}

export function eventShortcut(event: KeyboardEvent): string {
  const mod = event.ctrlKey || event.metaKey;
  if (!mod && !event.altKey) return "";
  const key = event.key.toLowerCase();
  if (
    !key ||
    key === "control" ||
    key === "meta" ||
    key === "shift" ||
    key === "alt"
  )
    return "";
  const parts: string[] = [];
  if (mod) parts.push("mod");
  if (event.shiftKey) parts.push("shift");
  if (event.altKey) parts.push("alt");
  parts.push(key);
  return parts.join("+");
}

export interface CommandHostSource {
  readonly stateToken: unknown;
  readonly active: boolean;
  readonly composition: boolean;
  readonly dragging: boolean;
  readonly paused: boolean;
  readonly unavailableMessage: string;
  readonly targetChangedMessage: string;
  readonly reservedIds?: readonly string[];
  readonly reservedShortcuts?: readonly string[];
  subscribe(listener: () => void): () => void;
  builtInDefinitions(): readonly CommandDefinition[];
  captureTarget(): CommandTarget | undefined;
  reportError(error: unknown): void;
}

/** Instance-isolated command registry shared by built-in, declarative, and imperative commands. */
export class EditorCommandRegistry implements EditorCommandApi {
  private currentToken: unknown;
  private version = 0;
  private readonly listeners = new Map<string, Set<() => void>>();
  private readonly custom = new Map<string, CommandDefinition>();
  private readonly customShortcuts = new Map<string, string>();
  private readonly reservedIds: Set<string>;
  private readonly reservedShortcuts: Set<string>;
  private builtInIds = new Set<string>();
  private entries = new Map<
    string,
    { state: CommandState; run: CommandDefinition["run"]; shortcutKey: string }
  >();
  private shortcutIndex = new Map<string, string>();
  private detachKeyboard: (() => void) | undefined;

  constructor(private readonly source: CommandHostSource) {
    this.reservedIds = new Set(source.reservedIds ?? []);
    this.reservedShortcuts = new Set(
      (source.reservedShortcuts ?? [])
        .map((shortcut) => normalizeShortcut(shortcut))
        .filter(Boolean),
    );
  }

  readonly subscribe = (listener: () => void) =>
    this.source.subscribe(listener);

  readonly subscribeCommand = (
    id: string,
    listener: () => void,
  ): (() => void) => {
    const listeners = this.listeners.get(id) ?? new Set();
    this.listeners.set(id, listeners);
    listeners.add(listener);
    return () => {
      listeners.delete(listener);
      if (!listeners.size && this.listeners.get(id) === listeners)
        this.listeners.delete(id);
    };
  };

  attachRoot(root: ShadowRoot | HTMLElement): () => void {
    this.detachKeyboard?.();
    const onKeyDown = (event: Event) => {
      if (!(event instanceof KeyboardEvent)) return;
      if (
        event.defaultPrevented ||
        event.isComposing ||
        event.keyCode === 229 ||
        this.source.composition ||
        this.source.dragging ||
        this.source.paused
      )
        return;
      const target = event.target;
      if (
        target instanceof HTMLElement &&
        !target.hasAttribute("data-wasmoffice-canvas-input") &&
        (target.tagName === "INPUT" ||
          target.tagName === "TEXTAREA" ||
          target.tagName === "SELECT" ||
          target.isContentEditable)
      )
        return;
      this.refresh();
      const normalized = eventShortcut(event);
      if (!normalized) return;
      const id = this.shortcutIndex.get(normalized);
      if (!id || !this.custom.has(id)) return;
      const entry = this.entries.get(id);
      if (!entry?.state.enabled) return;
      event.preventDefault();
      event.stopPropagation();
      const captured = this.captureTarget();
      void this.execute(id, captured).catch(() => {});
    };
    root.addEventListener("keydown", onKeyDown);
    const detach = () => {
      root.removeEventListener("keydown", onKeyDown);
      if (this.detachKeyboard === detach) this.detachKeyboard = undefined;
    };
    this.detachKeyboard = detach;
    return detach;
  }

  dispose(): void {
    this.detachKeyboard?.();
    this.detachKeyboard = undefined;
    this.listeners.clear();
    this.custom.clear();
    this.customShortcuts.clear();
    this.builtInIds.clear();
    this.entries.clear();
    this.shortcutIndex.clear();
  }

  assertCanRegister(
    definition: CommandDefinition,
    ignoreIds?: ReadonlySet<string>,
  ): void {
    if (!definition.id.trim())
      throw new CommandUnavailable(
        "unavailable",
        "Command id must be non-empty",
      );
    this.refresh();
    const isIgnored = ignoreIds?.has(definition.id) === true;
    if (
      this.reservedIds.has(definition.id) ||
      this.builtInIds.has(definition.id) ||
      (!isIgnored && this.custom.has(definition.id))
    )
      throw new CommandUnavailable(
        "duplicate-command",
        `Command "${definition.id}" is already registered`,
      );
    const shortcutKey = definition.shortcut
      ? normalizeShortcut(definition.shortcut)
      : "";
    if (!shortcutKey) return;
    const customShortcutOwner = this.customShortcuts.get(shortcutKey);
    const entryShortcutOwner = this.shortcutIndex.get(shortcutKey);
    const customConflict =
      customShortcutOwner !== undefined &&
      ignoreIds?.has(customShortcutOwner) !== true;
    const entryConflict =
      entryShortcutOwner !== undefined &&
      ignoreIds?.has(entryShortcutOwner) !== true;
    if (
      this.reservedShortcuts.has(shortcutKey) ||
      customConflict ||
      entryConflict
    )
      throw new CommandUnavailable(
        "shortcut-conflict",
        `Shortcut "${definition.shortcut}" conflicts with an existing command`,
      );
  }

  readonly register = (definition: CommandDefinition): (() => void) => {
    this.assertCanRegister(definition);
    const shortcutKey = definition.shortcut
      ? normalizeShortcut(definition.shortcut)
      : "";
    this.custom.set(definition.id, definition);
    if (shortcutKey) this.customShortcuts.set(shortcutKey, definition.id);
    this.version++;
    this.publish();
    let active = true;
    return () => {
      if (!active) return;
      active = false;
      if (this.custom.get(definition.id) === definition)
        this.custom.delete(definition.id);
      if (
        shortcutKey &&
        this.customShortcuts.get(shortcutKey) === definition.id
      )
        this.customShortcuts.delete(shortcutKey);
      this.version++;
      this.publish();
    };
  };

  publish(): void {
    const previous = this.entries;
    this.refresh();
    if (!this.listeners.size) return;
    for (const [id, listeners] of this.listeners) {
      if (previous.get(id)?.state === this.entries.get(id)?.state) continue;
      for (const listener of listeners) {
        try {
          listener();
        } catch {
          /* Observers cannot change command availability. */
        }
      }
    }
  }

  private refresh(): void {
    const token = this.source.stateToken;
    const key = `${this.version}`;
    if (
      this.currentToken !== undefined &&
      Object.is(this.currentToken, token) &&
      this.lastVersionKey === key
    )
      return;
    this.currentToken = token;
    this.lastVersionKey = key;
    const previous = this.entries;
    this.builtInIds = new Set();
    this.entries = new Map();
    this.shortcutIndex = new Map();
    if (!this.source.active) return;
    const locked =
      this.source.composition || this.source.dragging || this.source.paused;
    const builtIns = this.source.builtInDefinitions();
    const builtInIds = new Set(builtIns.map((item) => item.id));
    this.builtInIds = builtInIds;
    const allDefinitions: CommandDefinition[] = [
      ...builtIns,
      ...[...this.custom.values()]
        .filter((item) => !builtInIds.has(item.id))
        .map((item) =>
          locked && !item.disabledReason
            ? { ...item, disabledReason: this.source.unavailableMessage }
            : item,
        ),
    ];
    for (const { run, ...command } of allDefinitions) {
      const next: CommandState = {
        ...command,
        available: true,
        enabled: !command.disabledReason,
      };
      const before = previous.get(command.id)?.state;
      const stable = before && shallowEqual(before, next);
      const shortcutKey = command.shortcut
        ? normalizeShortcut(command.shortcut)
        : "";
      if (shortcutKey && !this.shortcutIndex.has(shortcutKey))
        this.shortcutIndex.set(shortcutKey, command.id);
      this.entries.set(command.id, {
        run,
        shortcutKey,
        state: stable ? before : Object.freeze(next),
      });
    }
  }

  private lastVersionKey = "";

  readonly getSnapshot = (id: string): CommandState | undefined => {
    this.refresh();
    return this.entries.get(id)?.state;
  };

  readonly captureTarget = (): CommandTarget | undefined =>
    this.source.captureTarget();

  assertTarget(target: CommandTarget): void {
    const current = this.captureTarget();
    if (
      target.documentId !== current?.documentId ||
      target.revision !== current.revision ||
      target.selection !== current.selection
    )
      throw new CommandUnavailable(
        "target-changed",
        this.source.targetChangedMessage,
      );
  }

  readonly execute = async (
    id: string,
    target?: CommandTarget,
  ): Promise<void> => {
    this.refresh();
    const entry = this.entries.get(id);
    const effectiveTarget = target ?? this.captureTarget();
    try {
      if (effectiveTarget) this.assertTarget(effectiveTarget);
      if (this.source.composition || this.source.dragging || this.source.paused)
        throw new CommandUnavailable(
          "disabled",
          this.source.unavailableMessage,
        );
      if (!entry)
        throw new CommandUnavailable(
          "unavailable",
          this.source.unavailableMessage,
        );
      if (!entry.state.enabled)
        throw new CommandUnavailable(
          "disabled",
          entry.state.disabledReason ?? entry.state.label,
        );
      const verify = effectiveTarget
        ? () => {
            if (
              this.source.composition ||
              this.source.dragging ||
              this.source.paused
            )
              throw new CommandUnavailable(
                "disabled",
                this.source.unavailableMessage,
              );
            if (!target && (id === "undo" || id === "redo")) {
              const current = this.captureTarget();
              if (!current || current.documentId !== effectiveTarget.documentId)
                throw new CommandUnavailable(
                  "target-changed",
                  this.source.targetChangedMessage,
                );
              return;
            }
            this.assertTarget(effectiveTarget);
          }
        : undefined;
      await entry.run(verify);
    } catch (error) {
      this.source.reportError(error);
      throw error;
    }
  };
}

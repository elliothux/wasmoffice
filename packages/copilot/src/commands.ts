export type SlashCommandId =
  | "/deck"
  | "/audit"
  | "/summarize"
  | "/rewrite"
  | "/translate"
  | "/skill"
  | "/undo";

export interface SlashCommandDef {
  readonly id: SlashCommandId;
  readonly name: string;
  readonly description: string;
  readonly argHint?: string | undefined;
  readonly sample?: string | undefined;
}

export const SLASH_COMMANDS: readonly SlashCommandDef[] = Object.freeze([
  Object.freeze({
    id: "/deck",
    name: "deck",
    description: "Plan and build a presentation deck step by step",
    argHint: "<topic>",
    sample: "/deck Q4 product launch roadmap",
  }),
  Object.freeze({
    id: "/audit",
    name: "audit",
    description: "Audit document structure, formatting, and issues",
    sample: "/audit",
  }),
  Object.freeze({
    id: "/summarize",
    name: "summarize",
    description: "Summarize the document or current selection",
    argHint: "[focus]",
    sample: "/summarize executive takeaways",
  }),
  Object.freeze({
    id: "/rewrite",
    name: "rewrite",
    description: "Rewrite the selection as a reviewable edit",
    argHint: "<tone or instruction>",
    sample: "/rewrite concise executive tone",
  }),
  Object.freeze({
    id: "/translate",
    name: "translate",
    description: "Translate the selection into a target language",
    argHint: "<language>",
    sample: "/translate Chinese",
  }),
  Object.freeze({
    id: "/skill",
    name: "skill",
    description: "Load an approved skill by name for this turn",
    argHint: "<name>",
    sample: "/skill deck-design",
  }),
  Object.freeze({
    id: "/undo",
    name: "undo",
    description: "Undo the last approved Copilot edit",
    sample: "/undo",
  }),
]);

export function matchSlashCommands(input: string): readonly SlashCommandDef[] {
  const trimmed = input.trimStart();
  if (!trimmed.startsWith("/")) return [];
  const spaceIndex = trimmed.search(/\s/);
  if (spaceIndex >= 0) return [];
  const query = trimmed.toLowerCase();
  return SLASH_COMMANDS.filter((cmd) => cmd.id.startsWith(query));
}

export interface ParsedSlashCommand {
  readonly command: SlashCommandDef;
  readonly args: string;
}

export function parseSlashCommand(
  input: string,
): ParsedSlashCommand | undefined {
  const trimmed = input.trim();
  if (!trimmed.startsWith("/")) return undefined;
  const spaceIndex = trimmed.search(/\s/);
  const head = (
    spaceIndex >= 0 ? trimmed.slice(0, spaceIndex) : trimmed
  ).toLowerCase();
  const args = spaceIndex >= 0 ? trimmed.slice(spaceIndex + 1).trim() : "";
  const command = SLASH_COMMANDS.find((cmd) => cmd.id === head);
  return command ? { command, args } : undefined;
}

export type SelectionActionId =
  "rewrite" | "summarize" | "tighten" | "translate" | "audit";

export interface SelectionActionDef {
  readonly id: SelectionActionId;
  readonly label: string;
  readonly prompt: string;
  readonly slashCommand: SlashCommandId;
}

export const SELECTION_ACTIONS: readonly SelectionActionDef[] = Object.freeze([
  Object.freeze({
    id: "rewrite",
    label: "Rewrite",
    prompt: "Rewrite the selected content clearly and concisely.",
    slashCommand: "/rewrite",
  }),
  Object.freeze({
    id: "summarize",
    label: "Summarize",
    prompt: "Summarize the key points from the selected content.",
    slashCommand: "/summarize",
  }),
  Object.freeze({
    id: "tighten",
    label: "Tighten",
    prompt: "Tighten the selected text while keeping all facts intact.",
    slashCommand: "/rewrite",
  }),
  Object.freeze({
    id: "translate",
    label: "Translate",
    prompt: "Translate the selected content into English.",
    slashCommand: "/translate",
  }),
  Object.freeze({
    id: "audit",
    label: "Audit Selection",
    prompt: "Audit the selected content for clarity, consistency, and issues.",
    slashCommand: "/audit",
  }),
]);

export interface InlineSuggestionState {
  readonly text: string;
  readonly targetRevision: number;
  readonly visible: boolean;
}

export interface KeyboardEventLike {
  readonly key: string;
  readonly keyCode: number;
  readonly isComposing: boolean;
  readonly ctrlKey?: boolean | undefined;
  readonly metaKey?: boolean | undefined;
  readonly altKey?: boolean | undefined;
  readonly shiftKey?: boolean | undefined;
  preventDefault(): void;
}

export type InlineSuggestionKeyResult =
  | { readonly handled: false; readonly action: "none" }
  | { readonly handled: true; readonly action: "dismiss" }
  | {
      readonly handled: true;
      readonly action: "accept";
      readonly text: string;
    };

const EMPTY_SUGGESTION: InlineSuggestionState = Object.freeze({
  text: "",
  targetRevision: 0,
  visible: false,
});

/** Returns true when a keyboard event belongs to an active IME composition session. */
export function isImeComposingEvent(event: {
  readonly isComposing: boolean;
  readonly keyCode: number;
}): boolean {
  return event.isComposing || event.keyCode === 229;
}

/**
 * Manages inline ghost-text suggestions with IME-safe Tab acceptance and Esc dismissal.
 * Rejects stale suggestions whose `targetRevision` no longer matches the active document.
 */
export class InlineSuggestionController {
  private readonly listeners = new Set<() => void>();
  private state: InlineSuggestionState = EMPTY_SUGGESTION;

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private emit(next: InlineSuggestionState): void {
    this.state = next;
    for (const listener of this.listeners) {
      listener();
    }
  }

  getState(): InlineSuggestionState {
    return this.state;
  }

  show(text: string, targetRevision: number): void {
    if (!text.trim()) {
      this.dismiss();
      return;
    }
    this.emit(Object.freeze({ text, targetRevision, visible: true }));
  }

  accept(currentRevision?: number): string | undefined {
    if (!this.state.visible) return undefined;
    if (
      currentRevision !== undefined &&
      this.state.targetRevision !== currentRevision
    ) {
      this.emit(EMPTY_SUGGESTION);
      return undefined;
    }
    const accepted = this.state.text;
    this.emit(EMPTY_SUGGESTION);
    return accepted;
  }

  dismiss(): void {
    if (!this.state.visible && this.state.text.length === 0) return;
    this.emit(EMPTY_SUGGESTION);
  }

  handleKeyDown(
    event: KeyboardEventLike,
    currentRevision?: number,
  ): InlineSuggestionKeyResult {
    if (!this.state.visible || isImeComposingEvent(event)) {
      return { handled: false, action: "none" };
    }
    if (
      event.key === "Tab" &&
      !event.ctrlKey &&
      !event.metaKey &&
      !event.altKey &&
      !event.shiftKey
    ) {
      const text = this.accept(currentRevision);
      if (text !== undefined) {
        event.preventDefault();
        return { handled: true, action: "accept", text };
      }
      return { handled: false, action: "none" };
    }
    if (event.key === "Escape") {
      event.preventDefault();
      this.dismiss();
      return { handled: true, action: "dismiss" };
    }
    return { handled: false, action: "none" };
  }
}

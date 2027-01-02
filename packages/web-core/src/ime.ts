import { SURFACE_CSS_CLASSES } from "./surface-types.js";
import type { OverlayBox } from "./types.js";

const COMPOSITION_INPUT_TYPES = new Set([
  "insertCompositionText",
  "insertFromComposition",
]);
const TEXT_INSERT_INPUT_TYPES = new Set([
  "insertText",
  "insertFromPaste",
  "insertFromDrop",
  "insertReplacementText",
]);
const LINE_BREAK_INPUT_TYPES = new Set(["insertLineBreak", "insertParagraph"]);
const SINK_EVENTS = [
  "compositionstart",
  "compositionupdate",
  "compositionend",
  "beforeinput",
  "input",
  "keydown",
  "focus",
  "blur",
] as const;

export interface SurfaceImeCallbacks {
  readonly isReadOnly: () => boolean;
  readonly onCompositionChange: (isComposing: boolean, text: string) => void;
  readonly onCompositionCancel: () => void;
  readonly onCommitText: (text: string) => void;
  readonly onDeleteBackward: () => void;
  readonly onUndo: () => void;
  readonly onRedo: () => void;
  readonly onNavigate: (delta: -1 | 1, extendSelection: boolean) => void;
  readonly onFocusChange: (focused: boolean) => void;
}

export interface SurfaceImeOptions {
  readonly container: HTMLElement;
  readonly instanceId: string;
  readonly callbacks: SurfaceImeCallbacks;
}

function preventIfCancelable(event: Event): void {
  if (event.cancelable) event.preventDefault();
}

function isImeKeyDown(e: KeyboardEvent, active: boolean): boolean {
  return active || e.isComposing || e.key === "Process" || e.keyCode === 229;
}

/**
 * Instance-scoped hidden `<textarea>` input sink translating browser IME
 * composition, typing, and editing shortcuts into semantic surface callbacks.
 */
export class SurfaceImeController {
  private readonly sink: HTMLTextAreaElement;
  private readonly callbacks: SurfaceImeCallbacks;
  private readonly listener: EventListenerObject;
  private isComposing = false;
  private compositionText = "";
  private compositionAborted = false;
  private justCommittedText: string | null = null;
  private handledBeforeInput: { inputType: string; data: string } | null = null;
  private handledKeydownDelete = false;
  private disposed = false;

  constructor(options: SurfaceImeOptions) {
    this.callbacks = options.callbacks;
    const sink = options.container.ownerDocument.createElement("textarea");
    sink.autocomplete = "off";
    sink.spellcheck = false;
    sink.tabIndex = 0;
    sink.setAttribute("autocorrect", "off");
    sink.setAttribute("autocapitalize", "off");
    sink.setAttribute("inputmode", "text");
    sink.setAttribute("data-wasmoffice-sink", options.instanceId);
    sink.setAttribute("data-wasmoffice-caret-x", "0");
    sink.setAttribute("data-wasmoffice-caret-y", "0");
    sink.classList.add(SURFACE_CSS_CLASSES.imeSink);
    options.container.appendChild(sink);
    this.sink = sink;
    this.listener = { handleEvent: (event) => this.dispatchEvent(event) };
    for (const type of SINK_EVENTS) {
      sink.addEventListener(type, this.listener);
    }
  }

  get sinkElement(): HTMLTextAreaElement {
    return this.sink;
  }

  get composing(): boolean {
    return this.isComposing;
  }

  get previewText(): string {
    return this.compositionText;
  }

  focus(): void {
    if (!this.disposed) this.sink.focus({ preventScroll: true });
  }

  blur(): void {
    if (!this.disposed) this.sink.blur();
  }

  updateCaretRect(rect: OverlayBox | null): void {
    if (this.disposed || rect === null) return;
    const left = Number.isFinite(rect.x) ? Math.max(0, Math.round(rect.x)) : 0;
    const top = Number.isFinite(rect.y) ? Math.max(0, Math.round(rect.y)) : 0;
    this.sink.setAttribute("data-wasmoffice-caret-x", String(left));
    this.sink.setAttribute("data-wasmoffice-caret-y", String(top));
  }

  private dispatchEvent(event: Event): void {
    if (this.disposed) return;
    switch (event.type) {
      case "compositionstart":
        if (event instanceof CompositionEvent) this.handleCompStart(event);
        return;
      case "compositionupdate":
        if (event instanceof CompositionEvent) this.handleCompUpdate(event);
        return;
      case "compositionend":
        if (event instanceof CompositionEvent) this.handleCompEnd(event);
        return;
      case "beforeinput":
        if (event instanceof InputEvent) this.handleBeforeInput(event);
        return;
      case "input":
        this.handleInput(event);
        return;
      case "keydown":
        if (event instanceof KeyboardEvent) this.handleKeyDown(event);
        return;
      case "focus":
        this.callbacks.onFocusChange(true);
        return;
      case "blur":
        this.callbacks.onFocusChange(false);
        return;
      default:
        return;
    }
  }

  private scheduleReset(reset: () => void): void {
    queueMicrotask(() => {
      if (!this.disposed) reset();
    });
  }

  private markBeforeInput(inputType: string, data: string): void {
    const marker = { inputType, data };
    this.handledBeforeInput = marker;
    this.scheduleReset(() => {
      if (this.handledBeforeInput === marker) this.handledBeforeInput = null;
    });
  }

  private abortComposition(): void {
    const had = this.isComposing || this.compositionText.length > 0;
    this.isComposing = false;
    this.compositionAborted = true;
    this.compositionText = "";
    this.sink.value = "";
    if (had) {
      this.callbacks.onCompositionChange(false, "");
      this.callbacks.onCompositionCancel();
    }
  }

  private handleCompStart(event: CompositionEvent): void {
    if (this.callbacks.isReadOnly()) return;
    this.isComposing = true;
    this.compositionAborted = false;
    this.justCommittedText = null;
    this.compositionText = event.data;
    this.callbacks.onCompositionChange(true, this.compositionText);
  }

  private handleCompUpdate(event: CompositionEvent): void {
    if (this.callbacks.isReadOnly() || this.compositionAborted) return;
    this.isComposing = true;
    this.compositionText = event.data;
    this.callbacks.onCompositionChange(true, this.compositionText);
  }

  private handleCompEnd(event: CompositionEvent): void {
    const aborted = this.compositionAborted;
    const had = this.isComposing || this.compositionText.length > 0;
    const text = aborted || this.callbacks.isReadOnly() ? "" : event.data;
    this.isComposing = false;
    this.compositionAborted = false;
    this.compositionText = "";
    this.sink.value = "";
    if (had) this.callbacks.onCompositionChange(false, "");
    if (text.length === 0) {
      if (!aborted && had) this.callbacks.onCompositionCancel();
      return;
    }
    this.justCommittedText = text;
    this.scheduleReset(() => {
      if (this.justCommittedText === text) this.justCommittedText = null;
    });
    this.callbacks.onCommitText(text);
  }

  private handleBeforeInput(e: InputEvent): void {
    if (
      this.isComposing ||
      e.isComposing ||
      COMPOSITION_INPUT_TYPES.has(e.inputType)
    ) {
      return;
    }
    if (this.callbacks.isReadOnly()) {
      preventIfCancelable(e);
      return;
    }
    if (e.inputType === "deleteContentBackward" && !this.handledKeydownDelete) {
      preventIfCancelable(e);
      this.markBeforeInput(e.inputType, "");
      this.sink.value = "";
      this.callbacks.onDeleteBackward();
    } else if (e.inputType === "historyUndo") {
      preventIfCancelable(e);
      this.callbacks.onUndo();
    } else if (e.inputType === "historyRedo") {
      preventIfCancelable(e);
      this.callbacks.onRedo();
    } else if (e.inputType === "insertText" && e.data) {
      preventIfCancelable(e);
      this.markBeforeInput(e.inputType, e.data);
      this.sink.value = "";
      this.callbacks.onCommitText(e.data);
    }
  }

  private handleInput(event: Event): void {
    const isInput = event instanceof InputEvent;
    const inputType = isInput ? event.inputType : "";
    const data = isInput ? event.data : null;
    if (
      this.isComposing ||
      (isInput && event.isComposing) ||
      COMPOSITION_INPUT_TYPES.has(inputType)
    ) {
      return;
    }
    const sinkText = this.sink.value;
    this.sink.value = "";
    if (this.callbacks.isReadOnly()) return;
    if (inputType === "deleteContentBackward") {
      if (this.handledKeydownDelete) return;
      if (this.handledBeforeInput?.inputType === "deleteContentBackward") {
        this.handledBeforeInput = null;
        return;
      }
      this.callbacks.onDeleteBackward();
      return;
    }
    const text =
      data && data.length > 0
        ? data
        : LINE_BREAK_INPUT_TYPES.has(inputType)
          ? "\n"
          : sinkText;
    if (text.length === 0) return;
    if (text === this.justCommittedText) {
      this.justCommittedText = null;
      return;
    }
    if (
      this.handledBeforeInput?.inputType === inputType &&
      this.handledBeforeInput.data === text
    ) {
      this.handledBeforeInput = null;
      return;
    }
    if (
      inputType === "" ||
      TEXT_INSERT_INPUT_TYPES.has(inputType) ||
      LINE_BREAK_INPUT_TYPES.has(inputType)
    ) {
      this.callbacks.onCommitText(text);
    }
  }

  private handleKeyDown(e: KeyboardEvent): void {
    if (isImeKeyDown(e, this.isComposing)) {
      if (e.key === "Escape") {
        e.preventDefault();
        this.abortComposition();
      }
      return;
    }
    if (e.altKey) return;
    if (e.ctrlKey || e.metaKey) {
      const lower = e.key.toLowerCase();
      if (lower === "z" || (lower === "y" && !e.shiftKey)) {
        e.preventDefault();
        if (this.callbacks.isReadOnly()) return;
        if (lower === "y" || e.shiftKey) this.callbacks.onRedo();
        else this.callbacks.onUndo();
      }
      return;
    }
    if (e.key === "Backspace") {
      e.preventDefault();
      if (this.callbacks.isReadOnly()) return;
      this.handledKeydownDelete = true;
      this.scheduleReset(() => {
        this.handledKeydownDelete = false;
      });
      this.callbacks.onDeleteBackward();
    } else if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
      e.preventDefault();
      this.callbacks.onNavigate(e.key === "ArrowLeft" ? -1 : 1, e.shiftKey);
    }
  }

  dispose(): void {
    if (this.disposed) return;
    this.disposed = true;
    this.isComposing = false;
    this.compositionAborted = false;
    this.compositionText = "";
    this.justCommittedText = null;
    this.handledBeforeInput = null;
    this.handledKeydownDelete = false;
    for (const type of SINK_EVENTS) {
      this.sink.removeEventListener(type, this.listener);
    }
    this.sink.value = "";
    this.sink.remove();
  }
}

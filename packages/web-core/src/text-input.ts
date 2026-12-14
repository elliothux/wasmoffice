import type { NavigationDirection } from "@wasmoffice/wasm/abi/shape";

/** Chrome can request a separate line break while Enter still belongs to the IME. */
export function preventImeLineBreak(
  event: InputEvent,
  composing: boolean,
): boolean {
  if (
    !composing ||
    (event.inputType !== "insertLineBreak" &&
      event.inputType !== "insertParagraph")
  )
    return false;
  event.preventDefault();
  return true;
}

export interface NativeInputHost<State extends { revision: number }> {
  state(): State;
  limit(): number;
  available(): boolean;
  /** A pending selection change may enable text input before this command runs. */
  mayQueueText?(): boolean;
  /** Coalesce consecutive ordinary insertText events waiting in the queue. */
  coalesceText?: boolean;
  enqueue(
    operation: () => Promise<void>,
    kind: "input" | "composition",
  ): Promise<void>;
  changed(state: State, relayout?: boolean, reveal?: boolean): Promise<void>;
  history(redo: boolean): Promise<void>;
  report(error: Error): void;
  stop(error: Error): void;
}

export interface NativeInputCommands<State> {
  begin(revision: number): Promise<{ state: State; id: number }>;
  update(revision: number, id: number, text: string): Promise<State>;
  commit(revision: number, id: number, text: string): Promise<State>;
  cancel(revision: number, id: number): Promise<unknown>;
  replace(revision: number, text: string, group?: number): Promise<State>;
  delete(revision: number, direction: "backward" | "forward"): Promise<State>;
  navigate(
    revision: number,
    direction: NavigationDirection,
    extend: boolean,
  ): Promise<State>;
  softBreak: string;
  pageBreak?: string;
  columnBreak?: string;
  nativeEnter: boolean;
  keepTypingGroupOnNavigation?: boolean;
  tab?(revision: number, backward: boolean): Promise<State>;
  enter?(revision: number): Promise<State>;
  selectAll?(revision: number): Promise<State>;
}

interface Composition {
  token?: { revision: number; id: number };
  pending?: string;
  scheduled: boolean;
}

/** Translates native text events into the editor's existing ordered core commands. */
interface PendingTextBatch {
  text: string;
  group: number;
}

export class TextEditSession<State extends { revision: number }> {
  private group: number | undefined;
  private groups = 0;
  private gesture: Composition | undefined;
  private finishing: Composition | undefined;
  private owned: Composition["token"];
  private completed: string | undefined;
  private pendingText: PendingTextBatch | undefined;
  private textInFlight = 0;

  constructor(
    private readonly input: HTMLTextAreaElement,
    signal: AbortSignal,
    private readonly commands: NativeInputCommands<State>,
    private readonly host: NativeInputHost<State>,
  ) {
    const options = { signal };
    input.addEventListener("keydown", this.key, options);
    input.addEventListener("beforeinput", this.beforeInput, options);
    input.addEventListener("input", this.nativeInput, options);
    input.addEventListener("compositionstart", this.begin, options);
    input.addEventListener("compositionupdate", this.update, options);
    input.addEventListener("compositionend", this.end, options);
  }

  get active(): boolean {
    return this.gesture !== undefined;
  }

  get hasPendingText(): boolean {
    return this.pendingText !== undefined;
  }

  clearPendingText(): void {
    this.pendingText = undefined;
  }

  /** End native preedit and report whether its queued update still owns the displayed layout. */
  finishForPointer(): boolean {
    if (this.active) this.input.blur();
    return this.finishing !== undefined;
  }

  endGroup(): void {
    this.group = undefined;
    this.completed = undefined;
    this.pendingText = undefined;
  }

  /** Called only after the editor queue drains, including late begin/update replies. */
  async cancel(): Promise<void> {
    this.gesture = undefined;
    this.endGroup();
    this.input.value = "";
    if (this.owned) {
      await this.commands.cancel(this.owned.revision, this.owned.id);
      this.owned = undefined;
    }
  }

  private get state(): State {
    return this.host.state();
  }

  private send(operation: () => Promise<void>, keepGroup = false): void {
    if (!keepGroup) this.endGroup();
    else this.pendingText = undefined;
    void this.host.enqueue(operation, "input").catch(() => {});
  }

  private readonly begin = (): void => {
    if (!this.host.available()) return;
    if (this.gesture) {
      this.host.stop(new Error("Composition is already active"));
      return;
    }
    this.endGroup();
    const gesture: Composition = { scheduled: false };
    this.gesture = gesture;
    void this.host
      .enqueue(async () => {
        const { state, id } = await this.commands.begin(this.state.revision);
        // Keep the token before presentation so disposal can cancel a late reply.
        this.owned = gesture.token = {
          revision: state.revision,
          id,
        };
        await this.host.changed(state, true);
      }, "composition")
      .catch(() => {});
  };

  private readonly update = (event: CompositionEvent): void => {
    const gesture = this.gesture;
    if (!gesture || !this.host.available()) return;
    if (event.data.length > this.host.limit()) {
      this.host.stop(new Error("Input exceeds command budget"));
      return;
    }
    gesture.pending = event.data;
    if (gesture.scheduled) return;
    gesture.scheduled = true;
    void this.host
      .enqueue(async () => {
        gesture.scheduled = false;
        const text = gesture.pending;
        delete gesture.pending;
        const token = gesture.token;
        if (text === undefined) return;
        if (!token) throw new Error("Composition has not begun");
        await this.host.changed(
          await this.commands.update(token.revision, token.id, text),
          true,
        );
      }, "composition")
      .catch(() => {});
  };

  private readonly end = (event: CompositionEvent): void => {
    const gesture = this.gesture;
    if (!gesture) return;
    this.gesture = undefined;
    this.input.value = "";
    if (!this.host.available()) return;
    const text = event.data;
    this.finishing = gesture;
    if (text.length <= this.host.limit()) this.completed = text;
    void this.host
      .enqueue(async () => {
        const token = gesture.token;
        if (!token) throw new Error("Composition has not begun");
        const state = await this.commands.commit(
          token.revision,
          token.id,
          text,
        );
        this.owned = undefined;
        await this.host.changed(state, true);
      }, "composition")
      .finally(() => {
        if (this.finishing === gesture) this.finishing = undefined;
      })
      .catch(() => {});
  };

  private readonly nativeInput = (event: Event): void => {
    // Some engines deliver the final native notification after compositionend.
    if (
      event instanceof InputEvent &&
      !event.isComposing &&
      event.inputType === "insertCompositionText" &&
      event.data === this.completed
    ) {
      this.completed = undefined;
      this.input.value = "";
      return;
    }
    if (
      this.active &&
      event instanceof InputEvent &&
      event.isComposing &&
      event.inputType === "insertCompositionText"
    )
      return;
    this.input.value = "";
    this.endGroup();
    this.host.report(
      new Error("Unsupported native input was not applied to the document"),
    );
  };

  private readonly beforeInput = (event: InputEvent): void => {
    this.completed = undefined;
    if (
      this.active &&
      event.isComposing &&
      event.inputType === "insertCompositionText"
    )
      return;
    if (event.cancelable) event.preventDefault();
    if (
      !this.host.available() &&
      !(event.inputType === "insertText" && this.host.mayQueueText?.())
    )
      return;
    if (this.active) {
      this.send(async () => {});
      return;
    }
    if (!event.cancelable || event.isComposing) {
      this.host.stop(new Error("This input event is not supported yet"));
      return;
    }
    const text =
      event.inputType === "insertParagraph" ||
      event.inputType === "insertLineBreak"
        ? event.inputType === "insertLineBreak" && !this.commands.nativeEnter
          ? this.commands.softBreak
          : "\n"
        : event.inputType === "insertText"
          ? event.data
          : null;
    if (text !== null) {
      if (text.length > this.host.limit()) {
        this.host.stop(new Error("Input exceeds command budget"));
        return;
      }
      let inputGroup: number | undefined;
      if (
        event.inputType === "insertText" &&
        text.length > 0 &&
        !/[\p{Cc}\p{Zl}\p{Zp}]/u.test(text)
      ) {
        if (this.group === undefined) {
          if (this.groups === 2147483647) {
            this.host.stop(new Error("Input group ids exhausted"));
            return;
          }
          this.group = ++this.groups;
        }
        inputGroup = this.group;
      }
      if (
        this.host.coalesceText &&
        inputGroup !== undefined &&
        event.inputType === "insertText"
      ) {
        const limit = this.host.limit();
        if (
          this.pendingText &&
          this.pendingText.group === inputGroup &&
          this.pendingText.text.length + text.length <= limit
        ) {
          this.pendingText.text += text;
          return;
        }
        const batch: PendingTextBatch = { text, group: inputGroup };
        if (this.textInFlight > 0) this.pendingText = batch;
        this.textInFlight += 1;
        void this.host
          .enqueue(async () => {
            if (this.pendingText === batch) this.pendingText = undefined;
            await this.host.changed(
              await this.commands.replace(
                this.state.revision,
                batch.text,
                batch.group,
              ),
            );
          }, "input")
          .finally(() => {
            this.textInFlight = Math.max(0, this.textInFlight - 1);
          })
          .catch(() => {
            if (this.pendingText === batch) this.pendingText = undefined;
          });
      } else {
        this.send(
          async () =>
            this.host.changed(
              await (text === "\n" &&
              this.commands.nativeEnter &&
              (event.inputType === "insertParagraph" ||
                event.inputType === "insertLineBreak") &&
              this.commands.enter
                ? this.commands.enter(this.state.revision)
                : this.commands.replace(this.state.revision, text, inputGroup)),
            ),
          inputGroup !== undefined,
        );
      }
    } else if (
      event.inputType === "deleteContentBackward" ||
      event.inputType === "deleteContentForward"
    ) {
      const direction =
        event.inputType === "deleteContentBackward" ? "backward" : "forward";
      this.send(async () =>
        this.host.changed(
          await this.commands.delete(this.state.revision, direction),
        ),
      );
    } else
      this.host.stop(
        new Error(`Input ${event.inputType} is not available yet`),
      );
  };

  private readonly key = (event: KeyboardEvent): void => {
    this.completed = undefined;
    if (event.defaultPrevented || event.isComposing || this.active) return;
    const command = event.ctrlKey || event.metaKey;
    if (command && event.key.toLowerCase() === "z") {
      event.preventDefault();
      const redo = event.shiftKey;
      this.endGroup();
      void this.host.history(redo).catch(() => {});
      return;
    }
    if (!this.host.available()) return;
    if (
      command &&
      !event.altKey &&
      !event.shiftKey &&
      event.key.toLowerCase() === "a" &&
      this.commands.selectAll
    ) {
      event.preventDefault();
      const selectAll = this.commands.selectAll;
      this.send(async () =>
        this.host.changed(await selectAll(this.state.revision), false, false),
      );
      return;
    }
    if (
      event.key === "Tab" &&
      !event.altKey &&
      !event.metaKey &&
      this.commands.tab
    ) {
      event.preventDefault();
      const tab = this.commands.tab,
        literal = event.ctrlKey,
        backward = event.shiftKey;
      this.send(async () =>
        this.host.changed(
          await (literal
            ? this.commands.replace(this.state.revision, "\t")
            : tab(this.state.revision, backward)),
        ),
      );
      return;
    }
    const breakText = event.shiftKey
      ? this.commands.columnBreak
      : this.commands.pageBreak;
    if (
      command &&
      !event.altKey &&
      event.key === "Enter" &&
      breakText !== undefined
    ) {
      event.preventDefault();
      this.send(async () =>
        this.host.changed(
          await this.commands.replace(this.state.revision, breakText),
        ),
      );
      return;
    }
    if (command || event.altKey) {
      this.endGroup();
      return;
    }
    if (event.key === "Enter" && event.shiftKey) {
      event.preventDefault();
      const text = this.commands.softBreak;
      this.send(async () =>
        this.host.changed(
          await this.commands.replace(this.state.revision, text),
        ),
      );
      return;
    }
    if (event.key === "Enter" && !this.commands.nativeEnter) {
      event.preventDefault();
      this.send(async () =>
        this.host.changed(
          await this.commands.replace(this.state.revision, "\n"),
        ),
      );
      return;
    }
    const directions: Record<string, NavigationDirection> = {
      ArrowLeft: "left",
      ArrowRight: "right",
      ArrowUp: "up",
      ArrowDown: "down",
      Home: "home",
      End: "end",
    };
    const direction = directions[event.key];
    if (direction) {
      event.preventDefault();
      const extend = event.shiftKey;
      this.send(async () => {
        const result = await this.commands.navigate(
          this.state.revision,
          direction,
          extend,
        );
        await this.host.changed(result);
      }, !extend && this.commands.keepTypingGroupOnNavigation);
    } else if (event.key === "Backspace" || event.key === "Delete") {
      event.preventDefault();
      const direction = event.key === "Backspace" ? "backward" : "forward";
      this.send(async () =>
        this.host.changed(
          await this.commands.delete(this.state.revision, direction),
        ),
      );
    }
  };
}

/** DOCX positions stay in the DOCX adapter; native event handling is shared. */

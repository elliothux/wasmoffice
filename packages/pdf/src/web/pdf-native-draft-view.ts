import { orderSemanticChildren } from "@open-document/web-core/a11y-projector";
import { preventImeLineBreak } from "@open-document/web-core/text-input";
import {
  pdfDraftControls,
  pdfInkPadLabel,
  type PdfDraftControl,
} from "./pdf-draft-controls.js";
import type { PdfEditor } from "./pdf-editor.js";
import { PdfInkPad } from "./pdf-ink-pad.js";
import { pdfDraftPlacement } from "./pdf-property-draft.js";

type Input = HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement;
interface ControlNode {
  label: HTMLLabelElement;
  caption: HTMLSpanElement;
  input: Input;
  control: PdfDraftControl;
}

/** Optional native view for hosts using the Web SDK without React. */
export class PdfNativeDraftView {
  readonly element = document.createElement("div");
  private readonly groups = new Map<
    string,
    { element: HTMLElement; legend?: HTMLLegendElement }
  >();
  private readonly controls = new Map<string, ControlNode>();
  private readonly unsubscribe: () => void;
  private readonly events = new AbortController();
  private composing: EventTarget | null = null;
  private focusTarget: PdfEditor["propertyDraft"];
  private ink:
    | {
        group: HTMLDivElement;
        caption: HTMLSpanElement;
        canvas: HTMLCanvasElement;
        pad: PdfInkPad;
      }
    | undefined;

  constructor(
    private readonly editor: PdfEditor,
    private readonly locale: () => string,
  ) {
    this.unsubscribe = editor.subscribe(() => this.sync());
    const signal = this.events.signal;
    this.element.addEventListener(
      "compositionstart",
      (event) => {
        this.composing = event.target;
        editor.setDraftComposition(true);
      },
      { signal },
    );
    this.element.addEventListener(
      "compositionend",
      () => {
        this.composing = null;
        editor.setDraftComposition(false);
      },
      { signal },
    );
    this.element.addEventListener(
      "beforeinput",
      (event) => {
        if (event instanceof InputEvent)
          preventImeLineBreak(event, event.target === this.composing);
      },
      { signal },
    );
    this.sync();
  }

  sync(): void {
    const snapshot = this.editor.getSnapshot();
    const draft = snapshot.data.propertyDraft;
    const disabled =
      snapshot.paused ||
      snapshot.data.applying ||
      !!snapshot.data.propertyReason;
    const groups = draft
      ? pdfDraftControls(
          draft,
          snapshot.data.query,
          this.editor.inputLimits.textUnits,
          this.locale(),
          true,
        )
      : [];
    const children: HTMLElement[] = [];
    const keys = new Set<string>();
    const groupKeys = new Set<string>();
    for (const group of groups) {
      groupKeys.add(group.key);
      let node = this.groups.get(group.key);
      if (!node) {
        node =
          group.legend === undefined
            ? { element: document.createElement("div") }
            : {
                element: document.createElement("fieldset"),
                legend: document.createElement("legend"),
              };
        this.groups.set(group.key, node);
      }
      const items: HTMLElement[] = [];
      if (node.legend) {
        node.legend.textContent = group.legend ?? "";
        items.push(node.legend);
      }
      if (group.key === "ink" && draft?.values.ink) {
        const ink = (this.ink ??= this.createInk());
        ink.caption.textContent = pdfInkPadLabel(this.locale(), true);
        ink.canvas.setAttribute("aria-label", ink.caption.textContent);
        ink.canvas.setAttribute("aria-disabled", String(disabled));
        ink.pad.sync({
          disabled,
          strokes: draft.values.ink.strokes,
          placement: pdfDraftPlacement(draft.values.object),
        });
        items.push(ink.group);
      }
      for (const control of group.controls) {
        keys.add(control.key);
        let item = this.controls.get(control.key);
        if (!item || item.control.kind !== control.kind) {
          item = this.createControl(control);
          this.controls.set(control.key, item);
        }
        item.control = control;
        this.updateControl(item, disabled || !!control.disabled);
        items.push(item.label);
      }
      orderSemanticChildren(node.element, items);
      children.push(node.element);
    }
    orderSemanticChildren(this.element, children);
    for (const key of this.groups.keys())
      if (!groupKeys.has(key)) this.groups.delete(key);
    for (const key of this.controls.keys())
      if (!keys.has(key)) this.controls.delete(key);
    if (!groupKeys.has("ink")) {
      this.ink?.pad.dispose();
      this.ink = undefined;
    }
    if (draft?.target !== this.focusTarget?.target) {
      this.focusTarget = draft;
      if (draft?.focus)
        (draft.focus === "ink-pad"
          ? this.ink?.canvas
          : this.controls.get(draft.focus)?.input
        )?.focus();
    }
  }

  private createControl(control: PdfDraftControl): ControlNode {
    const label = document.createElement("label");
    const caption = document.createElement("span");
    const input =
      control.kind === "textarea"
        ? document.createElement("textarea")
        : control.kind === "select"
          ? document.createElement("select")
          : document.createElement("input");
    if (input instanceof HTMLInputElement) input.type = control.kind;
    label.dataset.pdfControl = control.key;
    label.append(caption, input);
    const node = { label, caption, input, control };
    const update = () => {
      const current = node.control;
      if (input.disabled) return;
      if (current.key === "ink-strokes") input.setCustomValidity("");
      if (current.kind === "select" && input instanceof HTMLSelectElement)
        this.editor.updateDraft(
          current.change(
            input.value,
            Array.from(input.selectedOptions, (option) => option.value),
          ),
        );
      else if (current.kind === "checkbox" && input instanceof HTMLInputElement)
        this.editor.updateDraft(current.change(input.checked));
      else if (current.kind !== "checkbox" && current.kind !== "select")
        this.editor.updateDraft(current.change(input.value));
    };
    input.addEventListener("input", update);
    input.addEventListener("change", update);
    return node;
  }

  private updateControl(
    { caption, input, control }: ControlNode,
    disabled: boolean,
  ): void {
    const label = control.caption ?? control.label;
    if (caption.textContent !== label) caption.textContent = label;
    if (input.ariaLabel !== control.label) input.ariaLabel = control.label;
    input.disabled = disabled;
    if (control.kind === "select" && input instanceof HTMLSelectElement) {
      input.multiple = control.multiple ?? false;
      input.size = control.size ?? 1;
      if (
        input.options.length !== control.options.length ||
        control.options.some(
          ({ value, label }, index) =>
            input.options[index]?.value !== value ||
            input.options[index]?.text !== label,
        )
      )
        input.replaceChildren(
          ...control.options.map(
            ({ label, value }) => new Option(label, value),
          ),
        );
      if (typeof control.value === "string") {
        if (input.value !== control.value) input.value = control.value;
      } else {
        for (const option of input.options)
          option.selected = control.value.includes(option.value);
      }
    } else if (
      control.kind === "checkbox" &&
      input instanceof HTMLInputElement
    ) {
      input.checked = control.value;
    } else if (control.kind !== "checkbox" && control.kind !== "select") {
      if (input.value !== control.value) input.value = control.value;
      if (input instanceof HTMLTextAreaElement) {
        input.rows = control.rows ?? 2;
        if (control.maxLength !== undefined)
          input.maxLength = control.maxLength;
      }
      if (input instanceof HTMLInputElement) {
        input.min = control.min ?? "";
        input.max = control.max ?? "";
        input.step = control.step ?? "";
        if (control.maxLength !== undefined)
          input.maxLength = control.maxLength;
      }
    }
  }

  private createInk() {
    const group = document.createElement("div");
    group.dataset.pdfControl = "ink-pad";
    group.style.position = "relative";
    const caption = document.createElement("span");
    const canvas = document.createElement("canvas");
    canvas.width = 400;
    canvas.height = 160;
    canvas.tabIndex = 0;
    Object.assign(canvas.style, { touchAction: "none", maxWidth: "100%" });
    group.append(caption, canvas);
    const pad = new PdfInkPad(
      canvas,
      this.editor.inputLimits,
      (strokes) => this.editor.updateDraft({ ink: { strokes } }),
      this.editor.setDraftInking,
      (message) =>
        this.controls.get("ink-strokes")?.input.setCustomValidity(message),
    );
    return { group, caption, canvas, pad };
  }

  dispose(): void {
    this.unsubscribe();
    this.events.abort();
    this.ink?.pad.dispose();
    this.element.remove();
  }
}

import type { XlsxCell, XlsxQuery } from "../core/xlsx.js";
import type { CellFormulaSession } from "@wasmoffice/web-core/cell-formula-session";
import type { CellDraft } from "./spreadsheet-input.js";
import { prepareGridInput } from "./spreadsheet-input.js";
import { worksheetMessage } from "./spreadsheet-messages.js";
import { SpreadsheetFormulaHints } from "./spreadsheet-formula-hints.js";
import type { CommandQueue } from "@wasmoffice/web-core/command-queue";

/** Both views use one native input, so switching keeps its draft and native undo. */
export class SpreadsheetFormula {
  readonly element = document.createElement("div");
  private readonly mirror = document.createElement("textarea");
  private readonly hints: SpreadsheetFormulaHints;
  private active = false;
  switching = false;
  private label = "Formula input";
  private cell: XlsxCell | undefined;

  constructor(
    private readonly input: HTMLTextAreaElement,
    private readonly holder: HTMLElement,
    signal: AbortSignal,
    {
      edit,
      current,
      queue,
    }: {
      edit(): void;
      current: ConstructorParameters<typeof SpreadsheetFormulaHints>[3];
      queue: CommandQueue;
    },
  ) {
    this.element.className = "wasmoffice-xlsx-formula-entry";
    this.element.append(this.mirror);
    this.hints = new SpreadsheetFormulaHints(
      input,
      this.element,
      holder,
      current,
      signal,
      queue,
    );
    this.mirror.readOnly = true;
    this.element.addEventListener(
      "pointerdown",
      (event) => {
        if (
          this.active ||
          event.button !== 0 ||
          this.mirror.disabled ||
          this.cell?.spill?.shadow ||
          this.cell?.richText
        )
          return;
        event.preventDefault();
        edit();
      },
      { signal },
    );
    this.mirror.addEventListener(
      "focus",
      () => {
        if (!this.cell?.spill?.shadow && !this.cell?.richText) edit();
      },
      { signal },
    );
  }

  setLocale(locale: string, label?: string): void {
    if (label !== undefined || locale !== this.element.lang)
      this.label = label ?? (locale === "zh-CN" ? "公式输入" : "Formula input");
    this.element.lang = locale;
    this.updateLabels();
  }

  private updateLabels(): void {
    const reason = worksheetMessage(
      this.element.lang,
      this.cell?.readOnlyReason ?? "",
    );
    if (this.active) {
      this.input.setAttribute("aria-label", this.label);
      this.input.setAttribute("aria-description", reason);
      this.mirror.removeAttribute("aria-label");
    } else {
      const zh = this.element.lang === "zh-CN";
      const address = this.cell ? ` ${this.cell.address}` : "";
      this.input.setAttribute(
        "aria-description",
        [this.cell?.display, reason].filter(Boolean).join(zh ? "；" : "; "),
      );
      this.input.setAttribute(
        "aria-label",
        zh ? `单元格${address} 输入` : `Cell${address} input`,
      );
      this.mirror.setAttribute("aria-label", this.label);
      const spill = this.cell?.spill;
      this.mirror.setAttribute(
        "aria-description",
        spill?.shadow ? `${reason} (${spill.anchor})` : reason,
      );
    }
  }

  show(active: boolean): void {
    if (active === this.active) return;
    this.switching = true;
    const { selectionStart, selectionEnd, selectionDirection } = this.input;
    const focused = this.input.matches(":focus");
    const gridStyle = (this.active ? this.mirror : this.input).style.cssText;
    try {
      this.active = active;
      this.element.append(active ? this.input : this.mirror);
      this.holder.append(active ? this.mirror : this.input);
      this.input.style.cssText = "";
      this.mirror.style.cssText = "";
      (active ? this.mirror : this.input).style.cssText = gridStyle;
      prepareGridInput(active ? this.mirror : this.input);
      if (active || focused) this.input.focus({ preventScroll: true });
      this.input.setSelectionRange(
        selectionStart,
        selectionEnd,
        selectionDirection,
      );
    } finally {
      this.switching = false;
    }
  }

  prepare(): void {
    if (this.active) this.input.style.cssText = this.mirror.style.cssText;
  }

  get acceptsReference(): boolean {
    const { value, selectionStart, selectionEnd, readOnly } = this.input;
    return (
      !readOnly &&
      value.startsWith("=") &&
      (selectionStart !== selectionEnd ||
        /[=(+\-*/^&,;<>:]\s*$/.test(value.slice(0, selectionStart)))
    );
  }

  private referenceDraft(edit: CellFormulaSession<CellDraft>): boolean {
    return !!edit.draft && !edit.composing && this.acceptsReference;
  }

  focusForReference(edit: CellFormulaSession<CellDraft>): true | "reference" {
    if (!this.referenceDraft(edit)) return true;
    this.show(true);
    return "reference";
  }

  insertReference(
    address: string,
    query: XlsxQuery,
    edit: CellFormulaSession<CellDraft>,
  ): boolean {
    if (!this.referenceDraft(edit)) return false;
    const sheet = query.sheets.find(({ id }) => id === query.sheet);
    const prefix =
      sheet && edit.draft?.sheet !== sheet.id
        ? `'${sheet.name.replaceAll("'", "''")}'!`
        : "";
    this.input.focus({ preventScroll: true });
    return this.input.ownerDocument.execCommand(
      "insertText",
      false,
      prefix + address,
    );
  }

  update(
    draft: boolean,
    cell: XlsxCell | undefined,
    unavailableEditor: boolean,
  ): void {
    const bar = this.active ? this.input : this.mirror;
    const unavailable =
      unavailableEditor || !cell || (!!cell.readOnlyReason && !cell.richText);
    this.cell = cell;
    this.updateLabels();
    this.mirror.hidden = this.active && !draft;
    this.mirror.value = draft ? this.input.value : (cell?.input ?? "");
    const spill = cell?.spill;
    this.mirror.disabled = !this.active && unavailable && !spill?.shadow;
    this.mirror.tabIndex = this.active ? -1 : 0;
    this.mirror.setAttribute("aria-hidden", String(this.active));
    if (this.active) {
      this.mirror.style.cssText = this.input.style.cssText;
      this.mirror.style.pointerEvents = "none";
      if (!draft) this.input.value = cell?.input ?? "";
    }
    Object.assign(bar.style, {
      position: "static",
      left: "auto",
      top: "auto",
      width: "100%",
      height: "var(--wasmoffice-xlsx-formula-height, 28px)",
      minHeight: "28px",
      maxHeight: "160px",
      boxSizing: "border-box",
      padding: "3px 5px",
      border: "1px solid #cbd5e1",
      font: "14px sans-serif",
      opacity: "1",
      pointerEvents: "auto",
      resize: "none",
    });
    this.hints.update(draft && !unavailable, this.active);
  }
}

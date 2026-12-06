import { xlsxShapeTextUnits } from "@open-document/wasm/engine-source";
import type { DrawRect } from "@open-document/wasm/abi/drawing";
import { preventImeLineBreak } from "@open-document/web-core/text-input";
import type { XlsxShapeSettings } from "../core/xlsx-shapes.js";

export interface SpreadsheetShapeTextGeometry extends DrawRect {
  rotation: number;
  scale?: number;
  clip?: DrawRect;
}

type ShapeTextAppearance = Pick<
  XlsxShapeSettings,
  | "font"
  | "size"
  | "bold"
  | "italic"
  | "color"
  | "insets"
  | "align"
  | "vertical"
  | "wrap"
> & { kind?: XlsxShapeSettings["kind"]; fontFamily?: string };

interface ShapeTextTarget {
  id: string;
  sheet: string;
}

interface ShapeTextHost {
  changed(): void;
  commit(returnFocus: boolean): void;
  profile?: Readonly<Record<string, string>>;
}

interface UnseededText {
  selectAll: boolean;
  replaceOriginal: boolean;
  backward: string[];
  replacedSuffix?: string;
}

const graphemes = new Intl.Segmenter();

function deleteBeforeEnd(text: string, type: string): string {
  if (type === "deleteWordBackward") return text.replace(/\S*\s*$/u, "");
  if (type === "deleteHardLineBackward")
    return text.slice(0, text.lastIndexOf("\n") + 1);
  return text.slice(
    0,
    graphemes.segment(text).containing(text.length - 1)?.index ?? 0,
  );
}

/** One native text editor, clipped to a single pane over the text-free canvas. */
export class SpreadsheetShapeText {
  private readonly clip: HTMLDivElement;
  private readonly frame: HTMLDivElement;
  private readonly input: HTMLTextAreaElement;
  private target: ShapeTextTarget | undefined;
  private trigger: HTMLElement | undefined;
  private geometry: SpreadsheetShapeTextGeometry | undefined;
  private appearance: ShapeTextAppearance | undefined;
  private outside: AbortController | undefined;
  private originalText: string | undefined;
  private unseeded: UnseededText | undefined;
  private inComposition = false;
  private finishingComposition = false;
  private compositionSelectAll = false;
  private deferredCommit = false;
  private requested = false;
  private submitting = false;

  constructor(
    private readonly holder: HTMLElement,
    private readonly host: ShapeTextHost,
  ) {
    const doc = holder.ownerDocument;
    this.clip = doc.createElement("div");
    this.frame = doc.createElement("div");
    this.input = doc.createElement("textarea");
    this.clip.hidden = true;
    Object.assign(this.clip.style, {
      position: "absolute",
      overflow: "hidden",
      pointerEvents: "none",
      zIndex: "2147483647",
    });
    Object.assign(this.frame.style, {
      position: "absolute",
      pointerEvents: "none",
      transformOrigin: "center",
    });
    Object.assign(this.input.style, {
      position: "absolute",
      boxSizing: "border-box",
      margin: "0",
      padding: "0",
      border: "0",
      outline: "0",
      resize: "none",
      background: "transparent",
      scrollbarWidth: "none",
      overflow: "auto",
      overscrollBehavior: "contain",
    });
    this.input.tabIndex = -1;
    this.input.maxLength = xlsxShapeTextUnits;
    this.input.autocomplete = "off";
    this.input.spellcheck = false;
    this.input.setAttribute("autocapitalize", "off");
    this.setLocale("en-US");
    this.frame.append(this.input);
    this.clip.append(this.frame);

    for (const type of [
      "keyup",
      "keypress",
      "pointerdown",
      "pointermove",
      "pointerup",
      "pointercancel",
      "mousedown",
      "mouseup",
      "click",
      "dblclick",
      "contextmenu",
      "wheel",
      "copy",
      "cut",
      "paste",
    ]) {
      this.input.addEventListener(type, (event) => event.stopPropagation());
    }
    this.input.addEventListener("beforeinput", (event) => {
      event.stopPropagation();
      if (preventImeLineBreak(event, this.inComposition || event.isComposing))
        return;
      const pending = this.unseeded;
      if (!pending || event.isComposing || this.inComposition) return;
      const { inputType } = event;
      if (pending.selectAll && /^(insert|delete)/.test(inputType)) {
        pending.selectAll = false;
        if (!pending.replaceOriginal) pending.replacedSuffix = this.input.value;
        pending.replaceOriginal = true;
      } else if (
        !pending.replaceOriginal &&
        /^(deleteContent|deleteWord|deleteHardLine)Backward$/.test(inputType) &&
        this.input.selectionEnd === 0 &&
        pending.backward.length < xlsxShapeTextUnits
      ) {
        pending.backward.push(inputType);
      }
    });
    this.input.addEventListener("keydown", (event) => {
      const shortcut = (event.ctrlKey || event.metaKey) && !event.altKey;
      const key = event.key.toLowerCase();
      if (shortcut && key === "s") return;
      event.stopPropagation();
      if (event.isComposing || this.inComposition || event.keyCode === 229)
        return;
      const pending = this.unseeded;
      if (pending && shortcut && key === "a") {
        event.preventDefault();
        pending.selectAll = true;
        this.input.select();
      } else if (pending && /^(Arrow|Home|End|Page)/.test(event.key)) {
        pending.selectAll = false;
      }
      if (event.key === "Escape") {
        event.preventDefault();
        if (!this.submitting) this.cancel(true);
      }
    });
    this.input.addEventListener("input", (event) => {
      event.stopPropagation();
      const pending = this.unseeded;
      if (pending?.replacedSuffix !== undefined) {
        if (
          event.inputType === "historyUndo" &&
          this.input.value === pending.replacedSuffix
        ) {
          pending.replaceOriginal = false;
        } else if (event.inputType === "historyRedo") {
          pending.replaceOriginal = true;
        } else if (!pending.replaceOriginal) {
          delete pending.replacedSuffix;
        }
      }
      if (!this.composing) this.alignText();
      this.host.changed();
    });
    this.input.addEventListener("pointerdown", () => {
      if (this.unseeded && !this.composing) this.unseeded.selectAll = false;
    });
    this.input.addEventListener("compositionstart", (event) => {
      event.stopPropagation();
      this.inComposition = true;
      this.compositionSelectAll = this.unseeded?.selectAll ?? false;
      this.host.changed();
    });
    this.input.addEventListener("compositionupdate", (event) => {
      event.stopPropagation();
    });
    this.input.addEventListener("compositionend", (event) => {
      event.stopPropagation();
      this.inComposition = false;
      if (this.unseeded && this.compositionSelectAll && event.data !== "") {
        this.unseeded.selectAll = false;
        this.unseeded.replaceOriginal = true;
      }
      this.finishingComposition = true;
      const target = this.target;
      requestAnimationFrame(() => {
        if (this.target !== target || this.inComposition) return;
        this.finishInput();
        this.styleText();
        this.host.changed();
      });
    });
    this.input.addEventListener("blur", () => this.requestCommit());
  }

  get active(): boolean {
    return this.target !== undefined;
  }

  get composing(): boolean {
    return this.inComposition || this.finishingComposition;
  }

  get draft():
    (ShapeTextTarget & { text: string; originalText: string }) | undefined {
    if (
      this.target &&
      this.originalText !== undefined &&
      !this.unseeded &&
      !this.composing
    ) {
      return {
        ...this.target,
        text: this.input.value,
        originalText: this.originalText,
      };
    }
  }

  setLocale(locale: string): void {
    this.input.lang = locale;
    this.input.setAttribute(
      "aria-label",
      locale === "zh-CN" ? "形状文字" : "Shape text",
    );
  }

  open(
    target: ShapeTextTarget,
    trigger: HTMLElement,
    geometry: SpreadsheetShapeTextGeometry,
  ): void {
    this.cancel();
    this.target = target;
    this.trigger = trigger;
    this.unseeded = { selectAll: false, replaceOriginal: false, backward: [] };
    this.input.value = "";
    if (!this.clip.isConnected) this.holder.append(this.clip);
    this.clip.hidden = false;
    this.update(geometry);
    this.input.focus({ preventScroll: true });
    this.outside = new AbortController();
    this.input.ownerDocument.addEventListener(
      "pointerdown",
      (event) => {
        if (!event.composedPath().includes(this.input)) this.requestCommit();
      },
      { capture: true, signal: this.outside.signal },
    );
    this.host.changed();
  }

  initialize(text: string, appearance?: ShapeTextAppearance): void {
    if (!this.active) return;
    const first = this.originalText === undefined;
    if (!first && appearance === undefined) return;
    if (first) this.originalText = text;
    if (appearance !== undefined) this.appearance = appearance;
    if (!this.composing) {
      if (first) this.finishInput();
      this.styleText();
    }
    this.host.changed();
  }

  update(geometry: SpreadsheetShapeTextGeometry | undefined): void {
    if (!this.active) return;
    const previous = this.geometry;
    this.geometry = geometry;
    if (!geometry) {
      // Keep native focus and composition while the target is scrolled away.
      this.clip.style.clipPath = "inset(50%)";
      this.input.style.pointerEvents = "none";
      return;
    }
    const { x, y, width, height, rotation } = geometry;
    const clip = geometry.clip ?? geometry;
    Object.assign(this.clip.style, {
      left: `${clip.x}px`,
      top: `${clip.y}px`,
      width: `${clip.width}px`,
      height: `${clip.height}px`,
      clipPath: "",
    });
    Object.assign(this.frame.style, {
      left: `${x - clip.x}px`,
      top: `${y - clip.y}px`,
      width: `${width}px`,
      height: `${height}px`,
      transform: `rotate(${rotation}deg)`,
    });
    this.input.style.pointerEvents = "auto";
    if (
      previous?.width !== width ||
      previous.height !== height ||
      previous.scale !== geometry.scale
    )
      this.styleText();
  }

  setSubmitting(active: boolean): void {
    this.submitting = active;
    this.input.readOnly = active;
    if (!active) this.requested = false;
  }

  cancel(returnFocus = false): void {
    if (!this.active) return;
    const root = this.input.getRootNode();
    const focused =
      root instanceof ShadowRoot
        ? root.activeElement
        : this.input.ownerDocument.activeElement;
    const trigger = this.trigger;
    this.target = this.trigger = this.geometry = this.appearance = undefined;
    this.originalText = undefined;
    this.unseeded = undefined;
    this.inComposition =
      this.finishingComposition =
      this.deferredCommit =
        false;
    this.outside?.abort();
    this.outside = undefined;
    this.setSubmitting(false);
    this.clip.hidden = true;
    this.clip.remove();
    if (returnFocus && focused === this.input && trigger?.isConnected)
      trigger.focus({ preventScroll: true });
    this.host.changed();
  }

  private requestCommit(): void {
    if (!this.active || this.requested || this.submitting) return;
    if (this.composing || this.unseeded) {
      this.deferredCommit = true;
      return;
    }
    this.requested = true;
    this.host.commit(false);
  }

  private finishInput(): void {
    const pending = this.unseeded;
    const original = this.originalText;
    if (pending && original !== undefined) {
      const input = this.input;
      const { value, selectionStart, selectionEnd, selectionDirection } = input;
      const prefix = pending.replaceOriginal
        ? ""
        : pending.backward.reduce(deleteBeforeEnd, original);
      const count = xlsxShapeTextUnits - prefix.length;
      const suffix = value.slice(0, count).replace(/[\uD800-\uDBFF]$/u, "");
      const merged = prefix + suffix;
      const root = input.getRootNode();
      const doc = input.ownerDocument;
      const focused =
        root instanceof ShadowRoot ? root.activeElement : doc.activeElement;
      if (focused === input && merged !== original) {
        // Reapply the pending edit as a native undo step against the real text.
        input.value = original;
        input.setSelectionRange(prefix.length, original.length);
        doc.execCommand(suffix ? "insertText" : "delete", false, suffix);
      }
      if (input.value !== merged) input.value = merged;
      if (pending.selectAll) input.select();
      else {
        input.setSelectionRange(
          prefix.length + Math.min(selectionStart, suffix.length),
          prefix.length + Math.min(selectionEnd, suffix.length),
          selectionDirection,
        );
      }
      this.unseeded = undefined;
    }
    this.finishingComposition = false;
    if (this.deferredCommit && !this.unseeded) {
      this.deferredCommit = false;
      this.requestCommit();
    }
  }

  private styleText(): void {
    const geometry = this.geometry;
    if (!geometry) return;
    const { width, height, scale = 96 / 72 } = geometry;
    const appearance = this.appearance;
    // DrawingML uses the inscribed rectangle before applying the body insets.
    const ellipse = appearance?.kind === "ellipse" ? (1 - Math.SQRT1_2) / 2 : 0;
    const left = width * ellipse + (appearance?.insets.left ?? 0) * scale;
    const top = height * ellipse + (appearance?.insets.top ?? 0) * scale;
    const right = width * ellipse + (appearance?.insets.right ?? 0) * scale;
    const bottom = height * ellipse + (appearance?.insets.bottom ?? 0) * scale;
    const suffix =
      (appearance?.bold ? "|bold" : "") + (appearance?.italic ? "|italic" : "");
    const font = appearance?.font;
    const profile = this.host.profile;
    const identity =
      font &&
      (profile?.[font + suffix] ?? profile?.["*" + suffix] ?? profile?.["*"]);
    const families = [appearance?.fontFamily, identity, font]
      .filter((family): family is string => !!family)
      .map((family) => CSS.escape(family));
    Object.assign(this.input.style, {
      left: `${left}px`,
      top: `${top}px`,
      width: `${Math.max(0, width - left - right)}px`,
      height: `${Math.max(0, height - top - bottom)}px`,
      fontFamily: [...families, "sans-serif"].join(", "),
      fontSize: `${(appearance?.size ?? 11) * scale}px`,
      fontWeight: appearance?.bold ? "bold" : "normal",
      fontStyle: appearance?.italic ? "italic" : "normal",
      color: appearance ? `#${appearance.color}` : "inherit",
      textAlign: appearance?.align ?? "left",
    });
    this.input.wrap = appearance?.wrap === false ? "off" : "soft";
    this.alignText();
  }

  private alignText(): void {
    const { style } = this.input;
    style.paddingTop = "0";
    const vertical = this.appearance?.vertical;
    if (!vertical || vertical === "top" || !this.geometry || this.composing)
      return;
    const height = style.height;
    const { scrollTop, scrollLeft } = this.input;
    style.height = "0";
    const textHeight = this.input.scrollHeight;
    style.height = height;
    const slack = Math.max(0, parseFloat(height) - textHeight);
    style.paddingTop = `${vertical === "center" ? slack / 2 : slack}px`;
    this.input.scrollTop = scrollTop;
    this.input.scrollLeft = scrollLeft;
  }
}

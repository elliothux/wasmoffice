import type { PdfField, PdfQuery } from "../core/pdf.js";
import { preventImeLineBreak } from "@wasmoffice/web-core/text-input";
import type {
  PdfDraftSession,
  PdfFieldValueDraft,
  PdfInlineValue as Value,
} from "./pdf-draft-session.js";

type Control = HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement;
type Widget = PdfField["widgets"][number];

interface Host {
  state(): PdfQuery;
  page(id: string): { canvas: HTMLCanvasElement; scale: number } | undefined;
  enabled(): boolean;
  activatePage(page: string): void;
  setValue(field: string, value: Value): Promise<unknown>;
  changed(): void;
  report(error: unknown): void;
}

interface Entry {
  field: PdfField;
  widget: Widget;
  control: Control;
  marker: HTMLDivElement;
  kind: string;
  options: string;
  draft: PdfFieldValueDraft;
  composing: boolean;
  requested: boolean;
  visible: boolean;
  compatible: boolean;
}

function equal(a: Value, b: Value): boolean {
  return Array.isArray(a) && Array.isArray(b)
    ? a.length === b.length && a.every((value, index) => value === b[index])
    : a === b;
}

function read(entry: Entry): Value {
  const { control, field } = entry;
  if (field.kind === "checkbox") return (control as HTMLInputElement).checked;
  if (field.kind === "radio")
    return (control as HTMLInputElement).checked
      ? entry.widget.exportValue
      : (entry.draft.submission?.value ?? entry.draft.baseline);
  if (field.kind === "list")
    return Array.from(
      (control as HTMLSelectElement).selectedOptions,
      (option) => option.value,
    );
  return control.value;
}

function write(entry: Entry, value: Value): void {
  const { control, field } = entry;
  if (field.kind === "checkbox" || field.kind === "radio") {
    (control as HTMLInputElement).checked =
      field.kind === "checkbox"
        ? value === true
        : value === entry.widget.exportValue;
  } else if (field.kind === "list") {
    const select = control as HTMLSelectElement;
    const values = Array.isArray(value) ? value : [];
    if (field.multiSelect) {
      const selected = new Set(values);
      for (const option of select.options)
        option.selected = selected.has(option.value);
    } else {
      select.value = values[0] ?? "";
    }
  } else {
    const text = typeof value === "string" ? value : "";
    if (control.value !== text) control.value = text;
  }
}

function dirty(entry: Entry): boolean {
  return (
    !entry.draft.inspector &&
    !equal(
      entry.draft.value,
      entry.draft.submission?.value ?? entry.draft.baseline,
    )
  );
}

function protectedValue(entry: Entry): boolean {
  return (
    entry.composing ||
    entry.draft.inspector ||
    !!entry.draft.submission ||
    dirty(entry)
  );
}

function fieldLabel(field: PdfField, widget: Widget): string {
  if (field.kind !== "radio") return field.name;
  const option = field.options.find(
    ({ value }) => value === widget.exportValue,
  );
  return `${field.name}: ${option?.label || widget.exportValue}`;
}

function editable(field: PdfField, widget: Widget): boolean {
  return (
    !!widget.placement &&
    !field.readOnlyReason &&
    field.kind !== "unsupported" &&
    (field.kind !== "radio" || !!widget.exportValue)
  );
}

export class PdfInlineFields {
  private readonly viewport: HTMLElement;
  private readonly host: Host;
  private readonly layer: HTMLDivElement;
  private readonly markers: HTMLDivElement;
  private readonly parent: HTMLElement;
  private readonly entries = new Map<string, Entry>();
  private readonly observer: ResizeObserver;
  private readonly canvases = new Set<HTMLCanvasElement>();
  private readonly previousPosition: string | undefined;
  private readonly inFlight = new Set<Promise<void>>();
  private disposed = false;

  constructor(
    viewport: HTMLElement,
    private readonly drafts: PdfDraftSession,
    host: Host,
  ) {
    this.viewport = viewport;
    this.host = host;
    const parent = viewport.parentElement;
    const document = viewport.ownerDocument;
    const view = document.defaultView;
    if (!parent || !view)
      throw new Error("PDF field viewport requires a parent");
    this.parent = parent;
    if (view.getComputedStyle(parent).position === "static") {
      this.previousPosition = parent.style.position;
      parent.style.position = "relative";
    }
    this.layer = document.createElement("div");
    Object.assign(this.layer.style, {
      position: "absolute",
      overflow: "hidden",
      pointerEvents: "none",
      zIndex: "1",
    });
    this.markers = document.createElement("div");
    this.markers.setAttribute("aria-hidden", "true");
    Object.assign(this.markers.style, {
      position: "absolute",
      inset: "0",
      pointerEvents: "none",
    });
    this.layer.append(this.markers);
    viewport.after(this.layer);
    this.observer = new (view as Window & typeof globalThis).ResizeObserver(
      this.position,
    );
    this.observer.observe(viewport);
    this.observer.observe(parent);
    viewport.addEventListener("scroll", this.position, { passive: true });
    this.layer.addEventListener("wheel", this.wheel, { passive: false });
  }

  get dirty(): boolean {
    return Array.from(this.entries.values()).some(dirty);
  }

  get composing(): boolean {
    return Array.from(this.entries.values()).some((entry) => entry.composing);
  }

  get pending(): boolean {
    return this.inFlight.size > 0;
  }

  update(): void {
    if (this.disposed) return;
    const state = this.host.state();
    if (!state.fields.length && !this.entries.size) {
      this.position();
      return;
    }
    const retained = new Set<string>();
    const order: Entry[] = [];
    const enabled = this.host.enabled();
    const focused = this.focused();
    for (const field of state.fields) {
      for (const widget of field.widgets) {
        if (!editable(field, widget)) continue;
        const entry = this.entries.get(widget.id);
        const page = this.host.page(widget.page);
        const rendered = page && this.viewport.contains(page.canvas);
        if (
          (!rendered || (!entry && !enabled)) &&
          !(entry && (entry.control === focused || protectedValue(entry)))
        )
          continue;
        retained.add(widget.id);
        const kind =
          field.kind === "text" && field.multiline ? "textarea" : field.kind;
        const compatible =
          entry?.kind === kind && entry.field.multiSelect === field.multiSelect;
        if (entry && !compatible && protectedValue(entry)) {
          entry.compatible = false;
          continue;
        }
        if (entry && !compatible) {
          entry.control.remove();
          entry.marker.remove();
        }
        const current = compatible ? entry : this.create(field, widget, kind);
        if (current) {
          const preserve = protectedValue(current);
          current.compatible = true;
          current.field = field;
          current.widget = widget;
          current.control.setAttribute("aria-label", fieldLabel(field, widget));
          if (!preserve) this.sync(current);
          else if (current.control !== focused && !current.composing)
            write(current, current.draft.value);
          if (current.draft.failure)
            current.control.setAttribute("aria-invalid", "true");
          else current.control.removeAttribute("aria-invalid");
          order.push(current);
        }
      }
    }
    for (const [id, entry] of this.entries) {
      if (retained.has(id)) continue;
      this.entries.delete(id);
      this.drafts.releaseWidget(id);
      entry.control.remove();
      entry.marker.remove();
    }

    if (!order.length) {
      this.position();
      return;
    }

    // Move surrounding controls without detaching the focused element.
    const pageOrder = new Map(
      state.pages.map((page, index) => [page.id, index]),
    );
    order.sort(
      (a, b) =>
        (pageOrder.get(a.widget.page) ?? 0) -
        (pageOrder.get(b.widget.page) ?? 0),
    );
    let next: ChildNode | null = null;
    for (const { control } of order.reverse()) {
      if (
        control !== focused &&
        (control.parentNode !== this.layer || control.nextSibling !== next)
      )
        this.layer.insertBefore(control, next);
      next = control;
    }
    this.position();
  }

  async flush(): Promise<void> {
    for (;;) {
      if (this.composing)
        throw new Error("Finish PDF field composition before saving");
      if (this.host.enabled())
        for (const entry of this.entries.values()) this.commit(entry);
      if (!this.pending) break;
      await Promise.all(this.inFlight);
    }
    for (const entry of this.entries.values()) {
      if (dirty(entry)) {
        if (entry.draft.failure) throw entry.draft.failure.error;
        throw new Error("PDF field changes cannot be applied");
      }
    }
  }

  cancel(): void {
    if (this.composing)
      throw new Error("Finish PDF field composition before canceling");
    for (const entry of this.entries.values()) this.reset(entry);
    this.update();
    if (!this.disposed) this.host.changed();
  }

  dispose(): void {
    if (this.disposed) return;
    this.disposed = true;
    this.observer.disconnect();
    this.canvases.clear();
    this.viewport.removeEventListener("scroll", this.position);
    this.layer.removeEventListener("wheel", this.wheel);
    this.layer.remove();
    for (const id of this.entries.keys()) this.drafts.releaseWidget(id);
    this.entries.clear();
    if (
      this.previousPosition !== undefined &&
      this.parent.style.position === "relative"
    )
      this.parent.style.position = this.previousPosition;
  }

  private focused(): Element | null {
    const root = this.layer.getRootNode();
    return "activeElement" in root
      ? (root as Document | ShadowRoot).activeElement
      : null;
  }

  private readonly position = (): void => {
    if (this.disposed) return;
    if (!this.entries.size) {
      for (const canvas of this.canvases) this.observer.unobserve(canvas);
      this.canvases.clear();
      return;
    }
    const { viewport, parent, layer } = this;
    const viewportBounds = viewport.getBoundingClientRect();
    const parentBounds = parent.getBoundingClientRect();
    const left = viewportBounds.left + viewport.clientLeft;
    const top = viewportBounds.top + viewport.clientTop;
    const width = viewport.clientWidth;
    const height = viewport.clientHeight;
    Object.assign(layer.style, {
      left: `${left - parentBounds.left - parent.clientLeft + parent.scrollLeft}px`,
      top: `${top - parentBounds.top - parent.clientTop + parent.scrollTop}px`,
      width: `${width}px`,
      height: `${height}px`,
    });
    const focused = this.focused();
    const enabled = this.host.enabled();
    const canvases = new Set<HTMLCanvasElement>();
    const radioTabStops = new Map<string, Control>();
    const pages = new Map<
      string,
      { bounds: DOMRect; scale: number } | undefined
    >();
    for (const entry of this.entries.values()) {
      const { control, marker, widget } = entry;
      if (!pages.has(widget.page)) {
        const view = this.host.page(widget.page);
        if (view && viewport.contains(view.canvas)) {
          canvases.add(view.canvas);
          pages.set(widget.page, {
            bounds: view.canvas.getBoundingClientRect(),
            scale: view.scale,
          });
        } else pages.set(widget.page, undefined);
      }
      const page = pages.get(widget.page);
      const placement = widget.placement;
      entry.visible = false;
      if (enabled && entry.compatible && page && placement && page.scale > 0) {
        const x = page.bounds.left - left + placement.x * page.scale;
        const y = page.bounds.top - top + placement.y * page.scale;
        const w = placement.width * page.scale;
        const h = placement.height * page.scale;
        entry.visible =
          w > 0 && h > 0 && x < width && y < height && x + w > 0 && y + h > 0;
        const geometry = {
          left: `${x}px`,
          top: `${y}px`,
          width: `${w}px`,
          height: `${h}px`,
          transform: placement.rotation
            ? `rotate(${placement.rotation}deg)`
            : "",
        };
        Object.assign(control.style, geometry);
        Object.assign(marker.style, geometry);
      }
      const active = control === focused;
      control.disabled = !enabled || !entry.compatible;
      if (entry.field.kind === "radio") {
        control.tabIndex = -1;
        if (
          entry.visible &&
          ((control as HTMLInputElement).checked ||
            !radioTabStops.has(entry.field.id))
        )
          radioTabStops.set(entry.field.id, control);
      } else control.tabIndex = entry.visible ? 0 : -1;
      control.hidden = !entry.visible && !active;
      marker.hidden = !entry.visible || active;
      control.style.opacity = active && entry.visible ? "1" : "0";
      control.style.pointerEvents = entry.visible ? "auto" : "none";
    }
    for (const radio of radioTabStops.values()) radio.tabIndex = 0;
    for (const canvas of this.canvases) {
      if (canvases.has(canvas)) continue;
      this.observer.unobserve(canvas);
      this.canvases.delete(canvas);
    }
    for (const canvas of canvases) {
      if (this.canvases.has(canvas)) continue;
      this.observer.observe(canvas);
      this.canvases.add(canvas);
    }
  };

  private readonly wheel = (event: WheelEvent): void => {
    if (event.ctrlKey || event.metaKey) return;
    const control = this.focused();
    if (control === event.target && control?.matches("textarea, select[size]"))
      return;
    const scale =
      event.deltaMode === 1
        ? 16
        : event.deltaMode === 2
          ? this.viewport.clientHeight
          : 1;
    this.viewport.scrollBy(event.deltaX * scale, event.deltaY * scale);
    event.preventDefault();
  };

  private create(field: PdfField, widget: Widget, kind: string): Entry {
    const document = this.viewport.ownerDocument;
    let control: Control;
    if (kind === "choice" || kind === "list") {
      const select = document.createElement("select");
      if (kind === "list") {
        select.multiple = field.multiSelect;
        select.size = Math.max(2, Math.min(field.options.length, 5));
      }
      control = select;
    } else if (kind === "textarea") {
      control = document.createElement("textarea");
      control.style.resize = "none";
    } else {
      const input = document.createElement("input");
      input.type = kind;
      control = input;
    }
    Object.assign(control.style, {
      position: "absolute",
      boxSizing: "border-box",
      pointerEvents: "auto",
      margin: "0",
      minWidth: "0",
      minHeight: "0",
      opacity: "0",
    });
    const marker = document.createElement("div");
    marker.hidden = true;
    Object.assign(marker.style, {
      position: "absolute",
      pointerEvents: "none",
      boxSizing: "border-box",
      boxShadow: "inset 0 0 0 1px var(--wasmoffice-ui-accent, #5e6ad2)",
      background:
        kind === "checkbox" || kind === "radio"
          ? "transparent"
          : "color-mix(in srgb, var(--wasmoffice-ui-accent, #5e6ad2) 11%, transparent)",
    });
    this.markers.append(marker);
    const entry: Entry = {
      field,
      widget,
      control,
      marker,
      kind,
      options: "",
      draft: this.drafts.fieldWidget(widget.id, field.id, field.value ?? ""),
      composing: false,
      requested: false,
      visible: false,
      compatible: true,
    };
    this.entries.set(widget.id, entry);
    this.sync(entry, protectedValue(entry));
    if (control instanceof HTMLTextAreaElement) {
      control.addEventListener("beforeinput", (event) =>
        preventImeLineBreak(event, entry.composing),
      );
    }
    control.addEventListener("focus", () => {
      if (!entry.visible) return;
      control.style.opacity = "1";
      marker.hidden = true;
      this.host.activatePage(entry.widget.page);
    });
    control.addEventListener("blur", () => {
      control.style.opacity = "0";
      marker.hidden = !entry.visible;
      if (!entry.visible) control.hidden = true;
      if (field.kind === "text") this.commit(entry);
      if (!entry.visible && !protectedValue(entry)) {
        // The browser may still be transferring focus during blur.
        void Promise.resolve().then(() => this.update());
      }
    });
    control.addEventListener("input", () => {
      this.updateCandidate(entry, read(entry));
      delete entry.draft.failure;
      control.removeAttribute("aria-invalid");
      this.host.changed();
    });
    control.addEventListener("change", () => {
      if (field.kind === "radio") this.selectRadio(entry);
      else if (field.kind !== "text") {
        this.updateCandidate(entry, read(entry));
        this.commit(entry);
      }
    });
    control.addEventListener("compositionstart", () => {
      entry.composing = true;
      this.host.changed();
    });
    control.addEventListener("compositionend", () => {
      this.updateCandidate(entry, read(entry));
      entry.composing = false;
      if (entry.requested) this.commit(entry);
      this.host.changed();
    });
    const keyboardTarget: HTMLElement = control;
    keyboardTarget.addEventListener("keydown", (event) => {
      if (event.isComposing || entry.composing || event.keyCode === 229) return;
      const direction =
        event.key === "ArrowDown" || event.key === "ArrowRight"
          ? 1
          : event.key === "ArrowUp" || event.key === "ArrowLeft"
            ? -1
            : 0;
      if (
        field.kind === "radio" &&
        direction &&
        !event.altKey &&
        !event.ctrlKey &&
        !event.metaKey &&
        !event.shiftKey
      ) {
        event.preventDefault();
        event.stopPropagation();
        const members = new Map<Element, Entry>();
        for (const item of this.entries.values()) {
          if (
            item.field.id === entry.field.id &&
            item.visible &&
            !item.control.disabled
          )
            members.set(item.control, item);
        }
        const group = Array.from(this.layer.children).flatMap((item) => {
          const member = members.get(item);
          return member ? [member] : [];
        });
        const index = group.indexOf(entry);
        if (index >= 0 && group.length > 1) {
          const next = group[(index + direction + group.length) % group.length];
          if (next) {
            next.control.focus();
            this.selectRadio(next);
          }
        }
      } else if (event.key === "Escape") {
        if (control.matches("select:open")) return;
        event.preventDefault();
        event.stopPropagation();
        this.reset(entry);
        this.viewport.focus({ preventScroll: true });
        this.host.changed();
      } else if (
        event.key === "Enter" &&
        (kind === "text" ||
          (kind === "textarea" && (event.ctrlKey || event.metaKey)))
      ) {
        event.preventDefault();
        this.commit(entry);
      }
    });
    return entry;
  }

  private selectRadio(entry: Entry): void {
    if (!this.host.enabled() || entry.control.disabled) return;
    for (const option of this.entries.values()) {
      if (option.field.id === entry.field.id)
        (option.control as HTMLInputElement).checked = option === entry;
    }
    this.updateCandidate(entry, entry.widget.exportValue);
    delete entry.draft.failure;
    entry.control.removeAttribute("aria-invalid");
    this.commit(entry);
  }

  private sync(entry: Entry, preserve = false): void {
    const { control, field } = entry;
    if (field.kind === "choice" || field.kind === "list") {
      const options = JSON.stringify(field.options);
      if (entry.options !== options) {
        entry.options = options;
        control.replaceChildren(
          ...field.options.map(({ value, label }) => {
            const option = control.ownerDocument.createElement("option");
            option.value = value;
            option.textContent = label;
            return option;
          }),
        );
      }
    } else if (field.kind === "text") {
      if (field.maxLength > 0)
        control.setAttribute("maxlength", String(field.maxLength));
      else control.removeAttribute("maxlength");
    }
    if (preserve) write(entry, entry.draft.value);
    else {
      write(entry, field.value ?? "");
      entry.draft.reset(
        field.kind === "radio" ? (field.value ?? "") : read(entry),
      );
    }
  }

  private updateCandidate(entry: Entry, value: Value): void {
    entry.draft.update(value);
    this.drafts.projectFieldValue(entry.field.id, value);
  }

  private reset(entry: Entry): void {
    entry.requested = false;
    delete entry.draft.failure;
    entry.control.removeAttribute("aria-invalid");
    const submission = entry.draft.submission;
    if (submission) submission.canceled = true;
    const baseline = entry.draft.baseline;
    entry.draft.reset();
    this.updateCandidate(entry, submission?.value ?? baseline);
    write(entry, submission?.value ?? baseline);
  }

  private commit(entry: Entry): void {
    if (
      this.disposed ||
      !this.host.enabled() ||
      !entry.compatible ||
      this.entries.get(entry.widget.id) !== entry
    )
      return;
    if (entry.composing) {
      entry.requested = true;
      return;
    }
    entry.requested = false;
    const value = entry.draft.value;
    const field = entry.field.id;
    const radio = entry.field.kind === "radio";
    if (radio && !(entry.control as HTMLInputElement).checked) return;
    const draft = entry.draft;
    if (!dirty(entry) || (draft.failure && equal(draft.failure.value, value)))
      return;
    delete draft.failure;
    entry.control.removeAttribute("aria-invalid");
    const submission = { value, canceled: false };
    draft.submission = submission;
    const { promise: pending, resolve: finish } = Promise.withResolvers<void>();
    this.inFlight.add(pending);

    // Hand off synchronously so subsequent view commands enter the host queue after this edit.
    void (async () => {
      try {
        await this.host.setValue(field, value);
        draft.baseline = value;
      } catch (error) {
        if (this.disposed) return;
        if (draft.submission === submission && equal(draft.value, value)) {
          if (submission.canceled) {
            draft.reset();
            this.updateCandidate(entry, draft.baseline);
            write(entry, draft.baseline);
          } else {
            draft.failure = { value, error };
          }
        }
        this.host.report(error);
      } finally {
        if (draft.submission === submission) delete draft.submission;
        this.inFlight.delete(pending);
        finish();
        if (!this.disposed) {
          this.update();
          this.host.changed();
        }
      }
    })();
    this.host.changed();
  }
}

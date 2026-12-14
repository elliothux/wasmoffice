import { InteractionSession } from "@wasmoffice/web-core/interaction-session";
import { DeclarativeDraftSession } from "@wasmoffice/web-core/declarative-draft-session";
import type {
  PdfFieldDesign,
  PdfFieldWidgetDesign,
  PdfTextSpec,
} from "../core/pdf.js";
import type { Draft } from "./pdf-draft.js";

export interface PdfObjectDraft {
  x: string;
  y: string;
  width: string;
  height: string;
  rotation: string;
  font: string;
  size: string;
  color: string;
  foreground: boolean;
  opacity: string;
  border: string;
  author: string;
  points: string;
  fill: string;
  startCap: string;
  endCap: string;
  scale: string;
  unit: string;
}

export interface PdfFieldDraft {
  kind: PdfFieldDesign["kind"];
  name: string;
  tooltip: string;
  options: string;
  defaultText: string;
  defaultChecked: boolean;
  readOnly: boolean;
  required: boolean;
  multiline: boolean;
  multiSelect: boolean;
  maxLength: string;
  border: string;
  background: string;
}

export interface PdfWidgetDraft {
  id: PdfFieldWidgetDesign["id"];
  page: string;
  x: string;
  y: string;
  width: string;
  height: string;
  border: string;
  borderColor: string;
  background: string;
  exportValue: string;
}

export type PdfCropDraft = Pick<PdfObjectDraft, "x" | "y" | "width" | "height">;

export interface PdfDraftValues {
  value: string | boolean | readonly string[];
  x: string;
  y: string;
  object: PdfObjectDraft;
  field?: PdfFieldDraft;
  widgets?: readonly PdfWidgetDraft[];
  crop?: PdfCropDraft;
  ink?: { strokes: string; signature: boolean };
}

export type PdfInlineValue = string | boolean | string[];

export class PdfFieldValueDraft extends DeclarativeDraftSession<PdfInlineValue> {
  inspector = false;
  submission?: { value: PdfInlineValue; canceled: boolean };
  failure?: { value: PdfInlineValue; error: unknown };
}

export interface PdfDraftState {
  readonly target: Readonly<Draft>;
  readonly values: Readonly<PdfDraftValues>;
  readonly focus?: string;
  /** Preserve imported values whose text form cannot represent them losslessly. */
  readonly sourceField?: PdfFieldDesign;
}

export interface PdfDraftPatch {
  value?: PdfDraftValues["value"];
  x?: string;
  y?: string;
  object?: Partial<PdfObjectDraft>;
  field?: Partial<Omit<PdfFieldDraft, "kind">>;
  widget?: {
    id: PdfWidgetDraft["id"];
    values: Partial<Omit<PdfWidgetDraft, "id">>;
  };
  crop?: Partial<PdfCropDraft>;
  ink?: Partial<NonNullable<PdfDraftValues["ink"]>>;
}

export function objectDraft(
  spec?: Pick<
    PdfTextSpec,
    "placement" | "font" | "size" | "color" | "foreground"
  >,
): PdfObjectDraft {
  const placement = spec?.placement ?? {
    x: 20,
    y: 20,
    width: 200,
    height: 60,
    rotation: 0,
  };
  const position = (value: number) => String(Number(value.toPrecision(15)));
  return {
    x: position(placement.x),
    y: position(placement.y),
    width: position(placement.width),
    height: position(placement.height),
    rotation: position(placement.rotation),
    font: spec?.font ?? "Arial",
    size: String(spec?.size ?? 14),
    color: spec?.color ?? "000000",
    foreground: spec?.foreground ?? true,
    opacity: "1",
    border: "2",
    author: "",
    points: "",
    fill: "",
    startCap: "None",
    endCap: "None",
    scale: "1",
    unit: "",
  };
}

export function draftState(
  target: Draft,
  values: Partial<PdfDraftValues> = {},
  sourceField?: PdfFieldDesign,
): PdfDraftState {
  return {
    target,
    values: { value: "", x: "20", y: "20", object: objectDraft(), ...values },
    ...(sourceField ? { sourceField } : {}),
  };
}

export class PdfDraftSession {
  private readonly session = new InteractionSession<PdfDraftState>();
  private readonly fields = new Map<string, PdfFieldValueDraft>();
  private readonly widgets = new Map<string, string>();
  private baseline = "";
  private changed = false;
  composing = false;
  inking = false;

  fieldWidget(
    widget: string,
    field: string,
    initial: PdfInlineValue,
  ): PdfFieldValueDraft {
    const draft = this.fields.get(field) ?? new PdfFieldValueDraft(initial);
    this.fields.set(field, draft);
    this.widgets.set(widget, field);
    return draft;
  }

  releaseWidget(id: string): void {
    const field = this.widgets.get(id);
    this.widgets.delete(id);
    if (field && !Array.from(this.widgets.values()).includes(field))
      this.fields.delete(field);
  }

  projectFieldValue(id: string, value: PdfInlineValue): void {
    const draft = this.draft;
    if (draft?.target.kind === "field" && draft.target.id === id)
      this.session.update({ ...draft, values: { ...draft.values, value } });
  }

  acceptField(id: string, value: PdfInlineValue): void {
    const field = this.fields.get(id);
    if (field && !field.submission) field.reset(value);
  }

  get draft(): PdfDraftState | undefined {
    return this.session.value;
  }

  get dirty(): boolean {
    return this.changed || this.inking;
  }

  choose(draft: PdfDraftState | undefined): void {
    const previousTarget = this.draft?.target;
    if (previousTarget?.kind === "field") {
      const previous = this.fields.get(previousTarget.id);
      if (previous?.inspector) {
        previous.inspector = false;
        previous.reset();
      }
    }
    this.session.take();
    this.changed = this.composing = this.inking = false;
    if (!draft) return;
    this.session.begin(draft);
    const { target, values } = draft;
    this.baseline = JSON.stringify({
      ...values,
      ...(target.kind === "note" ? { x: "20", y: "20" } : {}),
      ...(target.kind === "newText" && target.role === "page-number"
        ? { value: "" }
        : {}),
    });
    this.changed = JSON.stringify(values) !== this.baseline;
  }

  update(patch: PdfDraftPatch): void {
    const draft = this.draft;
    if (!draft) throw new Error("Choose a PDF property first");
    const { values } = draft;
    const next = {
      ...values,
      ...(patch.value === undefined
        ? {}
        : {
            value:
              typeof patch.value === "object" ? [...patch.value] : patch.value,
          }),
      ...(patch.x === undefined ? {} : { x: patch.x }),
      ...(patch.y === undefined ? {} : { y: patch.y }),
      ...(patch.object
        ? { object: { ...values.object, ...patch.object } }
        : {}),
      ...(patch.field && values.field
        ? { field: { ...values.field, ...patch.field } }
        : {}),
      ...(patch.crop && values.crop
        ? { crop: { ...values.crop, ...patch.crop } }
        : {}),
      ...(patch.ink && values.ink
        ? { ink: { ...values.ink, ...patch.ink } }
        : {}),
      ...(patch.widget && values.widgets
        ? {
            widgets: values.widgets.map((row) =>
              row.id === patch.widget?.id
                ? { ...row, ...patch.widget.values }
                : row,
            ),
          }
        : {}),
    };
    const signature = JSON.stringify(next);
    if (signature === JSON.stringify(values)) return;
    this.changed = signature !== this.baseline;
    if (draft.target.kind === "field" && patch.value !== undefined) {
      const field = this.fields.get(draft.target.id);
      if (field) {
        field.inspector = this.changed;
        field.update(
          typeof patch.value === "object" ? [...patch.value] : patch.value,
        );
      }
    }
    this.session.update({ ...draft, values: next });
  }

  moveObject(): void {
    const draft = this.draft;
    if (draft?.target.kind === "textObject")
      this.session.update({
        ...draft,
        target: { ...draft.target, kind: "objectGeometry" },
      });
  }
}

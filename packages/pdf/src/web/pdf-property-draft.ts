import type {
  PdfFieldDesign,
  PdfInputLimits,
  PdfPlacement,
  PdfQuery,
  PdfTextSpec,
  PdfLineCap,
  PdfAnnotationAppearance,
} from "../core/pdf.js";
import type { PdfClient } from "./pdf.js";
import { pdfTextRole } from "./pdf-draft.js";
import { designValue } from "./pdf-draft-setup.js";
import {
  draftState,
  objectDraft,
  type PdfDraftState,
  type PdfObjectDraft,
} from "./pdf-draft-session.js";

export async function propertyDraft(
  value: string,
  state: PdfQuery,
  client: PdfClient,
  profile: Record<string, string>,
  paint: (page: string) => Promise<void>,
): Promise<PdfDraftState | undefined> {
  if (value.startsWith("object:")) {
    const objects = await client.execute({
      operation: "pdfObjects",
      profile,
      revision: state.revision,
      page: state.page,
    });
    const object = objects.objects.find(
      (item) => `object:${item.id}` === value,
    );
    if (!object) throw new Error("Unknown PDF object");
    return draftState(
      {
        kind: object.kind === "text" ? "textObject" : "objectGeometry",
        id: object.id,
        page: state.page,
        reason: object.readOnlyReason,
        role: pdfTextRole(object.role),
      },
      {
        value: object.text,
        object: objectDraft({
          ...object,
          font: object.font || "Arial",
          size: object.size || 14,
          color: object.color || "000000",
        }),
      },
    );
  }
  if (value.startsWith("metadata:")) {
    const key = value.slice("metadata:".length);
    if (!["Title", "Author", "Subject", "Keywords"].includes(key))
      throw new Error("Unknown PDF metadata");
    const metadata = await client.execute({ operation: "pdfMetadata" });
    const entry = Object.entries(metadata.fields).find(
      ([name]) => name === key,
    );
    if (!entry) throw new Error("Missing PDF metadata");
    return draftState(
      {
        kind: "metadata",
        id: key,
        page: state.page,
        reason: metadata.readOnlyReason,
      },
      { value: entry[1] },
    );
  }
  if (value.startsWith("field:")) {
    const field = state.fields.find((field) => `field:${field.id}` === value);
    if (!field) throw new Error("Unknown PDF field");
    const page = field.widgets.some((widget) => widget.page === state.page)
      ? state.page
      : field.widgets[0]?.page || state.page;
    if (page !== state.page) await paint(page);
    const current = field.value ?? "";
    return draftState(
      { kind: "field", id: field.id, page },
      {
        value:
          field.kind === "list"
            ? Array.isArray(current)
              ? [...current]
              : current
                ? [String(current)]
                : []
            : current,
      },
    );
  }
  if (value.startsWith("annotation:")) {
    const annotation = state.annotations.find(
      (item) => `annotation:${item.id}` === value,
    );
    if (!annotation) throw new Error("Unknown PDF annotation");
    if (annotation.page !== state.page) await paint(annotation.page);
    return draftState(
      { kind: "annotation", id: annotation.id, page: annotation.page },
      { value: annotation.text },
    );
  }
}

export function pdfDraftPlacement(object: PdfObjectDraft): PdfPlacement {
  return {
    x: Number(object.x),
    y: Number(object.y),
    width: Number(object.width),
    height: Number(object.height),
    rotation: Number(object.rotation),
  };
}

export function pdfDraftSpec(draft: PdfDraftState, text: string): PdfTextSpec {
  const object = draft.values.object;
  return {
    placement: pdfDraftPlacement(object),
    text,
    font: object.font,
    size: Number(object.size),
    color: object.color,
    role: draft.target.role ?? "text",
    foreground: object.foreground,
  };
}

export function parsePdfInk(
  text: string,
  limits: Pick<PdfInputLimits, "inkStrokeCount" | "inkCoordinates">,
  allowEmpty = false,
): number[][] {
  const strokes = text
    .split(/\r?\n/)
    .filter((line) => line.trim())
    .map((line) =>
      line
        .trim()
        .split(/[,\s]+/)
        .map(Number),
    );
  if (
    (!allowEmpty && !strokes.length) ||
    strokes.length > limits.inkStrokeCount ||
    strokes.some(
      (path) =>
        path.length < 4 ||
        path.length % 2 !== 0 ||
        path.some((value) => !Number.isFinite(value)),
    ) ||
    strokes.reduce((count, path) => count + path.length, 0) >
      limits.inkCoordinates
  )
    throw new Error("Ink requires bounded x,y stroke pairs");
  return strokes;
}

function pdfFieldSpec(
  draft: PdfDraftState,
  spec: PdfTextSpec,
  value: PdfFieldDesign["value"],
): PdfFieldDesign | undefined {
  const field = draft.values.field;
  if (!field) return;
  const source = draft.sourceField;
  const lines = (text: string) => (text === "" ? [] : text.split(/\r?\n/));
  const copy = (value: PdfFieldDesign["value"]) =>
    Array.isArray(value) ? [...value] : value;
  const normalize = (text: string | boolean) =>
    String(text).replace(/\r\n?/g, "\n");
  const options =
    source &&
    field.options ===
      normalize(
        source.options
          .map(({ value, label }) => `${value}\t${label}`)
          .join("\n"),
      )
      ? source.options.map((option) => ({ ...option }))
      : ["choice", "list", "radio"].includes(field.kind)
        ? lines(field.options).map((line) => {
            const parts = line.split("\t");
            if (parts.length > 2)
              throw new Error(
                "Each field option uses one export value and one label",
              );
            return { value: parts[0]!, label: parts[1] ?? parts[0]! };
          })
        : [];
  return {
    kind: field.kind,
    name:
      source && field.name === source.name.replace(/[\r\n]/g, "")
        ? source.name
        : field.name,
    tooltip:
      source && field.tooltip === normalize(source.tooltip)
        ? source.tooltip
        : field.tooltip,
    placement: spec.placement,
    font:
      source && spec.font === source.font.replace(/[\r\n]/g, "")
        ? source.font
        : spec.font,
    size: spec.size,
    color: spec.color,
    value:
      source &&
      typeof value === "string" &&
      normalize(value) === normalize(designValue(source.value))
        ? copy(source.value)
        : field.kind === "list" && !Array.isArray(value)
          ? lines(String(value))
          : value,
    defaultValue:
      field.kind === "checkbox"
        ? field.defaultChecked
        : source &&
            field.defaultText === normalize(designValue(source.defaultValue))
          ? copy(source.defaultValue)
          : field.kind === "list"
            ? lines(field.defaultText)
            : field.defaultText,
    options,
    readOnly: field.readOnly,
    required: field.required,
    multiline: field.multiline,
    multiSelect: field.multiSelect,
    maxLength: Number(field.maxLength),
    border: Number(field.border),
    background: field.background,
  };
}

export function pdfDraftExtras(
  draft: PdfDraftState,
  value: PdfFieldDesign["value"],
  spec: PdfTextSpec,
  limits: PdfInputLimits,
) {
  const { target, values } = draft;
  const { object, crop, widgets, ink } = values;
  const cap = (value: string): PdfLineCap =>
    value === "OpenArrow" || value === "ClosedArrow" ? value : "None";
  let appearance: PdfAnnotationAppearance | undefined;
  if (target.drawingKind === "FreeText")
    appearance = { textSize: spec.size, fill: object.fill };
  if (target.drawingKind === "Line")
    appearance = {
      startCap: cap(object.startCap),
      endCap: cap(object.endCap),
      ...(object.unit.trim()
        ? {
            measure: {
              unit: object.unit.trim(),
              unitsPerPoint: Number(object.scale),
            },
          }
        : {}),
    };
  const style = {
    placement: spec.placement,
    text: spec.text,
    color: spec.color,
    opacity: Number(object.opacity),
    border: Number(object.border),
    author: object.author,
    ...(appearance ? { appearance } : {}),
  };
  return {
    crop: crop
      ? {
          x: Number(crop.x) / 100,
          y: Number(crop.y) / 100,
          width: Number(crop.width) / 100,
          height: Number(crop.height) / 100,
        }
      : undefined,
    drawing: target.drawingKind
      ? {
          ...style,
          kind: target.drawingKind,
          arrow: target.arrow ?? false,
          points: object.points.trim()
            ? object.points
                .trim()
                .split(/[,\s]+/)
                .map(Number)
            : [],
        }
      : undefined,
    field: pdfFieldSpec(draft, spec, value),
    widgets: widgets?.map(
      ({
        id,
        page,
        x,
        y,
        width,
        height,
        border,
        borderColor,
        background,
        exportValue,
      }) => ({
        id,
        page,
        placement: {
          x: Number(x),
          y: Number(y),
          width: Number(width),
          height: Number(height),
          rotation: 0,
        },
        border: Number(border),
        borderColor,
        background,
        exportValue,
      }),
    ),
    style,
    ink: ink
      ? { strokes: parsePdfInk(ink.strokes, limits), signature: ink.signature }
      : undefined,
  };
}

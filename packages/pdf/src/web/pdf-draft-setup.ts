import type {
  PdfAnnotationDetails,
  PdfDrawingAnnotation,
  PdfFieldDesign,
  PdfFieldWidgetDesign,
  PdfQuery,
  PdfTextSpec,
} from "../core/pdf.js";
import type { Draft } from "./pdf-draft.js";
import {
  draftState,
  objectDraft,
  type PdfFieldDraft,
} from "./pdf-draft-session.js";

function currentPage(state: PdfQuery) {
  const page = state.pages.find((page) => page.id === state.page);
  if (!page) throw new Error("Current PDF page is unavailable");
  return page;
}

function fontFamily(profile: Readonly<Record<string, string>>): string {
  return profile["*"]
    ? "Arial"
    : (Object.keys(profile).find((name) => !name.includes("|")) ?? "Arial");
}

export function imageCropDraft(page: string, id: string) {
  return draftState(
    { kind: "imageCrop", page, id },
    {
      crop: { x: "0", y: "0", width: "100", height: "100" },
    },
  );
}

export function textDraft(
  state: PdfQuery,
  profile: Readonly<Record<string, string>>,
  role: PdfTextSpec["role"],
) {
  const page = currentPage(state);
  const bottom = role === "footer" || role === "page-number";
  return draftState(
    {
      kind: "newText",
      id: "",
      page: page.id,
      role,
      pages: role === "text" ? [page.id] : state.pages.map((page) => page.id),
    },
    {
      value: role === "page-number" ? "{page}" : "",
      object: objectDraft({
        placement: {
          x: 20,
          y: bottom ? Math.max(0, page.height - 40) : 20,
          width: Math.max(1, Math.min(200, page.width - 40)),
          height: bottom ? 30 : 60,
          rotation: 0,
        },
        font: fontFamily(profile),
        size: 14,
        color: "000000",
        foreground: role !== "watermark",
      }),
    },
  );
}

export function drawingDraft(
  state: PdfQuery,
  tool: PdfDrawingAnnotation["kind"] | "Measure",
  arrow: boolean,
  rect?: { x: number; y: number; width: number; height: number },
) {
  const kind = tool === "Measure" ? "Line" : tool;
  const page = currentPage(state);
  const x = rect?.x ?? Math.min(20, page.width / 10);
  const y = rect?.y ?? Math.min(20, page.height / 10);
  const width = rect?.width ?? Math.min(120, page.width - x * 2);
  const height = rect?.height ?? Math.min(60, page.height - y * 2);
  const object = objectDraft({
    placement: { x, y, width, height, rotation: 0 },
    font: "",
    size: 14,
    color: "000000",
    foreground: true,
  });
  object.points =
    kind === "Line" || kind === "Ink"
      ? `${x + 2},${y + 2},${x + width - 2},${y + height - 2}`
      : "";
  if (arrow) object.endCap = "OpenArrow";
  if (tool === "Measure") {
    object.startCap = "ClosedArrow";
    object.endCap = "ClosedArrow";
    object.scale = String(25.4 / 72);
    object.unit = "mm";
  }
  return draftState(
    { kind: "newDrawing", drawingKind: kind, arrow, page: page.id, id: "" },
    { object },
  );
}

export function inkDraft(state: PdfQuery, signature: boolean) {
  const { target, values } = drawingDraft(state, "Ink", false);
  return draftState(
    { ...target, kind: "newInk" },
    {
      ...values,
      object: { ...values.object, points: "" },
      ink: { strokes: "", signature },
    },
  );
}

function newField(
  kind: PdfFieldDesign["kind"],
  name: string,
  textUnits: number,
): PdfFieldDraft {
  return {
    kind,
    name,
    tooltip: "",
    options: ["radio", "choice", "list"].includes(kind)
      ? "one\tFirst option\ntwo\tSecond option"
      : "",
    defaultText: "",
    defaultChecked: false,
    readOnly: false,
    required: false,
    multiline: false,
    multiSelect: false,
    maxLength: String(textUnits),
    border: "1",
    background: "FFFFFF",
  };
}

export function fieldDraft(
  state: PdfQuery,
  profile: Readonly<Record<string, string>>,
  kind: PdfFieldDesign["kind"],
  textUnits: number,
) {
  const page = currentPage(state);
  const x = Math.min(20, page.width / 10);
  const y = Math.min(20, page.height / 10);
  let index = 1;
  while (state.fields.some((field) => field.name === `Field${index}`)) index++;
  return draftState(
    { kind: "newField", id: "", page: page.id },
    {
      value: kind === "checkbox" ? false : "",
      field: newField(kind, `Field${index}`, textUnits),
      object: objectDraft({
        placement: {
          x,
          y,
          width: Math.min(200, page.width - x * 2),
          height: Math.min(
            kind === "list" || kind === "radio" ? 100 : 30,
            page.height - y * 2,
          ),
          rotation: 0,
        },
        font: fontFamily(profile),
        size: 12,
        color: "000000",
        foreground: true,
      }),
    },
  );
}

export function pageGeometryDraft(
  state: PdfQuery,
  pageAction: "crop" | "resize" | "scale",
) {
  const page = currentPage(state);
  return draftState(
    { kind: "pageGeometry", pageAction, page: page.id, id: "" },
    {
      object: objectDraft({
        placement: {
          x: 0,
          y: 0,
          width: page.width,
          height: page.height,
          rotation: 0,
        },
        font: "",
        size: 14,
        color: "000000",
        foreground: true,
      }),
    },
  );
}

export function designValue(value: PdfFieldDesign["value"]): string | boolean {
  return Array.isArray(value) ? value.join("\n") : value;
}

export function fieldDesignDraft(
  state: PdfQuery,
  details: {
    field: string;
    spec: PdfFieldDesign;
    widgets: PdfFieldWidgetDesign[];
    readOnlyReason: string;
  },
) {
  const { spec } = details;
  return draftState(
    {
      kind: "fieldDesign",
      id: details.field,
      page: state.page,
      reason: details.readOnlyReason,
    },
    {
      value: designValue(spec.value),
      object: objectDraft({
        ...spec,
        font: spec.font.replace(/[\r\n]/g, ""),
        foreground: true,
      }),
      field: {
        kind: spec.kind,
        name: spec.name.replace(/[\r\n]/g, ""),
        tooltip: spec.tooltip.replace(/\r\n?/g, "\n"),
        options: spec.options
          .map(({ value, label }) => `${value}\t${label}`)
          .join("\n")
          .replace(/\r\n?/g, "\n"),
        defaultText: String(designValue(spec.defaultValue)).replace(
          /\r\n?/g,
          "\n",
        ),
        defaultChecked: spec.defaultValue === true,
        readOnly: spec.readOnly,
        required: spec.required,
        multiline: spec.multiline,
        multiSelect: spec.multiSelect,
        maxLength: String(spec.maxLength),
        border: String(spec.border),
        background: spec.background,
      },
      widgets: details.widgets.map(
        ({
          id,
          page,
          placement,
          border,
          borderColor,
          background,
          exportValue,
        }) => ({
          id,
          page,
          x: String(placement.x),
          y: String(placement.y),
          width: String(placement.width),
          height: String(placement.height),
          border: String(border),
          borderColor,
          background,
          exportValue,
        }),
      ),
    },
    spec,
  );
}

export function annotationStyleDraft(
  kind: "annotationStyle" | "annotationReply",
  details: PdfAnnotationDetails,
) {
  const { style, annotation, page, appearance } = details;
  return draftState(
    {
      kind,
      id: annotation,
      page,
      ...(details.kind === "FreeText" || details.kind === "Line"
        ? { drawingKind: details.kind }
        : {}),
    },
    {
      value: kind === "annotationReply" ? "" : style.text,
      object: {
        ...objectDraft({
          placement: style.placement,
          font: "",
          size: appearance?.textSize ?? 14,
          color: style.color,
          foreground: true,
        }),
        opacity: String(style.opacity),
        border: String(style.border),
        author: kind === "annotationReply" ? "" : style.author,
        fill: appearance?.fill ?? "",
        startCap: appearance?.startCap ?? "None",
        endCap: appearance?.endCap ?? "None",
        scale: String(appearance?.measure?.unitsPerPoint ?? 1),
        unit: appearance?.measure?.unit ?? "",
      },
    },
  );
}

export function noteDraft(state: PdfQuery, x: number, y: number) {
  return draftState(
    { kind: "note", id: "", page: state.page },
    { x: String(x), y: String(y) },
  );
}

export function fieldNameDraft(
  state: PdfQuery,
  draft: Draft | undefined,
  kind: "fieldName" | "fieldCopy",
) {
  if (draft?.kind !== "field") throw new Error("Choose a field to rename");
  const field = state.fields.find((item) => item.id === draft.id);
  if (!field) throw new Error("Unknown PDF field");
  return draftState(
    { kind, id: field.id, page: state.page },
    {
      value: field.name + (kind === "fieldCopy" ? "_copy" : ""),
    },
  );
}

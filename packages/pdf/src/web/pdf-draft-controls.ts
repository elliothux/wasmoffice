import type { PdfQuery } from "../core/pdf.js";
import type {
  PdfDraftState,
  PdfDraftPatch,
  PdfObjectDraft,
  PdfFieldDraft,
  PdfWidgetDraft,
} from "./pdf-draft-session.js";

interface Option {
  value: string;
  label: string;
}
interface ControlBase {
  key: string;
  label: string;
  caption?: string;
  disabled?: boolean;
}
export type PdfDraftControl = ControlBase &
  (
    | {
        kind: "text" | "number" | "textarea";
        value: string;
        min?: string | undefined;
        max?: string;
        step?: string | undefined;
        rows?: number;
        maxLength?: number | undefined;
        change(value: string): PdfDraftPatch;
      }
    | {
        kind: "checkbox";
        value: boolean;
        change(value: boolean): PdfDraftPatch;
      }
    | {
        kind: "select";
        value: string | readonly string[];
        options: readonly Option[];
        multiple?: boolean;
        size?: number;
        change(value: string, selected: string[]): PdfDraftPatch;
      }
  );
export interface PdfDraftGroup {
  key: string;
  legend?: string;
  controls: PdfDraftControl[];
}
type Labels = readonly [english: string, chinese: string];
const objectLabels: Record<keyof PdfObjectDraft, Labels> = {
  x: ["Object horizontal position", "对象横向位置"],
  y: ["Object vertical position", "对象纵向位置"],
  width: ["Object width", "对象宽度"],
  height: ["Object height", "对象高度"],
  rotation: ["Object rotation", "旋转角度"],
  font: ["Font", "字体"],
  size: ["Font size", "字号"],
  color: ["Text color", "文字颜色"],
  foreground: ["In front of page content", "置于页面内容前方"],
  opacity: ["Annotation opacity", "批注透明度"],
  border: ["Annotation border width", "批注边框宽度"],
  author: ["Annotation author", "批注作者"],
  points: ["Stroke points (x,y pairs)", "笔迹坐标（x,y 成对）"],
  fill: ["Fill color (hex)", "填充色（十六进制）"],
  startCap: ["Start cap", "起点端帽"],
  endCap: ["End cap", "终点端帽"],
  scale: ["Measurement units per point", "每点对应的测量单位数"],
  unit: ["Measurement unit", "测量单位"],
};
const fieldLabels: Record<Exclude<keyof PdfFieldDraft, "kind">, Labels> = {
  name: ["Field name", "字段名称"],
  tooltip: ["Field tooltip", "字段提示"],
  options: [
    "Options: export value and label separated by a tab, one per line",
    "选项（每行一个，导出值与显示名用制表符分隔）",
  ],
  defaultText: [
    "Default value; list values use separate lines",
    "默认值（列表每行一个）",
  ],
  defaultChecked: ["Default checked", "默认选中"],
  readOnly: ["Read-only field", "只读字段"],
  required: ["Required field", "必填字段"],
  multiline: ["Multiline field", "多行字段"],
  multiSelect: ["Multiple selection", "允许多选"],
  maxLength: ["Maximum text length", "最大文字长度"],
  border: ["Field border width", "字段边框宽度"],
  background: ["Field background", "字段背景色"],
};
const widgetLabels: Record<
  Exclude<keyof PdfWidgetDraft, "id" | "page">,
  Labels
> = {
  x: ["Horizontal position", "横向位置"],
  y: ["Vertical position", "纵向位置"],
  width: ["Width", "宽度"],
  height: ["Height", "高度"],
  border: ["Border width", "边框宽度"],
  borderColor: ["Border color", "边框颜色"],
  background: ["Background (empty for transparent)", "背景色（留空透明）"],
  exportValue: ["Radio export value", "单选导出值"],
};
const cropLabels = {
  x: ["Crop left (%)", "裁剪左侧 (%)"],
  y: ["Crop top (%)", "裁剪顶部 (%)"],
  width: ["Retained width (%)", "保留宽度 (%)"],
  height: ["Retained height (%)", "保留高度 (%)"],
} satisfies Record<string, Labels>;

export function pdfInkPadLabel(locale: string, native: boolean): string {
  return locale === "zh-CN"
    ? "墨迹和签名画板（可用笔画文本作为键盘替代）"
    : native
      ? "Draw ink or a visual signature"
      : "Ink and signature pad (stroke text provides a keyboard alternative)";
}

export function pdfDraftControls(
  draft: PdfDraftState,
  query: PdfQuery,
  textUnits: number,
  locale: string,
  native = false,
): PdfDraftGroup[] {
  const zh = locale === "zh-CN";
  const text = ([english, chinese]: Labels) => (zh ? chinese : english);
  const { target, values } = draft;
  const { kind } = target;
  const controls: PdfDraftControl[] = [];
  const groups: PdfDraftGroup[] = [{ key: "value", controls }];
  const currentField =
    kind === "field"
      ? query.fields.find(({ id }) => id === target.id)
      : undefined;
  if (currentField && ["radio", "choice", "list"].includes(currentField.kind)) {
    const list = currentField.kind === "list";
    controls.push({
      key: "choice",
      label: text(["PDF choice value", "PDF 选项值"]),
      kind: "select",
      value: currentField.multiSelect
        ? typeof values.value === "object"
          ? values.value
          : []
        : typeof values.value === "object"
          ? (values.value[0] ?? "")
          : String(values.value),
      options: list
        ? currentField.options
        : [{ label: "", value: "" }, ...currentField.options],
      multiple: currentField.multiSelect,
      size: list ? 4 : 1,
      change: (value, selected) => ({ value: list ? selected : value }),
    });
  } else if (typeof values.value === "boolean") {
    controls.push({
      key: "checked",
      label: text([native ? "PDF checkbox value" : "Checked", "已勾选"]),
      kind: "checkbox",
      value: values.value,
      change: (value) => ({ value }),
    });
  } else if (!["objectGeometry", "pageGeometry", "imageCrop"].includes(kind)) {
    controls.push({
      key: "text",
      label: text([native ? "PDF property text" : "Text", "文字"]),
      kind: "textarea",
      value:
        typeof values.value === "string"
          ? values.value
          : values.value.join("\n"),
      rows: currentField?.multiline ? 4 : 2,
      maxLength: currentField?.maxLength ?? textUnits,
      change: (value) => ({ value }),
    });
  }
  if (kind === "note" || kind === "fieldCopy")
    for (const key of ["x", "y"] as const) {
      const horizontal = key === "x";
      const label =
        kind === "fieldCopy"
          ? text(
              horizontal
                ? ["Field horizontal offset", "字段横向偏移"]
                : ["Field vertical offset", "字段纵向偏移"],
            )
          : text(
              horizontal
                ? [
                    native ? "Note horizontal position" : "Horizontal position",
                    "水平位置",
                  ]
                : [
                    native ? "Note vertical position" : "Vertical position",
                    "垂直位置",
                  ],
            );
      controls.push({
        key,
        label,
        kind: "number",
        min: kind === "fieldCopy" ? "-14400" : "0",
        value: values[key],
        change: (value) => ({ [key]: value }),
      });
    }

  const drawing = ["newDrawing", "newInk", "annotationStyle"].includes(kind);
  const objectKeys: (keyof PdfObjectDraft)[] =
    kind === "pageGeometry"
      ? [
          ...(target.pageAction === "crop" ? (["x", "y"] as const) : []),
          "width",
          "height",
        ]
      : kind === "annotationReply"
        ? ["author"]
        : kind === "fieldDesign"
          ? ["font", "size", "color"]
          : kind === "newField"
            ? ["x", "y", "width", "height", "font", "size", "color"]
            : drawing
              ? [
                  "x",
                  "y",
                  "width",
                  "height",
                  "color",
                  "opacity",
                  "border",
                  "author",
                  ...(kind === "newDrawing" ? (["points"] as const) : []),
                  ...(target.drawingKind === "FreeText"
                    ? (["size", "fill"] as const)
                    : []),
                  ...(target.drawingKind === "Line"
                    ? (["startCap", "endCap", "scale", "unit"] as const)
                    : []),
                ]
              : kind === "objectGeometry"
                ? ["x", "y", "width", "height", "rotation"]
                : kind === "textObject" || kind === "newText"
                  ? [
                      "x",
                      "y",
                      "width",
                      "height",
                      "rotation",
                      "font",
                      "size",
                      "color",
                      "foreground",
                    ]
                  : [];
  groups.push({
    key: "object",
    controls: objectKeys.map((key): PdfDraftControl => {
      const base = { key: `object-${key}`, label: text(objectLabels[key]) };
      if (key === "foreground")
        return {
          ...base,
          kind: "checkbox",
          value: values.object[key],
          disabled: target.id.includes("/source/"),
          change: (value) => ({ object: { foreground: value } }),
        };
      if (key === "startCap" || key === "endCap")
        return {
          ...base,
          kind: "select",
          value: values.object[key],
          options: [
            { value: "None", label: text(["None", "无"]) },
            { value: "OpenArrow", label: text(["Open arrow", "开口箭头"]) },
            { value: "ClosedArrow", label: text(["Closed arrow", "闭口箭头"]) },
          ],
          change: (value) => ({ object: { [key]: value } }),
        };
      return {
        ...base,
        kind: ["font", "color", "author", "points", "fill", "unit"].includes(
          key,
        )
          ? "text"
          : "number",
        value: values.object[key],
        change: (value: string) => ({ object: { [key]: value } }),
      };
    }),
  });
  const field = values.field;
  if (field) {
    const keys = [
      "name",
      "tooltip",
      ...(["radio", "choice", "list"].includes(field.kind)
        ? (["options"] as const)
        : []),
      field.kind === "checkbox" ? "defaultChecked" : "defaultText",
      "readOnly",
      "required",
      ...(field.kind === "text" ? (["multiline", "maxLength"] as const) : []),
      ...(field.kind === "list" ? (["multiSelect"] as const) : []),
      ...(kind === "fieldDesign" ? [] : (["border", "background"] as const)),
    ] as const;
    groups.push({
      key: "field",
      controls: keys.map((key): PdfDraftControl => {
        const base = { key: `field-${key}`, label: text(fieldLabels[key]) };
        const value = field[key];
        return typeof value === "boolean"
          ? {
              ...base,
              kind: "checkbox",
              value,
              change: (value: boolean) => ({ field: { [key]: value } }),
            }
          : {
              ...base,
              kind:
                key === "maxLength" || key === "border"
                  ? "number"
                  : ["tooltip", "options", "defaultText"].includes(key)
                    ? "textarea"
                    : "text",
              maxLength:
                key === "name" || key === "tooltip"
                  ? textUnits
                  : key === "options" || key === "defaultText"
                    ? 1056768
                    : undefined,
              value,
              change: (value: string) => ({ field: { [key]: value } }),
            };
      }),
    });
  }
  for (const [index, row] of (values.widgets ?? []).entries()) {
    const prefix = `${zh ? "控件" : "Widget"} ${index + 1}`;
    const page = text(["Page", "所在页"]);
    const options = query.pages.map(({ id }, i) => ({
      value: id,
      label: zh ? `第 ${i + 1} 页` : `Page ${i + 1}`,
    }));
    if (!options.some((option) => option.value === row.page))
      options.push({
        value: row.page,
        label: text(["Original page", "原所在页"]),
      });
    const keys = [
      "x",
      "y",
      "width",
      "height",
      "border",
      "borderColor",
      "background",
      ...(field?.kind === "radio" ? (["exportValue"] as const) : []),
    ] as const;
    groups.push({
      key: `widget-${row.id}`,
      legend: prefix,
      controls: [
        {
          key: `widget-${row.id}-page`,
          label: `${prefix} ${page}`,
          caption: page,
          kind: "select",
          value: row.page,
          options,
          change: (value) => ({
            widget: { id: row.id, values: { page: value } },
          }),
        },
        ...keys.map((key): PdfDraftControl => {
          const caption = text(widgetLabels[key]);
          const numeric = ["x", "y", "width", "height", "border"].includes(key);
          return {
            key: `widget-${row.id}-${key}`,
            label: `${prefix} ${caption}`,
            caption,
            kind: numeric ? "number" : "text",
            value: row[key],
            step: numeric ? "0.01" : undefined,
            min: numeric
              ? key === "width" || key === "height"
                ? "0.01"
                : "0"
              : undefined,
            change: (value: string) => ({
              widget: { id: row.id, values: { [key]: value } },
            }),
          };
        }),
      ],
    });
  }
  const crop = values.crop;
  if (crop)
    groups.push({
      key: "crop",
      legend: text([
        "Appearance crop: retains original data; not redaction",
        "外观裁剪：保留原图数据，不用于脱敏",
      ]),
      controls: (["x", "y", "width", "height"] as const).map((key) => ({
        key: `crop-${key}`,
        label: text(cropLabels[key]),
        kind: "number",
        value: crop[key],
        min: "0",
        max: "100",
        step: "0.1",
        change: (value) => ({ crop: { [key]: value } }),
      })),
    });
  const ink = values.ink;
  if (ink)
    groups.push({
      key: "ink",
      controls: [
        {
          key: "ink-strokes",
          kind: "textarea",
          value: ink.strokes,
          rows: 4,
          maxLength: 262144,
          label: text([
            "Ink strokes: one x,y path per line",
            "墨迹笔画（每行一条 x,y 坐标路径）",
          ]),
          change: (value) => ({ ink: { strokes: value } }),
        },
        {
          key: "ink-signature",
          kind: "checkbox",
          value: ink.signature,
          label: text(["Visual signature appearance", "签名外观"]),
          change: (value) => ({ ink: { signature: value } }),
        },
      ],
    });
  return groups.filter(({ controls }) => controls.length);
}

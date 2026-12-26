import { checkImageTileEdit } from "./pptx-image-tile.js";
import {
  isPictureCropPreset,
  validPictureRecolor,
} from "./pptx-picture-appearance.js";
import { checkImageRectangle } from "./pptx-image-rectangle.js";
import { checkPptxConnectorEdit } from "./pptx-connectors.js";
import { checkGraphicEffect } from "./pptx-effect.js";
import { record } from "@wasmoffice/wasm/abi/validation";
import {
  pptxDiagramItemCount,
  pptxDiagramLabelUnits,
  pptxDiagramTextUnits,
  pptxObjectSelectionCount,
  pptxTableCellCount,
  pptxTableColumnCount,
  pptxTableRowCount,
} from "@wasmoffice/wasm/engine-source";
import {
  pptxInsertKinds,
  pptxShapeMergeOperations,
  checkPptxShapeEdit,
  objectText,
} from "./pptx-object-edit.js";
import { checkPptxChartEdit } from "./pptx-chart.js";
import { checkPptxMathEdit } from "./pptx-math.js";
import {
  checkPptxMediaInput,
  checkPptxExternalMedia,
  checkMediaPlayback,
} from "./pptx-media.js";
import { pptxPlaceholder, pptxPlaceholderTypes } from "./pptx-placeholder.js";
import type { PptxGuide, PptxSpacing, PptxSizeMatch } from "./pptx-view.js";
import {
  checkPptxTableStyle,
  type PptxTableStyleQuery,
} from "./pptx-table-style.js";
export type { PptxTableStyle } from "./pptx-table-style.js";
export interface PptxSelection {
  slide: string;
  object: string;
  objects: string[];
  mode: "object" | "text";
  anchor: number;
  focus: number;
}
export interface PptxPoint {
  x: number;
  y: number;
}
export interface PptxGeometry {
  snapSize: PptxSizeMatch[];
  snapSpacing: PptxSpacing[];
  snapLines: PptxGuide[];
  grid: { points: PptxPoint[]; cross: boolean } | null;
  layoutId: number;
  revision: number;
  outline: PptxPoint[];
  outlines: PptxPoint[][];
  handles: PptxPoint[];
  rotationHandle: boolean;
  adjustmentHandles: (PptxPoint & { name: string })[];
  rects: PptxPoint[][];
  caret: (PptxPoint & { endX: number; endY: number; height: number }) | null;
}
export interface PptxHit {
  tableDivider?: "row" | "column";
  object: string;
  offset: number;
  readOnlyReason: string;
  textReadOnlyReason: string;
}
export interface PptxTable {
  rtl: boolean;
  style: PptxTableStyleQuery;
  object: string;
  rows: number;
  columns: number;
  row: number;
  column: number;
  firstRow: number;
  lastRow: number;
  firstColumn: number;
  lastColumn: number;
  rowHeight: number | null;
  columnWidth: number | null;
  reason: string;
  splitReason: string;
  sizeReason: string;
  operations: Record<(typeof tableOperations)[number], string>;
  format: {
    fill: string | null;
    borderColor: string | null;
    borderWidth: number | null;
    borderDash: PptxDash | "custom" | "mixed" | null;
    borderOpacity: number | null;
    fillOpacity: number | null;
    left: number | null;
    top: number | null;
    right: number | null;
    bottom: number | null;
    anchor: "t" | "ctr" | "b" | null;
    direction: "horz" | "vert" | "vert270" | null;
    reason: string;
    borderReason: string;
  };
}
const tableOperations = [
  "insertRowBefore",
  "insertRowAfter",
  "deleteRow",
  "insertColumnBefore",
  "insertColumnAfter",
  "deleteColumn",
  "merge",
  "unmerge",
] as const;

import { checkPptxShapeGradient } from "./pptx-background.js";
import {
  checkPptxTextFormat,
  checkPptxParagraphFormat,
} from "./pptx-format.js";
export const pptxDashes = [
  "solid",
  "dash",
  "dashDot",
  "dot",
  "lgDash",
  "lgDashDot",
  "lgDashDotDot",
  "sysDash",
  "sysDashDot",
  "sysDashDotDot",
  "sysDot",
] as const;
export type PptxDash = (typeof pptxDashes)[number];
export const pptxCaps = ["flat", "rnd", "sq"] as const;
export const pptxJoins = ["round", "bevel", "miter"] as const;
export type PptxCap = (typeof pptxCaps)[number];
export type PptxJoin = (typeof pptxJoins)[number];
export interface PptxLineEnd {
  kind: "none" | "triangle" | "stealth" | "diamond" | "oval" | "arrow";
  width: "sm" | "med" | "lg";
  length: "sm" | "med" | "lg";
}
export function checkPptxLineEnd(value: unknown): void {
  const end = record(value);
  if (
    typeof end.kind !== "string" ||
    !["none", "triangle", "stealth", "diamond", "oval", "arrow"].includes(
      end.kind,
    ) ||
    typeof end.width !== "string" ||
    !["sm", "med", "lg"].includes(end.width) ||
    typeof end.length !== "string" ||
    !["sm", "med", "lg"].includes(end.length) ||
    Object.keys(end).some((key) => !["kind", "width", "length"].includes(key))
  )
    throw new Error("Invalid PPTX line end");
}
export type PptxHyperlink =
  | { kind: "external" | "slide"; target: string }
  | {
      kind: "action";
      target:
        | "firstslide"
        | "lastslide"
        | "nextslide"
        | "previousslide"
        | "lastslideviewed"
        | "endshow";
    };

export function pptxHyperlink(value: unknown): PptxHyperlink | null {
  if (value === null) return null;
  const link = record(value);
  if (
    (link.kind !== "external" &&
      link.kind !== "slide" &&
      link.kind !== "action") ||
    typeof link.target !== "string" ||
    !link.target.isWellFormed() ||
    !link.target ||
    link.target.length > (link.kind === "slide" ? 1024 : 2048) ||
    Object.keys(link).some((key) => key !== "kind" && key !== "target") ||
    (link.kind === "action" &&
      ![
        "firstslide",
        "lastslide",
        "nextslide",
        "previousslide",
        "lastslideviewed",
        "endshow",
      ].includes(link.target)) ||
    (link.kind === "external" &&
      (!/^(https?:\/\/|mailto:).+/i.test(link.target) ||
        /\s/u.test(link.target) ||
        Array.from(link.target).some(
          (c) => c.charCodeAt(0) <= 32 || c.charCodeAt(0) === 127 || c === "\\",
        )))
  )
    throw new Error("Invalid PPTX hyperlink");
  return value as PptxHyperlink;
}
export type { PptxObjectEdit } from "./pptx-object-edit.js";

export function number(value: unknown, low = 0, high = 0x7fffffff): number {
  if (
    typeof value !== "number" ||
    !Number.isFinite(value) ||
    value < low ||
    value > high
  )
    throw new Error("Invalid PPTX number");
  return value;
}
export function checkPptxObjectEdit(value: unknown): void {
  const change = record(value);
  if (change.action === "graphicEffect") {
    checkGraphicEffect(change);
    return;
  }
  if (change.action === "visibility") {
    if (
      Object.keys(change).length !== 4 ||
      Object.keys(change).some(
        (key) => !["action", "slide", "object", "hidden"].includes(key),
      ) ||
      typeof change.slide !== "string" ||
      !change.slide ||
      change.slide.length > 1024 ||
      !change.slide.isWellFormed() ||
      typeof change.object !== "string" ||
      !change.object ||
      change.object.length > 1024 ||
      !change.object.isWellFormed() ||
      typeof change.hidden !== "boolean"
    )
      throw new Error("Invalid PPTX object visibility");
    return;
  }
  if (checkPptxChartEdit(value) || checkPptxMathEdit(value)) return;
  if (change.action === "insertWordArt") {
    const text = objectText(change.text);
    if (
      Object.keys(change).length !== 3 ||
      Object.keys(change).some(
        (key) => !["action", "preset", "text"].includes(key),
      ) ||
      !["blue", "gold", "red", "purple", "green-italic"].some(
        (preset) => preset === change.preset,
      ) ||
      !text.trim()
    )
      throw new Error("Invalid solid WordArt preset or text");
    return;
  }
  if (change.action === "mediaPlayback") {
    if (Object.keys(change).length !== 2)
      throw new Error("Invalid media playback change");
    checkMediaPlayback(change.value);
    return;
  }
  if (change.action === "insertMedia" || change.action === "fillMedia") {
    checkPptxMediaInput(value);
    return;
  }
  if (
    change.action === "insertExternalMedia" ||
    change.action === "fillExternalMedia"
  ) {
    checkPptxExternalMedia(value);
    return;
  }
  if (change.action === "diagramText" || change.action === "diagramStructure") {
    if (
      Object.keys(change).length !==
        (change.action === "diagramText" ? 3 : 4) ||
      (change.action === "diagramStructure" &&
        (typeof change.operation !== "string" ||
          ![
            "addSibling",
            "addChild",
            "delete",
            "moveEarlier",
            "moveLater",
            "promote",
            "demote",
          ].includes(change.operation))) ||
      typeof change.node !== "string" ||
      change.node.length < 1 ||
      change.node.length > 128 ||
      typeof change.text !== "string" ||
      change.text.length > pptxDiagramLabelUnits ||
      /[\r\n]/.test(change.text)
    )
      throw new Error("Invalid SmartArt node or label");
    return;
  }
  if (change.action === "insertDiagram") {
    number(change.x, -14400, 14400);
    number(change.y, -14400, 14400);
    number(change.width, 0.1, 14400);
    number(change.height, 0.1, 14400);
    if (
      !["process", "hierarchy", "cycle"].some(
        (template) => template === change.template,
      ) ||
      !Array.isArray(change.items) ||
      change.items.length < (change.template === "cycle" ? 3 : 2) ||
      change.items.length > pptxDiagramItemCount ||
      Object.keys(change).some(
        (key) =>
          ![
            "action",
            "template",
            "items",
            "x",
            "y",
            "width",
            "height",
          ].includes(key),
      )
    )
      throw new Error("Invalid diagram template or labels");
    const items: unknown[] = change.items;
    let units = 0;
    for (const item of items) {
      if (typeof item !== "string" || item.length > pptxDiagramLabelUnits)
        throw new Error("Invalid diagram label");
      units += item.length;
    }
    if (units > pptxDiagramTextUnits)
      throw new Error("Diagram labels exceed budget");
    return;
  }
  if (
    change.action === "insertConnector" ||
    change.action === "connectorEndpoints"
  ) {
    checkPptxConnectorEdit(change);
    return;
  }
  if (change.action === "placeholder") {
    if (Object.keys(change).length !== 2)
      throw new Error("Invalid placeholder edit");
    pptxPlaceholder(change.value);
    return;
  }
  if (change.action === "tableStyle") {
    checkPptxTableStyle(change.style);
    if (
      ("preserveDirectFormatting" in change &&
        typeof change.preserveDirectFormatting !== "boolean") ||
      Object.keys(change).some(
        (key) =>
          key !== "action" &&
          key !== "style" &&
          key !== "preserveDirectFormatting",
      )
    )
      throw new Error("Invalid PPTX table style command");
    return;
  }
  if (change.action === "tableDirection") {
    if (
      typeof change.rtl !== "boolean" ||
      Object.keys(change).some((key) => key !== "action" && key !== "rtl")
    )
      throw new Error("Invalid PPTX table direction");
    return;
  }
  if (
    change.action === "tableRowHeight" ||
    change.action === "tableColumnWidth"
  ) {
    number(change.value, 0.1, 14400);
    if (Object.keys(change).some((key) => key !== "action" && key !== "value"))
      throw new Error("Invalid PPTX table dimension");
    return;
  }
  if (change.action === "splitTableCell" || change.action === "fillTable") {
    const rows = number(change.rows, 1, pptxTableRowCount),
      columns = number(change.columns, 1, pptxTableColumnCount);
    if (
      !Number.isInteger(rows) ||
      !Number.isInteger(columns) ||
      rows * columns > pptxTableCellCount ||
      Object.keys(change).some(
        (key) => !["action", "rows", "columns"].includes(key),
      )
    )
      throw new Error("Invalid PPTX table cell dimensions");
    return;
  }
  if (change.action === "tableStructure") {
    if (
      !tableOperations.some((value) => value === change.operation) ||
      Object.keys(change).some((key) => key !== "action" && key !== "operation")
    )
      throw new Error("Invalid PPTX table structure edit");
    return;
  }
  if (change.action === "insertTable") {
    const rows = number(change.rows, 1, pptxTableRowCount),
      columns = number(change.columns, 1, pptxTableColumnCount);
    number(change.x, -14400, 14400);
    number(change.y, -14400, 14400);
    const width = number(change.width, 0.1, 14400);
    number(change.height, 0.1, 14400);
    if (
      !Number.isInteger(rows) ||
      !Number.isInteger(columns) ||
      rows * columns > pptxTableCellCount ||
      Math.floor(Math.round(width * 12700) / columns) <= 182880 ||
      Object.keys(change).some(
        (key) =>
          !["action", "rows", "columns", "x", "y", "width", "height"].includes(
            key,
          ),
      )
    )
      throw new Error("Invalid PPTX table dimensions");
    return;
  }
  if (change.action === "imageTile" || change.action === "imageRotateWithShape")
    return checkImageTileEdit(change);
  if (change.action === "imageInsets") {
    checkImageRectangle("insets", change.insets);
    if (
      Object.keys(change).length !== 2 ||
      Object.keys(change).some((key) => !["action", "insets"].includes(key))
    )
      throw new Error("Invalid image destination edit");
    return;
  }
  if (change.action === "lineEnd") {
    if (
      typeof change.side !== "string" ||
      !["head", "tail"].includes(change.side) ||
      Object.keys(change).some(
        (key) => !["action", "side", "end"].includes(key),
      )
    )
      throw new Error("Invalid PPTX line end edit");
    if (change.end !== null) checkPptxLineEnd(change.end);
    return;
  }
  if (change.action === "hyperlink") {
    if (Object.keys(change).some((key) => key !== "action" && key !== "link"))
      throw new Error("Invalid PPTX hyperlink edit");
    pptxHyperlink(change.link);
    return;
  }
  if (
    [
      "shapeAdjustment",
      "shapeType",
      "textInsets",
      "textAnchor",
      "textWrap",
      "textFit",
      "textColumns",
      "textDirection",
      "textRotation",
      "textUpright",
    ].includes(String(change.action))
  ) {
    checkPptxShapeEdit(change);
    return;
  }
  if (change.action === "strokeCap") {
    if (change.cap !== null && !pptxCaps.some((value) => value === change.cap))
      throw new Error("Invalid PPTX border cap");
    return;
  }
  if (change.action === "strokeJoin") {
    if (
      change.join !== null &&
      !pptxJoins.some((value) => value === change.join)
    )
      throw new Error("Invalid PPTX border join");
    if (change.join === "miter") number(change.miterLimit, 1, 1000);
    return;
  }
  if (change.action === "strokeDash") {
    if (
      change.dash !== null &&
      !pptxDashes.some((value) => value === change.dash)
    )
      throw new Error("Invalid PPTX border dash");
    return;
  }
  if (
    change.action === "imageOpacity" ||
    change.action === "fillOpacity" ||
    change.action === "strokeOpacity"
  ) {
    number(change.opacity, 0, 1);
    return;
  }
  if (change.action === "imageFillMode" || change.action === "imageMode") {
    if (
      (change.mode !== "stretch" && change.mode !== "tile") ||
      Object.keys(change).some((key) => !["action", "mode"].includes(key))
    )
      throw new Error("Invalid image fill mode");
    return;
  }
  if (
    change.action === "insertImage" ||
    change.action === "replaceImage" ||
    change.action === "imageFill"
  ) {
    if (!(change.bytes instanceof Uint8Array) || !change.bytes.length)
      throw new Error("Invalid PPTX image input");
    if (
      change.action === "insertImage" &&
      change.svgBytes !== undefined &&
      (!(change.svgBytes instanceof Uint8Array) || !change.svgBytes.length)
    )
      throw new Error("Invalid PPTX SVG image input");
    if (change.action === "imageFill") {
      if (
        (change.mode !== "stretch" && change.mode !== "tile") ||
        !Array.isArray(change.objects) ||
        !change.objects.length ||
        change.objects.length > pptxObjectSelectionCount ||
        change.objects.some(
          (id) => typeof id !== "string" || !id || id.length > 1024,
        ) ||
        new Set(change.objects).size !== change.objects.length ||
        Object.keys(change).some(
          (key) => !["action", "objects", "bytes", "mode"].includes(key),
        )
      )
        throw new Error("Invalid PPTX image fill targets");
      return;
    }
    if (change.action === "replaceImage") {
      if (
        typeof change.object !== "string" ||
        !change.object ||
        change.object.length > 1024
      )
        throw new Error("Invalid PPTX picture target");
      return;
    }
    number(change.x, -14400, 14400);
    number(change.y, -14400, 14400);
    number(change.width, 0.1, 14400);
    number(change.height, 0.1, 14400);
    return;
  }
  if (change.action === "insertCustomShape") {
    number(change.x, -14400, 14400);
    number(change.y, -14400, 14400);
    number(change.width, 0.1, 14400);
    number(change.height, 0.1, 14400);
    number(change.pathWidth, 1, 2147483647);
    number(change.pathHeight, 1, 2147483647);
    if (
      !Array.isArray(change.commands) ||
      !change.commands.length ||
      change.commands.length > 2048
    )
      throw new Error("Invalid PPTX custom shape commands");
    for (const raw of change.commands) {
      const cmd = record(raw);
      if (cmd.op === "moveTo" || cmd.op === "lineTo") {
        number(cmd.x, -2147483647, 2147483647);
        number(cmd.y, -2147483647, 2147483647);
      } else if (cmd.op === "quadTo") {
        number(cmd.cx, -2147483647, 2147483647);
        number(cmd.cy, -2147483647, 2147483647);
        number(cmd.x, -2147483647, 2147483647);
        number(cmd.y, -2147483647, 2147483647);
      } else if (cmd.op === "cubicTo") {
        number(cmd.c1x, -2147483647, 2147483647);
        number(cmd.c1y, -2147483647, 2147483647);
        number(cmd.c2x, -2147483647, 2147483647);
        number(cmd.c2y, -2147483647, 2147483647);
        number(cmd.x, -2147483647, 2147483647);
        number(cmd.y, -2147483647, 2147483647);
      } else if (cmd.op !== "close") {
        throw new Error("Invalid PPTX custom shape command");
      }
    }
    objectText(change.text);
    return;
  }
  if (change.action === "imageCrop") {
    if (
      change.resizeFrame !== undefined &&
      typeof change.resizeFrame !== "boolean"
    )
      throw new Error("Invalid PPTX crop preview");
    checkImageRectangle("crop", [
      change.left,
      change.top,
      change.right,
      change.bottom,
    ]);
    return;
  }
  if (
    change.action === "clearTextFormat" ||
    change.action === "clearParagraphFormat"
  )
    return;
  if (change.action === "textParagraph") {
    checkPptxParagraphFormat(change.format);
    return;
  }
  if (change.action === "textFormat") {
    checkPptxTextFormat(change.format);
    return;
  }
  if (
    change.action === "textAlign" &&
    typeof change.alignment === "string" &&
    ["left", "center", "right", "justify"].includes(change.alignment)
  )
    return;
  if (
    change.action === "gradientFill" ||
    change.action === "radialGradientFill"
  ) {
    checkPptxShapeGradient(change);
    return;
  }
  if (change.action === "fill" || change.action === "stroke") {
    if (
      change.color !== null &&
      (typeof change.color !== "string" || !/^[0-9a-f]{6}$/i.test(change.color))
    )
      throw new Error("Invalid shape color");
    if (change.action === "stroke") number(change.width, 0.1, 1000);
    return;
  }
  if (
    change.action === "delete" ||
    change.action === "group" ||
    change.action === "ungroup"
  )
    return;
  if (
    change.action === "mergeShapes" &&
    Object.keys(change).length === 2 &&
    pptxShapeMergeOperations.some((operation) => operation === change.operation)
  )
    return;
  if (
    change.action === "imageCropShape" &&
    Object.keys(change).length === 2 &&
    isPictureCropPreset(change.preset)
  )
    return;
  if (
    change.action === "imageRecolor" &&
    Object.keys(change).length === 2 &&
    validPictureRecolor(change.effects)
  )
    return;
  if (
    change.action === "align" &&
    ["left", "center", "right", "top", "middle", "bottom"].includes(
      String(change.alignment),
    ) &&
    ["slide", "selection", "active"].includes(String(change.relativeTo))
  )
    return;
  if (
    change.action === "distribute" &&
    ["horizontal", "vertical"].includes(String(change.axis)) &&
    ["slide", "selection"].includes(String(change.relativeTo))
  )
    return;
  if (change.action === "rotate") {
    number(change.angle, -360, 360);
    return;
  }
  if (
    change.action === "flip" &&
    ["horizontal", "vertical"].includes(String(change.axis))
  )
    return;
  if (
    change.action === "layer" &&
    ["front", "back", "forward", "backward"].includes(String(change.order))
  )
    return;
  if (change.action === "duplicate") {
    number(change.dx, -14400, 14400);
    number(change.dy, -14400, 14400);
    return;
  }
  if (
    change.action === "insertPlaceholder"
      ? typeof change.type !== "string" ||
        !pptxPlaceholderTypes.some((type) => type === change.type) ||
        Object.keys(change).some(
          (key) =>
            !["action", "type", "x", "y", "width", "height", "text"].includes(
              key,
            ),
        )
      : change.action !== "insert" ||
        !pptxInsertKinds.some((kind) => kind === change.kind)
  )
    throw new Error("Invalid PPTX object edit");
  number(change.x, -14400, 14400);
  number(change.y, -14400, 14400);
  const width = number(change.width, 0, 14400),
    height = number(change.height, 0, 14400);
  if (!(
    (width >= 0.1 && height >= 0.1) ||
    (change.kind === "line" && width + height >= 0.1)
  ))
    throw new Error("Invalid PPTX object size");
  const text = objectText(change.text);
  if (change.kind === "line" && text !== "")
    throw new Error("Invalid PPTX object text");
}

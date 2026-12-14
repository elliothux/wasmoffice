import { record } from "@wasmoffice/wasm/abi/validation";
import { pptxParagraphTabCount } from "@wasmoffice/wasm/engine-source";
import { checkTextAppearance, type PptxTextAppearance } from "./pptx-effect.js";

export interface PptxTextFormat {
  font?: string;
  size?: number;
  spacing?: number;
  bold?: boolean;
  italic?: boolean;
  color?: string;
  underline?: boolean;
  strike?: boolean;
  highlight?: string;
  script?: "baseline" | "superscript" | "subscript";
  appearance?: PptxTextAppearance;
}
export interface PptxFormatting {
  font: string | null;
  size: number | null;
  spacing: number | null;
  bold: boolean | null;
  italic: boolean | null;
  color: string | null;
  underline: boolean | null;
  strike: boolean | null;
  highlight: string | null;
  script: "baseline" | "superscript" | "subscript" | null;
  alignment: "left" | "center" | "right" | "justify" | null;
  reason: string;
  pictures: string[];
}

export interface PptxTextSpacing {
  unit: "point" | "percent";
  value: number;
}
const numberingFormats = [
  "arabicPeriod",
  "arabicParenBoth",
  "arabicParenR",
  "arabicPlain",
  "arabicDbPeriod",
  "arabicDbPlain",
  "circleNumDbPlain",
  "alphaLcPeriod",
  "alphaLcParenBoth",
  "alphaLcParenR",
  "alphaUcPeriod",
  "alphaUcParenBoth",
  "alphaUcParenR",
  "romanLcPeriod",
  "romanLcParenBoth",
  "romanLcParenR",
  "romanUcPeriod",
  "romanUcParenBoth",
  "romanUcParenR",
] as const;

export type PptxListFormat =
  | { kind: "none" }
  | { kind: "picture" }
  | { kind: "bullet"; value: string }
  | {
      kind: "number";
      value: (typeof numberingFormats)[number];
      start: number;
    };
export interface PptxParagraphTab {
  position: number;
  align: "left" | "center" | "right" | "decimal";
}
export interface PptxParagraphFormat {
  left?: number;
  right?: number;
  first?: number;
  before?: PptxTextSpacing;
  after?: PptxTextSpacing;
  line?: PptxTextSpacing;
  list?: Exclude<PptxListFormat, { kind: "picture" }>;
  level?: number;
  rtl?: boolean;
  listFont?: string | null;
  listSize?: PptxTextSpacing | null;
  listColor?: string | null;
  tabs?: PptxParagraphTab[] | null;
  defaultTab?: number | null;
}
export interface PptxParagraphFormatting {
  left: number | null;
  right: number | null;
  first: number | null;
  before: PptxTextSpacing | null;
  after: PptxTextSpacing | null;
  line: PptxTextSpacing | null;
  list: PptxListFormat | null;
  level: number | null;
  rtl: boolean | null;
  listFont: string | null;
  listSize: PptxTextSpacing | null;
  listColor: string | null;
  tabs: PptxParagraphTab[] | null;
  defaultTab: number | null;
  reason: string;
}

function paragraphProperty(key: string, value: unknown): boolean {
  if (key === "defaultTab")
    return (
      value === null ||
      (typeof value === "number" &&
        Number.isFinite(value) &&
        value >= 0 &&
        value <= 1584)
    );
  if (key === "tabs") {
    if (value === null) return true;
    if (!Array.isArray(value) || value.length > pptxParagraphTabCount)
      return false;
    let previous = -1;
    for (const item of value) {
      const tab = record(item);
      if (
        Object.keys(tab).length !== 2 ||
        typeof tab.position !== "number" ||
        !Number.isFinite(tab.position) ||
        tab.position < 0 ||
        tab.position > 1584 ||
        !Number.isInteger(tab.position * 20) ||
        tab.position <= previous ||
        typeof tab.align !== "string" ||
        !["left", "center", "right", "decimal"].includes(tab.align)
      )
        return false;
      previous = tab.position;
    }
    return true;
  }
  if (key === "listFont" || key === "listColor")
    return (
      value === null || property(key === "listFont" ? "font" : "color", value)
    );
  if (key === "listSize") {
    if (value === null) return true;
    const size = record(value);
    return (
      Object.keys(size).length === 2 &&
      (size.unit === "point" || size.unit === "percent") &&
      typeof size.value === "number" &&
      Number.isFinite(size.value) &&
      size.value >= 1 &&
      size.value <= (size.unit === "point" ? 1024 : 400)
    );
  }
  if (key === "rtl") return typeof value === "boolean";
  if (key === "level")
    return (
      typeof value === "number" &&
      Number.isInteger(value) &&
      value >= 0 &&
      value <= 8
    );
  if (key === "list") {
    const list = record(value),
      keys = Object.keys(list);
    if (list.kind === "none") return keys.length === 1;
    if (list.kind === "bullet")
      return (
        keys.length === 2 &&
        typeof list.value === "string" &&
        list.value.length <= 16 &&
        list.value.isWellFormed() &&
        !Array.from(list.value).some((character) => {
          const code = character.charCodeAt(0);
          return code <= 32 || [127, 8232, 8233, 65534, 65535].includes(code);
        }) &&
        Array.from(
          new Intl.Segmenter("und", { granularity: "grapheme" }).segment(
            list.value,
          ),
        ).length === 1
      );
    return (
      list.kind === "number" &&
      keys.length === 3 &&
      typeof list.value === "string" &&
      numberingFormats.some((value) => value === list.value) &&
      typeof list.start === "number" &&
      Number.isInteger(list.start) &&
      list.start >= 1 &&
      list.start <= 32767
    );
  }
  if (["left", "right", "first"].includes(key))
    return (
      typeof value === "number" &&
      Number.isFinite(value) &&
      value >= (key === "first" ? -4032 : 0) &&
      value <= 4032
    );
  if (!["before", "after", "line"].includes(key)) return false;
  const spacing = record(value);
  const factor = spacing.unit === "point" ? 100 : 1000;
  return (
    Object.keys(spacing).every((key) => key === "unit" || key === "value") &&
    (spacing.unit === "point" || spacing.unit === "percent") &&
    typeof spacing.value === "number" &&
    Number.isFinite(spacing.value) &&
    spacing.value >= (key === "line" ? 1 / factor : 0) &&
    spacing.value <= (spacing.unit === "point" ? 1584 : 1000)
  );
}

export function checkPptxParagraphFormat(value: unknown): void {
  const format = record(value);
  if (
    !Object.keys(format).length ||
    Object.entries(format).some(
      ([key, value]) => !paragraphProperty(key, value),
    )
  )
    throw new Error("Invalid paragraph format");
}

function property(key: string, value: unknown): boolean {
  switch (key) {
    case "spacing":
      return (
        typeof value === "number" &&
        Number.isFinite(value) &&
        Math.abs(value) <= 1584
      );
    case "font":
      return (
        typeof value === "string" &&
        value.trim().length > 0 &&
        value.length <= 200 &&
        !value.startsWith("+") &&
        !value.includes("|") &&
        !Array.from(value).some((character) => {
          const code = character.charCodeAt(0);
          return (code < 32 && code !== 9) || code === 65534 || code === 65535;
        }) &&
        value.isWellFormed()
      );
    case "size":
      return (
        typeof value === "number" &&
        Number.isFinite(value) &&
        value >= 1 &&
        value <= 1024
      );
    case "bold":
    case "italic":
    case "underline":
    case "strike":
      return typeof value === "boolean";
    case "highlight":
      return (
        typeof value === "string" &&
        (value === "" || /^[0-9a-f]{6}$/i.test(value))
      );
    case "script":
      return (
        typeof value === "string" &&
        ["baseline", "superscript", "subscript"].includes(value)
      );
    case "color":
      return typeof value === "string" && /^[0-9a-f]{6}$/i.test(value);
    default:
      return false;
  }
}

export function checkPptxTextFormat(value: unknown): void {
  const format = record(value);
  if (
    !Object.keys(format).length ||
    Object.entries(format).some(([key, value]) => {
      if (key === "appearance") {
        checkTextAppearance(value);
        return false;
      }
      return !property(key, value);
    })
  )
    throw new Error("Invalid text format");
}

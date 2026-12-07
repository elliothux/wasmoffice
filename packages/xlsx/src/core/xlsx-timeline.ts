import { integer, record } from "@wasmoffice/wasm/abi/validation";
import type { XlsxDrawingFrame } from "./xlsx-drawing-frame.js";
import type { XlsxDrawingRegion } from "./xlsx-drawing-pointer.js";

export interface XlsxTimelineGesture {
  handle: number;
  first: number;
  position: number;
  x: number;
  y: number;
  commit: boolean;
}
export function checkXlsxTimelineGesture(input: unknown): void {
  const value = record(input);
  if (
    Object.keys(value).length !== 6 ||
    !integer(value.handle, 0, 2) ||
    !integer(value.first, 0, 3000000) ||
    !integer(value.position, 0, 3000000) ||
    ![value.x, value.y].every(
      (number) =>
        typeof number === "number" &&
        Number.isFinite(number) &&
        Math.abs(number) <= 14400,
    ) ||
    typeof value.commit !== "boolean"
  )
    throw new Error("Invalid timeline gesture");
}
export interface XlsxTimelineRange {
  start: string;
  end: string;
}
export interface XlsxTimelineSettings {
  pivot: string;
  field: number;
  name: string;
  caption: string;
  width: number;
  height: number;
}
export function checkXlsxTimelineSettings(value: unknown): void {
  const item = record(value),
    keys = ["pivot", "field", "name", "caption", "width", "height"];
  if (
    Object.keys(item).length !== keys.length ||
    !Object.keys(item).every((key) => keys.includes(key)) ||
    !text(item.pivot, false, 1024) ||
    !integer(item.field, 0, 63) ||
    !text(item.name) ||
    !text(item.caption) ||
    ![item.width, item.height].every(
      (value) =>
        typeof value === "number" &&
        Number.isFinite(value) &&
        value >= 0.1 &&
        value <= 14400,
    )
  )
    throw new Error("Invalid native timeline settings");
}
export type XlsxTimelineEdit =
  | {
      action: "setTimelineEndpoint";
      name: string;
      handle: number;
      level: number;
      position: number;
    }
  | { action: "setTimelineLevel"; name: string; level: number }
  | { action: "scrollTimeline"; name: string; level: number; position: number }
  | { action: "deleteTimeline"; name: string }
  | { action: "filterTimeline"; name: string; range: XlsxTimelineRange | null };
export function checkXlsxTimelineEdit(value: unknown): void {
  const edit = record(value);
  if (edit.action === "setTimelineEndpoint") {
    if (
      Object.keys(edit).length !== 5 ||
      !text(edit.name) ||
      !integer(edit.handle, 1, 2) ||
      !integer(edit.level, 0, 3) ||
      !integer(edit.position, 0, 3000000)
    )
      throw new Error("Invalid timeline endpoint command");
    return;
  }
  if (edit.action === "setTimelineLevel" || edit.action === "scrollTimeline") {
    const scrolling = edit.action === "scrollTimeline";
    if (
      Object.keys(edit).length !== (scrolling ? 4 : 3) ||
      !text(edit.name) ||
      !integer(edit.level, 0, 3) ||
      (scrolling && !integer(edit.position, 0, 3000000))
    )
      throw new Error("Invalid timeline view command");
    return;
  }
  if (edit.action === "deleteTimeline") {
    if (Object.keys(edit).length !== 2 || !text(edit.name))
      throw new Error("Invalid timeline deletion command");
    return;
  }
  if (
    Object.keys(edit).length !== 3 ||
    edit.action !== "filterTimeline" ||
    !text(edit.name) ||
    !("range" in edit)
  )
    throw new Error("Invalid timeline filter command");
  if (edit.range !== null) range(edit.range);
}
export interface XlsxTimelineView {
  name: string;
  label: string;
  frame: XlsxDrawingFrame;
  move: XlsxDrawingRegion[];
  handles: {
    handle: number;
    index: number;
    value: string;
    regions: XlsxDrawingRegion[];
  }[];
  navigation: {
    level: number;
    minimum: number;
    maximum: number;
    position: number;
    label: string;
    levelRegions: XlsxDrawingRegion[];
    scrollRegions: XlsxDrawingRegion[];
  };
  periods: {
    index: number;
    label: string;
    selected: boolean;
    regions: XlsxDrawingRegion[];
  }[];
}
export interface XlsxTimeline {
  part: string;
  name: string;
  caption: string;
  cache: string;
  cacheName: string;
  sourceName: string;
  pivotCache: string;
  field: number;
  connections: { sheet: string; part: string; name: string; field: number }[];
  state: {
    bounds: XlsxTimelineRange;
    selection: XlsxTimelineRange | null;
    singleRange: boolean;
    filterType: string;
    minimumRefreshVersion: number;
    lastRefreshVersion: number;
  };
  level: number;
  selectionLevel: number;
  scrollPosition: string | null;
  showHeader: boolean;
  showSelectionLabel: boolean;
  showTimeLevel: boolean;
  showHorizontalScrollbar: boolean;
  style: string;
}
export interface XlsxTimelines {
  revision: number;
  sheet: string;
  reason: string;
  items: XlsxTimeline[];
}
function text(value: unknown, empty = false, maximum = 255): value is string {
  return (
    typeof value === "string" &&
    (empty || !!value.trim()) &&
    value.length <= maximum &&
    value.isWellFormed() &&
    [...value].every(
      (char) => char.charCodeAt(0) >= 32 || "\t\n\r".includes(char),
    )
  );
}
function date(value: unknown): value is string {
  if (
    typeof value !== "string" ||
    value.length > 350 ||
    !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?$/u.test(value)
  )
    return false;
  const head = value.slice(0, 19),
    parsed = new Date(head + "Z");
  return (
    Number.isFinite(parsed.valueOf()) &&
    parsed.toISOString().slice(0, 19) === head
  );
}
function range(value: unknown): void {
  const item = record(value);
  if (
    Object.keys(item).length !== 2 ||
    !date(item.start) ||
    !date(item.end) ||
    item.start.slice(0, 19) > item.end.slice(0, 19) ||
    (item.start.slice(0, 19) === item.end.slice(0, 19) &&
      item.start.slice(20).replace(/Z$/u, "").padEnd(350, "0") >
        item.end.slice(20).replace(/Z$/u, "").padEnd(350, "0"))
  )
    throw new Error("Invalid native timeline date range");
}

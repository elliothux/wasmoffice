/**
 * Declarative and resolved `DeckPageSpec` types.
 */

import type { DeckBoxStroke, DeckGradient, DeckTextAlign } from "./style.js";
import type { DeckPageType } from "./outline.js";

export type DeckRole = "decor" | "card" | "content";
export type DeckInsetsInput =
  number | readonly [number, number, number, number];

export interface DeckInsets {
  top: number;
  right: number;
  bottom: number;
  left: number;
}

export interface DeckTextRun {
  text: string;
  sizePt?: number;
  bold?: boolean;
  italic?: boolean;
  color?: string;
  font?: string;
  spacingPt?: number;
  underline?: boolean;
  strike?: boolean;
  style?: string;
}

export interface DeckParagraph {
  runs: DeckTextRun[];
  align?: DeckTextAlign;
  lineSpacingPct?: number;
  spaceAfterPt?: number;
  spaceBeforePt?: number;
  bullet?: boolean | string;
  level?: number;
}

export type DeckLineEndKind =
  "none" | "triangle" | "stealth" | "diamond" | "oval" | "arrow";

export interface DeckShadowSpec {
  radius?: number;
  distance?: number;
  direction?: number;
  opacity?: number;
  color?: string;
}

export interface ResolvedShadow {
  radius: number;
  distance: number;
  direction: number;
  opacity: number;
  color: string;
}

export interface DeckShapeElement {
  type: "shape";
  id?: string;
  shape: string;
  x: number;
  y: number;
  w: number;
  h: number;
  fill?: string;
  gradient?: DeckGradient;
  stroke?: DeckBoxStroke;
  dash?: DeckBoxStroke["dash"];
  opacity?: number;
  rot?: number;
  flipH?: boolean;
  flipV?: boolean;
  valign?: "t" | "ctr" | "b";
  insets?: DeckInsetsInput;
  radius?: number;
  radiusPx?: number;
  shadow?: boolean | DeckShadowSpec;
  headEnd?: DeckLineEndKind;
  tailEnd?: DeckLineEndKind;
  text?: string;
  paragraphs?: DeckParagraph[];
  style?: string;
  boxStyle?: string;
  role?: DeckRole;
  layer?: "front" | "back" | "forward" | "backward";
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface DeckTextElement {
  type: "text";
  id?: string;
  x: number;
  y: number;
  w: number;
  h: number;
  valign?: "t" | "ctr" | "b";
  wrap?: boolean;
  fit?: "none" | "shrink" | "resize";
  insets?: DeckInsetsInput;
  rot?: number;
  style?: string;
  paragraphs?: DeckParagraph[];
  text?: string;
  sizePt?: number;
  color?: string;
  bold?: boolean;
  italic?: boolean;
  font?: string;
  align?: DeckTextAlign;
  lineSpacingPct?: number;
  bullet?: boolean | string;
  spaceAfterPt?: number;
  spacingPt?: number;
  field?: "slideNumber";
  role?: DeckRole;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface DeckTableCellObject {
  text: string;
  fill?: string;
  color?: string;
  bold?: boolean;
  align?: DeckTextAlign;
  valign?: "t" | "ctr" | "b";
  sizePt?: number;
  font?: string;
}

export type DeckTableCell = string | DeckTableCellObject;

export interface DeckTableElement {
  type: "table";
  id?: string;
  x: number;
  y: number;
  w: number;
  h: number;
  rows: DeckTableCell[][];
  colWidths?: number[];
  rowHeights?: number[];
  border?: DeckBoxStroke;
  headerFill?: string;
  headerColor?: string;
  stripeFill?: string;
  sizePt?: number;
  font?: string;
  style?: string;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export type DeckChartKind =
  | "bar"
  | "barStacked"
  | "percentStackedBar"
  | "column"
  | "stackedColumn"
  | "percentStackedColumn"
  | "line"
  | "stackedLine"
  | "percentStackedLine"
  | "area"
  | "stackedArea"
  | "percentStackedArea"
  | "pie"
  | "doughnut"
  | "scatter"
  | "radar";

export interface DeckChartSeries {
  name: string;
  values: number[];
}

export interface DeckChartElement {
  type: "chart";
  id?: string;
  chart: DeckChartKind;
  x: number;
  y: number;
  w: number;
  h: number;
  title?: string;
  categories: string[];
  series: DeckChartSeries[];
  colors?: string[];
  legend?: "none" | "top" | "bottom" | "left" | "right";
  holeSizePct?: number;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export type DeckCustomPathCommand =
  | { op: "moveTo" | "lineTo"; x: number; y: number }
  | { op: "quadTo"; cx: number; cy: number; x: number; y: number }
  | {
      op: "cubicTo";
      c1x: number;
      c1y: number;
      c2x: number;
      c2y: number;
      x: number;
      y: number;
    }
  | { op: "close" };

export interface DeckCustomShapeElement {
  type: "customShape";
  id?: string;
  x: number;
  y: number;
  w: number;
  h: number;
  pathWidth: number;
  pathHeight: number;
  commands: DeckCustomPathCommand[];
  fill?: string;
  gradient?: DeckGradient;
  stroke?: DeckBoxStroke;
  dash?: DeckBoxStroke["dash"];
  opacity?: number;
  rot?: number;
  flipH?: boolean;
  flipV?: boolean;
  valign?: "t" | "ctr" | "b";
  insets?: DeckInsetsInput;
  shadow?: boolean | DeckShadowSpec;
  text?: string;
  paragraphs?: DeckParagraph[];
  style?: string;
  boxStyle?: string;
  role?: DeckRole;
  layer?: "front" | "back" | "forward" | "backward";
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface DeckImageElement {
  type: "image";
  id?: string;
  x: number;
  y: number;
  w: number;
  h: number;
  bytes?: Uint8Array;
  svgBytes?: Uint8Array;
  dataUrl?: string;
  icon?: string;
  iconColor?: string;
  svg?: string;
  svgPath?: string;
  alt?: string;
  opacity?: number;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface DeckIconElement {
  type: "icon";
  id?: string;
  icon: string;
  x: number;
  y: number;
  w: number;
  h: number;
  color?: string;
  badgeFill?: string;
  badgeStroke?: DeckBoxStroke;
  badgeRadiusPx?: number;
  badgePadding?: number;
  opacity?: number;
  role?: DeckRole;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface DeckContainerElement {
  type: "row" | "column";
  id?: string;
  x: number;
  y: number;
  w: number;
  h?: number;
  gap: number;
  padding?: DeckInsetsInput;
  fill?: string;
  stroke?: DeckBoxStroke;
  radius?: number;
  radiusPx?: number;
  boxStyle?: string;
  weights?: number[];
  children: DeckElement[];
  role?: DeckRole;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export type DeckElement =
  | DeckShapeElement
  | DeckCustomShapeElement
  | DeckTextElement
  | DeckTableElement
  | DeckChartElement
  | DeckImageElement
  | DeckIconElement
  | DeckContainerElement;

export interface DeckTransitionSpec {
  kind: "none" | "fade" | "push" | "morph" | "morphWords" | "morphCharacters";
  durationMs?: number;
  direction?: "left" | "right" | "up" | "down";
}

export interface DeckPageSpec {
  title: string;
  type: DeckPageType;
  layout: string;
  size?: readonly [number, number];
  background?: string | { gradient: DeckGradient };
  notes?: string;
  transition?: DeckTransitionSpec;
  elements: DeckElement[];
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface ResolvedColor {
  hex6: string;
  opacity: number;
}

export interface ResolvedGradientStop {
  position: number;
  color: string;
  opacity: number;
}

export type ResolvedGradient =
  | {
      kind: "linear";
      stops: ResolvedGradientStop[];
      angle: number;
      scaled: boolean;
    }
  | {
      kind: "radial";
      stops: ResolvedGradientStop[];
    };

export type ResolvedBackground =
  | { kind: "solid"; color: ResolvedColor }
  | { kind: "gradient"; gradient: ResolvedGradient };

export interface ResolvedStroke {
  color: ResolvedColor;
  widthPt: number;
  dash?: NonNullable<DeckBoxStroke["dash"]>;
}

export interface ResolvedTextRun {
  text: string;
  sizePt: number;
  bold: boolean;
  italic: boolean;
  color: ResolvedColor;
  font: string;
  spacingPt?: number;
  underline?: boolean;
  strike?: boolean;
}

export interface ResolvedParagraph {
  runs: ResolvedTextRun[];
  align: DeckTextAlign;
  lineSpacingPct: number;
  spaceAfterPt?: number;
  spaceBeforePt?: number;
  bullet?: boolean | string;
  level?: number;
}

export interface ResolvedShapeElement {
  type: "shape";
  id?: string;
  shape: string;
  x: number;
  y: number;
  w: number;
  h: number;
  fill?: ResolvedColor;
  gradient?: ResolvedGradient;
  stroke?: ResolvedStroke;
  opacity?: number;
  rot?: number;
  flipH?: boolean;
  flipV?: boolean;
  valign: "t" | "ctr" | "b";
  insets: DeckInsets;
  radiusPx?: number;
  shadow?: ResolvedShadow;
  headEnd?: DeckLineEndKind;
  tailEnd?: DeckLineEndKind;
  paragraphs: ResolvedParagraph[];
  role: DeckRole;
  layer?: "front" | "back" | "forward" | "backward";
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface ResolvedTextElement {
  type: "text";
  id?: string;
  x: number;
  y: number;
  w: number;
  h: number;
  valign: "t" | "ctr" | "b";
  wrap: boolean;
  fit: "none" | "shrink" | "resize";
  insets: DeckInsets;
  rot?: number;
  paragraphs: ResolvedParagraph[];
  field?: "slideNumber";
  role: DeckRole;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface ResolvedTableCell {
  text: string;
  fill?: ResolvedColor;
  color: ResolvedColor;
  bold: boolean;
  align: DeckTextAlign;
  valign: "t" | "ctr" | "b";
  sizePt: number;
  font: string;
}

export interface ResolvedTableElement {
  type: "table";
  id?: string;
  x: number;
  y: number;
  w: number;
  h: number;
  rows: ResolvedTableCell[][];
  colWidths?: number[];
  rowHeights?: number[];
  border?: ResolvedStroke;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface ResolvedChartElement {
  type: "chart";
  id?: string;
  chart: DeckChartKind;
  x: number;
  y: number;
  w: number;
  h: number;
  title?: string;
  categories: string[];
  series: DeckChartSeries[];
  colors: ResolvedColor[];
  legend: "none" | "top" | "bottom" | "left" | "right";
  holeSizePct?: number;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface ResolvedCustomShapeElement {
  type: "customShape";
  id?: string;
  x: number;
  y: number;
  w: number;
  h: number;
  pathWidth: number;
  pathHeight: number;
  commands: DeckCustomPathCommand[];
  fill?: ResolvedColor;
  gradient?: ResolvedGradient;
  stroke?: ResolvedStroke;
  opacity?: number;
  rot?: number;
  flipH?: boolean;
  flipV?: boolean;
  valign: "t" | "ctr" | "b";
  insets: DeckInsets;
  shadow?: ResolvedShadow;
  paragraphs: ResolvedParagraph[];
  role: DeckRole;
  layer?: "front" | "back" | "forward" | "backward";
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface ResolvedImageElement {
  type: "image";
  id?: string;
  x: number;
  y: number;
  w: number;
  h: number;
  bytes?: Uint8Array;
  svgBytes?: Uint8Array;
  dataUrl?: string;
  alt?: string;
  opacity?: number;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export type ResolvedDeckElement =
  | ResolvedShapeElement
  | ResolvedCustomShapeElement
  | ResolvedTextElement
  | ResolvedTableElement
  | ResolvedChartElement
  | ResolvedImageElement;

export interface ResolvedDeckPage {
  title: string;
  type: DeckPageType;
  layout: string;
  size: readonly [number, number];
  background: ResolvedBackground;
  notes?: string;
  transition?: DeckTransitionSpec;
  elements: ResolvedDeckElement[];
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export interface ResolvePageSpecResult {
  page: ResolvedDeckPage;
  warnings: string[];
}

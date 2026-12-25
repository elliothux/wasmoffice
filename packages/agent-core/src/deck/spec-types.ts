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
  radiusPx?: number;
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
  | "column"
  | "stackedColumn"
  | "line"
  | "area"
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

export interface DeckImageElement {
  type: "image";
  id?: string;
  x: number;
  y: number;
  w: number;
  h: number;
  bytes?: Uint8Array;
  dataUrl?: string;
  alt?: string;
  opacity?: number;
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
  | DeckTextElement
  | DeckTableElement
  | DeckChartElement
  | DeckImageElement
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

export interface ResolvedImageElement {
  type: "image";
  id?: string;
  x: number;
  y: number;
  w: number;
  h: number;
  bytes?: Uint8Array;
  dataUrl?: string;
  alt?: string;
  opacity?: number;
  redacted?: boolean;
  hiddenTainted?: boolean;
}

export type ResolvedDeckElement =
  | ResolvedShapeElement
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

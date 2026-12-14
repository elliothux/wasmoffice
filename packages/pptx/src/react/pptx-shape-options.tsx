import type { Messages } from "@wasmoffice/ui/messages-en";
import { pptxDrawingPresets } from "../core/pptx-drawing-presets.js";
import { isPptxLinePreset } from "../core/pptx-object-edit.js";

const labels = {
  text: "textBox",
  rect: "rectangle",
  roundRect: "roundRectangle",
  flowChartAlternateProcess: "flowChartAlternateProcess",
  wedgeRoundRectCallout: "roundRectCallout",
  round1Rect: "round1Rect",
  round2SameRect: "round2SameRect",
  round2DiagRect: "round2DiagRect",
  snipRoundRect: "snipRoundRect",
  ellipse: "ellipse",
  donut: "donut",
  pie: "pieShape",
  heart: "heart",
  lightningBolt: "lightningBolt",
  triangle: "triangle",
  rtTriangle: "rightTriangle",
  diamond: "diamond",
  parallelogram: "parallelogram",
  trapezoid: "trapezoid",
  pentagon: "pentagon",
  hexagon: "hexagon",
  snip1Rect: "snip1Rect",
  snip2SameRect: "snip2SameRect",
  snip2DiagRect: "snip2DiagRect",
  heptagon: "heptagon",
  octagon: "octagon",
  decagon: "decagon",
  dodecagon: "dodecagon",
  plus: "plusShape",
  mathPlus: "mathPlusShape",
  mathEqual: "mathEqualShape",
  star4: "star4",
  star5: "star5",
  star6: "star6",
  star8: "star8",
  star10: "star10",
  star12: "star12",
  star7: "star7",
  star16: "star16",
  star24: "star24",
  star32: "star32",
  chevron: "chevron",
  homePlate: "homePlate",
  line: "lineShape",
  leftArrow: "leftArrow",
  rightArrow: "rightArrow",
  curvedRightArrow: "curvedRightArrow",
  notchedRightArrow: "notchedRightArrow",
  upArrow: "upArrow",
  downArrow: "downArrow",
  leftRightArrow: "leftRightArrow",
  upDownArrow: "upDownArrow",
  quadArrow: "quadArrow",
  leftRightUpArrow: "leftRightUpArrow",
  leftUpArrow: "leftUpArrow",
  bentUpArrow: "bentUpArrow",
} satisfies Partial<
  Record<"text" | (typeof pptxDrawingPresets)[number], keyof Messages>
>;

export function PptxShapeOptions({
  t,
  closed = false,
}: {
  t: Messages;
  closed?: boolean;
}) {
  const names = new Set<string>(Object.keys(labels));
  return (
    <>
      {Object.entries(labels)
        .filter(
          ([name]) => !closed || (name !== "text" && !isPptxLinePreset(name)),
        )
        .map(([name, message]) => (
          <option key={name} value={name}>
            {t[message]}
          </option>
        ))}
      {pptxDrawingPresets
        .filter(
          (name) => !names.has(name) && (!closed || !isPptxLinePreset(name)),
        )
        .map((name) => (
          <option key={name} value={name}>
            {name
              .replace(/([a-z])([A-Z0-9])/g, "$1 $2")
              .replace(/^./, (first) => first.toUpperCase())}
          </option>
        ))}
    </>
  );
}

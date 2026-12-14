import { record } from "@wasmoffice/wasm/abi/validation";
import { number } from "./pptx-objects.js";
import {
  checkPptxBackgroundFill,
  type PptxBackgroundFill,
} from "./pptx-background.js";

export const graphicEffectKinds = [
  "glow",
  "innerShdw",
  "outerShdw",
  "reflection",
  "softEdge",
] as const;

export type PptxEffectKind = (typeof graphicEffectKinds)[number];

export interface PptxEffectSettings {
  radius: number;
  color: string;
  opacity: number;
  distance: number;
  direction: number;
}

export type PptxGraphicEffects = Record<
  PptxEffectKind,
  PptxEffectSettings | null
> & {
  reason: string;
  softEdgeAllowed: boolean;
};

export type PptxTextAppearance =
  | Exclude<PptxBackgroundFill, { kind: "solid" }>
  | { kind: "image"; key: string }
  | { kind: "outline"; color: string | null; width: number; opacity: number }
  | {
      kind: "effect";
      effect: PptxEffectKind;
      value: PptxEffectSettings | null;
    };

export function checkGraphicEffect(change: Record<string, unknown>) {
  if (
    Object.keys(change).length !== 3 ||
    !graphicEffectKinds.some((kind) => change.kind === kind)
  )
    throw new Error("Invalid graphic effect fields");
  if (change.value === null) return;
  const value = record(change.value);
  if (
    Object.keys(value).length !== 5 ||
    typeof value.color !== "string" ||
    !/^[0-9a-f]{6}$/i.test(value.color) ||
    number(value.direction, 0, 360) >= 360
  )
    throw new Error("Invalid graphic effect parameters");
  number(value.radius, 0, 128);
  number(value.distance, 0, 128);
  number(value.opacity, 0, 1);
}

export function checkTextAppearance(input: unknown) {
  const value = record(input);
  const count = Object.keys(value).length;
  if (value.kind === "linear" || value.kind === "radial") {
    checkPptxBackgroundFill(value);
  } else if (value.kind === "image" && count === 2) {
    if (typeof value.key !== "string" || !value.key || value.key.length > 1024)
      throw new Error("Invalid text fill image");
  } else if (value.kind === "outline" && count === 4) {
    if (
      value.color !== null &&
      (typeof value.color !== "string" || !/^[0-9a-f]{6}$/i.test(value.color))
    )
      throw new Error("Invalid text outline color");
    number(value.width, 0, 128);
    number(value.opacity, 0, 1);
  } else if (value.kind === "effect" && count === 3) {
    checkGraphicEffect({
      action: "graphicEffect",
      kind: value.effect,
      value: value.value,
    });
  } else {
    throw new Error("Invalid text appearance");
  }
}

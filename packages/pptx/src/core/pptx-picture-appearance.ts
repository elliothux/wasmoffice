import { record } from "@wasmoffice/wasm/abi/validation";
import { pptxDrawingPresets } from "./pptx-drawing-presets.js";

export type PptxDrawingPreset = (typeof pptxDrawingPresets)[number];

export type PptxPictureRecolor =
  | { kind: "grayscale" }
  | { kind: "luminance"; bright: number; contrast: number }
  | { kind: "bilevel"; threshold: number }
  | { kind: "duotone"; dark: string; light: string };

export function isPictureCropPreset(
  value: unknown,
): value is PptxDrawingPreset {
  return (
    pptxDrawingPresets.some((preset) => preset === value) &&
    typeof value === "string" &&
    value !== "line" &&
    value !== "lineInv" &&
    (!value.includes("Connector") || value.startsWith("flowChart"))
  );
}

export function validPictureRecolor(value: unknown): boolean {
  const effects = Array.isArray(value) ? value : null;
  if (!effects || effects.length > 8) return false;
  const percentage = (value: unknown, minimum: number) =>
    typeof value === "number" &&
    Number.isInteger(value) &&
    value >= minimum &&
    value <= 100000;
  const color = (value: unknown) =>
    typeof value === "string" && /^[0-9a-f]{6}$/i.test(value);
  let duotone = false;
  return effects.every((value: unknown) => {
    if (typeof value !== "object" || value === null || Array.isArray(value))
      return false;
    const effect = record(value);
    switch (effect.kind) {
      case "grayscale":
        return Object.keys(effect).length === 1;
      case "luminance":
        return (
          Object.keys(effect).length === 3 &&
          percentage(effect.bright, -100000) &&
          percentage(effect.contrast, -100000)
        );
      case "bilevel":
        return (
          Object.keys(effect).length === 2 && percentage(effect.threshold, 0)
        );
      case "duotone":
        if (duotone) return false;
        duotone = true;
        return (
          Object.keys(effect).length === 3 &&
          color(effect.dark) &&
          color(effect.light)
        );
      default:
        return false;
    }
  });
}

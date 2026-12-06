import { record } from "@open-document/wasm/abi/validation";
import {
  xlsxDrawingDescriptionUnits,
  xlsxDrawingNameUnits,
} from "@open-document/wasm/engine-source";

function finite(value: unknown, min: number, max: number): boolean {
  return (
    typeof value === "number" &&
    Number.isFinite(value) &&
    value >= min &&
    value <= max
  );
}

export interface XlsxPictureSettings {
  anchor: "fixed" | "move" | "size";
  x: number;
  y: number;
  width: number;
  height: number;
  name: string;
  description: string;
  crop: number[];
}
export interface XlsxPicture extends XlsxPictureSettings {
  id: string;
  key: string;
  selectable?: false;
  canMove?: false;
  canResize?: false;
}
export interface XlsxPictures {
  revision: number;
  sheet: string;
  reason: string;
  items: XlsxPicture[];
}

function pictureSettings(value: unknown, minimum: number): void {
  const p = record(value);
  if (
    typeof p.anchor !== "string" ||
    !["fixed", "move", "size"].includes(p.anchor) ||
    !["x", "y", "width", "height"].every((key) => finite(p[key], 0, 1e9)) ||
    !finite(p.width, minimum, 14400) ||
    !finite(p.height, minimum, 14400) ||
    typeof p.name !== "string" ||
    !p.name.trim() ||
    p.name.length > xlsxDrawingNameUnits ||
    typeof p.description !== "string" ||
    p.description.length > xlsxDrawingDescriptionUnits ||
    !Array.isArray(p.crop) ||
    p.crop.length !== 4 ||
    !p.crop.every((value) => finite(value, 0, 0.999999)) ||
    p.crop[0] + p.crop[2] >= 1 ||
    p.crop[1] + p.crop[3] >= 1
  )
    throw new Error("Invalid worksheet picture settings");
}
export function checkXlsxPictureSettings(
  value: unknown,
): asserts value is XlsxPictureSettings {
  pictureSettings(value, 0.1);
}

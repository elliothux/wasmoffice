import { record } from "@open-document/wasm/abi/validation";
import { pptxShowInkStrokePoints } from "@open-document/wasm/engine-source";

export type PptxShowInkChange =
  | {
      action: "add" | "begin";
      color: string;
      width: number;
      points: { x: number; y: number }[];
    }
  | { action: "append" | "end"; points: { x: number; y: number }[] }
  | { action: "cancel" | "clear" };

export function checkPptxShowInk(value: unknown, maxBatchPoints: number): void {
  const change = record(value);
  const hasStyle = change.action === "add" || change.action === "begin";
  const keys = hasStyle
    ? ["action", "color", "width", "points"]
    : change.action === "append" || change.action === "end"
      ? ["action", "points"]
      : change.action === "cancel" || change.action === "clear"
        ? ["action"]
        : [];
  if (
    !keys.length ||
    Object.keys(change).length !== keys.length ||
    Object.keys(change).some((key) => !keys.includes(key))
  )
    throw new Error("Invalid slideshow ink fields");
  if (keys.includes("points")) {
    if (!Number.isSafeInteger(maxBatchPoints) || maxBatchPoints < 1)
      throw new Error("Slideshow ink batch limit is required");
    if (
      !Array.isArray(change.points) ||
      change.points.length >
        (change.action === "add" ? pptxShowInkStrokePoints : maxBatchPoints) ||
      (change.action !== "end" && !change.points.length)
    )
      throw new Error("Invalid ink point batch");
    for (const value of change.points) {
      const point = record(value);
      if (
        Object.keys(point).length !== 2 ||
        ![point.x, point.y].every(
          (value) =>
            typeof value === "number" &&
            Number.isFinite(value) &&
            value >= 0 &&
            value <= 14400,
        )
      )
        throw new Error("Invalid ink point");
    }
  }
  if (
    hasStyle &&
    (typeof change.color !== "string" ||
      !/^[0-9a-fA-F]{6}$/.test(change.color) ||
      typeof change.width !== "number" ||
      !Number.isFinite(change.width) ||
      change.width < 0.5 ||
      change.width > 24)
  )
    throw new Error("Invalid ink color or width");
}

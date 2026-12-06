import type { PptxGeometry, PptxPoint, PptxQuery } from "../core/pptx.js";

export interface MarqueeRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export function marqueeRect(start: PptxPoint, end: PptxPoint): MarqueeRect {
  return {
    x: Math.min(start.x, end.x),
    y: Math.min(start.y, end.y),
    width: Math.abs(end.x - start.x),
    height: Math.abs(end.y - start.y),
  };
}

export function marqueeSelectedObjects(
  state: PptxQuery,
  rect: MarqueeRect,
  baseObjects: readonly string[] = [],
): string[] {
  const right = rect.x + rect.width;
  const bottom = rect.y + rect.height;
  const selected = new Set<string>(baseObjects);
  for (const object of state.objects) {
    if (
      object.hidden ||
      !object.canvasSelectable ||
      object.parent ||
      !object.geometry
    )
      continue;
    const { width, height, matrix } = object.geometry;
    let minX = Infinity;
    let minY = Infinity;
    let maxX = -Infinity;
    let maxY = -Infinity;
    for (const [lx, ly] of [
      [0, 0],
      [width, 0],
      [width, height],
      [0, height],
    ] as const) {
      const px = matrix.a * lx + matrix.c * ly + matrix.e;
      const py = matrix.b * lx + matrix.d * ly + matrix.f;
      if (px < minX) minX = px;
      if (py < minY) minY = py;
      if (px > maxX) maxX = px;
      if (py > maxY) maxY = py;
    }
    if (maxX >= rect.x && minX <= right && maxY >= rect.y && minY <= bottom)
      selected.add(object.id);
  }
  return state.objects
    .filter((object) => selected.has(object.id))
    .map((object) => object.id);
}

export function drawMarqueeRect(
  context: CanvasRenderingContext2D,
  rect: MarqueeRect,
  scale: number,
): void {
  context.save();
  context.fillStyle = "rgba(37,99,235,0.12)";
  context.strokeStyle = "#2563eb";
  context.lineWidth = 1 / scale;
  context.fillRect(rect.x, rect.y, rect.width, rect.height);
  context.strokeRect(rect.x, rect.y, rect.width, rect.height);
  context.restore();
}

import {
  adjustmentHandleRadius,
  canTransformSelection,
  presentationRotationHandle,
} from "./presentation-selection.js";

export const rotationHandle = 9;
export const adjustmentHandleOffset = rotationHandle;

export function presentationHandle(
  geometry: PptxGeometry | undefined,
  state: PptxQuery,
  point: PptxPoint,
  scale: number,
): number {
  if (state.selection.mode !== "object" || !geometry) return 0;
  // The topmost painted diamond owns its interior, including an underlying resize handle.
  const knobs = geometry.adjustmentHandles;
  for (let i = knobs.length - 1; i >= 0; i--) {
    const knob = knobs[i]!;
    if (
      Math.abs(point.x - knob.x) + Math.abs(point.y - knob.y) <=
      adjustmentHandleRadius / scale
    )
      return adjustmentHandleOffset + i + 1;
  }
  let handle = 0;
  let distance = 6 / scale;
  const consider = (position: PptxPoint, id: number) => {
    const next = Math.hypot(point.x - position.x, point.y - position.y);
    if (next <= distance) {
      distance = next;
      handle = id;
    }
  };
  for (const [index, position] of geometry.handles.entries())
    consider(position, index + 1);
  const rotation = presentationRotationHandle(geometry, scale, state);
  if (rotation) consider(rotation, rotationHandle);
  // Later handles paint on top and win ties at coincident centers.
  for (const [index, position] of geometry.adjustmentHandles.entries())
    consider(position, adjustmentHandleOffset + index + 1);
  return handle;
}

export function presentationGestureKind(
  state: PptxQuery,
  handle: number,
): "text" | "transform" | "connector" | "adjustment" | undefined {
  if (state.selection.mode === "text") return "text";
  if (handle > adjustmentHandleOffset) return "adjustment";
  const objects = state.objects.filter((object) =>
    state.selection.objects.includes(object.id),
  );
  if (handle && objects.length === 1 && objects[0]?.connector)
    return "connector";
  return canTransformSelection(objects, handle ? "resize" : "move")
    ? "transform"
    : undefined;
}

export function resizeCursor(
  geometry: PptxGeometry,
  handle: number,
): string | undefined {
  const handles = geometry.handles;
  let dx: number;
  let dy: number;
  if (handle <= 4) {
    const [origin, right, , bottom] = handles;
    if (!origin || !right || !bottom) return;
    const xx = right.x - origin.x;
    const xy = right.y - origin.y;
    const yx = bottom.x - origin.x;
    const yy = bottom.y - origin.y;
    const xLength = Math.hypot(xx, xy) || 1;
    const yLength = Math.hypot(yx, yy) || 1;
    const sign = handle % 2 ? 1 : -1;
    dx = xx / xLength + (sign * yx) / yLength;
    dy = xy / xLength + (sign * yy) / yLength;
  } else {
    const point = handles[handle - 1];
    const opposite = handles[handle <= 6 ? handle + 1 : handle - 3];
    if (!point || !opposite) return;
    dx = point.x - opposite.x;
    dy = point.y - opposite.y;
  }
  if (!dx && !dy) return;
  const direction = Math.round(Math.atan2(dy, dx) / (Math.PI / 4));
  return ["ew-resize", "nwse-resize", "ns-resize", "nesw-resize"][
    (direction + 4) % 4
  ];
}

import type { GestureOutline } from "@wasmoffice/web-core/gesture-overlay";
import type {
  PptxCommand,
  PptxGeometry,
  PptxObject,
  PptxPoint,
  PptxPointerPreview,
} from "../core/pptx.js";
import {
  adjustmentHandleOffset,
  rotationHandle,
} from "./presentation-marquee.js";

type PreviewCommand = Extract<PptxCommand, { operation: "previewPointerPptx" }>;

/** Run one native sample at a time and keep only the latest pending position. */
export class PresentationDragPreview {
  private latest: PreviewCommand | undefined;
  private running: AbortController | undefined;

  constructor(
    private readonly sample: (
      command: PreviewCommand,
      signal: AbortSignal,
    ) => Promise<PptxPointerPreview>,
    private readonly paint: (preview: PptxPointerPreview) => Promise<void>,
    private readonly fail: (error: unknown) => void,
  ) {}

  update(command: PreviewCommand) {
    this.latest = command;
    if (!this.running) void this.drain();
  }

  reset() {
    this.latest = undefined;
    this.running?.abort();
  }

  private async drain() {
    const controller = new AbortController();
    this.running = controller;
    try {
      while (!controller.signal.aborted && this.latest) {
        const command = this.latest;
        try {
          const preview = await this.sample(command, controller.signal);
          if (!controller.signal.aborted) await this.paint(preview);
        } catch (error) {
          if (!controller.signal.aborted && this.latest === command)
            this.fail(error);
        } finally {
          if (this.latest === command) this.latest = undefined;
        }
      }
    } finally {
      this.running = undefined;
      if (this.latest) void this.drain();
    }
  }
}

export function tableDividerLine(
  {
    matrix: { a, b, c, d, e, f },
    width,
    height,
  }: NonNullable<PptxObject["geometry"]>,
  point: PptxPoint,
  axis: "row" | "column",
): [PptxPoint, PptxPoint] | undefined {
  const dx = point.x - e;
  const dy = point.y - f;
  const determinant = a * d - b * c;
  if (!determinant) return;
  if (axis === "row") {
    const v = (a * dy - b * dx) / determinant;
    const x = e + c * v;
    const y = f + d * v;
    return [
      { x, y },
      { x: x + a * width, y: y + b * width },
    ];
  }
  const u = (d * dx - c * dy) / determinant;
  const x = e + a * u;
  const y = f + b * u;
  return [
    { x, y },
    { x: x + c * height, y: y + d * height },
  ];
}

/** Transform the displayed handles in slide coordinates for an immediate outline. */
export function presentationGesturePreview(
  geometry: PptxGeometry,
  handle: number,
  start: PptxPoint,
  end: PptxPoint,
  symmetric: boolean,
  lockAspect: boolean,
): GestureOutline {
  const handles = geometry.handles;
  const dx = end.x - start.x;
  const dy = end.y - start.y;
  const map = (place: (point: PptxPoint) => PptxPoint): GestureOutline => ({
    points: handles.slice(0, 4).map(place),
    handles: handles.map(place),
  });
  if (handle > adjustmentHandleOffset)
    return { points: handles.slice(0, 4), handles, highlight: end };
  if (!handle) return map(({ x, y }) => ({ x: x + dx, y: y + dy }));
  if (handles.length === 2)
    return map((point) => (point === handles[handle - 1] ? end : point));
  const [origin, right, far, bottom] = handles;
  if (!origin || !right || !far || !bottom) return { points: [] };
  const center = { x: (origin.x + far.x) / 2, y: (origin.y + far.y) / 2 };
  if (handle === rotationHandle) {
    let angle =
      Math.atan2(end.y - center.y, end.x - center.x) -
      Math.atan2(start.y - center.y, start.x - center.x);
    if (lockAspect) angle = Math.round(angle / (Math.PI / 12)) * (Math.PI / 12);
    const c = Math.cos(angle),
      s = Math.sin(angle);
    return map(({ x, y }) => ({
      x: center.x + (x - center.x) * c - (y - center.y) * s,
      y: center.y + (x - center.x) * s + (y - center.y) * c,
    }));
  }
  const ax = right.x - origin.x,
    ay = right.y - origin.y;
  const bx = bottom.x - origin.x,
    by = bottom.y - origin.y;
  const determinant = ax * by - ay * bx;
  if (!determinant) return { points: handles.slice(0, 4), handles };
  const horizontal =
    handle === 1 || handle === 4 || handle === 8
      ? -1
      : handle === 2 || handle === 3 || handle === 6
        ? 1
        : 0;
  const vertical =
    handle === 1 || handle === 2 || handle === 5
      ? -1
      : handle === 3 || handle === 4 || handle === 7
        ? 1
        : 0;
  const multiplier = symmetric ? 2 : 1;
  const sx = 1 + (multiplier * horizontal * (by * dx - bx * dy)) / determinant;
  const sy = 1 + (multiplier * vertical * (ax * dy - ay * dx)) / determinant;
  const proportional = lockAspect && handle <= 4;
  const magnitude = Math.max(0.001, Math.abs(sx), Math.abs(sy));
  const xScale =
    (sx < 0 ? -1 : 1) *
    (proportional ? magnitude : Math.max(0.001, Math.abs(sx)));
  const yScale =
    (sy < 0 ? -1 : 1) *
    (proportional ? magnitude : Math.max(0.001, Math.abs(sy)));
  const u0 = symmetric || !horizontal ? 0.5 : horizontal < 0 ? 1 : 0;
  const v0 = symmetric || !vertical ? 0.5 : vertical < 0 ? 1 : 0;
  return map(({ x, y }) => {
    const u =
      u0 +
      xScale * ((by * (x - origin.x) - bx * (y - origin.y)) / determinant - u0);
    const v =
      v0 +
      yScale * ((ax * (y - origin.y) - ay * (x - origin.x)) / determinant - v0);
    return { x: origin.x + ax * u + bx * v, y: origin.y + ay * u + by * v };
  });
}

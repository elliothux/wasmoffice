import type {
  XlsxClient,
  XlsxDrawingGesture,
  XlsxDrawingSelection,
} from "./xlsx.js";
import type { XlsxViewport } from "../core/xlsx.js";
import type { DrawRect } from "@open-document/wasm/abi/drawing";
import type { PointerPoint } from "@open-document/web-core/pointer-selection";

export const rotationHandle = 9;
export const rotationOffset = 20;
export const angleUnit = 60000;
const fullTurn = 360 * angleUnit;

export function normalizeDrawingRotation(rotation: number): number {
  return ((Math.round(rotation) % fullTurn) + fullTurn) % fullTurn;
}

export interface PointerRotation {
  center: PointerPoint;
  initial: number;
  current: number;
  snap: boolean;
}

export function drawingDragDelta(gesture: {
  rotation?: PointerRotation;
  origin: PointerPoint;
  point: PointerPoint;
  scale: number;
  viewport: NonNullable<XlsxDrawingGesture["viewport"]>;
}) {
  const rotation = gesture.rotation;
  if (rotation) {
    rotation.current = draggedRotation(rotation, gesture.origin, gesture.point);
    return { dx: 0, dy: 0, rotation: rotation.current };
  }
  return {
    viewport: { ...gesture.viewport },
    dx: Math.max(
      -14400,
      Math.min(14400, (gesture.point.x - gesture.origin.x) / gesture.scale),
    ),
    dy: Math.max(
      -14400,
      Math.min(14400, (gesture.point.y - gesture.origin.y) / gesture.scale),
    ),
  };
}

export function draggedRotation(
  { center, initial, current, snap }: PointerRotation,
  start: PointerPoint,
  point: PointerPoint,
): number {
  if (point.x === start.x && point.y === start.y) return initial;
  const x = point.x - center.x;
  const y = point.y - center.y;
  if (Math.hypot(x, y) < 1) return current;
  const dx = start.x - center.x;
  const dy = start.y - center.y;
  const radians = Math.atan2(dx * y - dy * x, dx * x + dy * y);
  const degrees = initial / angleUnit + (radians * 180) / Math.PI;
  return normalizeDrawingRotation(
    (snap ? Math.round(degrees / 15) * 15 : degrees) * angleUnit,
  );
}

export function drawingPoint(
  frame: DrawRect,
  rotation: number,
  x: number,
  y: number,
  offsetY = 0,
  offsetX = 0,
): PointerPoint {
  const cx = frame.x + frame.width / 2;
  const cy = frame.y + frame.height / 2;
  const dx = (x - 0.5) * frame.width + offsetX;
  const dy = (y - 0.5) * frame.height + offsetY;
  const radians = (rotation * 2 * Math.PI) / fullTurn;
  const cos = Math.cos(radians);
  const sin = Math.sin(radians);
  return { x: cx + dx * cos - dy * sin, y: cy + dx * sin + dy * cos };
}

export function drawingCorners(frame: DrawRect, rotation: number) {
  return [
    drawingPoint(frame, rotation, 0, 0),
    drawingPoint(frame, rotation, 1, 0),
    drawingPoint(frame, rotation, 1, 1),
    drawingPoint(frame, rotation, 0, 1),
  ];
}

export function drawingPointVisible(
  { x, y }: PointerPoint,
  clip?: DrawRect,
  inset = 0,
) {
  return (
    !clip ||
    (x >= clip.x + inset - 0.001 &&
      x <= clip.x + clip.width - inset + 0.001 &&
      y >= clip.y + inset - 0.001 &&
      y <= clip.y + clip.height - inset + 0.001)
  );
}

export function drawingHitClip(
  frame: DrawRect,
  rotation: number,
  bounds: DrawRect,
  clip: DrawRect,
  scale: number,
): string {
  const radians = (rotation * 2 * Math.PI) / fullTurn;
  const cos = Math.abs(Math.cos(radians));
  const sin = Math.abs(Math.sin(radians));
  // The worker's visible bounds include the stroke, including zero-height lines.
  const outset = Math.max(
    0,
    (bounds.width - frame.width * cos - frame.height * sin) / (2 * (cos + sin)),
  );
  let polygon = drawingCorners(
    {
      x: frame.x - outset,
      y: frame.y - outset,
      width: frame.width + 2 * outset,
      height: frame.height + 2 * outset,
    },
    rotation,
  );
  const clipEdge = (axis: "x" | "y", edge: number, sign: 1 | -1) => {
    const next: PointerPoint[] = [];
    const other = axis === "x" ? "y" : "x";
    for (const [index, point] of polygon.entries()) {
      const previous = polygon.at(index - 1)!;
      const inside = sign * (point[axis] - edge) >= 0;
      const previousInside = sign * (previous[axis] - edge) >= 0;
      if (inside !== previousInside) {
        const ratio = (edge - previous[axis]) / (point[axis] - previous[axis]);
        next.push({
          ...previous,
          [axis]: edge,
          [other]: previous[other] + ratio * (point[other] - previous[other]),
        });
      }
      if (inside) next.push(point);
    }
    polygon = next;
  };
  clipEdge("x", clip.x, 1);
  clipEdge("x", clip.x + clip.width, -1);
  clipEdge("y", clip.y, 1);
  clipEdge("y", clip.y + clip.height, -1);
  if (polygon.length < 3) return "inset(50%)";
  return `polygon(${polygon
    .map(({ x, y }) => `${(x - clip.x) * scale}px ${(y - clip.y) * scale}px`)
    .join(", ")})`;
}

export function drawingRotationCursor(amount: number, x: number, y: number) {
  const cursors = ["ew", "nwse", "ns", "nesw"] as const;
  const degrees = (Math.atan2(y - 0.5, x - 0.5) * 180) / Math.PI;
  const index = ((Math.round((degrees + amount / angleUnit) / 45) % 4) + 4) % 4;
  return `${cursors[index]}-resize`;
}

// The worker uses the four corner handles first, followed by the four edges.
export const resizeHandles = [
  { x: 0, y: 0, en: "top left", zh: "左上角", cursor: "nwse-resize" },
  { x: 1, y: 0, en: "top right", zh: "右上角", cursor: "nesw-resize" },
  { x: 1, y: 1, en: "bottom right", zh: "右下角", cursor: "nwse-resize" },
  { x: 0, y: 1, en: "bottom left", zh: "左下角", cursor: "nesw-resize" },
  { x: 0.5, y: 0, en: "top", zh: "上边", cursor: "ns-resize" },
  { x: 1, y: 0.5, en: "right", zh: "右边", cursor: "ew-resize" },
  { x: 0.5, y: 1, en: "bottom", zh: "下边", cursor: "ns-resize" },
  { x: 0, y: 0.5, en: "left", zh: "左边", cursor: "ew-resize" },
] as const;

export function allowsDrawingGesture(
  object: Pick<XlsxDrawingSelection, "canMove" | "canResize" | "canRotate">,
  handle: number,
): boolean {
  if (handle === rotationHandle) return object.canRotate === true;
  return handle === 0 ? object.canMove !== false : object.canResize !== false;
}

// Give small drawings room for eight separate grips without covering their move target.
function resizeGripLayout(
  frame: DrawRect,
  pane: DrawRect | undefined,
  rotation: number,
  scale: number,
) {
  const shortSide = Math.min(frame.width, frame.height);
  if (shortSide * scale >= 30) return { frame, size: 10 };
  if (pane) {
    for (const size of [10, 8, 6, 4, 2]) {
      // Adjacent axis-aligned buttons also need to clear each other at 45 degrees.
      const minimum = (3 * size) / scale;
      const width = Math.max(frame.width, minimum);
      const height = Math.max(frame.height, minimum);
      const outer = {
        x: frame.x - (width - frame.width) / 2,
        y: frame.y - (height - frame.height) / 2,
        width,
        height,
      };
      if (
        drawingCorners(outer, rotation).every((p) =>
          drawingPointVisible(p, pane, size / (2 * scale)),
        )
      )
        return { frame: outer, size };
    }
  }
  return { frame, size: Math.max(1, (shortSide * scale) / 3) };
}

function rotateGrip(
  index: number,
  handle: (typeof resizeHandles)[number],
  base: PointerPoint,
  point: PointerPoint,
) {
  return {
    index,
    offset: rotationHandle - 1,
    handle,
    rotate: true as const,
    size: 10,
    base,
    ...point,
  };
}

export function* visibleHandles(
  regions: XlsxDrawingSelection["regions"],
  rotation: number,
  canRotate: boolean,
  scale: number,
  canResize: boolean,
) {
  for (const [index, region] of (canResize ? regions : []).entries()) {
    const frame = region.frame ?? region.rect;
    const clip = region.pane ?? region.clip;
    const layout = resizeGripLayout(frame, region.pane, rotation, scale);
    for (const [offset, handle] of resizeHandles.entries()) {
      const point = drawingPoint(frame, rotation, handle.x, handle.y);
      if (!drawingPointVisible(point, clip)) continue;
      yield {
        index,
        offset,
        handle,
        rotate: false as const,
        size: layout.size,
        ...(layout.frame === frame
          ? point
          : drawingPoint(layout.frame, rotation, handle.x, handle.y)),
      };
    }
  }
  if (!canRotate) return;
  const distance = rotationOffset / scale;
  const radius = 5 / scale;
  let edgeGrip: ReturnType<typeof rotateGrip> | undefined;
  // Prefer the bottom of the object, even when it spans several frozen panes.
  const [, , , , top, right, bottom, left] = resizeHandles;
  for (const handle of [bottom, top, right, left]) {
    for (const [index, region] of regions.entries()) {
      const frame = region.frame ?? region.rect;
      const base = drawingPoint(frame, rotation, handle.x, handle.y);
      if (!drawingPointVisible(base, region.pane)) continue;
      const point = drawingPoint(
        canResize
          ? resizeGripLayout(frame, region.pane, rotation, scale).frame
          : frame,
        rotation,
        handle.x,
        handle.y,
        (handle.y - 0.5) * 2 * distance,
        (handle.x - 0.5) * 2 * distance,
      );
      const pane = region.pane;
      if (drawingPointVisible(point, pane, radius)) {
        yield rotateGrip(index, handle, base, point);
        return;
      }
      // Near a pane corner the stem can fit while the circle crosses a header.
      if (
        !edgeGrip &&
        pane &&
        pane.width >= 2 * radius &&
        pane.height >= 2 * radius &&
        drawingPointVisible(point, pane)
      )
        edgeGrip = rotateGrip(index, handle, base, {
          x: Math.max(
            pane.x + radius,
            Math.min(pane.x + pane.width - radius, point.x),
          ),
          y: Math.max(
            pane.y + radius,
            Math.min(pane.y + pane.height - radius, point.y),
          ),
        });
    }
  }
  if (edgeGrip) yield edgeGrip;
}

export function paintDrawingSelection(
  context: CanvasRenderingContext2D,
  selection: XlsxDrawingSelection,
  scale: number,
  readOnly: boolean,
  preview: boolean,
  outline: boolean,
): void {
  const rotation = selection.rotation ?? 0;
  context.strokeStyle = "#2563eb";
  context.lineWidth = 1;
  for (const region of selection.regions) {
    const frame = region.frame ?? region.rect;
    if (outline) {
      const clip = rotation ? (region.pane ?? region.clip) : region.clip;
      context.save();
      context.beginPath();
      context.rect(clip.x, clip.y, clip.width, clip.height);
      context.clip();
      if (rotation) {
        const [first, ...rest] = drawingCorners(frame, rotation);
        context.beginPath();
        context.moveTo(first!.x, first!.y);
        for (const { x, y } of rest) context.lineTo(x, y);
        context.closePath();
        context.stroke();
      } else {
        const { x, y, width, height } = frame;
        context.strokeRect(x, y, width, height);
      }
      context.restore();
    }
  }
  if (readOnly) return;
  for (const grip of visibleHandles(
    selection.regions,
    rotation,
    !!selection.canRotate,
    scale,
    selection.canResize !== false,
  )) {
    const { rotate, x, y } = grip;
    if (rotate) {
      const region = selection.regions[grip.index]!;
      const base = grip.base;
      context.save();
      if (region.pane) {
        const { x, y, width, height } = region.pane;
        context.beginPath();
        context.rect(x, y, width, height);
        context.clip();
      }
      context.beginPath();
      context.moveTo(base.x, base.y);
      context.lineTo(x, y);
      context.stroke();
      context.restore();
    }
    if (!preview) continue;
    const bordered = grip.size >= 3;
    const radius = (grip.size - Number(bordered)) / (2 * scale);
    context.save();
    context.beginPath();
    if (rotate) context.arc(x, y, radius, 0, 2 * Math.PI);
    else context.rect(x - radius, y - radius, 2 * radius, 2 * radius);
    context.fillStyle = "#2563eb";
    context.fill();
    if (bordered) {
      context.strokeStyle = "white";
      context.lineWidth = 1 / scale;
      context.stroke();
    }
    context.restore();
  }
}

export interface DrawingTargetCache {
  label: string;
  shortcuts: string;
  drawingKind?: string | undefined;
  drawingId?: string | undefined;
  styleKey: string;
}

function syncDrawingTarget(
  button: HTMLButtonElement,
  cache: DrawingTargetCache,
  label: string,
  shortcuts: string,
  styleKey: string,
  applyStyle: () => void,
  drawingKind?: string,
  drawingId?: string,
): void {
  if (cache.label !== label) {
    cache.label = label;
    button.setAttribute("aria-label", label);
  }
  if (cache.shortcuts !== shortcuts) {
    cache.shortcuts = shortcuts;
    button.setAttribute("aria-keyshortcuts", shortcuts);
  }
  if (cache.drawingKind !== drawingKind || cache.drawingId !== drawingId) {
    cache.drawingKind = drawingKind;
    cache.drawingId = drawingId;
    if (drawingKind !== undefined && drawingId !== undefined) {
      button.dataset.drawingKind = drawingKind;
      button.dataset.drawingId = drawingId;
    } else if (button.dataset.drawingId !== undefined) {
      delete button.dataset.drawingId;
      delete button.dataset.drawingKind;
    }
  }
  if (cache.styleKey !== styleKey) {
    cache.styleKey = styleKey;
    applyStyle();
  }
}

export function syncMoveButton(
  button: HTMLButtonElement,
  cache: DrawingTargetCache,
  params: {
    label: string;
    shortcuts: string;
    drawingKind?: string | undefined;
    drawingId?: string | undefined;
    canMove: boolean;
    selected: boolean;
    rotation: number;
    layer: number;
    scale: number;
    region: XlsxDrawingSelection["regions"][number];
  },
): void {
  const { region, scale, rotation, layer, canMove, selected } = params;
  const left = region.clip.x * scale;
  const top = region.clip.y * scale;
  const width = region.clip.width * scale;
  const height = region.clip.height * scale;
  const zIndex = String(layer + 4);
  const outline = selected && !rotation ? "1px solid #2563eb" : "none";
  const cursor = canMove ? "move" : "default";
  const clipPath = rotation
    ? drawingHitClip(
        region.frame ?? region.rect,
        rotation,
        region.rect,
        region.clip,
        scale,
      )
    : "";
  syncDrawingTarget(
    button,
    cache,
    params.label,
    params.shortcuts,
    `${cursor}|${left}|${top}|${width}|${height}|${zIndex}|${outline}|${clipPath}`,
    () =>
      Object.assign(button.style, {
        cursor,
        left: `${left}px`,
        top: `${top}px`,
        width: `${width}px`,
        height: `${height}px`,
        zIndex,
        outline,
        clipPath,
      }),
    params.drawingKind,
    params.drawingId,
  );
}

export function syncHandleButton(
  button: HTMLButtonElement,
  cache: DrawingTargetCache,
  params: {
    label: string;
    shortcuts: string;
    x: number;
    y: number;
    size: number;
    scale: number;
    zIndex: number;
    rotate: boolean;
    rotation: number;
    handle: (typeof resizeHandles)[number];
  },
): void {
  const { x, y, size, scale, rotate, rotation, handle } = params;
  const left = Math.max(0, x * scale - size / 2);
  const top = Math.max(0, y * scale - size / 2);
  const zIndex = String(params.zIndex);
  const boxShadow = size >= 3 ? "inset 0 0 0 1px white" : "";
  // Preserve subpixel hit bounds when a pane edge leaves only a tiny grip.
  const clipPath = size < 3 ? "inset(0)" : "";
  const borderRadius = rotate ? "50%" : "";
  const cursor = rotate
    ? "grab"
    : rotation
      ? drawingRotationCursor(rotation, handle.x, handle.y)
      : handle.cursor;
  syncDrawingTarget(
    button,
    cache,
    params.label,
    params.shortcuts,
    `${left}|${top}|${size}|${zIndex}|${boxShadow}|${clipPath}|${borderRadius}|${cursor}`,
    () =>
      Object.assign(button.style, {
        left: `${left}px`,
        top: `${top}px`,
        width: `${size}px`,
        height: `${size}px`,
        zIndex,
        boxShadow,
        clipPath,
        borderRadius,
        cursor,
      }),
  );
}

export function deleteDrawingObject(
  client: XlsxClient,
  revision: number,
  sheet: string,
  target: XlsxViewport["objects"][number],
  profile: Record<string, string>,
) {
  if (target.timeline)
    return client.execute({
      operation: "editXlsxSheet",
      revision,
      sheet,
      change: { action: "deleteTimeline", name: target.timeline.name },
    });
  if (target.slicer)
    return client.execute({
      operation: "editXlsxSheet",
      revision,
      sheet,
      change: { action: "deleteSlicer", name: target.slicer.name },
    });
  const operation =
    target.kind === "picture"
      ? "deletePictureXlsx"
      : target.kind === "chart"
        ? "deleteXlsxChart"
        : "deleteShapeXlsx";
  return client.execute({ operation, revision, sheet, id: target.id, profile });
}

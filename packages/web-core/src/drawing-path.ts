import type { Canvas2D } from "./canvas-context.js";
import { pdfHairline } from "./pdf-hairline.js";
import { pdfPathStroke, pdfStroke } from "./pdf-stroke.js";
import type { StrokeMaskCache } from "./stroke-mask.js";
import { imageDeviceEdges } from "./image-clip.js";
import type {
  DrawCommand,
  DrawRect,
  DrawStyle,
  DrawingRegion,
  PathSegment,
} from "@wasmoffice/wasm/abi/drawing";
import {
  pixelClipRectangle,
  pixelRectangleFill,
  pixelRectangleStroke,
  type ClipBounds,
} from "./pdf-pixels.js";

export function applyDrawingClip(
  context: Canvas2D,
  command: Extract<DrawCommand, { op: "clipPath" | "clipRect" }>,
  deviceClips: boolean,
  previous: ClipBounds | undefined,
  backingClip?: DrawRect,
): ClipBounds | undefined {
  let rectangle: ClipBounds;
  if (command.op === "clipRect") {
    const { x, y, width, height } = backingClip ?? command.rect;
    if (!deviceClips) {
      context.beginPath();
      context.rect(x, y, width, height);
      context.clip();
      return previous;
    }
    rectangle = [x, y, x + width, y + height];
  } else if ("rectangle" in command) {
    rectangle = command.rectangle;
  } else {
    context.clip(
      drawingPath(command.path),
      command.evenOdd ? "evenodd" : "nonzero",
    );
    return previous;
  }
  const { path, bounds } = pixelClipRectangle(
    context,
    rectangle,
    deviceClips,
    command.shading,
  );
  if (bounds)
    return previous
      ? [
          Math.max(previous[0], bounds[0]),
          Math.max(previous[1], bounds[1]),
          Math.min(previous[2], bounds[2]),
          Math.min(previous[3], bounds[3]),
        ]
      : bounds;
  context.clip(
    path,
    command.op === "clipPath" && command.evenOdd ? "evenodd" : "nonzero",
  );
  return previous;
}

export function alignImageFrame(context: Canvas2D, rect: DrawRect): void {
  if (rect.width <= 0 || rect.height <= 0) return;
  const edges = imageDeviceEdges(context.getTransform(), rect);
  if (!edges) return;
  const [left, top, right, bottom] = edges;
  const a = (right - left) / rect.width;
  const d = (bottom - top) / rect.height;
  context.setTransform(a, 0, 0, d, left - a * rect.x, top - d * rect.y);
}

export function drawingPath(segments: PathSegment[], grid?: DOMMatrix): Path2D {
  const inverse = grid?.inverse();
  const point = (x: number, y: number): [number, number] => {
    if (!grid || !inverse || !Number.isFinite(inverse.a)) return [x, y];
    const device = grid.transformPoint({ x, y });
    const snapped = inverse.transformPoint({
      x: Math.trunc(device.x) + 0.5,
      y: Math.trunc(device.y) + 0.5,
    });
    return [snapped.x, snapped.y];
  };
  const path = new Path2D();
  for (const segment of segments) {
    switch (segment.op) {
      case "move":
        path.moveTo(...point(segment.x, segment.y));
        break;
      case "line":
        path.lineTo(...point(segment.x, segment.y));
        break;
      case "cubic":
        path.bezierCurveTo(
          ...point(segment.x1, segment.y1),
          ...point(segment.x2, segment.y2),
          ...point(segment.x, segment.y),
        );
        break;
      case "close":
        path.closePath();
        break;
    }
  }
  return path;
}

export function fillDrawingRectangle(
  context: Canvas2D,
  command: Extract<DrawCommand, { op: "fillRect" }>,
  alpha: number,
  pixelCenters: boolean,
  region: DrawingRegion,
  backingClip?: DrawRect,
): void {
  const fill = command.rect;
  // Compact scene operands can store the page size at float32 precision.
  const rect =
    backingClip &&
    fill.x === 0 &&
    fill.y === 0 &&
    (fill.width === region.width || fill.width === Math.fround(region.width)) &&
    (fill.height === region.height ||
      fill.height === Math.fround(region.height))
      ? { ...backingClip, color: fill.color }
      : fill;
  context.globalAlpha = alpha;
  context.fillStyle = `#${rect.color}`;
  if (
    pixelCenters ||
    command.screenFractional ||
    !pixelRectangleFill(context, rect)
  )
    context.fillRect(rect.x, rect.y, rect.width, rect.height);
}

export function strokeRectangle(
  context: Canvas2D,
  command: Extract<DrawCommand, { op: "strokeRect" }>,
  pixelCenters: boolean,
  pdf: boolean,
): void {
  const { rect } = command;
  if (pixelCenters) {
    const m = context.getTransform();
    context.save();
    try {
      context.setTransform(m.a, m.b, m.c, m.d, m.e + 0.5, m.f + 0.5);
      context.strokeRect(rect.x, rect.y, rect.width, rect.height);
    } finally {
      context.restore();
    }
  } else if (
    (command.screenFractional && !pdf) ||
    !pixelRectangleStroke(context, command, pdf)
  ) {
    context.strokeRect(rect.x, rect.y, rect.width, rect.height);
  }
}

export function applyDrawingStyle(context: Canvas2D, style: DrawStyle): void {
  context.lineCap = (["butt", "round", "square"] as const)[style.cap]!;
  context.lineJoin = (["miter", "round", "bevel"] as const)[style.join]!;
  context.miterLimit = style.miter;
  context.setLineDash(style.dash);
  context.lineDashOffset = style.dashOffset;
  context.globalCompositeOperation =
    style.blend === "normal" ? "source-over" : style.blend;
}

export function paintDrawingPath(
  context: Canvas2D,
  command: Extract<DrawCommand, { op: "path" }>,
  style: DrawStyle,
  pixelCenters: boolean,
  strokeRaster: DrawingRegion["strokeRaster"],
  strokeGridScale: number,
  pixelBudget: number,
  damage?: DrawRect,
  pathCache?: StrokeMaskCache,
): void {
  const coverageStroke = strokeRaster === "coverage";
  const fractionalStroke = strokeRaster === "fractional";
  let path: Path2D | undefined;
  const curves = command.strokeGeometry === "curve";
  if (pixelCenters) {
    const m = context.getTransform();
    context.save();
    // VCL centers antialiased vector paths on device pixels at every zoom.
    context.setTransform(m.a, m.b, m.c, m.d, m.e + 0.5, m.f + 0.5);
  }
  try {
    if (command.fill) {
      context.globalAlpha = style.fillAlpha;
      context.fillStyle = `#${command.fill}`;
      path = drawingPath(command.path);
      context.fill(path, style.evenOdd ? "evenodd" : "nonzero");
    }
    if (command.stroke) {
      context.globalAlpha = style.strokeAlpha;
      context.strokeStyle = `#${command.stroke}`;
      const hairline = command.lineWidth === 0;
      const m = command.lineWidth ? undefined : context.getTransform();
      // shortcut: nonuniform hairlines use the largest scale; use device paths if required.
      context.lineWidth = m
        ? 1 / Math.max(Math.hypot(m.a, m.b), Math.hypot(m.c, m.d))
        : command.lineWidth;
      if (
        !(
          !pixelCenters &&
          ((hairline &&
            m &&
            !curves &&
            !fractionalStroke &&
            pdfHairline(context, command.path, m)) ||
            pixelRectangleStroke(
              context,
              command,
              coverageStroke,
              false,
              command.rectangleDashes,
            ))
        ) &&
        !(
          !pixelCenters &&
          (!fractionalStroke || command.textRule || strokeGridScale > 1) &&
          pdfStroke(
            context,
            command,
            fractionalStroke,
            command.textRule ? 1 : strokeGridScale,
          )
        ) &&
        !(
          !pixelCenters &&
          !fractionalStroke &&
          pdfPathStroke(
            context,
            command.path,
            command.strokeGeometry,
            coverageStroke || (Boolean(command.fill) && !curves),
            Boolean(command.fill),
            pixelBudget,
            hairline,
            command.strokeOutline,
            command.strokeDashes,
            command.strokeBounds,
            command.strokeDashesAxisAligned,
            command.strokeNonRectangular,
            damage,
            pathCache,
          )
        )
      )
        context.stroke(
          pixelCenters && hairline
            ? drawingPath(command.path, m)
            : (path ?? drawingPath(command.path)),
        );
    }
  } finally {
    if (pixelCenters) context.restore();
  }
}

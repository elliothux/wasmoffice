import type {
  DrawCommand,
  DrawRect,
  DrawingBatch,
  DrawingRegion,
} from "@open-document/wasm/abi/drawing";
import { compileGlyphPath, type GlyphPath } from "./drawing-glyphs.js";

type Glyphs = Extract<DrawCommand, { op: "glyphs" }>;

function equal(before: DrawCommand, after: DrawCommand): boolean {
  if (before === after) return true;
  if (
    before.op === "image" &&
    after.op === "image" &&
    !before.crop &&
    !after.crop
  ) {
    const a = before.image,
      b = after.image;
    return (
      before.preservePixels === after.preservePixels &&
      a.key === b.key &&
      a.interpolate === b.interpolate &&
      a.x === b.x &&
      a.y === b.y &&
      a.width === b.width &&
      a.height === b.height
    );
  }
  return JSON.stringify(before) === JSON.stringify(after);
}

/** Bounds edits to glyphs and filled vector contours in device pixels. */
export function textDamage(
  before: DrawingRegion,
  after: DrawingRegion,
  scale: number,
  previousOutlines: DrawingBatch["outlines"],
  outlines: DrawingBatch["outlines"],
  paths: ReadonlyMap<string, GlyphPath>,
  imageUnchanged: (key: string) => boolean,
): DrawRect | undefined {
  if (
    before.width !== after.width ||
    before.height !== after.height ||
    before.glyphRaster !== after.glyphRaster ||
    before.backingClip !== after.backingClip ||
    before.deviceClips ||
    after.deviceClips ||
    before.imageSampling ||
    after.imageSampling ||
    before.strokeRaster !== after.strokeRaster ||
    after.strokeRaster === "coverage" ||
    before.glyphRaster === "coverage"
  )
    return undefined;

  // Uncropped image placements compare in constant space, including dense tile fills.
  // Keep the structural comparison budget for paths, glyphs and nested commands.
  const comparisonLimit = 4096;
  if (before.commands.length + after.commands.length > comparisonLimit) {
    let structural = 0;
    for (const region of [before, after])
      for (const command of region.commands)
        if (
          (command.op !== "image" || command.crop) &&
          ++structural > comparisonLimit
        )
          return undefined;
  }

  const sources = new Map(previousOutlines.map(({ key, path }) => [key, path]));
  for (const { key, path } of outlines) {
    if (sources.has(key) && sources.get(key) !== path) return undefined;
    sources.set(key, path);
  }
  const compiled = new Map<string, GlyphPath>();
  const outline = (key: string): GlyphPath | undefined => {
    const cached = paths.get(key) ?? compiled.get(key);
    if (cached) return cached;
    const source = sources.get(key);
    if (source === undefined) return undefined;
    const path = compileGlyphPath(source);
    compiled.set(key, path);
    return path;
  };

  let left = Infinity,
    top = Infinity,
    right = -Infinity,
    bottom = -Infinity;
  let matrix = new DOMMatrix([scale, 0, 0, scale, 0, 0]);
  const stack: DOMMatrix[] = [];
  let glyphWork = 0;
  const includePoint = (x: number, y: number) => {
    const dx = matrix.a * x + matrix.c * y + matrix.e;
    const dy = matrix.b * x + matrix.d * y + matrix.f;
    if (!Number.isFinite(dx) || !Number.isFinite(dy)) return false;
    left = Math.min(left, dx);
    top = Math.min(top, dy);
    right = Math.max(right, dx);
    bottom = Math.max(bottom, dy);
    return true;
  };
  const include = (command: Glyphs) => {
    for (const [, , stroke, sx, sy, glyphs] of command.runs) {
      if (stroke !== 0 || (glyphWork += glyphs.length) > 8192) return false;
      for (const [key, x, y] of glyphs) {
        const path = outline(key);
        if (path?.empty) continue;
        const bounds = path?.bounds;
        if (!bounds) return false;
        for (const { x: dx } of bounds) {
          for (const other of bounds) {
            if (
              !includePoint(
                command.x + x + dx * sx,
                command.y + y + other.y * sy,
              )
            )
              return false;
          }
        }
      }
    }
    return true;
  };

  let segments = 0;
  const includeFill = (path: Extract<DrawCommand, { op: "path" }>) => {
    if (path.stroke || !path.fill || (segments += path.path.length) > 8192)
      return false;
    // A cubic and its affine image stay within the hull of their control points.
    for (const segment of path.path) {
      if (segment.op === "close") continue;
      if (!includePoint(segment.x, segment.y)) return false;
      if (
        segment.op === "cubic" &&
        (!includePoint(segment.x1, segment.y1) ||
          !includePoint(segment.x2, segment.y2))
      )
        return false;
    }
    return true;
  };

  const a = before.commands,
    b = after.commands;
  let i = 0,
    j = 0;
  while (i < a.length || j < b.length) {
    const old = a[i],
      next = b[j];
    if (old?.op === "glyphs" || next?.op === "glyphs") {
      if (old?.op === "glyphs" && next?.op === "glyphs" && equal(old, next)) {
        i++;
        j++;
      } else {
        if (old?.op === "glyphs") {
          if (!include(old)) return undefined;
          i++;
        }
        if (next?.op === "glyphs") {
          if (!include(next)) return undefined;
          j++;
        }
      }
      continue;
    }
    if (!old || !next) return undefined;
    if (!equal(old, next)) {
      if (
        old.op !== "path" ||
        next.op !== "path" ||
        !includeFill(old) ||
        !includeFill(next)
      )
        return undefined;
    }
    switch (next.op) {
      case "transform": {
        const { a, b, c, d, e, f } = next.matrix;
        stack.push(matrix);
        matrix = matrix.multiply(new DOMMatrix([a, b, c, d, e, f]));
        break;
      }
      case "clipRect":
      case "clipPath":
        stack.push(matrix);
        break;
      case "restore":
        matrix = stack.pop()!;
        break;
      case "image":
        if (!imageUnchanged(next.image.key)) return undefined;
        break;
      case "fillRect":
      case "strokeRect":
      case "strokeBands":
      case "path":
      case "style":
      case "gradientRect":
      case "radialGradientRect":
        break;
      default:
        return undefined;
    }
    i++;
    j++;
  }
  if (left === Infinity) return { x: 0, y: 0, width: 0, height: 0 };
  // Leave space for device-grid snapping and antialiasing.
  const x = Math.floor(left) - 2,
    y = Math.floor(top) - 2;
  return {
    x,
    y,
    width: Math.ceil(right) + 2 - x,
    height: Math.ceil(bottom) + 2 - y,
  };
}

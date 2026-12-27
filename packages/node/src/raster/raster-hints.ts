import type {
  ClipBounds,
  DrawRect,
  DrawStyle,
  PathSegment,
  RectangleDashSpan,
} from "@wasmoffice/wasm/abi/drawing";
import { transformPoint } from "./math.js";
import type { AffineMatrix2D, RasterPathSegment } from "./path.js";

export type RasterMode = "integer" | "fractional" | "coverage";

export function normalizeRasterMode(mode: string | undefined): RasterMode {
  if (mode === "fractional") return "fractional";
  if (mode === "coverage") return "coverage";
  return "integer";
}

function aligned(m: AffineMatrix2D): boolean {
  return (m[1] === 0 && m[2] === 0) || (m[0] === 0 && m[3] === 0);
}

/** Matches `packages/web-core/src/pdf-pixels.ts` (`pixelEdges`). */
export function pixelEdges(
  min: number,
  max: number,
  pdf = false,
): [number, number] {
  let first = Math.round(min);
  let last = Math.round(max);
  if (first === last) {
    if (!pdf && min + max < first * 2) first--;
    else last++;
  }
  return [first, last];
}

function rectToSegments(
  x: number,
  y: number,
  w: number,
  h: number,
): RasterPathSegment[] {
  return [
    { op: "move", x, y },
    { op: "line", x: x + w, y },
    { op: "line", x: x + w, y: y + h },
    { op: "line", x, y: y + h },
    { op: "close" },
  ];
}

function floorImageEdge(value: number): number {
  const integer = Math.round(value);
  return Math.abs(value - integer) <= 2 * Number.EPSILON * Math.abs(value)
    ? integer
    : Math.floor(value);
}

/** Matches `packages/web-core/src/drawing-path.ts` (`alignImageFrame`). */
export function alignImageFrameMatrix(
  matrix: AffineMatrix2D,
  rect: DrawRect,
): AffineMatrix2D | undefined {
  if (
    rect.width <= 0 ||
    rect.height <= 0 ||
    matrix[1] !== 0 ||
    matrix[2] !== 0 ||
    matrix[0] <= 0 ||
    matrix[3] <= 0
  ) {
    return undefined;
  }
  const left = floorImageEdge(matrix[0] * rect.x + matrix[4]);
  const top = floorImageEdge(matrix[3] * rect.y + matrix[5]);
  const right =
    floorImageEdge(matrix[0] * (rect.x + rect.width) + matrix[4]) + 1;
  const bottom =
    floorImageEdge(matrix[3] * (rect.y + rect.height) + matrix[5]) + 1;
  if (![left, top, right, bottom].every(Number.isSafeInteger)) {
    return undefined;
  }
  const a = (right - left) / rect.width;
  const d = (bottom - top) / rect.height;
  return [a, 0, 0, d, left - a * rect.x, top - d * rect.y];
}

/** Matches `packages/web-core/src/drawing-layer.ts` (`drawingBackingClip`). */
export function drawingBackingClip(
  canvasWidth: number,
  canvasHeight: number,
  regionWidth: number,
  regionHeight: number,
  backingClip: boolean | undefined,
  matrix: AffineMatrix2D,
): DrawRect | undefined {
  const [a, b, c, d, e, f] = matrix;
  if (
    backingClip &&
    b === 0 &&
    c === 0 &&
    e === 0 &&
    f === 0 &&
    a > 0 &&
    d > 0 &&
    canvasWidth === Math.ceil(regionWidth * a) &&
    canvasHeight === Math.ceil(regionHeight * d)
  ) {
    return { x: 0, y: 0, width: canvasWidth / a, height: canvasHeight / d };
  }
  return undefined;
}

/**
 * Compute snapped glyph transform matching `packages/web-core/src/drawing-glyphs.ts`
 * lines 327-386. Returns `null` when `pixelSize` rounds the em height to 0.
 */
export function snapGlyphTransform(
  matrix: AffineMatrix2D,
  mode: RasterMode,
  pixelSize: boolean,
  upem: number,
  bounds: readonly [number, number, number, number] | null,
  strokeWidth: number,
): AffineMatrix2D | null {
  let m: AffineMatrix2D = matrix;
  if (pixelSize && m[1] === 0 && m[2] === 0) {
    const height = Math.round(Math.abs(m[3]) * upem);
    if (height === 0) return null;
    const scale = height / upem;
    m = [m[0], 0, 0, Math.sign(m[3]) * scale, m[4], m[5]];
  }
  const quarterTurn = m[0] === 0 && m[3] === 0;
  const rasterMode: RasterMode =
    quarterTurn && mode === "fractional" ? "coverage" : mode;
  const axisAligned =
    (m[1] === 0 && m[2] === 0) || (rasterMode === "coverage" && quarterTurn);
  if ((strokeWidth === 0 || pixelSize) && axisAligned) {
    const axis = quarterTurn ? 0 : 1;
    const scale = quarterTurn ? m[1] : m[3];
    const cacheHeight = bounds
      ? Math.abs(
          Math.trunc(scale * bounds[axis + 2]!) -
            Math.trunc(scale * bounds[axis]!),
        ) + 3
      : 0;
    const phases = !pixelSize && cacheHeight > 50 ? 1 : 4;
    const phasedTurn =
      rasterMode === "coverage" && quarterTurn && bounds !== null && !pixelSize;
    const e =
      rasterMode === "fractional" ||
      phasedTurn ||
      (rasterMode === "coverage" && m[1] === 0 && m[2] === 0 && !pixelSize)
        ? Math.floor(m[4] * phases + (pixelSize ? 0.5 : 0)) / phases
        : rasterMode === "coverage"
          ? m[4]
          : Math.trunc(m[4]);
    const f = pixelSize
      ? Math.floor(m[5] + 0.5)
      : rasterMode === "integer"
        ? Math.trunc(m[5])
        : Math.floor(m[5]);
    return [m[0], m[1], m[2], m[3], e, f];
  }
  return m;
}

/** Device-space rectangle stroke segments using `pdf-pixels.ts` `pixelEdges`. */
export function computeSnappedRectStroke(
  m: AffineMatrix2D,
  x: number,
  y: number,
  width: number,
  height: number,
  lineWidth: number,
  style: DrawStyle,
  pdf: boolean,
): RasterPathSegment[] | undefined {
  if (
    !(lineWidth > 0) ||
    style.dash.length > 0 ||
    (pdf && style.join === 1) ||
    style.join !== 0 ||
    style.miter < Math.SQRT2
  ) {
    return undefined;
  }
  const scale = Math.max(
    Math.abs(m[0]),
    Math.abs(m[1]),
    Math.abs(m[2]),
    Math.abs(m[3]),
  );
  const eps = scale * Number.EPSILON * 16;
  const diagonal = Math.abs(m[1]) <= eps && Math.abs(m[2]) <= eps;
  const quarter = Math.abs(m[0]) <= eps && Math.abs(m[3]) <= eps;
  const det = m[0] * m[3] - m[1] * m[2];
  if ((!diagonal && !quarter) || !det || !Number.isFinite(det) || !aligned(m)) {
    return undefined;
  }
  if (width === 0 || height === 0) return undefined;
  const p0 = transformPoint(m, x, y);
  const p1 = transformPoint(m, x + width, y + height);
  const minX = Math.min(p0.x, p1.x);
  const maxX = Math.max(p0.x, p1.x);
  const minY = Math.min(p0.y, p1.y);
  const maxY = Math.max(p0.y, p1.y);
  if (![minX, minY, maxX, maxY].every(Number.isFinite)) return undefined;
  const wx = (lineWidth * (diagonal ? Math.abs(m[0]) : Math.abs(m[2]))) / 2;
  const wy = (lineWidth * (diagonal ? Math.abs(m[3]) : Math.abs(m[1]))) / 2;
  const [left, innerLeft] = pixelEdges(minX - wx, minX + wx, pdf);
  const [innerRight, right] = pixelEdges(maxX - wx, maxX + wx, pdf);
  const [top, innerTop] = pixelEdges(minY - wy, minY + wy, pdf);
  const [innerBottom, bottom] = pixelEdges(maxY - wy, maxY + wy, pdf);
  const rawInnerX = maxX - minX - wx * 2;
  const rawInnerY = maxY - minY - wy * 2;
  if (
    (rawInnerX > 0 && wx * 2 < 0.25 && innerRight <= innerLeft) ||
    (rawInnerY > 0 && wy * 2 < 0.25 && innerBottom <= innerTop)
  ) {
    return undefined;
  }
  const segs = rectToSegments(left, top, right - left, bottom - top);
  if (innerRight > innerLeft && innerBottom > innerTop) {
    segs.push(
      ...rectToSegments(
        innerLeft,
        innerTop,
        innerRight - innerLeft,
        innerBottom - innerTop,
      ),
    );
  }
  return segs;
}

export interface SnappedPathResult {
  readonly fillSegments: RasterPathSegment[];
  readonly dashClipSegments?: RasterPathSegment[] | undefined;
}

export function computeSnappedPathRectangles(
  m: AffineMatrix2D,
  path: readonly PathSegment[],
  lineWidth: number,
  style: DrawStyle,
  strokeGeometry: string | undefined,
  pdfBase: boolean,
  preparedDashes: readonly RectangleDashSpan[] | undefined,
): SnappedPathResult | undefined {
  const open = strokeGeometry === "openRectangle";
  if (!open && strokeGeometry !== "rectangles") return undefined;
  if (open && (style.cap !== 0 || style.join !== 0)) return undefined;
  const pdf = pdfBase || open;
  const length = path.length;
  if (
    !(lineWidth > 0) ||
    !length ||
    length % 5 !== 0 ||
    (pdf && style.join === 1) ||
    style.join !== 0 ||
    style.miter < Math.SQRT2
  ) {
    return undefined;
  }
  const dashed = style.dash.length > 0;
  if ((open || dashed || !pdf) && length !== 5) return undefined;
  const scale = Math.max(
    Math.abs(m[0]),
    Math.abs(m[1]),
    Math.abs(m[2]),
    Math.abs(m[3]),
  );
  const eps = scale * Number.EPSILON * 16;
  const diagonal = Math.abs(m[1]) <= eps && Math.abs(m[2]) <= eps;
  const quarter = Math.abs(m[0]) <= eps && Math.abs(m[3]) <= eps;
  const det = m[0] * m[3] - m[1] * m[2];
  if ((!diagonal && !quarter) || !det || !Number.isFinite(det)) {
    return undefined;
  }
  const wx = (lineWidth * (diagonal ? Math.abs(m[0]) : Math.abs(m[2]))) / 2;
  const wy = (lineWidth * (diagonal ? Math.abs(m[3]) : Math.abs(m[1]))) / 2;
  const fillSegments: RasterPathSegment[] = [];
  let dashClipSegments: RasterPathSegment[] | undefined;

  for (let i = 0; i < length; i += 5) {
    const a = path[i];
    const b = path[i + 1];
    const c = path[i + 2];
    const d = path[i + 3];
    if (
      a?.op !== "move" ||
      b?.op !== "line" ||
      c?.op !== "line" ||
      d?.op !== "line"
    ) {
      return undefined;
    }
    const pts = [a, b, c, d].map((p) => transformPoint(m, p.x, p.y));
    let minX = Infinity;
    let minY = Infinity;
    let maxX = -Infinity;
    let maxY = -Infinity;
    for (const p of pts) {
      if (!Number.isFinite(p.x) || !Number.isFinite(p.y)) return undefined;
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
    }
    if (dashed) {
      if (
        !preparedDashes ||
        style.cap !== 0 ||
        style.join !== 0 ||
        style.dashOffset !== 0 ||
        style.dash.some((v) => !Number.isFinite(v) || v <= 0)
      ) {
        return undefined;
      }
      for (let edge = 0; edge < 4; edge++) {
        const p = pts[edge]!;
        const q = pts[(edge + 1) % 4]!;
        if ((p.x === q.x) === (p.y === q.y)) return undefined;
      }
      dashClipSegments = [];
      for (const [edge, edgeLen, start, end, join] of preparedDashes) {
        const p = pts[edge];
        const q = pts[(edge + 1) % 4];
        if (!p || !q || !(edgeLen > 0)) return undefined;
        if (p.x === q.x) {
          const [x0, x1] = pixelEdges(p.x - wx, p.x + wx, pdf);
          const y0 = Math.round(p.y + ((q.y - p.y) * start) / edgeLen);
          const y1 = Math.round(p.y + ((q.y - p.y) * end) / edgeLen);
          dashClipSegments.push(
            ...rectToSegments(x0, Math.min(y0, y1), x1 - x0, Math.abs(y1 - y0)),
          );
        } else {
          const [y0, y1] = pixelEdges(p.y - wy, p.y + wy, pdf);
          const x0 = Math.round(p.x + ((q.x - p.x) * start) / edgeLen);
          const x1 = Math.round(p.x + ((q.x - p.x) * end) / edgeLen);
          dashClipSegments.push(
            ...rectToSegments(Math.min(x0, x1), y0, Math.abs(x1 - x0), y1 - y0),
          );
        }
        if (join) {
          const [cx0, cx1] = pixelEdges(q.x - wx, q.x + wx, pdf);
          const [cy0, cy1] = pixelEdges(q.y - wy, q.y + wy, pdf);
          dashClipSegments.push(
            ...rectToSegments(cx0, cy0, cx1 - cx0, cy1 - cy0),
          );
        }
      }
    }
    const [left, innerLeft] = pixelEdges(minX - wx, minX + wx, pdf);
    const [innerRight, right] = pixelEdges(maxX - wx, maxX + wx, pdf);
    const [top, innerTop] = pixelEdges(minY - wy, minY + wy, pdf);
    const [innerBottom, bottom] = pixelEdges(maxY - wy, maxY + wy, pdf);
    fillSegments.push(...rectToSegments(left, top, right - left, bottom - top));
    if (innerRight > innerLeft && innerBottom > innerTop) {
      fillSegments.push(
        ...rectToSegments(
          innerLeft,
          innerTop,
          innerRight - innerLeft,
          innerBottom - innerTop,
        ),
      );
    }
  }
  return { fillSegments, dashClipSegments };
}

export function boundsIntersectClip(
  m: AffineMatrix2D,
  bounds: ClipBounds,
  clip: readonly [number, number, number, number],
): boolean {
  const corners = [
    transformPoint(m, bounds[0], bounds[1]),
    transformPoint(m, bounds[2], bounds[1]),
    transformPoint(m, bounds[2], bounds[3]),
    transformPoint(m, bounds[0], bounds[3]),
  ];
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  for (const pt of corners) {
    if (!Number.isFinite(pt.x) || !Number.isFinite(pt.y)) return true;
    if (pt.x < minX) minX = pt.x;
    if (pt.y < minY) minY = pt.y;
    if (pt.x > maxX) maxX = pt.x;
    if (pt.y > maxY) maxY = pt.y;
  }
  return (
    Math.ceil(maxX) > clip[0] &&
    Math.floor(minX) < clip[2] &&
    Math.ceil(maxY) > clip[1] &&
    Math.floor(minY) < clip[3]
  );
}

/** Snap an axis-aligned 2-point text rule (underline/strikethrough) to device pixel edges. */
export function computeSnappedTextRule(
  m: AffineMatrix2D,
  path: readonly PathSegment[],
  lineWidth: number,
): RasterPathSegment[] | undefined {
  if (!(lineWidth > 0) || path.length !== 2) return undefined;
  const a = path[0];
  const b = path[1];
  if (a?.op !== "move" || b?.op !== "line") return undefined;
  const p0 = transformPoint(m, a.x, a.y);
  const p1 = transformPoint(m, b.x, b.y);
  if (![p0.x, p0.y, p1.x, p1.y].every(Number.isFinite)) return undefined;
  if (Math.abs(p0.y - p1.y) <= 1e-6 && p0.x !== p1.x) {
    const wy = (lineWidth * Math.hypot(m[2], m[3])) / 2;
    const [top, bottom] = pixelEdges(p0.y - wy, p0.y + wy, false);
    const left = Math.min(p0.x, p1.x);
    const right = Math.max(p0.x, p1.x);
    return rectToSegments(left, top, right - left, bottom - top);
  }
  if (Math.abs(p0.x - p1.x) <= 1e-6 && p0.y !== p1.y) {
    const wx = (lineWidth * Math.hypot(m[0], m[1])) / 2;
    const [left, right] = pixelEdges(p0.x - wx, p0.x + wx, false);
    const top = Math.min(p0.y, p1.y);
    const bottom = Math.max(p0.y, p1.y);
    return rectToSegments(left, top, right - left, bottom - top);
  }
  return undefined;
}

import { DocumentError } from "@wasmoffice/wasm";
import type { GradientStop, PathSegment } from "@wasmoffice/wasm/abi/drawing";

export type RasterPathSegment =
  | PathSegment
  | {
      readonly op: "quadratic";
      readonly x1: number;
      readonly y1: number;
      readonly x: number;
      readonly y: number;
    };

export interface Point2D {
  readonly x: number;
  readonly y: number;
}

export interface PolygonContour {
  readonly points: readonly Point2D[];
  readonly closed: boolean;
}

export type AffineMatrix2D = readonly [
  number,
  number,
  number,
  number,
  number,
  number,
];
export type FillRule = "nonzero" | "evenodd";

export interface StrokeOptions {
  readonly lineWidth: number;
  readonly cap?: number | undefined;
  readonly join?: number | undefined;
  readonly miterLimit?: number | undefined;
  readonly dash?: readonly number[] | undefined;
  readonly dashOffset?: number | undefined;
}

export interface ParsedGradientStop {
  readonly position: number;
  readonly r: number;
  readonly g: number;
  readonly b: number;
  readonly a: number;
}

const IDENTITY_MATRIX: AffineMatrix2D = [1, 0, 0, 1, 0, 0];

function clampByte(value: number): number {
  return value <= 0 ? 0 : value >= 255 ? 255 : Math.round(value);
}

function parseRgbPart(token: string): number {
  const t = token.trim();
  if (t.endsWith("%")) {
    const p = Number.parseFloat(t.slice(0, -1));
    if (!Number.isFinite(p))
      throw new Error(`Invalid color percentage: ${token}`);
    return clampByte((p / 100) * 255);
  }
  const n = Number.parseFloat(t);
  if (!Number.isFinite(n)) throw new Error(`Invalid color channel: ${token}`);
  return clampByte(n);
}

function parseAlphaPart(token: string): number {
  const t = token.trim();
  if (t.endsWith("%")) {
    const p = Number.parseFloat(t.slice(0, -1));
    if (!Number.isFinite(p))
      throw new Error(`Invalid alpha percentage: ${token}`);
    return clampByte((p / 100) * 255);
  }
  const n = Number.parseFloat(t);
  if (!Number.isFinite(n)) throw new Error(`Invalid alpha value: ${token}`);
  return clampByte(n * 255);
}

/** Parse CSS color strings (#rgb, #rrggbb, #rrggbbaa, bare hex, rgb/rgba, named). */
export function parseCssColor(color: string): [number, number, number, number] {
  const raw = color.trim();
  const lower = raw.toLowerCase();
  if (lower === "transparent") return [0, 0, 0, 0];
  if (lower === "black") return [0, 0, 0, 255];
  if (lower === "white") return [255, 255, 255, 255];

  const hex = lower.startsWith("#") ? lower.slice(1) : lower;
  if (/^[0-9a-f]{3}$/.test(hex)) {
    return [
      Number.parseInt(hex[0]!, 16) * 17,
      Number.parseInt(hex[1]!, 16) * 17,
      Number.parseInt(hex[2]!, 16) * 17,
      255,
    ];
  }
  if (/^[0-9a-f]{4}$/.test(hex) && lower.startsWith("#")) {
    return [
      Number.parseInt(hex[0]!, 16) * 17,
      Number.parseInt(hex[1]!, 16) * 17,
      Number.parseInt(hex[2]!, 16) * 17,
      Number.parseInt(hex[3]!, 16) * 17,
    ];
  }
  if (/^[0-9a-f]{6}$/.test(hex)) {
    return [
      Number.parseInt(hex.slice(0, 2), 16),
      Number.parseInt(hex.slice(2, 4), 16),
      Number.parseInt(hex.slice(4, 6), 16),
      255,
    ];
  }
  if (/^[0-9a-f]{8}$/.test(hex)) {
    return [
      Number.parseInt(hex.slice(0, 2), 16),
      Number.parseInt(hex.slice(2, 4), 16),
      Number.parseInt(hex.slice(4, 6), 16),
      Number.parseInt(hex.slice(6, 8), 16),
    ];
  }

  const fnMatch = /^rgba?\((.+)\)$/i.exec(raw);
  if (fnMatch) {
    const inner = fnMatch[1]!.trim();
    let rgbParts: string[];
    let alphaPart: string | undefined;
    if (inner.includes(",")) {
      const parts = inner.split(",");
      if (parts.length !== 3 && parts.length !== 4)
        throw new Error(`Invalid CSS rgb/rgba: ${color}`);
      rgbParts = parts.slice(0, 3);
      alphaPart = parts[3];
    } else {
      const slash = inner.split("/");
      if (slash.length > 2) throw new Error(`Invalid CSS rgb/rgba: ${color}`);
      rgbParts = slash[0]!.trim().split(/\s+/);
      if (rgbParts.length !== 3)
        throw new Error(`Invalid CSS rgb/rgba: ${color}`);
      alphaPart = slash[1];
    }
    return [
      parseRgbPart(rgbParts[0]!),
      parseRgbPart(rgbParts[1]!),
      parseRgbPart(rgbParts[2]!),
      alphaPart !== undefined ? parseAlphaPart(alphaPart) : 255,
    ];
  }
  throw new Error(`Unsupported CSS color: ${color}`);
}

const SVG_TOKEN = /[MLHVQCZmlhvqcz]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?/g;
const SVG_ARITY: Readonly<Record<string, number>> = {
  M: 2,
  m: 2,
  L: 2,
  l: 2,
  H: 1,
  h: 1,
  V: 1,
  v: 1,
  Q: 4,
  q: 4,
  C: 6,
  c: 6,
};

/** Parse an SVG path string (M/m/L/l/H/h/V/v/Q/q/C/c/Z/z) into RasterPathSegment[]. */
export function parseSvgPath(source: string): RasterPathSegment[] {
  const trimmed = source.trim();
  if (!trimmed) return [];
  const tokens = trimmed.match(SVG_TOKEN);
  if (!tokens || tokens.length === 0)
    throw new Error(`Invalid SVG path: ${source.slice(0, 64)}`);

  const segments: RasterPathSegment[] = [];
  let index = 0,
    cmd = "",
    cx = 0,
    cy = 0,
    sx = 0,
    sy = 0;

  while (index < tokens.length) {
    const token = tokens[index]!;
    if (/^[MLHVQCZmlhvqcz]$/.test(token)) {
      cmd = token;
      index++;
      if (cmd === "Z" || cmd === "z") {
        segments.push({ op: "close" });
        cx = sx;
        cy = sy;
        cmd = "";
        continue;
      }
      if (index >= tokens.length) break;
    } else if (!cmd) {
      throw new Error(
        `Unexpected number without SVG command at token ${index}`,
      );
    }

    const arity = SVG_ARITY[cmd];
    if (!arity || index + arity > tokens.length)
      throw new Error(`Invalid SVG command "${cmd}" at ${index}`);
    const v: number[] = [];
    for (let i = 0; i < arity; i++) {
      const n = Number(tokens[index + i]!);
      if (!Number.isFinite(n))
        throw new Error(`Invalid SVG argument: ${tokens[index + i]}`);
      v.push(n);
    }
    index += arity;

    if (cmd === "M" || cmd === "m") {
      cx = cmd === "M" ? v[0]! : cx + v[0]!;
      cy = cmd === "M" ? v[1]! : cy + v[1]!;
      sx = cx;
      sy = cy;
      segments.push({ op: "move", x: cx, y: cy });
      cmd = cmd === "M" ? "L" : "l";
    } else if (cmd === "L" || cmd === "l") {
      cx = cmd === "L" ? v[0]! : cx + v[0]!;
      cy = cmd === "L" ? v[1]! : cy + v[1]!;
      segments.push({ op: "line", x: cx, y: cy });
    } else if (cmd === "H" || cmd === "h") {
      cx = cmd === "H" ? v[0]! : cx + v[0]!;
      segments.push({ op: "line", x: cx, y: cy });
    } else if (cmd === "V" || cmd === "v") {
      cy = cmd === "V" ? v[0]! : cy + v[0]!;
      segments.push({ op: "line", x: cx, y: cy });
    } else if (cmd === "Q" || cmd === "q") {
      const rel = cmd === "q";
      const x1 = rel ? cx + v[0]! : v[0]!,
        y1 = rel ? cy + v[1]! : v[1]!;
      cx = rel ? cx + v[2]! : v[2]!;
      cy = rel ? cy + v[3]! : v[3]!;
      segments.push({ op: "quadratic", x1, y1, x: cx, y: cy });
    } else if (cmd === "C" || cmd === "c") {
      const rel = cmd === "c";
      const x1 = rel ? cx + v[0]! : v[0]!,
        y1 = rel ? cy + v[1]! : v[1]!;
      const x2 = rel ? cx + v[2]! : v[2]!,
        y2 = rel ? cy + v[3]! : v[3]!;
      cx = rel ? cx + v[4]! : v[4]!;
      cy = rel ? cy + v[5]! : v[5]!;
      segments.push({ op: "cubic", x1, y1, x2, y2, x: cx, y: cy });
    }
  }
  return segments;
}

function applyM(m: AffineMatrix2D, x: number, y: number): Point2D {
  return { x: m[0] * x + m[2] * y + m[4], y: m[1] * x + m[3] * y + m[5] };
}

const MAX_FLATTEN_POINTS = 131_072;

function pushFlattenedPoint(
  out: Point2D[],
  pt: Point2D,
  budget: { remaining: number },
): void {
  if (budget.remaining <= 0) {
    throw new DocumentError(
      "limit-exceeded",
      `Path flattening exceeded ${MAX_FLATTEN_POINTS} vertex limit`,
      "",
      -1,
      "draw",
    );
  }
  budget.remaining--;
  out.push(pt);
}

function pointWithinChordFlatness(
  p: Point2D,
  p0: Point2D,
  p3: Point2D,
  dx: number,
  dy: number,
  chordSq: number,
  tolSq: number,
): boolean {
  const vx = p.x - p0.x;
  const vy = p.y - p0.y;
  if (chordSq <= 1e-12) {
    return vx * vx + vy * vy <= tolSq;
  }
  const proj = vx * dx + vy * dy;
  if (proj < 0) {
    return vx * vx + vy * vy <= tolSq;
  }
  if (proj > chordSq) {
    const ex = p.x - p3.x;
    const ey = p.y - p3.y;
    return ex * ex + ey * ey <= tolSq;
  }
  const cross = vx * dy - vy * dx;
  return cross * cross <= tolSq * chordSq;
}

function flattenCubic(
  p0: Point2D,
  p1: Point2D,
  p2: Point2D,
  p3: Point2D,
  tolSq: number,
  out: Point2D[],
  depth: number,
  budget: { remaining: number },
): void {
  if (depth >= 10) {
    pushFlattenedPoint(out, p3, budget);
    return;
  }
  const dx = p3.x - p0.x;
  const dy = p3.y - p0.y;
  const chordSq = dx * dx + dy * dy;
  if (
    pointWithinChordFlatness(p1, p0, p3, dx, dy, chordSq, tolSq) &&
    pointWithinChordFlatness(p2, p0, p3, dx, dy, chordSq, tolSq)
  ) {
    pushFlattenedPoint(out, p3, budget);
    return;
  }
  const p01 = { x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5 };
  const p12 = { x: (p1.x + p2.x) * 0.5, y: (p1.y + p2.y) * 0.5 };
  const p23 = { x: (p2.x + p3.x) * 0.5, y: (p2.y + p3.y) * 0.5 };
  const p012 = { x: (p01.x + p12.x) * 0.5, y: (p01.y + p12.y) * 0.5 };
  const p123 = { x: (p12.x + p23.x) * 0.5, y: (p12.y + p23.y) * 0.5 };
  const mid = { x: (p012.x + p123.x) * 0.5, y: (p012.y + p123.y) * 0.5 };
  flattenCubic(p0, p01, p012, mid, tolSq, out, depth + 1, budget);
  flattenCubic(mid, p123, p23, p3, tolSq, out, depth + 1, budget);
}

/** Adaptively flatten path segments (including curves) into 2D polygon contours. */
export function flattenPath(
  segments: readonly RasterPathSegment[],
  matrix: AffineMatrix2D = IDENTITY_MATRIX,
  flatness = 0.25,
): PolygonContour[] {
  const contours: PolygonContour[] = [];
  let pts: Point2D[] = [],
    closed = false,
    afterClose = false;
  let start: Point2D | undefined, current: Point2D | undefined;
  const tolSq = Math.max(1e-4, flatness * flatness);
  const budget = { remaining: MAX_FLATTEN_POINTS };
  const flush = () => {
    if (pts.length > 0 && !afterClose) {
      contours.push({ points: pts, closed });
    }
    pts = [];
    closed = false;
    afterClose = false;
  };

  for (const seg of segments) {
    if (seg.op === "move") {
      flush();
      const pt = applyM(matrix, seg.x, seg.y);
      if (Number.isFinite(pt.x) && Number.isFinite(pt.y)) {
        pushFlattenedPoint(pts, pt, budget);
        start = current = pt;
      } else {
        start = current = undefined;
      }
    } else if (seg.op === "close") {
      if (pts.length > 0 && !afterClose) {
        closed = true;
        flush();
        if (start) {
          pushFlattenedPoint(pts, start, budget);
          current = start;
          afterClose = true;
        }
      }
    } else if (current) {
      const end = applyM(matrix, seg.x, seg.y);
      if (!Number.isFinite(end.x) || !Number.isFinite(end.y)) continue;
      afterClose = false;
      if (seg.op === "line") {
        pushFlattenedPoint(pts, end, budget);
      } else if (seg.op === "quadratic") {
        const q1 = applyM(matrix, seg.x1, seg.y1);
        const c1 = {
          x: current.x + ((q1.x - current.x) * 2) / 3,
          y: current.y + ((q1.y - current.y) * 2) / 3,
        };
        const c2 = {
          x: end.x + ((q1.x - end.x) * 2) / 3,
          y: end.y + ((q1.y - end.y) * 2) / 3,
        };
        flattenCubic(current, c1, c2, end, tolSq, pts, 0, budget);
      } else if (seg.op === "cubic") {
        flattenCubic(
          current,
          applyM(matrix, seg.x1, seg.y1),
          applyM(matrix, seg.x2, seg.y2),
          end,
          tolSq,
          pts,
          0,
          budget,
        );
      }
      current = end;
    }
  }
  flush();
  return contours;
}

interface ScanEdge {
  readonly ax: number;
  readonly ay: number;
  readonly by: number;
  readonly invSlope: number;
  readonly dir: 1 | -1;
}

/** Rasterize polygons with 4x vertical supersampling and analytical horizontal coverage. */
export function rasterizePolygons(
  contours: readonly PolygonContour[],
  clipBounds: readonly [number, number, number, number],
  fillRule: FillRule,
  onSpan: (
    y: number,
    xStart: number,
    coverage: Float32Array,
    length: number,
  ) => void,
): void {
  const [clipLeft, clipTop, clipRight, clipBottom] = clipBounds;
  if (clipRight <= clipLeft || clipBottom <= clipTop) return;

  const edges: ScanEdge[] = [];
  let minX = Infinity,
    minY = Infinity,
    maxX = -Infinity,
    maxY = -Infinity;
  for (const contour of contours) {
    const pts = contour.points;
    const len = pts.length;
    if (len < 2) continue;
    for (let i = 0; i < len; i++) {
      const a = pts[i]!,
        b = pts[(i + 1) % len]!;
      if (
        !Number.isFinite(a.x) ||
        !Number.isFinite(a.y) ||
        !Number.isFinite(b.x) ||
        !Number.isFinite(b.y) ||
        a.y === b.y
      )
        continue;
      if (a.x < minX) minX = a.x;
      if (a.x > maxX) maxX = a.x;
      if (b.x < minX) minX = b.x;
      if (b.x > maxX) maxX = b.x;
      if (a.y < minY) minY = a.y;
      if (a.y > maxY) maxY = a.y;
      if (b.y < minY) minY = b.y;
      if (b.y > maxY) maxY = b.y;
      edges.push(
        a.y < b.y
          ? {
              ax: a.x,
              ay: a.y,
              by: b.y,
              invSlope: (b.x - a.x) / (b.y - a.y),
              dir: 1,
            }
          : {
              ax: b.x,
              ay: b.y,
              by: a.y,
              invSlope: (a.x - b.x) / (a.y - b.y),
              dir: -1,
            },
      );
    }
  }
  if (edges.length === 0) return;

  const xStart = Math.max(clipLeft, Math.floor(minX));
  const xEnd = Math.min(clipRight, Math.ceil(maxX));
  const yStart = Math.max(clipTop, Math.floor(minY));
  const yEnd = Math.min(clipBottom, Math.ceil(maxY));
  const rowWidth = xEnd - xStart;
  if (rowWidth <= 0 || yEnd <= yStart) return;

  edges.sort((e1, e2) => e1.ay - e2.ay);
  const active: ScanEdge[] = [];
  let nextEdge = 0;
  const crossings: { x: number; dir: 1 | -1 }[] = [];
  const rowCov = new Float32Array(rowWidth);
  const evenOdd = fillRule === "evenodd";

  for (let y = yStart; y < yEnd; y++) {
    rowCov.fill(0);
    let anyHit = false;
    for (let sub = 0; sub < 4; sub++) {
      const scanY = y + (sub + 0.5) * 0.25;
      while (nextEdge < edges.length && edges[nextEdge]!.ay <= scanY) {
        const e = edges[nextEdge++]!;
        if (e.by > scanY) active.push(e);
      }
      let write = 0;
      crossings.length = 0;
      for (let i = 0; i < active.length; i++) {
        const e = active[i]!;
        if (e.by <= scanY) continue;
        active[write++] = e;
        crossings.push({ x: e.ax + (scanY - e.ay) * e.invSlope, dir: e.dir });
      }
      active.length = write;
      if (crossings.length < 2) continue;
      crossings.sort((a, b) => a.x - b.x);

      let winding = 0,
        prevX = crossings[0]!.x;
      for (let i = 0; i < crossings.length; i++) {
        const c = crossings[i]!;
        const inside = evenOdd ? (winding & 1) !== 0 : winding !== 0;
        if (inside && c.x > prevX) {
          const cx0 = Math.max(xStart, prevX),
            cx1 = Math.min(xEnd, c.x);
          if (cx1 > cx0) {
            anyHit = true;
            const px0 = Math.floor(cx0),
              px1 = Math.floor(cx1);
            if (px0 === px1) {
              rowCov[px0 - xStart]! += (cx1 - cx0) * 0.25;
            } else {
              rowCov[px0 - xStart]! += (px0 + 1 - cx0) * 0.25;
              for (let px = px0 + 1; px < px1; px++)
                rowCov[px - xStart]! += 0.25;
              if (px1 < xEnd && cx1 > px1)
                rowCov[px1 - xStart]! += (cx1 - px1) * 0.25;
            }
          }
        }
        winding += c.dir;
        prevX = c.x;
      }
    }
    if (anyHit) onSpan(y, xStart, rowCov, rowWidth);
  }
}

function ensureCcw(points: Point2D[]): PolygonContour {
  let area = 0;
  for (let i = 0; i < points.length; i++) {
    const a = points[i]!,
      b = points[(i + 1) % points.length]!;
    area += a.x * b.y - b.x * a.y;
  }
  if (area < 0) points.reverse();
  return { points, closed: true };
}

function emitArc(
  out: PolygonContour[],
  c: Point2D,
  r: number,
  a0: number,
  sweep: number,
  center: boolean,
): void {
  const steps = Math.max(
    4,
    Math.ceil(Math.abs(sweep) * Math.max(2, Math.sqrt(r) * 2)),
  );
  const pts: Point2D[] = center ? [c] : [];
  for (let i = 0; i <= steps; i++) {
    const a = a0 + (sweep * i) / steps;
    pts.push({ x: c.x + Math.cos(a) * r, y: c.y + Math.sin(a) * r });
  }
  out.push(ensureCcw(pts));
}

function applyDash(
  contours: readonly PolygonContour[],
  dash: readonly number[],
  dashOffset: number,
): PolygonContour[] {
  const clean = dash.filter((v) => Number.isFinite(v) && v >= 0);
  if (clean.every((v) => v === 0)) return [...contours];
  const pattern = clean.length % 2 === 1 ? [...clean, ...clean] : clean;
  const total = pattern.reduce((a, b) => a + b, 0);
  if (total <= 0) return [...contours];
  let skip = ((dashOffset % total) + total) % total;
  let patIdx = 0,
    rem = pattern[0]!;
  while (skip > 0) {
    if (skip < rem) {
      rem -= skip;
      skip = 0;
    } else {
      skip -= rem;
      patIdx = (patIdx + 1) % pattern.length;
      rem = pattern[patIdx]!;
    }
  }

  const out: PolygonContour[] = [];
  for (const contour of contours) {
    const pts = contour.points;
    if (pts.length < 2) continue;
    const segCount = contour.closed ? pts.length : pts.length - 1;
    let active: Point2D[] | undefined =
      patIdx % 2 === 0 ? [pts[0]!] : undefined;
    let curIdx = patIdx,
      curRem = rem;
    for (let i = 0; i < segCount; i++) {
      const a = pts[i]!,
        b = pts[(i + 1) % pts.length]!;
      const len = Math.hypot(b.x - a.x, b.y - a.y);
      if (len <= 1e-9) continue;
      let pos = 0;
      while (pos < len - 1e-9) {
        const step = Math.min(curRem, len - pos);
        const nextPos = pos + step;
        const p1 = {
          x: a.x + ((b.x - a.x) * nextPos) / len,
          y: a.y + ((b.y - a.y) * nextPos) / len,
        };
        if (curIdx % 2 === 0) {
          if (!active)
            active = [
              {
                x: a.x + ((b.x - a.x) * pos) / len,
                y: a.y + ((b.y - a.y) * pos) / len,
              },
            ];
          active.push(p1);
        }
        pos = nextPos;
        curRem -= step;
        if (curRem <= 1e-9) {
          if (curIdx % 2 === 0 && active && active.length >= 2)
            out.push({ points: active, closed: false });
          active = undefined;
          curIdx = (curIdx + 1) % pattern.length;
          curRem = pattern[curIdx]!;
        }
      }
    }
    if (active && active.length >= 2)
      out.push({ points: active, closed: false });
  }
  return out;
}

/** Expand polyline contours into CCW filled polygons for width, caps, joins, and dashes. */
export function expandStrokePolygons(
  contours: readonly PolygonContour[],
  options: StrokeOptions,
): PolygonContour[] {
  const hw = options.lineWidth * 0.5;
  if (!(hw > 0) || !Number.isFinite(hw)) return [];
  const cap = options.cap ?? 0,
    join = options.join ?? 0,
    miterLimit = options.miterLimit ?? 10;
  const list =
    options.dash && options.dash.length > 0
      ? applyDash(contours, options.dash, options.dashOffset ?? 0)
      : contours;
  const out: PolygonContour[] = [];

  for (const contour of list) {
    const pts = contour.points;
    if (pts.length === 0) continue;
    const segs: {
      a: Point2D;
      b: Point2D;
      ux: number;
      uy: number;
      nx: number;
      ny: number;
    }[] = [];
    const count = contour.closed ? pts.length : pts.length - 1;
    for (let i = 0; i < count; i++) {
      const a = pts[i]!,
        b = pts[(i + 1) % pts.length]!;
      const len = Math.hypot(b.x - a.x, b.y - a.y);
      if (len <= 1e-9 || !Number.isFinite(len)) continue;
      const ux = (b.x - a.x) / len,
        uy = (b.y - a.y) / len;
      segs.push({ a, b, ux, uy, nx: -uy, ny: ux });
    }
    if (segs.length === 0) {
      const p = pts[0]!;
      if (cap === 1) emitArc(out, p, hw, 0, Math.PI * 2, false);
      else if (cap === 2) {
        out.push(
          ensureCcw([
            { x: p.x - hw, y: p.y - hw },
            { x: p.x + hw, y: p.y - hw },
            { x: p.x + hw, y: p.y + hw },
            { x: p.x - hw, y: p.y + hw },
          ]),
        );
      }
      continue;
    }
    for (const s of segs) {
      const nx = s.nx * hw,
        ny = s.ny * hw;
      out.push(
        ensureCcw([
          { x: s.a.x + nx, y: s.a.y + ny },
          { x: s.a.x - nx, y: s.a.y - ny },
          { x: s.b.x - nx, y: s.b.y - ny },
          { x: s.b.x + nx, y: s.b.y + ny },
        ]),
      );
    }
    const joinCount = contour.closed ? segs.length : segs.length - 1;
    for (let i = 0; i < joinCount; i++) {
      const s0 = segs[i]!,
        s1 = segs[(i + 1) % segs.length]!,
        p = s0.b;
      const cross = s0.ux * s1.uy - s0.uy * s1.ux,
        dot = s0.ux * s1.ux + s0.uy * s1.uy;
      if (Math.abs(cross) <= 1e-7 && dot > 0) continue;
      const sign = cross >= 0 ? -1 : 1;
      const oax = s0.nx * sign,
        oay = s0.ny * sign,
        obx = s1.nx * sign,
        oby = s1.ny * sign;
      const pA = { x: p.x + oax * hw, y: p.y + oay * hw },
        pB = { x: p.x + obx * hw, y: p.y + oby * hw };
      if (join === 1) {
        const a0 = Math.atan2(oay, oax);
        let sweep = Math.atan2(oby, obx) - a0;
        if (sign < 0 && sweep < 0) sweep += Math.PI * 2;
        if (sign > 0 && sweep > 0) sweep -= Math.PI * 2;
        emitArc(out, p, hw, a0, sweep, true);
        continue;
      }
      if (join === 0 && dot > -1 + 1e-7) {
        const cosHalf = Math.sqrt(Math.max(0, (1 + dot) * 0.5));
        if (cosHalf > 1e-7 && 1 / cosHalf <= miterLimit) {
          const d = 1 + dot;
          out.push(
            ensureCcw([
              p,
              pA,
              {
                x: p.x + ((oax + obx) / d) * hw,
                y: p.y + ((oay + oby) / d) * hw,
              },
              pB,
            ]),
          );
          continue;
        }
      }
      if (Math.abs(cross) > 1e-7) out.push(ensureCcw([p, pA, pB]));
    }
    if (!contour.closed) {
      const f = segs[0]!,
        l = segs[segs.length - 1]!;
      if (cap === 2) {
        out.push(
          ensureCcw([
            { x: f.a.x + f.nx * hw, y: f.a.y + f.ny * hw },
            { x: f.a.x - f.nx * hw, y: f.a.y - f.ny * hw },
            {
              x: f.a.x - f.ux * hw - f.nx * hw,
              y: f.a.y - f.uy * hw - f.ny * hw,
            },
            {
              x: f.a.x - f.ux * hw + f.nx * hw,
              y: f.a.y - f.uy * hw + f.ny * hw,
            },
          ]),
        );
        out.push(
          ensureCcw([
            { x: l.b.x + l.nx * hw, y: l.b.y + l.ny * hw },
            { x: l.b.x - l.nx * hw, y: l.b.y - l.ny * hw },
            {
              x: l.b.x + l.ux * hw - l.nx * hw,
              y: l.b.y + l.uy * hw - l.ny * hw,
            },
            {
              x: l.b.x + l.ux * hw + l.nx * hw,
              y: l.b.y + l.uy * hw + l.ny * hw,
            },
          ]),
        );
      } else if (cap === 1) {
        emitArc(out, f.a, hw, Math.atan2(f.ny, f.nx), Math.PI, true);
        emitArc(out, l.b, hw, Math.atan2(-l.ny, -l.nx), Math.PI, true);
      }
    }
  }
  return out;
}

export function parseGradientStops(
  stops: readonly GradientStop[],
): ParsedGradientStop[] {
  return stops.map((s) => {
    const [r, g, b] = parseCssColor(s.color);
    return { position: s.position, r, g, b, a: clampByte(s.opacity * 255) };
  });
}

export function interpolateGradientStops(
  stops: readonly ParsedGradientStop[],
  t: number,
): [number, number, number, number] {
  if (stops.length === 0) return [0, 0, 0, 0];
  const clamped = t <= 0 ? 0 : t >= 1 ? 1 : t;
  const first = stops[0]!;
  if (clamped <= first.position) return [first.r, first.g, first.b, first.a];
  for (let i = 1; i < stops.length; i++) {
    const prev = stops[i - 1]!,
      curr = stops[i]!;
    if (clamped <= curr.position) {
      const span = curr.position - prev.position;
      const f = span <= 1e-9 ? 1 : (clamped - prev.position) / span;
      return [
        Math.round(prev.r + (curr.r - prev.r) * f),
        Math.round(prev.g + (curr.g - prev.g) * f),
        Math.round(prev.b + (curr.b - prev.b) * f),
        Math.round(prev.a + (curr.a - prev.a) * f),
      ];
    }
  }
  const last = stops[stops.length - 1]!;
  return [last.r, last.g, last.b, last.a];
}

export function sampleLinearGradient(
  stops: readonly ParsedGradientStop[],
  x0: number,
  y0: number,
  x1: number,
  y1: number,
  px: number,
  py: number,
): [number, number, number, number] {
  const dx = x1 - x0,
    dy = y1 - y0,
    lenSq = dx * dx + dy * dy;
  if (lenSq <= 1e-12) return interpolateGradientStops(stops, 0);
  return interpolateGradientStops(
    stops,
    ((px - x0) * dx + (py - y0) * dy) / lenSq,
  );
}

export function sampleRadialGradient(
  stops: readonly ParsedGradientStop[],
  circles: readonly [number, number, number, number, number, number],
  px: number,
  py: number,
): [number, number, number, number] {
  const [x0, y0, r0, x1, y1, r1] = circles;
  const dx = x1 - x0,
    dy = y1 - y0,
    dr = r1 - r0,
    px0 = px - x0,
    py0 = py - y0;
  const a = dx * dx + dy * dy - dr * dr;
  const b = -2 * (px0 * dx + py0 * dy + r0 * dr);
  const c = px0 * px0 + py0 * py0 - r0 * r0;
  if (Math.abs(a) <= 1e-12) {
    if (Math.abs(b) <= 1e-12) return [0, 0, 0, 0];
    const t = -c / b;
    return r0 + t * dr >= 0 ? interpolateGradientStops(stops, t) : [0, 0, 0, 0];
  }
  const disc = b * b - 4 * a * c;
  if (disc < 0) return [0, 0, 0, 0];
  const s = Math.sqrt(disc);
  const t1 = Math.max((-b + s) / (2 * a), (-b - s) / (2 * a));
  const t2 = Math.min((-b + s) / (2 * a), (-b - s) / (2 * a));
  if (r0 + t1 * dr >= 0) return interpolateGradientStops(stops, t1);
  if (r0 + t2 * dr >= 0) return interpolateGradientStops(stops, t2);
  return [0, 0, 0, 0];
}

/**
 * Pure-TS SVG path (`d`) and points (`polyline`/`polygon`) converter into
 * normalized DrawingML `a:custGeom` command lists.
 */

import type { DeckCustomPathCommand } from "./spec-types.js";

export interface SvgPointTransform {
  readonly tx: number;
  readonly ty: number;
  readonly sx: number;
  readonly sy: number;
}

export interface ParsedCustomShapeGeometry {
  readonly x: number;
  readonly y: number;
  readonly w: number;
  readonly h: number;
  readonly pathWidth: number;
  readonly pathHeight: number;
  readonly commands: DeckCustomPathCommand[];
}

interface RawPoint {
  readonly x: number;
  readonly y: number;
}

type RawCmd =
  | { readonly op: "moveTo" | "lineTo"; readonly x: number; readonly y: number }
  | {
      readonly op: "quadTo";
      readonly cx: number;
      readonly cy: number;
      readonly x: number;
      readonly y: number;
    }
  | {
      readonly op: "cubicTo";
      readonly c1x: number;
      readonly c1y: number;
      readonly c2x: number;
      readonly c2y: number;
      readonly x: number;
      readonly y: number;
    }
  | { readonly op: "close" };

const PATH_TOKEN_RE =
  /[MmLlHhVvCcSsQqTtAaZz]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?/g;
const MAX_COMMANDS = 2048;
const COORD_SCALE = 100;

function isCmdLetter(token: string): boolean {
  return token.length === 1 && /^[MmLlHhVvCcSsQqTtAaZz]$/.test(token);
}

function clampFinite(value: number): number {
  return Number.isFinite(value) ? value : 0;
}

/**
 * Convert an SVG elliptical arc segment from `(x1, y1)` to `(x2, y2)` into
 * cubic Bézier curves (W3C SVG 1.1 Appendix F.6.5 / F.6.6).
 */
function arcToCubics(
  x1: number,
  y1: number,
  rawRx: number,
  rawRy: number,
  xAxisRotationDeg: number,
  largeArcFlag: number,
  sweepFlag: number,
  x2: number,
  y2: number,
): RawCmd[] {
  if (Math.abs(x1 - x2) < 1e-6 && Math.abs(y1 - y2) < 1e-6) return [];
  let rx = Math.abs(rawRx);
  let ry = Math.abs(rawRy);
  if (rx < 1e-6 || ry < 1e-6) return [{ op: "lineTo", x: x2, y: y2 }];

  const phi = (xAxisRotationDeg * Math.PI) / 180;
  const cosPhi = Math.cos(phi);
  const sinPhi = Math.sin(phi);

  const dx = (x1 - x2) / 2;
  const dy = (y1 - y2) / 2;
  const x1p = cosPhi * dx + sinPhi * dy;
  const y1p = -sinPhi * dx + cosPhi * dy;

  const rxSq = rx * rx;
  const rySq = ry * ry;
  const x1pSq = x1p * x1p;
  const y1pSq = y1p * y1p;
  const radiiCheck = x1pSq / rxSq + y1pSq / rySq;
  if (radiiCheck > 1) {
    const scale = Math.sqrt(radiiCheck);
    rx *= scale;
    ry *= scale;
  }

  const rx2 = rx * rx;
  const ry2 = ry * ry;
  const num = Math.max(0, rx2 * ry2 - rx2 * y1pSq - ry2 * x1pSq);
  const den = rx2 * y1pSq + ry2 * x1pSq;
  const sign = (largeArcFlag !== 0) === (sweepFlag !== 0) ? -1 : 1;
  const coef = den > 1e-12 ? sign * Math.sqrt(num / den) : 0;

  const cxp = coef * ((rx * y1p) / ry);
  const cyp = coef * (-(ry * x1p) / rx);
  const cx = cosPhi * cxp - sinPhi * cyp + (x1 + x2) / 2;
  const cy = sinPhi * cxp + cosPhi * cyp + (y1 + y2) / 2;

  const angleVec = (ux: number, uy: number, vx: number, vy: number): number => {
    const dot = ux * vx + uy * vy;
    const mag = Math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy));
    const cos = mag > 1e-12 ? Math.max(-1, Math.min(1, dot / mag)) : 1;
    const ang = Math.acos(cos);
    return ux * vy - uy * vx < 0 ? -ang : ang;
  };

  const theta1 = angleVec(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry);
  let dTheta = angleVec(
    (x1p - cxp) / rx,
    (y1p - cyp) / ry,
    (-x1p - cxp) / rx,
    (-y1p - cyp) / ry,
  );
  if (sweepFlag === 0 && dTheta > 0) dTheta -= 2 * Math.PI;
  else if (sweepFlag !== 0 && dTheta < 0) dTheta += 2 * Math.PI;

  const segments = Math.max(
    1,
    Math.min(16, Math.ceil(Math.abs(dTheta) / (Math.PI / 2))),
  );
  const delta = dTheta / segments;
  const alpha = (4 / 3) * Math.tan(delta / 4);
  const out: RawCmd[] = [];

  for (let i = 0; i < segments; i += 1) {
    const t1 = theta1 + i * delta;
    const t2 = t1 + delta;
    const cos1 = Math.cos(t1);
    const sin1 = Math.sin(t1);
    const cos2 = Math.cos(t2);
    const sin2 = Math.sin(t2);

    const p1x = cos1 - alpha * sin1;
    const p1y = sin1 + alpha * cos1;
    const p2x = cos2 + alpha * sin2;
    const p2y = sin2 - alpha * cos2;

    const mapPt = (ux: number, uy: number): RawPoint => ({
      x: cx + cosPhi * rx * ux - sinPhi * ry * uy,
      y: cy + sinPhi * rx * ux + cosPhi * ry * uy,
    });
    const c1 = mapPt(p1x, p1y);
    const c2 = mapPt(p2x, p2y);
    const end = i === segments - 1 ? { x: x2, y: y2 } : mapPt(cos2, sin2);
    out.push({
      op: "cubicTo",
      c1x: clampFinite(c1.x),
      c1y: clampFinite(c1.y),
      c2x: clampFinite(c2.x),
      c2y: clampFinite(c2.y),
      x: clampFinite(end.x),
      y: clampFinite(end.y),
    });
  }
  return out;
}

function finalizeCustomGeometry(
  raw: readonly RawCmd[],
  transform: SvgPointTransform,
): ParsedCustomShapeGeometry | null {
  if (raw.length === 0 || raw.length > MAX_COMMANDS) return null;
  if (raw[0]?.op !== "moveTo") return null;

  let minX = Number.POSITIVE_INFINITY;
  let minY = Number.POSITIVE_INFINITY;
  let maxX = Number.NEGATIVE_INFINITY;
  let maxY = Number.NEGATIVE_INFINITY;

  const includePt = (px: number, py: number): RawPoint => {
    const tx = transform.tx + px * transform.sx;
    const ty = transform.ty + py * transform.sy;
    if (tx < minX) minX = tx;
    if (ty < minY) minY = ty;
    if (tx > maxX) maxX = tx;
    if (ty > maxY) maxY = ty;
    return { x: tx, y: ty };
  };

  const transformed: RawCmd[] = [];
  for (const cmd of raw) {
    if (cmd.op === "moveTo" || cmd.op === "lineTo") {
      const p = includePt(cmd.x, cmd.y);
      transformed.push({ op: cmd.op, x: p.x, y: p.y });
    } else if (cmd.op === "quadTo") {
      const c = includePt(cmd.cx, cmd.cy);
      const p = includePt(cmd.x, cmd.y);
      transformed.push({ op: "quadTo", cx: c.x, cy: c.y, x: p.x, y: p.y });
    } else if (cmd.op === "cubicTo") {
      const c1 = includePt(cmd.c1x, cmd.c1y);
      const c2 = includePt(cmd.c2x, cmd.c2y);
      const p = includePt(cmd.x, cmd.y);
      transformed.push({
        op: "cubicTo",
        c1x: c1.x,
        c1y: c1.y,
        c2x: c2.x,
        c2y: c2.y,
        x: p.x,
        y: p.y,
      });
    } else {
      transformed.push({ op: "close" });
    }
  }

  if (
    !Number.isFinite(minX) ||
    !Number.isFinite(minY) ||
    !Number.isFinite(maxX) ||
    !Number.isFinite(maxY)
  ) {
    return null;
  }

  const w = Math.max(1, maxX - minX);
  const h = Math.max(1, maxY - minY);
  const pathWidth = Math.max(1, Math.round(w * COORD_SCALE));
  const pathHeight = Math.max(1, Math.round(h * COORD_SCALE));
  const normX = (px: number): number => Math.round((px - minX) * COORD_SCALE);
  const normY = (py: number): number => Math.round((py - minY) * COORD_SCALE);

  const commands: DeckCustomPathCommand[] = transformed.map(
    (cmd): DeckCustomPathCommand => {
      if (cmd.op === "moveTo" || cmd.op === "lineTo") {
        return { op: cmd.op, x: normX(cmd.x), y: normY(cmd.y) };
      }
      if (cmd.op === "quadTo") {
        return {
          op: "quadTo",
          cx: normX(cmd.cx),
          cy: normY(cmd.cy),
          x: normX(cmd.x),
          y: normY(cmd.y),
        };
      }
      if (cmd.op === "cubicTo") {
        return {
          op: "cubicTo",
          c1x: normX(cmd.c1x),
          c1y: normY(cmd.c1y),
          c2x: normX(cmd.c2x),
          c2y: normY(cmd.c2y),
          x: normX(cmd.x),
          y: normY(cmd.y),
        };
      }
      return { op: "close" };
    },
  );

  return { x: minX, y: minY, w, h, pathWidth, pathHeight, commands };
}

/**
 * Parse an SVG `<path d="...">` attribute into normalized `a:custGeom` commands.
 */
export function parseSvgPathToCustomCommands(
  d: string,
  transform: SvgPointTransform,
): ParsedCustomShapeGeometry | null {
  const tokens = d.match(PATH_TOKEN_RE);
  if (!tokens || tokens.length === 0) return null;

  const raw: RawCmd[] = [];
  let idx = 0;
  let cmd = "";
  let prevCmd = "";
  let cx = 0;
  let cy = 0;
  let sx = 0;
  let sy = 0;
  let prevCpx = 0;
  let prevCpy = 0;

  const hasNum = (): boolean =>
    idx < tokens.length && !isCmdLetter(tokens[idx]!);
  const nextNum = (): number => {
    const tok = tokens[idx];
    idx += 1;
    const n = Number.parseFloat(tok ?? "0");
    return Number.isFinite(n) ? n : 0;
  };

  while (idx < tokens.length && raw.length < MAX_COMMANDS) {
    const tok = tokens[idx]!;
    if (isCmdLetter(tok)) {
      cmd = tok;
      idx += 1;
    } else if (!cmd) {
      return null;
    }

    const rel = cmd === cmd.toLowerCase();
    const upper = cmd.toUpperCase();

    if (upper === "Z") {
      raw.push({ op: "close" });
      cx = sx;
      cy = sy;
      prevCmd = upper;
      continue;
    }

    if (upper === "M") {
      if (!hasNum()) return null;
      let first = true;
      while (hasNum() && raw.length < MAX_COMMANDS) {
        const x = (rel ? cx : 0) + nextNum();
        const y = (rel ? cy : 0) + nextNum();
        if (first) {
          raw.push({ op: "moveTo", x, y });
          sx = x;
          sy = y;
          first = false;
        } else {
          raw.push({ op: "lineTo", x, y });
        }
        cx = x;
        cy = y;
      }
      prevCmd = "M";
      continue;
    }

    if (upper === "L") {
      while (hasNum() && raw.length < MAX_COMMANDS) {
        const x = (rel ? cx : 0) + nextNum();
        const y = (rel ? cy : 0) + nextNum();
        raw.push({ op: "lineTo", x, y });
        cx = x;
        cy = y;
      }
      prevCmd = "L";
      continue;
    }

    if (upper === "H") {
      while (hasNum() && raw.length < MAX_COMMANDS) {
        const x = (rel ? cx : 0) + nextNum();
        raw.push({ op: "lineTo", x, y: cy });
        cx = x;
      }
      prevCmd = "H";
      continue;
    }

    if (upper === "V") {
      while (hasNum() && raw.length < MAX_COMMANDS) {
        const y = (rel ? cy : 0) + nextNum();
        raw.push({ op: "lineTo", x: cx, y });
        cy = y;
      }
      prevCmd = "V";
      continue;
    }

    if (upper === "C") {
      while (hasNum() && raw.length < MAX_COMMANDS) {
        const c1x = (rel ? cx : 0) + nextNum();
        const c1y = (rel ? cy : 0) + nextNum();
        const c2x = (rel ? cx : 0) + nextNum();
        const c2y = (rel ? cy : 0) + nextNum();
        const x = (rel ? cx : 0) + nextNum();
        const y = (rel ? cy : 0) + nextNum();
        raw.push({ op: "cubicTo", c1x, c1y, c2x, c2y, x, y });
        prevCpx = c2x;
        prevCpy = c2y;
        cx = x;
        cy = y;
        prevCmd = "C";
      }
      continue;
    }

    if (upper === "S") {
      while (hasNum() && raw.length < MAX_COMMANDS) {
        const c1x = prevCmd === "C" || prevCmd === "S" ? 2 * cx - prevCpx : cx;
        const c1y = prevCmd === "C" || prevCmd === "S" ? 2 * cy - prevCpy : cy;
        const c2x = (rel ? cx : 0) + nextNum();
        const c2y = (rel ? cy : 0) + nextNum();
        const x = (rel ? cx : 0) + nextNum();
        const y = (rel ? cy : 0) + nextNum();
        raw.push({ op: "cubicTo", c1x, c1y, c2x, c2y, x, y });
        prevCpx = c2x;
        prevCpy = c2y;
        cx = x;
        cy = y;
        prevCmd = "S";
      }
      continue;
    }

    if (upper === "Q") {
      while (hasNum() && raw.length < MAX_COMMANDS) {
        const qcx = (rel ? cx : 0) + nextNum();
        const qcy = (rel ? cy : 0) + nextNum();
        const x = (rel ? cx : 0) + nextNum();
        const y = (rel ? cy : 0) + nextNum();
        raw.push({ op: "quadTo", cx: qcx, cy: qcy, x, y });
        prevCpx = qcx;
        prevCpy = qcy;
        cx = x;
        cy = y;
        prevCmd = "Q";
      }
      continue;
    }

    if (upper === "T") {
      while (hasNum() && raw.length < MAX_COMMANDS) {
        const qcx = prevCmd === "Q" || prevCmd === "T" ? 2 * cx - prevCpx : cx;
        const qcy = prevCmd === "Q" || prevCmd === "T" ? 2 * cy - prevCpy : cy;
        const x = (rel ? cx : 0) + nextNum();
        const y = (rel ? cy : 0) + nextNum();
        raw.push({ op: "quadTo", cx: qcx, cy: qcy, x, y });
        prevCpx = qcx;
        prevCpy = qcy;
        cx = x;
        cy = y;
        prevCmd = "T";
      }
      continue;
    }

    if (upper === "A") {
      while (hasNum() && raw.length < MAX_COMMANDS) {
        const rx = nextNum();
        const ry = nextNum();
        const rot = nextNum();
        const largeArc = nextNum();
        const sweep = nextNum();
        const x = (rel ? cx : 0) + nextNum();
        const y = (rel ? cy : 0) + nextNum();
        const cubics = arcToCubics(cx, cy, rx, ry, rot, largeArc, sweep, x, y);
        for (const c of cubics) {
          if (raw.length < MAX_COMMANDS) raw.push(c);
        }
        cx = x;
        cy = y;
        prevCmd = "A";
      }
      continue;
    }

    return null;
  }

  return finalizeCustomGeometry(raw, transform);
}

/**
 * Parse an SVG `<polyline>` or `<polygon>` `points` attribute into normalized
 * `a:custGeom` commands.
 */
export function parseSvgPointsToCustomCommands(
  points: string,
  close: boolean,
  transform: SvgPointTransform,
): ParsedCustomShapeGeometry | null {
  const nums = points
    .split(/[\s,]+/)
    .map((n) => Number.parseFloat(n))
    .filter((n) => Number.isFinite(n));
  const count = Math.floor(nums.length / 2);
  if (count < (close ? 3 : 2)) return null;
  const raw: RawCmd[] = [{ op: "moveTo", x: nums[0] ?? 0, y: nums[1] ?? 0 }];
  for (let i = 2; i + 1 < count * 2; i += 2) {
    raw.push({ op: "lineTo", x: nums[i] ?? 0, y: nums[i + 1] ?? 0 });
  }
  if (close) raw.push({ op: "close" });
  return finalizeCustomGeometry(raw, transform);
}

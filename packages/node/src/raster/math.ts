import type { DrawMatrix, DrawStyle } from "@wasmoffice/wasm/abi/drawing";
import type { AffineMatrix2D, Point2D } from "./path.js";

export type MatrixTuple = [number, number, number, number, number, number];
export type DrawBlend = DrawStyle["blend"];

export const IDENTITY_MATRIX: AffineMatrix2D = [1, 0, 0, 1, 0, 0];

export function matrixFromDrawMatrix(m: DrawMatrix): MatrixTuple {
  return [m.a, m.b, m.c, m.d, m.e, m.f];
}

export function multiplyMatrix(
  m1: AffineMatrix2D,
  m2: AffineMatrix2D,
): MatrixTuple {
  return [
    m1[0] * m2[0] + m1[2] * m2[1],
    m1[1] * m2[0] + m1[3] * m2[1],
    m1[0] * m2[2] + m1[2] * m2[3],
    m1[1] * m2[2] + m1[3] * m2[3],
    m1[0] * m2[4] + m1[2] * m2[5] + m1[4],
    m1[1] * m2[4] + m1[3] * m2[5] + m1[5],
  ];
}

export function transformPoint(
  m: AffineMatrix2D,
  x: number,
  y: number,
): Point2D {
  return { x: m[0] * x + m[2] * y + m[4], y: m[1] * x + m[3] * y + m[5] };
}

export function invertMatrix(m: AffineMatrix2D): MatrixTuple | null {
  const det = m[0] * m[3] - m[1] * m[2];
  if (!Number.isFinite(det) || Math.abs(det) <= 1e-18) return null;
  const inv = 1 / det;
  const out: MatrixTuple = [
    m[3] * inv,
    -m[1] * inv,
    -m[2] * inv,
    m[0] * inv,
    (m[2] * m[5] - m[3] * m[4]) * inv,
    (m[1] * m[4] - m[0] * m[5]) * inv,
  ];
  return out.every(Number.isFinite) ? out : null;
}

const lum = (r: number, g: number, b: number) => 0.3 * r + 0.59 * g + 0.11 * b;

function clipColor(r: number, g: number, b: number): [number, number, number] {
  const l = lum(r, g, b),
    n = Math.min(r, g, b),
    x = Math.max(r, g, b);
  if (n < 0) {
    const d = l - n;
    if (d > 1e-9) {
      r = l + ((r - l) * l) / d;
      g = l + ((g - l) * l) / d;
      b = l + ((b - l) * l) / d;
    }
  }
  if (x > 1) {
    const d = x - l;
    if (d > 1e-9) {
      r = l + ((r - l) * (1 - l)) / d;
      g = l + ((g - l) * (1 - l)) / d;
      b = l + ((b - l) * (1 - l)) / d;
    }
  }
  return [r, g, b];
}

function blendCh(mode: DrawBlend, cb: number, cs: number): number {
  if (mode === "multiply") return cb * cs;
  if (mode === "difference") return Math.abs(cb - cs);
  if (mode === "darken") return Math.min(cb, cs);
  if (mode === "overlay")
    return cb <= 0.5 ? 2 * cb * cs : 1 - 2 * (1 - cb) * (1 - cs);
  if (mode === "soft-light") {
    if (cs <= 0.5) return cb - (1 - 2 * cs) * cb * (1 - cb);
    const d =
      cb <= 0.25 ? ((16 * cb - 12) * cb + 4) * cb : Math.sqrt(Math.max(0, cb));
    return cb + (2 * cs - 1) * (d - cb);
  }
  return cs;
}

export function blendRgb(
  mode: DrawBlend,
  dr: number,
  dg: number,
  db: number,
  sr: number,
  sg: number,
  sb: number,
): [number, number, number] {
  if (mode === "color") {
    const d = lum(dr, dg, db) - lum(sr, sg, sb);
    return clipColor(sr + d, sg + d, sb + d);
  }
  return [blendCh(mode, dr, sr), blendCh(mode, dg, sg), blendCh(mode, db, sb)];
}

export const clampByte = (v: number): number =>
  v <= 0 ? 0 : v >= 255 ? 255 : Math.round(v);

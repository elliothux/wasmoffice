import { DocumentError } from "@wasmoffice/wasm";
import type {
  DrawMatrix,
  DrawRect,
  DrawStyle,
  GradientClip,
  GradientStop,
} from "@wasmoffice/wasm/abi/drawing";
import { defaultSceneStyle } from "@wasmoffice/wasm/abi/scene-cursor";
import {
  expandStrokePolygons,
  flattenPath,
  parseCssColor,
  parseGradientStops,
  rasterizePolygons,
  sampleLinearGradient,
  sampleRadialGradient,
  type AffineMatrix2D,
  type Point2D,
  type PolygonContour,
  type RasterPathSegment,
} from "./path.js";

export type MatrixTuple = [number, number, number, number, number, number];
export type DrawBlend = DrawStyle["blend"];
export type CompositeOperation = "source-over" | "destination-in";

export interface MaskTransferOptions {
  readonly luminosity?: true | undefined;
  readonly backdrop?: string | undefined;
  readonly transfer?: string | undefined;
}

export interface RasterImageInput {
  readonly width: number;
  readonly height: number;
  readonly rgba: Uint8Array;
  readonly colors?: Uint8Array | undefined;
}

export interface DrawImageOptions {
  readonly interpolate: boolean | null;
  readonly preservePixels?: boolean | undefined;
  readonly crop?:
    { readonly clip: DrawRect; readonly visible: DrawRect } | undefined;
  readonly alpha?: number | undefined;
}

export const MAX_STATE_STACK_DEPTH = 128;
export const MAX_LAYER_DEPTH = 8;
const IDENTITY: AffineMatrix2D = [1, 0, 0, 1, 0, 0];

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

function blendRgb(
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

const clampByte = (v: number) => (v <= 0 ? 0 : v >= 255 ? 255 : Math.round(v));

interface SavedRasterState {
  readonly transform: AffineMatrix2D;
  readonly style: DrawStyle;
  readonly clipRect: readonly [number, number, number, number];
  readonly clipMask: Uint8Array | undefined;
  readonly gradientClip: GradientClip | undefined;
  readonly pixelCenters: boolean;
  readonly integerScreenGlyphs: boolean;
}

/** Pure-TS straight-alpha RGBA8888 software rasterizer surface. */
export class RasterSurface {
  readonly stride: number;
  readonly data: Uint8Array;
  readonly layerDepth: number;

  transform: AffineMatrix2D = IDENTITY;
  style: DrawStyle = {
    ...defaultSceneStyle,
    dash: [...defaultSceneStyle.dash],
  };
  clipRect: [number, number, number, number];
  clipMask: Uint8Array | undefined = undefined;
  gradientClip: GradientClip | undefined = undefined;
  pixelCenters = false;
  integerScreenGlyphs = false;

  private readonly stack: SavedRasterState[] = [];

  constructor(
    readonly width: number,
    readonly height: number,
    background: "white" | "transparent" = "white",
    layerDepth = 0,
  ) {
    this.stride = width * 4;
    this.data = new Uint8Array(this.stride * height);
    if (background === "white") this.data.fill(255);
    this.clipRect = [0, 0, width, height];
    this.layerDepth = layerDepth;
  }

  get stackDepth(): number {
    return this.stack.length;
  }

  save(): void {
    if (this.stack.length >= MAX_STATE_STACK_DEPTH) {
      throw new DocumentError(
        "limit-exceeded",
        `Raster state stack depth exceeds ${MAX_STATE_STACK_DEPTH}`,
        "",
        -1,
        "draw",
      );
    }
    this.stack.push({
      transform: this.transform,
      style: { ...this.style, dash: [...this.style.dash] },
      clipRect: [
        this.clipRect[0],
        this.clipRect[1],
        this.clipRect[2],
        this.clipRect[3],
      ],
      clipMask: this.clipMask,
      gradientClip: this.gradientClip,
      pixelCenters: this.pixelCenters,
      integerScreenGlyphs: this.integerScreenGlyphs,
    });
  }

  restore(): void {
    const prev = this.stack.pop();
    if (!prev)
      throw new DocumentError(
        "invalid-scene",
        "Unbalanced restore on raster state stack",
        "",
        -1,
        "draw",
      );
    this.transform = prev.transform;
    this.style = prev.style;
    this.clipRect = [
      prev.clipRect[0],
      prev.clipRect[1],
      prev.clipRect[2],
      prev.clipRect[3],
    ];
    this.clipMask = prev.clipMask;
    this.gradientClip = prev.gradientClip;
    this.pixelCenters = prev.pixelCenters;
    this.integerScreenGlyphs = prev.integerScreenGlyphs;
  }

  multiplyTransform(m: AffineMatrix2D): void {
    this.transform = multiplyMatrix(this.transform, m);
  }

  createLayerSurface(width = this.width, height = this.height): RasterSurface {
    if (this.layerDepth >= MAX_LAYER_DEPTH) {
      throw new DocumentError(
        "limit-exceeded",
        `Offscreen layer depth exceeds ${MAX_LAYER_DEPTH}`,
        "",
        -1,
        "draw",
      );
    }
    return new RasterSurface(width, height, "transparent", this.layerDepth + 1);
  }

  blendPixel(
    x: number,
    y: number,
    sr: number,
    sg: number,
    sb: number,
    saNorm: number,
    blend: DrawBlend = this.style.blend,
    composite: CompositeOperation = "source-over",
  ): void {
    if (
      x < this.clipRect[0] ||
      x >= this.clipRect[2] ||
      y < this.clipRect[1] ||
      y >= this.clipRect[3]
    )
      return;
    const pIdx = y * this.width + x;
    let sa = saNorm;
    if (this.clipMask) sa *= this.clipMask[pIdx]! / 255;
    if (composite === "destination-in") {
      const idx = pIdx * 4;
      if (sa <= 0) {
        this.data[idx] =
          this.data[idx + 1] =
          this.data[idx + 2] =
          this.data[idx + 3] =
            0;
      } else if (sa < 1) {
        this.data[idx + 3] = clampByte(this.data[idx + 3]! * sa);
      }
      return;
    }
    if (sa <= 0) return;
    if (sa > 1) sa = 1;
    const idx = pIdx * 4;
    if (blend === "normal" && sa >= 1 - 1e-6) {
      this.data[idx] = sr;
      this.data[idx + 1] = sg;
      this.data[idx + 2] = sb;
      this.data[idx + 3] = 255;
      return;
    }
    const da = this.data[idx + 3]! / 255;
    if (da <= 0) {
      this.data[idx] = sr;
      this.data[idx + 1] = sg;
      this.data[idx + 2] = sb;
      this.data[idx + 3] = clampByte(sa * 255);
      return;
    }
    const dr = this.data[idx]! / 255,
      dg = this.data[idx + 1]! / 255,
      db = this.data[idx + 2]! / 255;
    const srN = sr / 255,
      sgN = sg / 255,
      sbN = sb / 255;
    const [cr, cg, cb] =
      blend === "normal"
        ? [srN, sgN, sbN]
        : blendRgb(blend, dr, dg, db, srN, sgN, sbN);
    const invDa = 1 - da,
      invSa = 1 - sa,
      outA = sa + da * invSa;
    if (outA <= 0) {
      this.data[idx] =
        this.data[idx + 1] =
        this.data[idx + 2] =
        this.data[idx + 3] =
          0;
      return;
    }
    this.data[idx] = clampByte(
      ((sa * (invDa * srN + da * cr) + da * invSa * dr) / outA) * 255,
    );
    this.data[idx + 1] = clampByte(
      ((sa * (invDa * sgN + da * cg) + da * invSa * dg) / outA) * 255,
    );
    this.data[idx + 2] = clampByte(
      ((sa * (invDa * sbN + da * cb) + da * invSa * db) / outA) * 255,
    );
    this.data[idx + 3] = clampByte(outA * 255);
  }

  private rectSegs(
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

  fillRect(
    x: number,
    y: number,
    width: number,
    height: number,
    rgba: readonly [number, number, number, number],
    alphaScale = this.style.fillAlpha,
  ): void {
    if (width === 0 || height === 0 || alphaScale <= 0 || rgba[3] <= 0) return;
    const m = this.transform;
    const saBase = (rgba[3] / 255) * alphaScale;
    if (
      m[1] === 0 &&
      m[2] === 0 &&
      !this.clipMask &&
      this.style.blend === "normal" &&
      saBase >= 1 - 1e-6
    ) {
      const x0 = m[0] * x + m[4],
        x1 = m[0] * (x + width) + m[4];
      const y0 = m[3] * y + m[5],
        y1 = m[3] * (y + height) + m[5];
      const lx = Math.min(x0, x1),
        rx = Math.max(x0, x1),
        ty = Math.min(y0, y1),
        by = Math.max(y0, y1);
      if (
        Number.isInteger(lx) &&
        Number.isInteger(rx) &&
        Number.isInteger(ty) &&
        Number.isInteger(by)
      ) {
        const l = Math.max(this.clipRect[0], lx),
          r = Math.min(this.clipRect[2], rx);
        const t = Math.max(this.clipRect[1], ty),
          b = Math.min(this.clipRect[3], by);
        const [cr, cg, cb] = rgba;
        for (let py = t; py < b; py++) {
          for (
            let px = l, idx = (py * this.width + l) * 4;
            px < r;
            px++, idx += 4
          ) {
            this.data[idx] = cr;
            this.data[idx + 1] = cg;
            this.data[idx + 2] = cb;
            this.data[idx + 3] = 255;
          }
        }
        return;
      }
    }
    this.fillPath(this.rectSegs(x, y, width, height), rgba, false, alphaScale);
  }

  fillGradientRect(
    rect: DrawRect,
    stops: readonly GradientStop[],
    circles?: readonly [number, number, number, number, number, number],
    alphaScale = this.style.fillAlpha,
  ): void {
    if (rect.width === 0 || rect.height === 0 || alphaScale <= 0) return;
    const inv = invertMatrix(this.transform);
    if (!inv) return;
    const parsed = parseGradientStops(stops);
    const contours = flattenPath(
      this.rectSegs(rect.x, rect.y, rect.width, rect.height),
      this.transform,
    );
    rasterizePolygons(
      contours,
      this.clipRect,
      "nonzero",
      (py, xStart, cov, len) => {
        for (let i = 0; i < len; i++) {
          const c = cov[i]!;
          if (c <= 0) continue;
          const px = xStart + i,
            u = transformPoint(inv, px + 0.5, py + 0.5);
          const [r, g, b, a] = circles
            ? sampleRadialGradient(parsed, circles, u.x, u.y)
            : sampleLinearGradient(
                parsed,
                rect.x,
                rect.y,
                rect.x + rect.width,
                rect.y,
                u.x,
                u.y,
              );
          if (a > 0)
            this.blendPixel(px, py, r, g, b, (a / 255) * alphaScale * c);
        }
      },
    );
  }

  fillPatternRect(
    rect: DrawRect,
    period: number,
    mask: readonly number[],
    zeroColor: string,
    oneColor: string,
    screenDevice = false,
    alphaScale = this.style.fillAlpha,
  ): void {
    if (
      rect.width === 0 ||
      rect.height === 0 ||
      !(period > 0) ||
      alphaScale <= 0
    )
      return;
    const inv = invertMatrix(this.transform);
    if (!inv) return;
    const c0 = parseCssColor(zeroColor),
      c1 = parseCssColor(oneColor),
      m = this.transform;
    const useScreen =
      screenDevice && m[1] === 0 && m[2] === 0 && m[0] > 0 && m[3] > 0;
    const step = period / 8,
      originX = m[0] * rect.x + m[4],
      originY = m[3] * rect.y + m[5];
    const contours = flattenPath(
      this.rectSegs(rect.x, rect.y, rect.width, rect.height),
      m,
    );
    rasterizePolygons(
      contours,
      this.clipRect,
      "nonzero",
      (py, xStart, cov, len) => {
        for (let i = 0; i < len; i++) {
          const c = cov[i]!;
          if (c <= 0) continue;
          const px = xStart + i;
          const u = useScreen
            ? undefined
            : transformPoint(inv, px + 0.5, py + 0.5);
          const tx =
            (useScreen ? Math.floor(px - originX) : Math.floor(u!.x / step)) &
            7;
          const ty =
            (useScreen ? Math.floor(py - originY) : Math.floor(u!.y / step)) &
            7;
          const col = (((mask[ty] ?? 0) >> (7 - tx)) & 1) === 1 ? c1 : c0;
          this.blendPixel(
            px,
            py,
            col[0],
            col[1],
            col[2],
            (col[3] / 255) * alphaScale * c,
          );
        }
      },
    );
  }

  fillPath(
    segments: readonly RasterPathSegment[],
    rgba: readonly [number, number, number, number],
    evenOdd = this.style.evenOdd,
    alphaScale = this.style.fillAlpha,
  ): void {
    if (alphaScale <= 0 || rgba[3] <= 0) return;
    this.fillContours(
      flattenPath(segments, this.transform),
      rgba,
      evenOdd,
      alphaScale,
    );
  }

  fillContours(
    contours: readonly PolygonContour[],
    rgba: readonly [number, number, number, number],
    evenOdd: boolean,
    alphaScale: number,
  ): void {
    const saBase = (rgba[3] / 255) * alphaScale;
    if (saBase <= 0) return;
    const [r, g, b] = rgba;
    rasterizePolygons(
      contours,
      this.clipRect,
      evenOdd ? "evenodd" : "nonzero",
      (y, xStart, cov, len) => {
        for (let i = 0; i < len; i++) {
          const c = cov[i]!;
          if (c > 0) this.blendPixel(xStart + i, y, r, g, b, saBase * c);
        }
      },
    );
  }

  strokePath(
    segments: readonly RasterPathSegment[],
    rgba: readonly [number, number, number, number],
    lineWidth: number,
    alphaScale = this.style.strokeAlpha,
    deviceOffsetX = 0,
    deviceOffsetY = 0,
  ): void {
    if (alphaScale <= 0 || rgba[3] <= 0) return;
    const m: AffineMatrix2D =
      deviceOffsetX !== 0 || deviceOffsetY !== 0
        ? [
            this.transform[0],
            this.transform[1],
            this.transform[2],
            this.transform[3],
            this.transform[4] + deviceOffsetX,
            this.transform[5] + deviceOffsetY,
          ]
        : this.transform;
    const maxScale = Math.max(
      Math.hypot(m[0], m[1]),
      Math.hypot(m[2], m[3]),
      1e-6,
    );
    const width = lineWidth === 0 ? 1 / maxScale : lineWidth;
    if (!(width > 0) || !Number.isFinite(width)) return;
    const expanded = expandStrokePolygons(
      flattenPath(segments, IDENTITY, 0.25 / maxScale),
      {
        lineWidth: width,
        cap: this.style.cap,
        join: this.style.join,
        miterLimit: this.style.miter,
        dash: this.style.dash,
        dashOffset: this.style.dashOffset,
      },
    );
    if (expanded.length === 0) return;
    const deviceContours = expanded.map((c) => ({
      closed: c.closed,
      points: c.points.map((pt) => transformPoint(m, pt.x, pt.y)),
    }));
    this.fillContours(deviceContours, rgba, false, alphaScale);
  }

  clipToRect(
    x: number,
    y: number,
    width: number,
    height: number,
    shading?: GradientClip,
  ): void {
    const m = this.transform;
    if (m[1] === 0 && m[2] === 0 && !shading) {
      const x0 = m[0] * x + m[4],
        x1 = m[0] * (x + width) + m[4];
      const y0 = m[3] * y + m[5],
        y1 = m[3] * (y + height) + m[5];
      const lx = Math.min(x0, x1),
        rx = Math.max(x0, x1),
        ty = Math.min(y0, y1),
        by = Math.max(y0, y1);
      if (
        Number.isInteger(lx) &&
        Number.isInteger(rx) &&
        Number.isInteger(ty) &&
        Number.isInteger(by)
      ) {
        this.clipRect = [
          Math.max(this.clipRect[0], lx),
          Math.max(this.clipRect[1], ty),
          Math.min(this.clipRect[2], rx),
          Math.min(this.clipRect[3], by),
        ];
        return;
      }
    }
    this.clipToPath(this.rectSegs(x, y, width, height), false, shading);
  }

  clipToPath(
    segments: readonly RasterPathSegment[],
    evenOdd: boolean,
    shading?: GradientClip,
  ): void {
    const contours = flattenPath(segments, this.transform);
    if (shading) this.gradientClip = shading;
    const [cl, ct, cr, cb] = this.clipRect;
    if (cr <= cl || cb <= ct) return;
    const nextMask = new Uint8Array(this.width * this.height);
    let minX = this.width,
      minY = this.height,
      maxX = 0,
      maxY = 0;

    rasterizePolygons(
      contours,
      this.clipRect,
      evenOdd ? "evenodd" : "nonzero",
      (y, xStart, cov, len) => {
        for (let i = 0; i < len; i++) {
          const c = cov[i]!;
          if (c <= 0) continue;
          const x = xStart + i,
            idx = y * this.width + x;
          const merged = clampByte(
            (this.clipMask ? this.clipMask[idx]! : 255) * Math.min(1, c),
          );
          if (merged > 0) {
            nextMask[idx] = merged;
            if (x < minX) minX = x;
            if (x + 1 > maxX) maxX = x + 1;
            if (y < minY) minY = y;
            if (y + 1 > maxY) maxY = y + 1;
          }
        }
      },
    );

    if (shading?.axial && maxX > minX && maxY > minY) {
      const axial = shading.axial;
      let sm = this.transform;
      for (const tm of axial.transforms)
        sm = multiplyMatrix(sm, matrixFromDrawMatrix(tm));
      const start = transformPoint(sm, axial.startX, axial.y),
        end = transformPoint(sm, axial.endX, axial.y);
      const dx = end.x - start.x,
        dy = end.y - start.y,
        lenSq = dx * dx + dy * dy;
      if (lenSq > 1e-12) {
        for (let y = minY; y < maxY; y++) {
          for (let x = minX; x < maxX; x++) {
            const idx = y * this.width + x;
            if (nextMask[idx] === 0) continue;
            const t =
              ((x + 0.5 - start.x) * dx + (y + 0.5 - start.y) * dy) / lenSq;
            if ((axial.startBounded && t < 0) || (axial.endBounded && t > 1))
              nextMask[idx] = 0;
          }
        }
      }
    }
    this.clipMask = nextMask;
    this.clipRect =
      maxX > minX && maxY > minY
        ? [
            Math.max(cl, minX),
            Math.max(ct, minY),
            Math.min(cr, maxX),
            Math.min(cb, maxY),
          ]
        : [0, 0, 0, 0];
  }

  applyMaskTransfer(options: MaskTransferOptions): void {
    const rgb = Number.parseInt(options.backdrop || "0", 16);
    const bg =
      0.3 * (rgb >> 16) + 0.59 * ((rgb >> 8) & 255) + 0.11 * (rgb & 255);
    const transfer = options.transfer,
      lumMode = options.luminosity === true,
      data = this.data;
    for (let at = 0; at < data.length; at += 4) {
      const alpha = data[at + 3]!;
      const gray = lumMode
        ? 0.3 * data[at]! + 0.59 * data[at + 1]! + 0.11 * data[at + 2]!
        : 255;
      const val = Math.round((alpha * gray + (255 - alpha) * bg) / 255);
      data[at + 3] =
        transfer && val >= 0 && val < transfer.length
          ? transfer.charCodeAt(val)
          : val;
    }
  }

  compositeSurface(
    source: RasterSurface,
    opacity: number,
    composite: CompositeOperation,
    blend: DrawBlend = this.style.blend,
  ): void {
    const left = Math.max(0, this.clipRect[0]),
      top = Math.max(0, this.clipRect[1]);
    const right = Math.min(this.width, source.width, this.clipRect[2]);
    const bottom = Math.min(this.height, source.height, this.clipRect[3]);
    if (right <= left || bottom <= top) return;
    const op = Math.max(0, Math.min(1, opacity)),
      src = source.data;
    for (let y = top; y < bottom; y++) {
      for (let x = left; x < right; x++) {
        const sIdx = (y * source.width + x) * 4;
        const sa = (src[sIdx + 3]! / 255) * op;
        if (composite === "source-over" && sa <= 0) continue;
        this.blendPixel(
          x,
          y,
          src[sIdx]!,
          src[sIdx + 1]!,
          src[sIdx + 2]!,
          sa,
          blend,
          composite,
        );
      }
    }
  }

  drawRgbaImage(
    image: RasterImageInput | undefined,
    dest: DrawRect,
    options: DrawImageOptions,
  ): void {
    if (!image) {
      const box = options.crop?.visible ?? dest;
      if (!(box.width > 0 && box.height > 0)) return;
      this.save();
      try {
        this.clipToRect(box.x, box.y, box.width, box.height);
        this.fillRect(
          box.x,
          box.y,
          box.width,
          box.height,
          [241, 245, 249, 255],
          1,
        );
        const lw = Math.min(box.width, box.height) / 40,
          sc: [number, number, number, number] = [100, 116, 139, 255];
        this.strokePath(
          this.rectSegs(box.x, box.y, box.width, box.height),
          sc,
          lw,
          1,
        );
        this.strokePath(
          [
            { op: "move", x: box.x, y: box.y },
            { op: "line", x: box.x + box.width, y: box.y + box.height },
            { op: "move", x: box.x + box.width, y: box.y },
            { op: "line", x: box.x, y: box.y + box.height },
          ],
          sc,
          lw,
          1,
        );
      } finally {
        this.restore();
      }
      return;
    }
    if (
      image.width <= 0 ||
      image.height <= 0 ||
      dest.width === 0 ||
      dest.height === 0 ||
      image.rgba.byteLength !== image.width * image.height * 4
    )
      return;
    const colors = image.colors;
    if (colors && colors.byteLength !== image.rgba.byteLength) {
      throw new DocumentError(
        "invalid-operation",
        "Image color plane dimensions differ",
        "",
        -1,
        "draw",
      );
    }
    const inv = invertMatrix(this.transform);
    const alphaScale = options.alpha ?? this.style.fillAlpha;
    if (!inv || alphaScale <= 0) return;

    const vis = options.crop?.visible ?? dest;
    const contours = flattenPath(
      this.rectSegs(vis.x, vis.y, vis.width, vis.height),
      this.transform,
    );
    const enlarging =
      Math.hypot(this.transform[0], this.transform[1]) * Math.abs(dest.width) >=
        image.width &&
      Math.hypot(this.transform[2], this.transform[3]) *
        Math.abs(dest.height) >=
        image.height;
    const nearest =
      options.interpolate === false ||
      (options.interpolate === null &&
        options.preservePixels === true &&
        enlarging);
    const boxReduce =
      !nearest &&
      Math.hypot(this.transform[0], this.transform[1]) * Math.abs(dest.width) <
        image.width * 0.75 &&
      Math.hypot(this.transform[2], this.transform[3]) * Math.abs(dest.height) <
        image.height * 0.75;
    const imgW = image.width,
      imgH = image.height,
      rgba = image.rgba,
      rgbSrc = colors ?? rgba;
    const fpX = Math.max(
      1,
      Math.abs(inv[0] * (imgW / dest.width)) +
        Math.abs(inv[2] * (imgW / dest.width)),
    );
    const fpY = Math.max(
      1,
      Math.abs(inv[1] * (imgH / dest.height)) +
        Math.abs(inv[3] * (imgH / dest.height)),
    );

    rasterizePolygons(
      contours,
      this.clipRect,
      "nonzero",
      (py, xStart, cov, len) => {
        for (let i = 0; i < len; i++) {
          const c = cov[i]!;
          if (c <= 0) continue;
          const px = xStart + i,
            u = transformPoint(inv, px + 0.5, py + 0.5);
          const sx = ((u.x - dest.x) / dest.width) * imgW,
            sy = ((u.y - dest.y) / dest.height) * imgH;
          let sr = 0,
            sg = 0,
            sb = 0,
            sa = 0;
          if (nearest) {
            const at =
              (Math.max(0, Math.min(imgH - 1, Math.floor(sy))) * imgW +
                Math.max(0, Math.min(imgW - 1, Math.floor(sx)))) *
              4;
            sr = rgbSrc[at]!;
            sg = rgbSrc[at + 1]!;
            sb = rgbSrc[at + 2]!;
            sa = rgba[at + 3]!;
          } else if (boxReduce) {
            const x0 = Math.max(0, Math.floor(sx - fpX * 0.5)),
              x1 = Math.min(imgW, Math.ceil(sx + fpX * 0.5));
            const y0 = Math.max(0, Math.floor(sy - fpY * 0.5)),
              y1 = Math.min(imgH, Math.ceil(sy + fpY * 0.5));
            let wSum = 0,
              count = 0;
            for (let ty = y0; ty < y1; ty++) {
              for (let tx = x0; tx < x1; tx++) {
                const at = (ty * imgW + tx) * 4,
                  a = rgba[at + 3]!,
                  w = colors ? 255 : a;
                sr += rgbSrc[at]! * w;
                sg += rgbSrc[at + 1]! * w;
                sb += rgbSrc[at + 2]! * w;
                sa += a;
                wSum += w;
                count++;
              }
            }
            if (count > 0 && sa > 0) {
              const d = wSum > 0 ? wSum : 1;
              sr = clampByte(sr / d);
              sg = clampByte(sg / d);
              sb = clampByte(sb / d);
              sa = clampByte(sa / count);
            } else sa = 0;
          } else {
            const fx = sx - 0.5,
              fy = sy - 0.5;
            const ix0 = Math.max(0, Math.min(imgW - 1, Math.floor(fx))),
              iy0 = Math.max(0, Math.min(imgH - 1, Math.floor(fy)));
            const ix1 = Math.min(imgW - 1, ix0 + 1),
              iy1 = Math.min(imgH - 1, iy0 + 1);
            const tx = Math.max(0, Math.min(1, fx - Math.floor(fx))),
              ty = Math.max(0, Math.min(1, fy - Math.floor(fy)));
            const w00 = (1 - tx) * (1 - ty),
              w10 = tx * (1 - ty),
              w01 = (1 - tx) * ty,
              w11 = tx * ty;
            const i00 = (iy0 * imgW + ix0) * 4,
              i10 = (iy0 * imgW + ix1) * 4,
              i01 = (iy1 * imgW + ix0) * 4,
              i11 = (iy1 * imgW + ix1) * 4;
            const a00 = rgba[i00 + 3]!,
              a10 = rgba[i10 + 3]!,
              a01 = rgba[i01 + 3]!,
              a11 = rgba[i11 + 3]!;
            sa = a00 * w00 + a10 * w10 + a01 * w01 + a11 * w11;
            if (sa > 0) {
              const d = colors ? 1 : sa;
              const m00 = colors ? w00 : a00 * w00,
                m10 = colors ? w10 : a10 * w10,
                m01 = colors ? w01 : a01 * w01,
                m11 = colors ? w11 : a11 * w11;
              sr = clampByte(
                (rgbSrc[i00]! * m00 +
                  rgbSrc[i10]! * m10 +
                  rgbSrc[i01]! * m01 +
                  rgbSrc[i11]! * m11) /
                  d,
              );
              sg = clampByte(
                (rgbSrc[i00 + 1]! * m00 +
                  rgbSrc[i10 + 1]! * m10 +
                  rgbSrc[i01 + 1]! * m01 +
                  rgbSrc[i11 + 1]! * m11) /
                  d,
              );
              sb = clampByte(
                (rgbSrc[i00 + 2]! * m00 +
                  rgbSrc[i10 + 2]! * m10 +
                  rgbSrc[i01 + 2]! * m01 +
                  rgbSrc[i11 + 2]! * m11) /
                  d,
              );
            }
          }
          if (sa > 0)
            this.blendPixel(px, py, sr, sg, sb, (sa / 255) * alphaScale * c);
        }
      },
    );
  }
}

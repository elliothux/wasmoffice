// Flat-isometric 3D-to-2D projection engine and Echo motion blur.
// Ported from flat-isometric-motion (MIT) and @web-kits/motion-blur (MIT).
//
// Echo motion blur notice:
//   MIT License
//   Copyright (c) 2026 Raphael Salaja
//   https://www.raphaelsalaja.com/work/motion-blur
//   Permission is hereby granted, free of charge, to any person obtaining a copy
//   of this software and associated documentation files (the "Software"), to deal
//   in the Software without restriction, including without limitation the rights
//   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//   copies of the Software, and to permit persons to whom the Software is
//   furnished to do so, subject to the following conditions:
//   The above copyright notice and this permission notice shall be included in all
//   copies or substantial portions of the Software.
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.

const SVG_NS = "http://www.w3.org/2000/svg";

export type Vec2 = readonly [number, number];
export type Vec3 = readonly [number, number, number];

export interface FootprintItem {
  readonly x0: number;
  readonly x1: number;
  readonly y0: number;
  readonly y1: number;
}

export interface Projector {
  readonly origin: Vec2;
  readonly ex: Vec2;
  readonly ey: Vec2;
  readonly view: Vec3;
  project(point: Vec3): Vec2;
}

export interface SlabPaths {
  readonly top: string;
  readonly side: string;
  readonly sideEdge: string;
  readonly bottom: string;
}

export type FaceKind = "top" | "front" | "right";

export interface VisibleFace {
  readonly kind: FaceKind;
  readonly d: string;
  readonly depth: number;
}

export interface PrismResult {
  readonly faces: readonly VisibleFace[];
  readonly topCorners: readonly Vec2[];
}

export interface EchoOptions {
  readonly shutter?: number;
  readonly spacing?: number;
  readonly copies?: number;
}

export interface EchoHandle<THandle extends { g: SVGGElement }> {
  readonly host: SVGGElement;
  open(enabled: boolean): number;
  paint(
    drawAt: (layer: THandle, u: number) => void,
    streakPx: number,
    enabled: boolean,
  ): number;
}

export const DIMETRIC_EX: Vec2 = [0.894, 0.447];
export const DIMETRIC_EY: Vec2 = [0.894, -0.447];

export const clamp = (v: number, min: number, max: number): number =>
  v < min ? min : v > max ? max : v;

export const lerp = (a: number, b: number, t: number): number => a + (b - a) * t;

export const wrapTime = (t: number, loop: number): number => ((t % loop) + loop) % loop;

export const phase = (t: number, start: number, end: number): number =>
  clamp((t - start) / (end - start), 0, 1);

export const easeSineOut = (p: number): number => Math.sin((p * Math.PI) / 2);

export const easePower2In = (p: number): number => p * p;

export const easePower3Out = (p: number): number => 1 - (1 - p) ** 3;

export const easePower2InOut = (p: number): number =>
  p < 0.5 ? 2 * p * p : 1 - ((-2 * p + 2) ** 2) / 2;

export const easeBackOut = (p: number, overshoot = 1.6): number => {
  const c1 = overshoot;
  const c3 = c1 + 1;
  return 1 + c3 * (p - 1) ** 3 + c1 * (p - 1) ** 2;
};

export const add = (a: Vec3, b: Vec3): Vec3 => [a[0] + b[0], a[1] + b[1], a[2] + b[2]];

export const sub = (a: Vec3, b: Vec3): Vec3 => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];

export const mul = (a: Vec3, s: number): Vec3 => [a[0] * s, a[1] * s, a[2] * s];

export const dot = (a: Vec3, b: Vec3): number => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

export const cross = (a: Vec3, b: Vec3): Vec3 => [
  a[1] * b[2] - a[2] * b[1],
  a[2] * b[0] - a[0] * b[2],
  a[0] * b[1] - a[1] * b[0],
];

export const norm = (a: Vec3): Vec3 => {
  const len = Math.hypot(a[0], a[1], a[2]) || 1;
  return [a[0] / len, a[1] / len, a[2] / len];
};

// Rodrigues rotation of vector p around unit axis k by angle (radians).
export const rot = (p: Vec3, k: Vec3, angle: number): Vec3 => {
  const c = Math.cos(angle);
  const s = Math.sin(angle);
  const d = dot(k, p);
  const x = cross(k, p);
  return [
    p[0] * c + x[0] * s + k[0] * d * (1 - c),
    p[1] * c + x[1] * s + k[1] * d * (1 - c),
    p[2] * c + x[2] * s + k[2] * d * (1 - c),
  ];
};

export function createProjector(
  origin: Vec2,
  ex: Vec2 = DIMETRIC_EX,
  ey: Vec2 = DIMETRIC_EY,
): Projector {
  const rawView = cross([ex[0], ey[0], 0], [ex[1], ey[1], -1]);
  const orientedView: Vec3 = rawView[2] < 0 ? mul(rawView, -1) : rawView;
  const view = norm(orientedView);

  return {
    origin,
    ex,
    ey,
    view,
    project(p: Vec3): Vec2 {
      return [
        origin[0] + p[0] * ex[0] + p[1] * ey[0],
        origin[1] + p[0] * ex[1] + p[1] * ey[1] - p[2],
      ];
    },
  };
}

const r2 = (n: number): number => Math.round(n * 100) / 100;

export function pathOf(pts: readonly Vec2[], close = true): string {
  const first = pts[0];
  if (!first) return "";
  let d = `M${r2(first[0])} ${r2(first[1])}`;
  for (let i = 1; i < pts.length; i++) {
    const pt = pts[i];
    if (pt) d += `L${r2(pt[0])} ${r2(pt[1])}`;
  }
  return close ? `${d}Z` : d;
}

export function pathMany(lists: readonly (readonly Vec2[])[], close = true): string {
  let out = "";
  for (const list of lists) {
    out += pathOf(list, close);
  }
  return out;
}

export function transformPts(
  pts: readonly Vec3[],
  center: Vec3,
  tiltAxis: Vec3,
  tiltAngle: number,
  yawAngle: number,
  offset: Vec3 = [0, 0, 0],
): Vec3[] {
  const hasYaw = Math.abs(yawAngle) > 1e-6;
  const hasTilt = Math.abs(tiltAngle) > 1e-6;
  const zAxis: Vec3 = [0, 0, 1];
  const unitTilt = hasTilt ? norm(tiltAxis) : zAxis;

  return pts.map((p) => {
    let local = sub(p, center);
    if (hasYaw) local = rot(local, zAxis, yawAngle);
    if (hasTilt) local = rot(local, unitTilt, tiltAngle);
    return add(add(local, center), offset);
  });
}

// Flat rounded rectangle polygon in the XY plane at height z.
export function roundedRectXY(
  cx: number,
  cy: number,
  z: number,
  w: number,
  h: number,
  radius: number,
  segs = 5,
): Vec3[] {
  const hw = w / 2;
  const hh = h / 2;
  const r = Math.min(radius, hw, hh);
  const corners: readonly [number, number, number, number][] = [
    [cx + hw - r, cy - hh + r, -Math.PI / 2, 0],
    [cx + hw - r, cy + hh - r, 0, Math.PI / 2],
    [cx - hw + r, cy + hh - r, Math.PI / 2, Math.PI],
    [cx - hw + r, cy - hh + r, Math.PI, Math.PI * 1.5],
  ];
  const pts: Vec3[] = [];
  for (const [ox, oy, a0, a1] of corners) {
    for (let i = 0; i <= segs; i++) {
      const a = a0 + ((a1 - a0) * i) / segs;
      pts.push([ox + Math.cos(a) * r, oy + Math.sin(a) * r, z]);
    }
  }
  return pts;
}

// Project an extruded rounded slab into dark top cap + visible front/right side ribbon.
export function slabPaths(
  proj: Projector,
  cx: number,
  cy: number,
  w: number,
  h: number,
  z0: number,
  z1: number,
  radius: number,
  segs = 5,
  pose?: {
    readonly pivot?: Vec3;
    readonly tiltAxis?: Vec3;
    readonly tiltAngle?: number;
    readonly yawAngle?: number;
    readonly offset?: Vec3;
  },
): SlabPaths {
  const topRaw = roundedRectXY(cx, cy, z1, w, h, radius, segs);
  const botRaw = roundedRectXY(cx, cy, z0, w, h, radius, segs);

  const pivot: Vec3 = pose?.pivot ?? [cx, cy, (z0 + z1) / 2];
  const tiltAxis: Vec3 = pose?.tiltAxis ?? [1, 0, 0];
  const tiltAngle = pose?.tiltAngle ?? 0;
  const yawAngle = pose?.yawAngle ?? 0;
  const offset: Vec3 = pose?.offset ?? [0, 0, 0];

  const top3 = pose
    ? transformPts(topRaw, pivot, tiltAxis, tiltAngle, yawAngle, offset)
    : topRaw;
  const bot3 = pose
    ? transformPts(botRaw, pivot, tiltAxis, tiltAngle, yawAngle, offset)
    : botRaw;

  const top2 = top3.map((p) => proj.project(p));
  const bot2 = bot3.map((p) => proj.project(p));

  // Build visible vertical walls for solid fill (no seam strokes) and extract the smooth outer rim stroke.
  const sidePolys: Vec2[][] = [];
  const edgeSegs: Vec2[][] = [];
  const visibleFlags: boolean[] = [];
  const n = top3.length;
  for (let i = 0; i < n; i++) {
    const j = (i + 1) % n;
    const t0 = top3[i];
    const t1 = top3[j];
    const b0 = bot3[i];
    const pt0 = top2[i];
    const pt1 = top2[j];
    const pb1 = bot2[j];
    const pb0 = bot2[i];
    if (!t0 || !t1 || !b0 || !pt0 || !pt1 || !pb1 || !pb0) {
      visibleFlags.push(false);
      continue;
    }
    const e1 = sub(t1, t0);
    const e2 = sub(b0, t0);
    const normal = cross(e2, e1);
    const isVisible = dot(normal, proj.view) > 0;
    visibleFlags.push(isVisible);
    if (isVisible) {
      sidePolys.push([pt0, pt1, pb1, pb0]);
      edgeSegs.push([pb0, pb1]);
    }
  }

  // Add only the two outer vertical silhouette edges where front-facing meets back-facing.
  for (let i = 0; i < n; i++) {
    const prev = (i - 1 + n) % n;
    if (visibleFlags[i] !== visibleFlags[prev]) {
      const pt = top2[i];
      const pb = bot2[i];
      if (pt && pb) edgeSegs.push([pt, pb]);
    }
  }

  return {
    top: pathOf(top2, true),
    side: pathMany(sidePolys, true),
    sideEdge: pathMany(edgeSegs, false),
    bottom: pathOf(bot2, true),
  };
}

// Build back-face-culled 3D box faces sorted back-to-front by face center along view vector.
export function prismFaces(
  proj: Projector,
  center: Vec3,
  hx: number,
  hy: number,
  hz: number,
  tiltAxis: Vec3 = [1, 0, 0],
  tiltAngle = 0,
  yawAngle = 0,
  offset: Vec3 = [0, 0, 0],
): PrismResult {
  const [cx, cy, cz] = center;
  const cornersRaw: readonly Vec3[] = [
    [cx - hx, cy - hy, cz - hz], // 0
    [cx + hx, cy - hy, cz - hz], // 1
    [cx + hx, cy + hy, cz - hz], // 2
    [cx - hx, cy + hy, cz - hz], // 3
    [cx - hx, cy - hy, cz + hz], // 4
    [cx + hx, cy - hy, cz + hz], // 5
    [cx + hx, cy + hy, cz + hz], // 6
    [cx - hx, cy + hy, cz + hz], // 7
  ];

  const corners = transformPts(cornersRaw, center, tiltAxis, tiltAngle, yawAngle, offset);
  const projected = corners.map((p) => proj.project(p));

  const faceDefs: readonly {
    readonly indices: readonly [number, number, number, number];
    readonly normal: Vec3;
    readonly kind: FaceKind;
  }[] = [
    { indices: [4, 5, 6, 7], normal: [0, 0, 1], kind: "top" },
    { indices: [0, 3, 2, 1], normal: [0, 0, -1], kind: "top" },
    { indices: [0, 1, 5, 4], normal: [0, -1, 0], kind: "front" },
    { indices: [2, 3, 7, 6], normal: [0, 1, 0], kind: "front" },
    { indices: [1, 2, 6, 5], normal: [1, 0, 0], kind: "right" },
    { indices: [3, 0, 4, 7], normal: [-1, 0, 0], kind: "right" },
  ];

  const unitTilt = Math.abs(tiltAngle) > 1e-6 ? norm(tiltAxis) : ([0, 0, 1] as Vec3);
  const zAxis: Vec3 = [0, 0, 1];
  const visible: VisibleFace[] = [];

  for (const def of faceDefs) {
    let n = def.normal;
    if (Math.abs(yawAngle) > 1e-6) n = rot(n, zAxis, yawAngle);
    if (Math.abs(tiltAngle) > 1e-6) n = rot(n, unitTilt, tiltAngle);
    if (dot(n, proj.view) <= 0) continue;

    const [i0, i1, i2, i3] = def.indices;
    const c0 = corners[i0];
    const c1 = corners[i1];
    const c2 = corners[i2];
    const c3 = corners[i3];
    const p0 = projected[i0];
    const p1 = projected[i1];
    const p2 = projected[i2];
    const p3 = projected[i3];
    if (!c0 || !c1 || !c2 || !c3 || !p0 || !p1 || !p2 || !p3) continue;
    const mid: Vec3 = [
      (c0[0] + c1[0] + c2[0] + c3[0]) / 4,
      (c0[1] + c1[1] + c2[1] + c3[1]) / 4,
      (c0[2] + c1[2] + c2[2] + c3[2]) / 4,
    ];
    visible.push({
      kind: def.kind,
      d: pathOf([p0, p1, p2, p3], true),
      depth: dot(mid, proj.view),
    });
  }

  visible.sort((a, b) => a.depth - b.depth);

  const tc0 = projected[4];
  const tc1 = projected[5];
  const tc2 = projected[6];
  const tc3 = projected[7];
  return {
    faces: visible,
    topCorners: tc0 && tc1 && tc2 && tc3 ? [tc0, tc1, tc2, tc3] : [],
  };
}

// Back-to-front topological order for axis-aligned footprints (larger x and smaller y are closer).
export function paintOrder<T extends FootprintItem>(items: readonly T[]): T[] {
  const eps = 1e-6;
  const n = items.length;
  const behind: number[][] = Array.from({ length: n }, () => []);
  const indeg = new Array<number>(n).fill(0);
  const ovl = (a0: number, a1: number, b0: number, b1: number): boolean =>
    Math.min(a1, b1) - Math.max(a0, b0) > eps;

  for (let i = 0; i < n; i++) {
    const a = items[i];
    if (!a) continue;
    for (let j = i + 1; j < n; j++) {
      const b = items[j];
      if (!b) continue;
      let first = -1;
      if (ovl(a.y0, a.y1, b.y0, b.y1)) {
        first = a.x1 <= b.x0 + eps ? i : b.x1 <= a.x0 + eps ? j : -1;
      }
      if (first < 0 && ovl(a.x0, a.x1, b.x0, b.x1)) {
        first = a.y0 >= b.y1 - eps ? i : b.y0 >= a.y1 - eps ? j : -1;
      }
      if (first < 0) continue;
      const second = first === i ? j : i;
      const adj = behind[first];
      if (adj) adj.push(second);
      indeg[second] = (indeg[second] ?? 0) + 1;
    }
  }

  const out: T[] = [];
  const done = new Array<boolean>(n).fill(false);
  for (let k = 0; k < n; k++) {
    let pick = -1;
    for (let i = 0; i < n; i++) {
      if (!done[i] && indeg[i] === 0) {
        pick = i;
        break;
      }
    }
    if (pick < 0) {
      for (let i = 0; i < n; i++) {
        if (!done[i]) {
          pick = i;
          break;
        }
      }
    }
    if (pick < 0) break;
    done[pick] = true;
    const item = items[pick];
    if (item) out.push(item);
    const adj = behind[pick];
    if (adj) {
      for (const j of adj) {
        indeg[j] = (indeg[j] ?? 0) - 1;
      }
    }
  }
  return out;
}

export function overlaps(items: readonly FootprintItem[], eps = 0.01): [FootprintItem, FootprintItem][] {
  const bad: [FootprintItem, FootprintItem][] = [];
  for (let i = 0; i < items.length; i++) {
    const a = items[i];
    if (!a) continue;
    for (let j = i + 1; j < items.length; j++) {
      const b = items[j];
      if (!b) continue;
      if (
        Math.min(a.x1, b.x1) - Math.max(a.x0, b.x0) > eps &&
        Math.min(a.y1, b.y1) - Math.max(a.y0, b.y0) > eps
      ) {
        bad.push([a, b]);
      }
    }
  }
  return bad;
}

export function svgEl<K extends keyof SVGElementTagNameMap>(
  tag: K,
  attrs: Record<string, string | number>,
  parent?: Element,
): SVGElementTagNameMap[K] {
  const node = document.createElementNS(SVG_NS, tag);
  for (const [k, v] of Object.entries(attrs)) {
    node.setAttribute(k, String(v));
  }
  if (parent) parent.appendChild(node);
  return node;
}

export function travel(a: readonly Vec2[], b: readonly Vec2[], pxPerUnit: number): number {
  let maxDist = 0;
  for (let i = 0; i < a.length && i < b.length; i++) {
    const pa = a[i];
    const pb = b[i];
    if (!pa || !pb) continue;
    const dist = Math.hypot(pb[0] - pa[0], pb[1] - pa[1]);
    if (dist > maxDist) maxDist = dist;
  }
  return maxDist * pxPerUnit;
}

export function createEcho<THandle extends { g: SVGGElement }>(
  parent: Element,
  makeCopy: (g: SVGGElement, index: number) => THandle,
  opts: EchoOptions = {},
): EchoHandle<THandle> {
  const shutter = opts.shutter ?? 90;
  const spacing = opts.spacing ?? 1.5;
  const maxCopies = opts.copies ?? 16;

  const host = svgEl("g", {}, parent);
  host.style.isolation = "isolate";

  const layers: THandle[] = [];
  const getLayer = (i: number): THandle => {
    const existing = layers[i];
    if (existing) return existing;
    const g = svgEl("g", {}, host);
    const created = makeCopy(g, i);
    layers[i] = created;
    return created;
  };

  getLayer(0);
  let blurred = false;

  const clear = (): void => {
    if (!blurred) return;
    blurred = false;
    for (let i = 0; i < layers.length; i++) {
      const layer = layers[i];
      if (!layer) continue;
      if (i === 0) {
        layer.g.style.removeProperty("opacity");
        layer.g.style.removeProperty("mix-blend-mode");
      } else {
        layer.g.style.display = "none";
      }
    }
  };

  return {
    host,
    open(enabled: boolean): number {
      return enabled ? Math.max(0, shutter) / 360 : 0;
    },
    paint(drawAt, streakPx, enabled): number {
      if (!enabled || !(streakPx > 0.5)) {
        clear();
        drawAt(getLayer(0), 0);
        return 0;
      }

      blurred = true;
      const count = Math.min(maxCopies, Math.max(2, Math.ceil(streakPx / spacing)));
      const limit = Math.max(count, layers.length);

      for (let i = 0; i < limit; i++) {
        if (i >= count) {
          const unused = layers[i];
          if (unused) unused.g.style.display = "none";
          continue;
        }
        const layer = getLayer(i);
        const share =
          Math.round(((i + 1) * 255) / count) - Math.round((i * 255) / count);
        layer.g.style.display = "";
        layer.g.style.opacity = String(share / 255);
        layer.g.style.mixBlendMode = "plus-lighter";
        drawAt(layer, i / (count - 1) - 0.5);
      }
      return count;
    },
  };
}

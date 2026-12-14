import type { DrawCommand, DrawRect } from "@wasmoffice/wasm/abi/drawing";

export type ImageClip = Extract<DrawCommand, { op: "clipPath" }> & {
  rectangle?: never;
};

type Point = { x: number; y: number };
type Span = { left: number; right: number; direction: number };

const samples = 4;
export const imageCoverage = Uint8Array.from({ length: 17 }, (_, count) =>
  Math.round(255 * (count / 16) ** 1.5),
);

function floorImageEdge(value: number): number {
  const integer = Math.round(value);
  // An affine change of basis can put an exact pixel edge just below its integer.
  return Math.abs(value - integer) <= 2 * Number.EPSILON * Math.abs(value)
    ? integer
    : Math.floor(value);
}

export function imageDeviceEdges(
  matrix: DOMMatrix,
  rect: DrawRect,
): [number, number, number, number] | undefined {
  if (matrix.b || matrix.c || matrix.a <= 0 || matrix.d <= 0) return;
  const left = floorImageEdge(matrix.a * rect.x + matrix.e);
  const top = floorImageEdge(matrix.d * rect.y + matrix.f);
  const right = floorImageEdge(matrix.a * (rect.x + rect.width) + matrix.e) + 1;
  const bottom =
    floorImageEdge(matrix.d * (rect.y + rect.height) + matrix.f) + 1;
  if ([left, top, right, bottom].every(Number.isSafeInteger))
    return [left, top, right, bottom];
}

function midpoint(a: Point, b: Point): Point {
  return { x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5 };
}

function flatten(
  start: Point,
  a: Point,
  b: Point,
  end: Point,
  segment: (from: Point, to: Point) => boolean,
  depth = 0,
): boolean {
  const middle = midpoint(start, end);
  const near = (p: Point) => (p.x - middle.x) ** 2 + (p.y - middle.y) ** 2 <= 1;
  if (depth === 10 || (near(a) && near(b))) return segment(start, end);
  const p = midpoint(start, a);
  const q = midpoint(a, b);
  const r = midpoint(b, end);
  const s = midpoint(p, q);
  const t = midpoint(q, r);
  const join = midpoint(s, t);
  return (
    flatten(start, p, s, join, segment, depth + 1) &&
    flatten(join, t, r, end, segment, depth + 1)
  );
}

export function imageClipCoverage(
  clip: ImageClip,
  matrix: DOMMatrix,
  box: DrawRect,
): Uint8Array | undefined {
  if (box.height > 8192) return;
  const rows: Span[][] = Array.from({ length: box.height * samples }, () => []);
  const point = (x: number, y: number): Point => {
    const p = matrix.transformPoint({ x, y });
    return { x: p.x - box.x, y: p.y - box.y };
  };
  let intersections = 0;
  const segment = (from: Point, to: Point): boolean => {
    if (![from.x, from.y, to.x, to.y].every(Number.isFinite)) return false;
    const [a, b] = from.y <= to.y ? [from, to] : [to, from];
    const first = Math.floor(a.y * samples);
    const last = Math.floor(b.y * samples);
    const top = Math.max(0, first);
    const bottom = Math.min(rows.length - 1, last);
    intersections += Math.max(0, bottom - top + 1);
    if (intersections > 131072) return false;
    const direction = first === last ? 0 : a === from ? 1 : -1;
    for (let row = top; row <= bottom; row++) {
      let x0 = a.x;
      let x1 = b.x;
      if (direction) {
        const slope = (b.x - a.x) / (b.y - a.y);
        x0 += Math.max(0, row / samples - a.y) * slope;
        x1 = a.x + (Math.min(b.y, (row + 1) / samples) - a.y) * slope;
      }
      rows[row]!.push({
        left: Math.floor(Math.min(x0, x1) * samples),
        right: Math.floor(Math.max(x0, x1) * samples),
        direction,
      });
    }
    return true;
  };
  let start: Point | undefined;
  let previous: Point | undefined;
  for (const item of clip.path) {
    if (item.op === "move" || item.op === "close") {
      if (start && previous && previous !== start && !segment(previous, start))
        return;
      start = item.op === "move" ? point(item.x, item.y) : start;
      previous = start;
    } else if (previous) {
      const end = point(item.x, item.y);
      if (
        !(item.op === "cubic"
          ? flatten(
              previous,
              point(item.x1, item.y1),
              point(item.x2, item.y2),
              end,
              segment,
            )
          : segment(previous, end))
      )
        return;
      previous = end;
    }
  }
  if (start && previous && previous !== start && !segment(previous, start))
    return;
  const counts = new Uint8Array(box.width * box.height);
  const lastSample = box.width * samples - 1;
  for (let row = 0; row < rows.length; row++) {
    const spans = rows[row]!.sort((a, b) => a.left - b.left);
    const offset = Math.floor(row / samples) * box.width;
    for (let i = 0; i < spans.length;) {
      const first = spans[i++]!;
      let end = first.right;
      let winding = first.direction;
      while (i < spans.length) {
        const next = spans[i]!;
        if (next.left > end && !(clip.evenOdd ? winding & 1 : winding)) break;
        end = Math.max(end, next.right);
        winding += next.direction;
        i++;
      }
      for (let sx = Math.max(0, first.left); sx <= Math.min(lastSample, end);) {
        const x = Math.floor(sx / samples);
        const count = Math.min(samples - (sx % samples), end - sx + 1);
        counts[offset + x] = counts[offset + x]! + count;
        sx += count;
      }
    }
  }
  return counts;
}

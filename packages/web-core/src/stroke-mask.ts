import { tryCreateCanvas2D, type Canvas2D } from "./canvas-context.js";
import type { PathSegment, StrokeGeometry } from "@wasmoffice/wasm/abi/drawing";

interface MaskBox {
  left: number;
  top: number;
  width: number;
  height: number;
  scale: number;
}

export interface PathMaskSource {
  cache: StrokeMaskCache;
  path: PathSegment[];
  outline: PathSegment[] | undefined;
  geometry: StrokeGeometry | undefined;
  bounded?: true;
}

type MaskEntry =
  | { bytes: number; data: ImageData }
  | {
      bytes: number;
      alpha: Uint8Array;
      width: number;
      height: number;
    };

const maskByteLimit = 512 * 1024;
const exactNumber = (value: number) =>
  Object.is(value, -0) ? "-0" : String(value);

function pathKey(path: PathSegment[]): string {
  return path
    .map((segment) => {
      if (segment.op === "close") return "close";
      const { op, x, y } = segment;
      const points =
        segment.op === "cubic"
          ? [segment.x1, segment.y1, segment.x2, segment.y2, x, y]
          : [x, y];
      return `${op},${points.map(exactNumber).join(",")}`;
    })
    .join(";");
}

/** The uncolored coverage is independent of the destination, clip and fill color. */
export class StrokeMaskCache {
  private readonly paths = new WeakMap<Path2D, number>();
  private nextId = 0;
  private readonly masks = new Map<string, MaskEntry>();
  private bytes = 0;

  key(path: Path2D, context: Canvas2D, m: DOMMatrix, box: MaskBox): string {
    let id = this.paths.get(path);
    if (id === undefined) {
      id = ++this.nextId;
      this.paths.set(path, id);
    }
    return [
      "glyph",
      id,
      m.a,
      m.b,
      m.c,
      m.d,
      m.e - box.left,
      m.f - box.top,
      box.width,
      box.height,
      box.scale,
      context.lineWidth,
      context.lineCap,
      context.lineJoin,
      context.miterLimit,
    ].join(",");
  }

  pathKey(
    source: PathMaskSource,
    context: Canvas2D,
    m: DOMMatrix,
    box: MaskBox,
  ): string | undefined {
    const area = box.width * box.height;
    if (area >= maskByteLimit) return;
    const key = [
      "path",
      source.geometry ?? "unclassified",
      source.bounded ? "bounded" : "contours",
      source.outline ? "explicit" : "generated",
      pathKey(source.path),
      source.outline ? pathKey(source.outline) : "",
      [
        m.a,
        m.b,
        m.c,
        m.d,
        m.e,
        m.f,
        box.left,
        box.top,
        box.width,
        box.height,
        box.scale,
        context.lineWidth,
        context.miterLimit,
      ]
        .map(exactNumber)
        .join(","),
      context.lineCap,
      context.lineJoin,
    ].join("|");
    return area + 2 * key.length <= maskByteLimit ? key : undefined;
  }

  get(key: string): ImageData | undefined {
    const entry = this.masks.get(key);
    if (!entry) return;
    if ("data" in entry) return entry.data;
    const data = new ImageData(entry.width, entry.height);
    for (let p = 0; p < entry.alpha.length; p++)
      data.data[p * 4 + 3] = entry.alpha[p]!;
    return data;
  }

  store(key: string, data: ImageData, alphaOnly = false): void {
    const { width, height } = data;
    const bytes = alphaOnly
      ? width * height + 2 * key.length
      : data.data.byteLength;
    if (bytes > maskByteLimit) return;
    const previous = this.masks.get(key);
    if (previous) {
      this.bytes -= previous.bytes;
      this.masks.delete(key);
    }
    while (this.bytes + bytes > maskByteLimit || this.masks.size >= 512) {
      const oldest = this.masks.entries().next().value;
      if (!oldest) break;
      this.masks.delete(oldest[0]);
      this.bytes -= oldest[1].bytes;
    }
    if (alphaOnly) {
      const alpha = new Uint8Array(width * height);
      for (let p = 0; p < alpha.length; p++) alpha[p] = data.data[p * 4 + 3]!;
      this.masks.set(key, { bytes, alpha, width, height });
    } else this.masks.set(key, { bytes, data });
    this.bytes += bytes;
  }

  clear(): void {
    this.masks.clear();
    this.bytes = 0;
  }
}

export function buildStrokeMask(
  context: Canvas2D,
  outline: Path2D,
  matrix: DOMMatrix,
  { left, top, width, height, scale }: MaskBox,
  inclusive: boolean,
  strokePath?: (samples: number) => Path2D,
): ImageData | undefined {
  const sampleWidth = width * 4,
    sampleHeight = height * 4;
  const doc =
    "ownerDocument" in context.canvas
      ? context.canvas.ownerDocument
      : undefined;
  const created = tryCreateCanvas2D(
    1,
    1,
    { willReadFrequently: true },
    { doc },
  );
  if (!created) return;
  const { canvas: mask } = created;
  mask.width = width * scale;
  mask.height = height * scale;

  try {
    const sample =
      mask.getContext("2d", { willReadFrequently: true }) ?? created.context;
    const device = new Path2D();
    device.addPath(outline, matrix);
    sample.setTransform(4, 0, 0, 4, -left * 4, -top * 4);
    if (strokePath) {
      sample.setTransform(
        matrix.a * scale,
        matrix.b * scale,
        matrix.c * scale,
        matrix.d * scale,
        (matrix.e - left) * scale,
        (matrix.f - top) * scale,
      );
      sample.lineWidth = context.lineWidth;
      sample.lineJoin = context.lineJoin;
      sample.lineCap = context.lineCap;
      sample.miterLimit = context.miterLimit;
      sample.stroke(strokePath(width * height * 16));
    } else sample.fill(device);
    const pixels = sample.getImageData(0, 0, mask.width, mask.height).data;
    if (scale === 8) {
      // Skia can drop narrow corner coverage at 4x. Collapse the finer mask into the same cells.
      const stride = mask.width * 4;
      for (let y = 0; y < sampleHeight; y++)
        for (let x = 0; x < sampleWidth; x++) {
          const at = 2 * y * stride + x * 8 + 3;
          pixels[(y * sampleWidth + x) * 4 + 3] =
            pixels[at]! |
            pixels[at + 4]! |
            pixels[at + stride]! |
            pixels[at + stride + 4]!;
        }
    }
    const data = new ImageData(width, height);
    const counts = new Uint8Array(width * height);
    for (let p = 0; p < width * height * 16; p++) {
      const offset = p * 4 + 3;
      if (!pixels[offset]) continue;
      const sx = p % sampleWidth,
        sy = Math.floor(p / sampleWidth);
      // Splash's inclusive upper bounds retain cells touched only at an edge.
      if (inclusive)
        for (const [dx, dy] of [
          [1, 0],
          [0, 1],
          [1, 1],
        ] as const) {
          const x = sx + dx,
            y = sy + dy,
            at = (y * sampleWidth + x) * 4 + 3;
          if (
            x < sampleWidth &&
            y < sampleHeight &&
            !pixels[at] &&
            sample.isPointInPath(device, x, y)
          )
            pixels[at] = 1;
        }
      const at = (sy >>> 2) * width + (sx >>> 2);
      counts[at] = counts[at]! + 1;
    }
    const gamma = Uint8Array.from({ length: 17 }, (_, n) =>
      Math.round(255 * (n / 16) ** 1.5),
    );
    for (let p = 0; p < counts.length; p++)
      if (counts[p]) data.data[p * 4 + 3] = gamma[counts[p]!]!;
    return data;
  } finally {
    mask.width = mask.height = 0;
  }
}

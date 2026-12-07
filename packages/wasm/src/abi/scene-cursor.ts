import type {
  ClipBounds,
  DrawCommand,
  DrawGlyphRun,
  DrawingRegion,
  DrawStyle,
  GradientClip,
  PathSegment,
} from "./drawing.js";
import { SceneOperands } from "./scene-operands.js";

export const defaultSceneStyle: DrawStyle = {
  fillAlpha: 1,
  strokeAlpha: 1,
  evenOdd: false,
  cap: 0,
  join: 0,
  miter: 10,
  dash: [],
  dashOffset: 0,
  blend: "normal",
};

const blendModes: readonly DrawStyle["blend"][] = [
  "normal",
  "multiply",
  "difference",
  "overlay",
  "darken",
  "soft-light",
  "color",
];

const chartSpans = new WeakMap<
  DrawCommand[],
  Map<number, { end: number; key: string }>
>();

export function chartTileSpans(region: DrawingRegion) {
  return chartSpans.get(region.commands);
}

export class SceneCursor {
  constructor(
    private readonly data: DataView,
    private readonly wide: boolean,
    private readonly stringAt: (index: number) => string,
    offset: number,
  ) {
    this.offset = offset;
  }
  offset: number;

  fork(): SceneCursor {
    return new SceneCursor(this.data, this.wide, this.stringAt, 0);
  }

  get length(): number {
    return this.data.byteLength;
  }

  peek(): number {
    return this.data.getInt32(this.offset, true);
  }

  int(): number {
    const value = this.data.getInt32(this.offset, true);
    this.offset += 4;
    return value;
  }
  number(): number {
    const value = this.wide
      ? this.data.getFloat64(this.offset, true)
      : this.data.getFloat32(this.offset, true);
    this.offset += this.wide ? 8 : 4;
    // Preserve the canonical zero used by document geometry and JSON output.
    return value + 0;
  }
  bool(): boolean {
    return this.int() !== 0;
  }
  string(): string {
    return this.stringAt(this.int());
  }
  bytes(): Uint8Array {
    const count = this.int();
    if (count < 0 || count > this.data.byteLength - this.offset)
      throw new Error("Invalid scene byte count");
    const value = new Uint8Array(
      this.data.buffer,
      this.data.byteOffset + this.offset,
      count,
    );
    this.offset += count;
    return value;
  }
  array<T>(read: () => T, count = this.int()): T[] {
    if (count < 0 || count > (this.data.byteLength - this.offset) / 4)
      throw new Error("Invalid scene count");
    return Array.from({ length: count }, read);
  }
  rect<T extends { x: number; y: number; width: number; height: number }>(
    out: T,
  ): T {
    out.x = this.number();
    out.y = this.number();
    out.width = this.number();
    out.height = this.number();
    return out;
  }
  matrix(out = { a: 1, b: 0, c: 0, d: 1, e: 0, f: 0 }) {
    out.a = this.number();
    out.b = this.number();
    out.c = this.number();
    out.d = this.number();
    out.e = this.number();
    out.f = this.number();
    return out;
  }
  nested(): SceneCursor {
    const length = this.int();
    if (length < 4 || length > this.data.byteLength - this.offset)
      throw new Error("Invalid nested scene span");
    const data = new DataView(
      this.data.buffer,
      this.data.byteOffset + this.offset,
      length,
    );
    this.offset += length;
    return new SceneCursor(data, this.wide, this.stringAt, 0);
  }
  bounds(read = () => this.number()): ClipBounds {
    return [read(), read(), read(), read()];
  }
  path(): PathSegment[] {
    return this.array(() => {
      switch (this.int()) {
        case 0:
          return { op: "move", x: this.number(), y: this.number() };
        case 1:
          return { op: "line", x: this.number(), y: this.number() };
        case 2:
          return {
            op: "cubic",
            x1: this.number(),
            y1: this.number(),
            x2: this.number(),
            y2: this.number(),
            x: this.number(),
            y: this.number(),
          };
        case 3:
          return { op: "close" };
        default:
          throw new Error("Invalid scene path segment");
      }
    });
  }
  stops() {
    return this.array(() => ({
      position: this.number(),
      color: this.string(),
      opacity: this.number(),
    }));
  }
  shading(): GradientClip | undefined {
    const count = this.int();
    if (count === -1) return undefined;
    return {
      axial: {
        transforms: this.array(() => this.matrix(), count),
        startX: this.number(),
        endX: this.number(),
        y: this.number(),
        startBounded: this.bool(),
        endBounded: this.bool(),
      },
    };
  }
  style(): DrawStyle {
    return {
      fillAlpha: this.number(),
      strokeAlpha: this.number(),
      evenOdd: this.bool(),
      cap: this.int(),
      join: this.int(),
      miter: this.number(),
      dash: this.array(() => this.number()),
      dashOffset: this.number(),
      blend: blendModes[this.int()]!,
    };
  }
  glyphs(): DrawGlyphRun[] {
    const runs: DrawGlyphRun[] = [];
    for (let remaining = this.int(); remaining > 0;) {
      const count = this.int();
      if (count < 1 || count > remaining)
        throw new Error("Invalid scene glyph run");
      const upem = this.int();
      const bounds = this.bool() ? this.bounds(() => this.int()) : null;
      const width = this.number(),
        scaleX = this.number(),
        scaleY = this.number();
      runs.push([
        upem,
        bounds,
        width,
        scaleX,
        scaleY,
        this.array(() => [this.string(), this.number(), this.number()], count),
      ]);
      remaining -= count;
    }
    return runs;
  }
  commands(): DrawCommand[] {
    const count = this.int();
    const commands: DrawCommand[] = [];
    const operands = new SceneOperands<DrawCommand[]>([], defaultSceneStyle);
    for (let index = 0; index < count; index++) {
      const kind = this.data.getInt32(this.offset, true);
      if (kind === 24) {
        this.int();
        const rowCount = this.int();
        if (
          rowCount < 2 ||
          rowCount > count - index ||
          rowCount > (this.data.byteLength - this.offset) / 4
        )
          throw new Error("Invalid scene image row");
        const key = this.string();
        const sampling = this.int();
        const preservePixels = this.bool();
        const y = this.number(),
          width = this.number(),
          height = this.number();
        for (let i = 0; i < rowCount; i++) {
          commands.push({
            op: "image",
            image: {
              x: this.number(),
              y,
              width,
              height,
              key,
              interpolate: sampling < 0 ? null : sampling === 1,
            },
            ...(preservePixels ? { preservePixels: true } : {}),
          });
        }
        index += rowCount - 1;
      } else if (kind === 19) {
        this.int();
        const key = this.string();
        const start = commands.length;
        const nested = this.nested();
        for (const command of nested.commands()) commands.push(command);
        if (nested.offset !== nested.length)
          throw new Error("Invalid chart scene length");
        let spans = chartSpans.get(commands);
        if (!spans) chartSpans.set(commands, (spans = new Map()));
        spans.set(start, { end: commands.length, key });
      } else
        commands.push(
          structuredClone(
            operands.read(this, (nested) => {
              const commands = nested.commands();
              if (nested.offset !== nested.length)
                throw new Error("Invalid nested scene length");
              return commands;
            }),
          ),
        );
    }
    return commands;
  }
}

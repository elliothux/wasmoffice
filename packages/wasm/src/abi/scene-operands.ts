import type {
  DrawCommand,
  RectangleDashSpan,
  StrokeGeometry,
} from "./drawing.js";
import type { SceneCursor } from "./scene-cursor.js";

type Command<Op extends DrawCommand["op"]> = Extract<DrawCommand, { op: Op }>;
type Group = Command<"layer" | "mask" | "tile">;

export type ReplayCommand<Body> =
  | Exclude<DrawCommand, Group>
  | (Omit<Command<"layer">, "commands"> & { commands: Body })
  | (Omit<Command<"mask">, "commands" | "mask"> & {
      commands: Body;
      mask: Body;
    })
  | (Omit<Command<"tile">, "commands"> & { commands: Body });

const rect = () => ({ x: 0, y: 0, width: 0, height: 0 });
const matrix = () => ({ a: 1, b: 0, c: 0, d: 1, e: 0, f: 0 });
const pixelCenters = { op: "pixelCenters" } as const;
const integerGlyphs = { op: "integerScreenGlyphs" } as const;
const restore = { op: "restore" } as const;

/** Cursor-owned views. The renderer consumes each operation before reading the next. */
export class SceneOperands<Body> {
  private readonly fill: Command<"fillRect"> = {
    op: "fillRect",
    rect: { ...rect(), color: "" },
  };
  private readonly gradient: Command<"gradientRect"> = {
    op: "gradientRect",
    rect: rect(),
    stops: [],
  };
  private readonly radial: Command<"radialGradientRect"> = {
    op: "radialGradientRect",
    rect: rect(),
    stops: [],
    circles: [0, 0, 0, 0, 0, 0],
  };
  private readonly pattern: Command<"patternRect"> = {
    op: "patternRect",
    rect: rect(),
    period: 0,
    mask: [],
    zero: "",
    one: "",
  };
  private readonly stroke: Command<"strokeRect"> = {
    op: "strokeRect",
    rect: rect(),
    color: "",
    lineWidth: 0,
  };
  private readonly glyphs: Command<"glyphs"> = {
    op: "glyphs",
    x: 0,
    y: 0,
    color: "",
    runs: [],
  };
  private readonly image: Command<"image"> = {
    op: "image",
    image: { ...rect(), key: "", interpolate: null },
  };
  private readonly bitmapGlyph: Command<"bitmapGlyph"> = {
    op: "bitmapGlyph",
    image: { ...rect(), key: "", interpolate: null },
    ppemX: 0,
    ppemY: 0,
    opacity: 1,
  };
  private readonly imageCrop = { clip: rect(), visible: rect() };
  private readonly path: Command<"path"> = {
    op: "path",
    path: [],
    fill: "",
    stroke: "",
    lineWidth: 0,
  };
  private readonly transform: Command<"transform"> = {
    op: "transform",
    matrix: matrix(),
  };
  private readonly clipRect: Command<"clipRect"> = {
    op: "clipRect",
    rect: rect(),
  };
  private readonly imageFrame: Command<"clipRect"> = {
    op: "clipRect",
    rect: rect(),
    imageFrame: true,
  };
  private readonly clipPath: Extract<Command<"clipPath">, { path: unknown }> = {
    op: "clipPath",
    path: [],
    evenOdd: false,
  };
  private readonly clipBox: Extract<
    Command<"clipPath">,
    { rectangle: unknown }
  > = {
    op: "clipPath",
    rectangle: [0, 0, 0, 0],
    evenOdd: false,
  };
  private readonly style: Command<"style">;
  private readonly layer: Extract<ReplayCommand<Body>, { op: "layer" }>;
  private readonly mask: Extract<ReplayCommand<Body>, { op: "mask" }>;
  private readonly tile: Extract<ReplayCommand<Body>, { op: "tile" }>;

  constructor(empty: Body, style: ReturnType<SceneCursor["style"]>) {
    this.style = { op: "style", style };
    this.layer = { op: "layer", opacity: 1, commands: empty };
    this.mask = { op: "mask", mask: empty, commands: empty };
    this.tile = {
      op: "tile",
      width: 0,
      height: 0,
      rows: 0,
      columns: 0,
      matrix: matrix(),
      resolution: { x: 0, y: 0 },
      commands: empty,
    };
  }

  read(
    cursor: SceneCursor,
    nested: (cursor: SceneCursor) => Body,
  ): ReplayCommand<Body> {
    const kind = cursor.int();
    switch (kind) {
      case 0: {
        const command = this.fill;
        cursor.rect(command.rect);
        command.rect.color = cursor.string();
        if (cursor.bool()) command.screenFractional = true;
        else delete command.screenFractional;
        return command;
      }
      case 1: {
        const command = this.gradient;
        cursor.rect(command.rect);
        command.stops = cursor.stops();
        return command;
      }
      case 2: {
        const command = this.radial;
        cursor.rect(command.rect);
        command.stops = cursor.stops();
        for (let i = 0; i < 6; i++) command.circles[i] = cursor.number();
        return command;
      }
      case 3: {
        const command = this.pattern;
        cursor.rect(command.rect);
        command.period = cursor.number();
        const mask = cursor.bytes();
        command.mask.length = mask.length;
        for (let i = 0; i < mask.length; i++) command.mask[i] = mask[i]!;
        command.zero = cursor.string();
        command.one = cursor.string();
        command.screenDevice = cursor.bool();
        return command;
      }
      case 4: {
        const command = this.stroke;
        cursor.rect(command.rect);
        command.color = cursor.string();
        command.lineWidth = cursor.number();
        if (cursor.bool()) command.screenFractional = true;
        else delete command.screenFractional;
        return command;
      }
      case 5: {
        const command = this.glyphs;
        command.x = cursor.number();
        command.y = cursor.number();
        command.color = cursor.string();
        command.runs = cursor.glyphs();
        return command;
      }
      case 6: {
        const command = this.image;
        cursor.rect(command.image);
        command.image.key = cursor.string();
        const sampling = cursor.int();
        command.image.interpolate = sampling < 0 ? null : sampling === 1;
        if (cursor.bool()) command.preservePixels = true;
        else delete command.preservePixels;
        if (cursor.bool()) {
          cursor.rect(this.imageCrop.clip);
          cursor.rect(this.imageCrop.visible);
          command.crop = this.imageCrop;
        } else delete command.crop;
        return command;
      }
      case 7:
      case 20:
      case 21:
      case 22:
      case 23:
        return this.readPath(cursor, kind);
      case 8:
        cursor.matrix(this.transform.matrix);
        return this.transform;
      case 9: {
        const command = this.clipRect;
        cursor.rect(command.rect);
        const shading = cursor.shading();
        if (shading) command.shading = shading;
        else delete command.shading;
        return command;
      }
      case 25:
        cursor.rect(this.imageFrame.rect);
        return this.imageFrame;
      case 10:
        this.style.style = cursor.style();
        return this.style;
      case 11:
        return pixelCenters;
      case 12:
        return integerGlyphs;
      case 13:
        return restore;
      case 15: {
        const evenOdd = cursor.bool();
        let command: Command<"clipPath">;
        if (cursor.bool()) {
          command = this.clipBox;
          command.rectangle = cursor.bounds();
        } else {
          command = this.clipPath;
          command.path = cursor.path();
        }
        command.evenOdd = evenOdd;
        const shading = cursor.shading();
        if (shading) command.shading = shading;
        else delete command.shading;
        return command;
      }
      case 16:
        this.layer.opacity = cursor.number();
        this.layer.commands = nested(cursor.nested());
        return this.layer;
      case 17:
        if (cursor.bool()) this.mask.luminosity = true;
        else delete this.mask.luminosity;
        this.mask.backdrop = cursor.string();
        this.mask.transfer = cursor.string();
        this.mask.mask = nested(cursor.nested());
        this.mask.commands = nested(cursor.nested());
        return this.mask;
      case 18: {
        const command = this.tile;
        command.width = cursor.number();
        command.height = cursor.number();
        command.columns = cursor.int();
        command.rows = cursor.int();
        cursor.matrix(command.matrix);
        command.resolution.x = cursor.number();
        command.resolution.y = cursor.number();
        if (cursor.bool()) command.replay = true;
        else delete command.replay;
        command.commands = nested(cursor.nested());
        return command;
      }
      case 26: {
        const command = this.bitmapGlyph;
        cursor.rect(command.image);
        command.image.key = cursor.string();
        const sampling = cursor.int();
        command.image.interpolate = sampling < 0 ? null : sampling === 1;
        command.ppemX = cursor.int();
        command.ppemY = cursor.int();
        command.opacity = cursor.number();
        if (
          command.ppemX < 0 ||
          command.ppemY < 0 ||
          !Number.isFinite(command.opacity) ||
          command.opacity < 0 ||
          command.opacity > 1
        )
          throw new Error("Invalid scene bitmap glyph");
        return command;
      }
      default:
        throw new Error("Invalid scene command");
    }
  }

  private readPath(cursor: SceneCursor, kind: number): Command<"path"> {
    const command = this.path;
    command.path = cursor.path();
    command.fill = cursor.string();
    command.stroke = cursor.string();
    command.lineWidth = cursor.number();
    const geometry = cursor.string() as StrokeGeometry | "";
    if (geometry) command.strokeGeometry = geometry;
    else delete command.strokeGeometry;
    if (cursor.bool()) command.strokeNonRectangular = true;
    else delete command.strokeNonRectangular;
    delete command.strokeOutline;
    delete command.strokeBounds;
    delete command.strokeDashes;
    delete command.strokeDashesAxisAligned;
    delete command.rectangleDashes;
    delete command.textRule;
    switch (kind) {
      case 20:
        command.strokeOutline = cursor.path();
        if (cursor.bool()) command.strokeBounds = cursor.bounds();
        break;
      case 21: {
        const dashes = cursor.array(() =>
          cursor.array<[number, number]>(() => [
            cursor.number(),
            cursor.number(),
          ]),
        );
        command.strokeDashes = dashes;
        command.strokeDashesAxisAligned = dashes.every((points) =>
          points.every(
            ([x, y], i) =>
              i === 0 || x === points[i - 1]![0] || y === points[i - 1]![1],
          ),
        );
        break;
      }
      case 22:
        command.rectangleDashes = cursor.array<RectangleDashSpan>(() => [
          cursor.int(),
          cursor.number(),
          cursor.number(),
          cursor.number(),
          cursor.bool(),
        ]);
        break;
      case 23:
        command.textRule = true;
        break;
    }
    return command;
  }
}

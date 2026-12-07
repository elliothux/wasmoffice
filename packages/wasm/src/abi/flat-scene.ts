import type { DrawCommand, DrawingRegion, SceneNode } from "./drawing.js";
import { defaultSceneStyle, SceneCursor } from "./scene-cursor.js";
import { SceneOperands, type ReplayCommand } from "./scene-operands.js";
export { chartTileSpans } from "./scene-cursor.js";

const magic = 0x3243444f;
const rasterModes = [undefined, "fractional", "coverage"] as const;

/** Region offsets, fixed-width command words and a UTF-8 string table. */
export type FlatSceneBuffer = ArrayBuffer;
const headerBytes = 28;

const stringLimit = 32768;
const stringByteLimit = 4194304;

/** Reuses strings in ordered Worker replies while keeping local operands stable. */
export class SceneStrings {
  private readonly values: string[] = [];
  private readonly ids = new Map<string, number>();
  private bytes = 0;

  clear(): void {
    this.values.length = 0;
    this.ids.clear();
    this.bytes = 0;
  }

  send(publish: () => void): void {
    const count = this.values.length;
    const bytes = this.bytes;
    try {
      publish();
    } catch (error) {
      for (let i = count; i < this.values.length; i++)
        this.ids.delete(this.values[i]!);
      this.values.length = count;
      this.bytes = bytes;
      throw error;
    }
  }

  private retain(value: string, bytes: number): void {
    if (
      this.values.length >= stringLimit ||
      this.bytes + bytes > stringByteLimit ||
      this.ids.has(value)
    )
      return;
    this.ids.set(value, this.values.length);
    this.values.push(value);
    this.bytes += bytes;
  }

  decode(scene: FlatSceneBuffer): string[] {
    const data = new DataView(scene);
    const count = data.getInt32(12, true);
    const utf8 = new TextDecoder("utf-8", { ignoreBOM: true });
    let offset = data.getInt32(8, true);
    if (
      offset < headerBytes ||
      count < 0 ||
      count > (data.byteLength - offset) / 4
    )
      throw new Error("Invalid scene string table");
    const strings = Array.from({ length: count }, () => {
      const length = data.getInt32(offset, true);
      offset += 4;
      if (length < 0) {
        const value = this.values[-length - 1];
        if (value === undefined)
          throw new Error("Invalid retained scene string reference");
        return value;
      }
      if (offset + length > scene.byteLength)
        throw new Error("Invalid scene string length");
      const value = utf8.decode(new Uint8Array(scene, offset, length));
      offset += length;
      this.retain(value, length);
      return value;
    });
    if (offset !== scene.byteLength)
      throw new Error("Invalid scene string table length");
    return strings;
  }

  encode(scene: FlatSceneBuffer): FlatSceneBuffer {
    const data = new DataView(scene);
    const pool = data.getInt32(8, true);
    const count = data.getInt32(12, true);
    const utf8 = new TextDecoder("utf-8", { ignoreBOM: true });
    const source = new Uint8Array(scene);
    let output: Uint8Array<ArrayBuffer> | undefined;
    let written = pool;
    for (let i = 0, offset = pool; i < count; i++) {
      const length = data.getInt32(offset, true);
      const end = offset + 4 + length;
      const value = utf8.decode(source.subarray(offset + 4, end));
      const id = this.ids.get(value);
      if (id !== undefined && length > 0) {
        if (!output) {
          output = new Uint8Array(scene.byteLength);
          output.set(source.subarray(0, offset));
        }
        new DataView(output.buffer).setInt32(written, -1 - id, true);
        written += 4;
      } else {
        this.retain(value, length);
        output?.set(source.subarray(offset, end), written);
        written += end - offset;
      }
      offset = end;
    }
    return output ? output.buffer.slice(0, written) : scene;
  }
}

type RegionMetadata = Omit<DrawingRegion, "commands">;

export interface SceneRasterSource {
  readonly data: DataView<ArrayBuffer>;
  readonly wide: boolean;
  readonly strings: readonly string[];
  readonly region: RegionMetadata;
}

const regionSources = new WeakMap<
  DrawingRegion,
  {
    cursor: () => SceneCursor;
    source: () => SceneRasterSource;
  }
>();

export function sceneRasterSource(
  region: DrawingRegion,
): SceneRasterSource | undefined {
  return regionSources.get(region)?.source();
}

export function sceneRasterRegion(source: SceneRasterSource): DrawingRegion {
  const { region, data, wide, strings } = source;
  return sceneRegion(
    region,
    () =>
      new SceneCursor(
        data,
        wide,
        (index) => {
          const value = strings[index];
          if (value === undefined)
            throw new Error("Invalid scene string reference");
          return value;
        },
        0,
      ),
    () => source,
  );
}

function sceneRegion(
  metadata: RegionMetadata,
  cursor: () => SceneCursor,
  source: () => SceneRasterSource,
): DrawingRegion {
  let commands: DrawCommand[] | undefined;
  const region: DrawingRegion = {
    ...metadata,
    get commands() {
      if (!commands) {
        const reader = cursor();
        const decoded = reader.commands();
        if (reader.offset !== reader.length)
          throw new Error("Invalid scene command length");
        commands = decoded;
      }
      return commands;
    },
  };
  regionSources.set(region, { cursor, source });
  return region;
}

export type SceneNodeFilter = (node: SceneNode) => boolean;
export type SceneCommandSource = DrawCommand[] | SceneReplay;
type ChartReplay = { op: "chartTile"; key: string; commands: SceneReplay };

/** Sequential replay over the original bytes. Skipped nodes need no parsing. */
export class SceneReplay {
  readonly length: number;
  first = false;
  private remaining: number;
  private nextNode = 0;
  private rowCount = 0;
  private chart: ChartReplay | undefined;
  private imageLookahead: SceneReplay | undefined;
  private lookaheadOffset = 0;
  private lookaheadCommand: DrawCommand | undefined;
  private readonly operands = new SceneOperands<SceneCommandSource>(
    [],
    defaultSceneStyle,
  );
  private readonly row: Extract<DrawCommand, { op: "image" }> = {
    op: "image",
    image: { x: 0, y: 0, width: 0, height: 0, key: "", interpolate: null },
  };

  constructor(
    private readonly cursor: SceneCursor,
    private readonly nodes: readonly SceneNode[],
    private readonly select?: SceneNodeFilter,
  ) {
    this.length = this.remaining = cursor.int();
    if (this.remaining < 0 || this.remaining > cursor.length / 4)
      throw new Error("Invalid scene command count");
  }

  rewind(): void {
    this.cursor.offset = 4;
    this.remaining = this.length;
    this.nextNode = this.rowCount = 0;
    this.first = false;
  }

  get canBatchImages(): boolean {
    if (this.rowCount) return true;
    if (!this.remaining) return false;
    const op = this.cursor.peek();
    return op === 6 || op === 24;
  }

  get imageRunLimit(): number {
    return this.remaining + this.rowCount + 1;
  }

  startImageRun(): void {
    this.lookaheadOffset = 0;
    this.lookaheadCommand = undefined;
  }

  imageAhead(offset: number): DrawCommand | undefined {
    const lookahead = (this.imageLookahead ??= new SceneReplay(
      this.cursor.fork(),
      this.nodes,
      this.select,
    ));
    if (!this.lookaheadOffset || offset < this.lookaheadOffset) {
      this.lookaheadOffset = 0;
      lookahead.cursor.offset = this.cursor.offset;
      lookahead.remaining = this.remaining;
      lookahead.nextNode = this.nextNode;
      lookahead.rowCount = this.rowCount;
      if (this.rowCount) {
        Object.assign(lookahead.row.image, this.row.image);
        if (this.row.preservePixels) lookahead.row.preservePixels = true;
        else delete lookahead.row.preservePixels;
      }
    }
    while (this.lookaheadOffset < offset) {
      if (!lookahead.canBatchImages) return undefined;
      const node = lookahead.nodes[lookahead.nextNode];
      if (
        !lookahead.rowCount &&
        node?.byteOffset === lookahead.cursor.offset &&
        lookahead.select &&
        !lookahead.select(node)
      )
        return undefined;
      const command = lookahead.next();
      if (command?.op !== "image") return undefined;
      this.lookaheadOffset++;
      this.lookaheadCommand = command;
    }
    return this.lookaheadCommand;
  }

  consumeImages(count: number): void {
    for (let i = 0; i < count; i++) this.next();
  }

  next(): ReplayCommand<SceneCommandSource> | ChartReplay | undefined {
    this.first = false;
    if (this.rowCount) return this.rowImage();
    for (;;) {
      if (!this.remaining) {
        if (this.cursor.offset !== this.cursor.length)
          throw new Error("Invalid scene command length");
        return;
      }
      const node = this.nodes[this.nextNode];
      if (node?.byteOffset === this.cursor.offset) {
        this.nextNode++;
        if (!node.commandCount) continue;
        if (this.select && !this.select(node)) {
          if (node.commandCount > this.remaining)
            throw new Error("Invalid scene node command count");
          this.cursor.offset = node.byteEnd;
          this.remaining -= node.commandCount;
          continue;
        }
      }
      this.remaining--;
      this.first = this.cursor.offset === 4;
      switch (this.cursor.peek()) {
        case 19: {
          this.cursor.int();
          const key = this.cursor.string();
          const commands = new SceneReplay(this.cursor.nested(), []);
          const chart = (this.chart ??= { op: "chartTile", key, commands });
          chart.key = key;
          chart.commands = commands;
          return chart;
        }
        case 24: {
          this.cursor.int();
          this.rowCount = this.cursor.int();
          if (this.rowCount < 2 || this.rowCount > this.remaining + 1)
            throw new Error("Invalid scene image row");
          this.remaining -= this.rowCount - 1;
          this.row.image.key = this.cursor.string();
          const sampling = this.cursor.int();
          this.row.image.interpolate = sampling < 0 ? null : sampling === 1;
          if (this.cursor.bool()) this.row.preservePixels = true;
          else delete this.row.preservePixels;
          this.row.image.y = this.cursor.number();
          this.row.image.width = this.cursor.number();
          this.row.image.height = this.cursor.number();
          return this.rowImage();
        }
        default:
          return this.operands.read(
            this.cursor,
            (nested) => new SceneReplay(nested, []),
          );
      }
    }
  }

  private rowImage(): DrawCommand {
    this.rowCount--;
    this.row.image.x = this.cursor.number();
    return this.row;
  }
}

export function replayScene(
  region: DrawingRegion,
  select?: SceneNodeFilter,
): SceneReplay | undefined {
  const cursor = regionSources.get(region)?.cursor();
  return cursor
    ? new SceneReplay(cursor, region.nodes ?? [], select)
    : undefined;
}

/** Hand-authored drawing batches may supply command counts without binary spans. */
export function replayDrawing(
  region: DrawingRegion,
  select?: SceneNodeFilter,
): SceneCommandSource {
  const binary = replayScene(region, select);
  if (binary) return binary;
  if (!select || !region.nodes?.length) return region.commands;
  const commands = region.commands;
  const result: DrawCommand[] = [];
  let offset = 0;
  for (const node of region.nodes) {
    const end = offset + node.commandCount;
    if (select(node))
      for (let i = offset; i < end; i++) result.push(commands[i]!);
    offset = end;
  }
  if (offset !== commands.length)
    throw new Error("Invalid scene command spans");
  return result;
}

/** Read region metadata eagerly and paint commands only for the requested region. */
export function sceneRegions(
  scene: FlatSceneBuffer,
  shared?: SceneStrings,
): DrawingRegion[] {
  const data = new DataView(scene);
  if (data.getInt32(0, true) !== magic) throw new Error("Invalid scene header");
  const count = data.getInt32(4, true);
  const pool = data.getInt32(8, true);
  const stringCount = data.getInt32(12, true);
  const wide = data.getInt32(16, true) === 1;
  const geometry = data.getInt32(20, true);
  const directory = data.getInt32(24, true);
  if (
    count < 0 ||
    headerBytes + count * 4 > directory ||
    directory > geometry ||
    geometry > pool ||
    pool > scene.byteLength ||
    stringCount < 0 ||
    pool + 4 * stringCount > scene.byteLength
  )
    throw new Error("Invalid scene tables");
  let strings = shared?.decode(scene);
  const stringTable = () => (strings ??= new SceneStrings().decode(scene));
  const stringAt = (index: number) => {
    const value = stringTable()[index];
    if (value === undefined) throw new Error("Invalid scene string reference");
    return value;
  };
  let nodeOffset = directory;
  const regions = Array.from({ length: count }, (_, index) => {
    const offset = data.getInt32(headerBytes + index * 4, true);
    const end =
      index + 1 === count
        ? directory
        : data.getInt32(headerBytes + (index + 1) * 4, true);
    if (
      offset < headerBytes + count * 4 ||
      offset + 32 > end ||
      end > directory
    )
      throw new Error("Invalid scene region offset");
    const width = data.getFloat64(offset, true);
    const height = data.getFloat64(offset + 8, true);
    const strokeRaster = rasterModes[data.getInt32(offset + 16, true)];
    const glyphRaster = rasterModes[data.getInt32(offset + 20, true)];
    const backingClip = data.getInt32(offset + 24, true) === 1;
    const commandBytes = new DataView(scene, offset + 28, end - offset - 28);
    const cursor = () => new SceneCursor(commandBytes, wide, stringAt, 0);
    if (nodeOffset + 4 > geometry) throw new Error("Missing scene node count");
    const nodeCount = data.getInt32(nodeOffset, true);
    nodeOffset += 4;
    if (nodeCount < 0 || nodeCount > (geometry - nodeOffset) / 56)
      throw new Error("Invalid scene node count");
    let lastEnd = 4;
    const nodes = Array.from({ length: nodeCount }, (): SceneNode => {
      const start = data.getInt32(nodeOffset + 4, true);
      const endAt = data.getInt32(nodeOffset + 8, true);
      const commandCount = data.getInt32(nodeOffset + 12, true);
      if (
        start < lastEnd ||
        endAt < start ||
        endAt > end - offset - 28 ||
        commandCount < 0 ||
        (endAt === start) !== (commandCount === 0)
      )
        throw new Error("Invalid scene node span");
      lastEnd = endAt;
      const node = {
        nodeId: stringAt(data.getInt32(nodeOffset, true)),
        byteOffset: start,
        byteEnd: endAt,
        commandCount,
        contentHash: data.getBigUint64(nodeOffset + 16, true).toString(16),
        bounds: {
          x: data.getFloat64(nodeOffset + 24, true),
          y: data.getFloat64(nodeOffset + 32, true),
          width: data.getFloat64(nodeOffset + 40, true),
          height: data.getFloat64(nodeOffset + 48, true),
        },
      };
      nodeOffset += 56;
      return node;
    });
    const metadata: RegionMetadata = {
      width,
      height,
      nodes,
      ...(strokeRaster ? { strokeRaster } : {}),
      ...(glyphRaster ? { glyphRaster } : {}),
      ...(backingClip ? { backingClip: true } : {}),
      ...(strokeRaster === "coverage"
        ? {
            imageSampling: "coverage",
            ...(backingClip ? { deviceClips: true } : {}),
          }
        : {}),
    };
    return sceneRegion(metadata, cursor, () => ({
      data: commandBytes,
      wide,
      strings: stringTable(),
      region: metadata,
    }));
  });
  if (nodeOffset !== geometry) throw new Error("Invalid scene node directory");
  return regions;
}

/** Read the fixed-width cell rectangles followed by shared clip rectangles. */
export function sceneGridRects(scene: FlatSceneBuffer, cellCount: number) {
  const header = new DataView(scene);
  const start = header.getInt32(20, true);
  const end = header.getInt32(8, true);
  if (start < headerBytes || end - start < 8 || end > scene.byteLength)
    throw new Error("Invalid scene grid geometry");
  const data = new DataView(scene, start, end - start);
  const rects = data.getInt32(0, true);
  const clipOffset = 4 + rects * 32;
  if (rects !== cellCount || clipOffset + 4 > data.byteLength)
    throw new Error("Invalid scene cell rectangles");
  const clips = data.getInt32(clipOffset, true);
  if (clips < 0 || clipOffset + 4 + clips * 32 !== data.byteLength)
    throw new Error("Invalid scene clip rectangles");
  const read = (group: number, count: number, index: number) => {
    if (!Number.isSafeInteger(index) || index < 0 || index >= count)
      throw new Error("Invalid scene rectangle reference");
    const offset = group + index * 32;
    return {
      x: data.getFloat64(offset, true),
      y: data.getFloat64(offset + 8, true),
      width: data.getFloat64(offset + 16, true),
      height: data.getFloat64(offset + 24, true),
    };
  };
  return {
    rect: (index: number) => read(4, rects, index),
    clip: (index: number) => read(clipOffset + 4, clips, index),
  };
}

/** Visit drawing responses and frame presentations without traversing state catalogs. */
export function visitScenes(
  value: unknown,
  visit: (record: Record<string, unknown>) => void,
): void {
  if (typeof value !== "object" || value === null) return;
  if ("flatScene" in value || "sceneSlot" in value) {
    visit(value as Record<string, unknown>);
  }
  for (const key of [
    "layout",
    "presentation",
    "scene",
    "views",
    "drawing",
  ] as const) {
    if (!(key in value)) continue;
    const child = (value as Record<string, unknown>)[key];
    if (Array.isArray(child))
      child.forEach((entry) => visitScenes(entry, visit));
    else visitScenes(child, visit);
  }
}

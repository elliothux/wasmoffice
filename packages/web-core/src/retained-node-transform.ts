import type {
  DrawingBatch,
  DrawRect,
  SceneNode,
} from "@wasmoffice/wasm/abi/drawing";
import { intersectsDamage, sceneDamage } from "./drawing-damage.js";
import {
  tryCreateCanvas2D,
  type Canvas2D,
  type CanvasBacking,
} from "./canvas-context.js";
import type { CanvasRenderer } from "./drawing.js";

export const maxInteractiveReplayCommands = 1024;

class CanvasPatch {
  private pixels: CanvasBacking | undefined;
  private context: Canvas2D | undefined;
  private area: DrawRect | undefined;

  capture(source: HTMLCanvasElement, area: DrawRect): boolean {
    if (!area.width || !area.height) return true;
    let pixels = this.pixels;
    let copy = this.context;
    if (!pixels || !copy) {
      const created = tryCreateCanvas2D(area.width, area.height, undefined, {
        doc: source.ownerDocument,
      });
      if (!created) return false;
      pixels = this.pixels = created.canvas;
      copy = this.context = created.context;
    } else {
      if (pixels.width !== area.width) pixels.width = area.width;
      if (pixels.height !== area.height) pixels.height = area.height;
      const next = pixels.getContext("2d");
      if (!next) {
        this.release();
        return false;
      }
      copy = this.context = next;
    }
    this.area = area;
    copy.globalCompositeOperation = "copy";
    copy.drawImage(
      source,
      area.x,
      area.y,
      area.width,
      area.height,
      0,
      0,
      area.width,
      area.height,
    );
    return true;
  }

  restore(context: CanvasRenderingContext2D): void {
    const area = this.area;
    this.area = undefined;
    if (!area || !this.pixels) return;
    context.clearRect(area.x, area.y, area.width, area.height);
    context.drawImage(this.pixels, area.x, area.y);
  }

  release(): void {
    this.area = undefined;
    if (this.pixels) this.pixels.width = this.pixels.height = 0;
    this.pixels = undefined;
    this.context = undefined;
  }
}

export function beginNodeTransform(
  context: CanvasRenderingContext2D,
  renderer: CanvasRenderer,
  layout: DrawingBatch,
  nodes: readonly SceneNode[],
  index: number,
  scale: number,
  images: ReadonlyMap<string, ImageBitmap>,
) {
  const { canvas } = context;
  const object = nodes[index]!;
  const origin = new CanvasPatch();
  const destination = new CanvasPatch();
  const areaFor = (transform?: DOMMatrixReadOnly) => {
    const { x, y, width, height } = object.bounds;
    let bounds = object.bounds;
    if (
      transform &&
      transform.a === 1 &&
      transform.b === 0 &&
      transform.c === 0 &&
      transform.d === 1
    ) {
      bounds = { ...bounds, x: x + transform.e, y: y + transform.f };
    } else if (transform) {
      const a = transform.transformPoint({ x, y });
      const b = transform.transformPoint({ x: x + width, y });
      const c = transform.transformPoint({ x, y: y + height });
      const d = transform.transformPoint({ x: x + width, y: y + height });
      const left = Math.min(a.x, b.x, c.x, d.x);
      const top = Math.min(a.y, b.y, c.y, d.y);
      bounds = {
        x: left,
        y: top,
        width: Math.max(a.x, b.x, c.x, d.x) - left,
        height: Math.max(a.y, b.y, c.y, d.y) - top,
      };
    }
    return sceneDamage(
      [],
      [{ ...object, bounds }],
      scale,
      canvas.width,
      canvas.height,
    );
  };
  const prepare = (area: DrawRect) => {
    const below = new Set<SceneNode>();
    const above = new Set<SceneNode>();
    let commands = 0;
    if (area.width && area.height) {
      nodes.forEach((node, rank) => {
        if (rank === index || !intersectsDamage(node, area, scale)) return;
        (rank < index ? below : above).add(node);
        commands += node.commandCount;
      });
    }
    return { area, below, above, commands };
  };
  const draw = (
    { area, below, above }: ReturnType<typeof prepare>,
    transform?: DOMMatrixReadOnly,
  ) => {
    if (!area.width || !area.height) return;
    const replay = (select: (node: SceneNode) => boolean) =>
      renderer.drawRegion(
        context,
        layout,
        0,
        images,
        undefined,
        false,
        false,
        area,
        false,
        select,
      );
    context.save();
    try {
      context.beginPath();
      context.rect(area.x, area.y, area.width, area.height);
      context.clip();
      context.clearRect(area.x, area.y, area.width, area.height);
      context.setTransform(scale, 0, 0, scale, 0, 0);
      if (below.size) replay((node) => below.has(node));
      if (transform) {
        const { a, b, c, d, e, f } = transform;
        context.transform(a, b, c, d, e, f);
        replay((node) => node === object);
        context.setTransform(scale, 0, 0, scale, 0, 0);
      }
      if (above.size) replay((node) => above.has(node));
    } finally {
      context.restore();
    }
  };
  const paint = (update: () => void) => {
    context.save();
    try {
      context.resetTransform();
      update();
    } finally {
      context.restore();
    }
  };
  const original = prepare(areaFor());
  let started = false;
  return {
    move(transform: DOMMatrixReadOnly) {
      const next = prepare(areaFor(transform));
      const commands =
        (started ? 0 : original.commands) + next.commands + object.commandCount;
      // Complex artwork stays on the committed canvas during outline preview.
      if (commands > maxInteractiveReplayCommands) return false;
      let ok = true;
      paint(() => {
        if (!started) {
          if (!origin.capture(canvas, original.area)) {
            ok = false;
            return;
          }
          draw(original);
          started = true;
        }
        destination.restore(context);
        if (!destination.capture(canvas, next.area)) {
          origin.restore(context);
          started = false;
          ok = false;
          return;
        }
        draw(next, transform);
      });
      return ok;
    },
    finish(restore: boolean) {
      if (restore)
        paint(() => {
          destination.restore(context);
          origin.restore(context);
        });
      destination.release();
      origin.release();
    },
  };
}

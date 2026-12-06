import type { CommandQueue } from "@open-document/web-core/command-queue";
import { DocumentError } from "@open-document/wasm/abi/session";
import type { PptxObject, PptxPoint, PptxQuery } from "../core/pptx.js";
import type { PptxClient } from "./pptx.js";

type Cursor = "row-resize" | "col-resize";

interface TableTarget {
  object: PptxObject;
  left: number;
  right: number;
  top: number;
  bottom: number;
}

function visibleTables(objects: readonly PptxObject[]) {
  const targets = new Map<string, TableTarget>();
  for (const object of objects) {
    const { id, hidden, canvasSelectable, kind, geometry } = object;
    if (kind !== "table" || hidden || !canvasSelectable || !geometry) continue;
    const { width, height, matrix } = geometry;
    const { a, b, c, d, e, f } = matrix;
    const xx = a * width;
    const xy = b * width;
    const yx = c * height;
    const yy = d * height;
    // The matrix already includes the object's flips and ancestor transforms.
    targets.set(id, {
      object,
      left: e + Math.min(0, xx) + Math.min(0, yx),
      right: e + Math.max(0, xx) + Math.max(0, yx),
      top: f + Math.min(0, xy) + Math.min(0, yy),
      bottom: f + Math.max(0, xy) + Math.max(0, yy),
    });
  }
  return targets;
}

export function tableDividerCursor(
  axis: "row" | "column",
  object: PptxQuery["objects"][number] | undefined,
): Cursor {
  const matrix = object?.geometry?.matrix;
  if (!matrix) return axis === "row" ? "row-resize" : "col-resize";
  // Choose the screen axis most nearly perpendicular to the divider.
  if (axis === "row")
    return Math.abs(matrix.a) >= Math.abs(matrix.b)
      ? "row-resize"
      : "col-resize";
  return Math.abs(matrix.d) >= Math.abs(matrix.c) ? "col-resize" : "row-resize";
}

interface HoverRequest extends PptxPoint {
  layoutId: number;
  revision: number;
  tolerance: number;
  text: boolean;
}

/** Probe only the visible table bounds and let the worker resolve z-order. */
export class PresentationTableHover {
  private objects: PptxQuery["objects"] | undefined;
  private tables = new Map<string, TableTarget>();
  private latest: HoverRequest | undefined;
  private running = false;

  constructor(
    private readonly client: PptxClient,
    private readonly canvas: HTMLCanvasElement,
    private readonly report: (error: Error) => void,
    private readonly queue: CommandQueue,
  ) {}

  update(
    point: PptxPoint,
    state: PptxQuery,
    layoutId: number,
    scale: number,
  ): void {
    if (
      this.client.readOnly ||
      state.readOnlyReason ||
      state.candidateId !== null ||
      !Number.isFinite(scale) ||
      scale <= 0
    )
      return this.clear();

    if (this.objects !== state.objects) {
      this.clear();
      this.objects = state.objects;
      this.tables = visibleTables(state.objects);
    }
    const tolerance = Math.min(72, 4 / scale);
    const { x, y } = point;
    if (!this.nearTable(point, tolerance)) return this.clear();

    const text = state.selection.mode === "text";
    const current = this.latest;
    if (
      current &&
      (current.layoutId !== layoutId ||
        current.revision !== state.revision ||
        current.text !== text)
    )
      this.clear();
    if (
      this.canvas.style.cursor !== "row-resize" &&
      this.canvas.style.cursor !== "col-resize"
    )
      this.setCursor(undefined);
    if (
      this.latest === current &&
      current?.x === x &&
      current.y === y &&
      current.tolerance === tolerance
    )
      return;

    this.latest = { x, y, layoutId, revision: state.revision, tolerance, text };
    if (!this.running) void this.drain();
  }

  clear(): void {
    this.latest = undefined;
    this.setCursor(undefined);
  }

  private nearTable({ x, y }: PptxPoint, tolerance: number): boolean {
    for (const { left, right, top, bottom } of this.tables.values()) {
      if (
        x >= left - tolerance &&
        x <= right + tolerance &&
        y >= top - tolerance &&
        y <= bottom + tolerance
      )
        return true;
    }
    return false;
  }

  private setCursor(cursor: Cursor | undefined): void {
    const { style } = this.canvas;
    if (cursor) style.cursor = cursor;
    else if (style.cursor) style.removeProperty("cursor");
  }

  private async drain(): Promise<void> {
    this.running = true;
    try {
      while (this.latest) {
        const request = this.latest;
        const { x, y, tolerance, layoutId, text } = request;
        try {
          const hit = await this.queue.barrier(async () => {
            if (this.latest !== request || this.client.readOnly) return;
            return this.client.execute({
              operation: "hitPptx",
              layoutId,
              x,
              y,
              tolerance,
              text,
            });
          });
          if (this.latest !== request) continue;
          const object = hit && this.tables.get(hit.object)?.object;
          const divider = hit?.tableDivider;
          this.setCursor(
            !this.client.readOnly && object && divider
              ? tableDividerCursor(divider, object)
              : undefined,
          );
        } catch (error) {
          if (this.latest !== request) continue;
          this.clear();
          // A repaint can retire the worker layout before the next pointer event.
          if (!(
            error instanceof DocumentError && error.code === "stale-layout"
          ))
            this.report(
              error instanceof Error ? error : new Error(String(error)),
            );
        }
        if (this.latest === request) break;
      }
    } finally {
      this.running = false;
    }
  }
}

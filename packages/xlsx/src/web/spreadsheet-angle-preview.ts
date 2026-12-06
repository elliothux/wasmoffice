import type { XlsxViewport } from "../core/xlsx-grid.js";
import type { SpreadsheetHost } from "./spreadsheet-host.js";
import type { SpreadsheetCanvas } from "./spreadsheet-canvas.js";
import type { XlsxClient } from "./xlsx.js";
import {
  angleUnit,
  normalizeDrawingRotation,
  rotationHandle,
} from "./spreadsheet-drawing-geometry.js";

export interface DrawingPreviewHost extends SpreadsheetHost {
  view(): { layout: XlsxViewport | undefined; scale: number };
  drawAngleSelection(layout: XlsxViewport): void;
  closed(): boolean;
}

/** Paints the focused field's draft on the current grid without replacing its hit-test layout. */
export function createAnglePreview(
  client: XlsxClient,
  profile: Record<string, string>,
  surface: SpreadsheetCanvas,
  host: DrawingPreviewHost,
) {
  type Draft = {
    owner: symbol;
    id: string;
    rotation: number;
    layout: XlsxViewport;
    report(error: unknown): void;
  };
  let latest: Draft | undefined;
  let painted: Draft | undefined;
  let frame = 0;
  let reading = false;
  function draw(layout: XlsxViewport) {
    surface.draw(layout, 0, (host.view().scale * 72) / 96);
    host.drawAngleSelection(layout);
  }
  function finish(owner: symbol, write?: Promise<void>) {
    if (latest?.owner === owner) latest = undefined;
    const prior = painted;
    if (prior?.owner !== owner) return;
    const restore = () => {
      if (painted !== prior) return;
      painted = undefined;
      if (!host.closed() && host.view().layout === prior.layout)
        draw(prior.layout);
    };
    if (write) void write.then(restore, restore);
    else restore();
  }
  function schedule() {
    if (!latest || reading || frame) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      const draft = latest;
      if (!draft || host.closed()) return;
      reading = true;
      const current = () =>
        latest === draft &&
        !host.closed() &&
        host.view().layout === draft.layout &&
        host.state().sheet === draft.layout.sheet &&
        host.state().revision === draft.layout.revision;
      void host
        .read(async () => {
          if (!current()) return;
          const result = await client.execute({
            operation: "drawingGestureXlsx",
            revision: draft.layout.revision,
            layout: draft.layout.id,
            profile,
            gesture: {
              handle: rotationHandle,
              rotation: draft.rotation,
              previewObjectId: draft.id,
              dx: 0,
              dy: 0,
              commit: false,
            },
          });
          if (!current()) return;
          if (result.drawing) {
            painted = draft;
            draw(result.drawing);
          } else finish(draft.owner);
        }, false)
        .catch((error) => {
          if (current()) {
            finish(draft.owner);
            draft.report(error);
          }
        })
        .finally(() => {
          reading = false;
          if (latest !== draft) schedule();
        });
    });
  }
  return {
    update(
      owner: symbol,
      id: string,
      degrees: number,
      report: Draft["report"],
    ) {
      const { layout } = host.view();
      const object = layout?.objects.find((item) => item.id === id);
      const rotation = normalizeDrawingRotation(degrees * angleUnit);
      if (!layout || !object?.canRotate || object.rotation === rotation)
        return finish(owner);
      latest = { owner, id, rotation, layout, report };
      schedule();
    },
    refresh(owner: symbol) {
      const draft = latest;
      const { layout } = host.view();
      if (!draft || draft.owner !== owner || draft.layout === layout) return;
      if (
        !layout ||
        layout.sheet !== draft.layout.sheet ||
        layout.revision !== draft.layout.revision ||
        !layout.objects.some((item) => item.id === draft.id && item.canRotate)
      )
        return finish(owner);
      latest = { ...draft, layout };
      schedule();
    },
    finish,
  };
}

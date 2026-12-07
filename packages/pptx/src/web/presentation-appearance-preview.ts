import type { CommandQueue } from "@open-document/web-core/command-queue";
import type {
  PptxPrintLayout,
  PptxQuery,
  PptxSelection,
} from "../core/pptx.js";
import type { PptxOutputCommand } from "../core/pptx-output.js";
import type { PptxClient } from "./pptx.js";
import { samePresentationSelection } from "./presentation-selection.js";

type Preview =
  | {
      operation: "previewOpacityPptx";
      action: "fillOpacity" | "strokeOpacity" | "imageOpacity";
      opacity: number;
    }
  | {
      operation: "previewCropPptx";
      resizeFrame?: boolean;
      crop: [number, number, number, number];
    }
  | Omit<
      Extract<PptxOutputCommand, { operation: "previewShapeAdjustmentPptx" }>,
      "revision" | "slide" | "profile"
    >;

interface Draft {
  owner: symbol;
  selection: PptxSelection;
  preview: Preview;
  error: (reason: unknown) => void;
}

/** A transient paint shares the main slide's images but owns no document state. */
export class PresentationAppearancePreview {
  private latest: Draft | undefined;
  private painted: { draft: Draft; layout: PptxPrintLayout } | undefined;
  private frame = 0;
  private reading = false;

  constructor(
    private readonly client: PptxClient,
    private readonly profile: Record<string, string>,
    private readonly queue: CommandQueue,
    private readonly state: () => PptxQuery | undefined,
    private readonly draw: (layout?: PptxPrintLayout) => Promise<void>,
  ) {}

  update(
    owner: symbol,
    selection: PptxSelection,
    preview: Preview,
    error: Draft["error"],
  ): void {
    this.latest = { owner, selection, preview, error };
    this.schedule();
  }

  finish(owner: symbol, write?: Promise<void>): void {
    if (this.latest?.owner === owner) this.latest = undefined;
    const painted = this.painted;
    const restore = async () => {
      if (painted?.draft.owner !== owner || this.painted !== painted) return;
      this.painted = undefined;
      try {
        await this.draw();
      } catch (error: unknown) {
        if (this.state()) painted.draft.error(error);
      }
    };
    if (write) void write.then(restore, restore);
    else void restore();
  }

  /** Keep a focused draft visible when the viewport is resized or zoomed. */
  drawingFor(
    state: PptxQuery,
    committed: PptxPrintLayout,
    redraw: boolean,
  ): PptxPrintLayout | undefined {
    const painted = this.painted;
    if (!painted) return redraw ? committed : undefined;
    if (
      painted.layout.revision === state.revision &&
      samePresentationSelection(painted.draft.selection, state.selection)
    )
      return painted.layout;
    this.painted = undefined;
    return committed;
  }

  dispose(): void {
    cancelAnimationFrame(this.frame);
    this.latest = undefined;
    this.painted = undefined;
  }

  private schedule(): void {
    if (this.frame || this.reading || !this.latest) return;
    this.frame = requestAnimationFrame(() => {
      this.frame = 0;
      const request = this.latest;
      if (!request) return;
      this.reading = true;
      void this.queue
        .barrier(async () => {
          const state = this.state();
          if (
            request !== this.latest ||
            !state ||
            !samePresentationSelection(request.selection, state.selection)
          )
            return;
          const drawing = await this.client.execute({
            ...request.preview,
            profile: this.profile,
            slide: state.slide,
            revision: state.revision,
          });
          if (this.latest === request && this.state() === state) {
            this.painted = { draft: request, layout: drawing };
            await this.draw(drawing);
          }
        })
        .catch((error: unknown) => {
          if (this.latest === request && this.state()) {
            this.finish(request.owner);
            request.error(error);
          }
        })
        .finally(() => {
          this.reading = false;
          if (this.latest === request) this.latest = undefined;
          this.schedule();
        });
    });
  }
}

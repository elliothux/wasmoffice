import type { FoundationClient } from "./foundation.js";
import type { PageLayout } from "../core/preview.js";
import type { DocxSelectionView } from "../core/docx-hit.js";
import type {
  EditState,
  DocxDrawingGestureCommand,
  DocxInkTool,
} from "../core/foundation.js";
import {
  PointerSelection,
  clampPointerPoint,
  revealInput,
  scrollPointerViewport,
  type PointerPoint,
} from "@wasmoffice/web-core/pointer-selection";
import { pointerDocxSelection } from "./document-selection.js";
import { positionDocumentInput } from "./document-elements.js";
import { DocxDrawingGesture } from "./document-drawing-gesture.js";
import { DocumentInkGesture } from "./document-ink.js";
import type { PageCanvas } from "./page-canvas.js";

export interface DocxPointerHost {
  assertOpen(): void;
  ink(): { options: DocxInkTool; profile: Record<string, string> };
  available(): boolean;
  finishComposition(): boolean;
  current(): {
    state: EditState;
    layout: PageLayout;
    page: number;
    scale: number;
  };
  run<T>(operation: () => Promise<T>): Promise<T>;
  input(): void;
  selected(state: EditState): Promise<void>;
  paint(page: number): void | Promise<void>;
  changed(): void;
  settle(): Promise<void>;
  openComment(id: string): Promise<void>;
  gesture(change: () => DocxDrawingGestureCommand): Promise<void>;
}

/** Owns document pointer gestures; all document candidates and geometry stay in the core. */
export class DocumentPointer {
  private readonly text: PointerSelection;
  private readonly drawing: DocxDrawingGesture;
  private readonly ink: DocumentInkGesture;
  private readonly canvas: HTMLCanvasElement;
  private pageTime = 0;
  private pendingComment: string | undefined;
  constructor(
    private readonly surface: PageCanvas,
    private readonly viewport: HTMLElement,
    private readonly input: HTMLTextAreaElement,
    client: FoundationClient,
    signal: AbortSignal,
    private readonly host: DocxPointerHost,
  ) {
    const canvas = (this.canvas = surface.canvas);
    this.ink = new DocumentInkGesture(surface, viewport, client, signal, host);
    this.drawing = new DocxDrawingGesture(
      canvas,
      viewport,
      client,
      signal,
      host,
    );
    let finishedComposition = false;
    this.text = new PointerSelection(
      canvas,
      viewport,
      signal,
      (point, initial, extend, elapsed) =>
        this.select(
          client,
          point,
          initial,
          extend,
          elapsed,
          finishedComposition,
        ),
      () => {
        if (this.drawing.active || host.ink().options.tool !== "select")
          return false;
        finishedComposition = host.finishComposition();
        return host.available();
      },
      (cancelled) => {
        const id = cancelled ? undefined : this.pendingComment;
        this.pendingComment = undefined;
        return id === undefined ? host.settle() : host.openComment(id);
      },
    );
  }
  get active() {
    return this.text.active || this.drawing.active || this.ink.active;
  }
  get pictureSelected(): boolean {
    return this.drawing.pictureSelected;
  }
  setLocale(locale: string): void {
    this.drawing.setLocale(locale);
  }
  flush() {
    this.text.flush();
    this.drawing.flush();
    this.ink.flush();
  }
  finish(cancelled = false) {
    this.text.finish(cancelled);
    this.drawing.finish(cancelled);
    this.ink.finish(cancelled);
  }
  finishText() {
    this.text.finish();
  }
  cancel() {
    this.pendingComment = undefined;
    this.text.cancel();
    this.drawing.reset();
    this.ink.cancel();
  }
  async drawSelection(view?: DocxSelectionView, reveal = false) {
    const { page, scale } = this.host.current();
    this.surface.drawSelection(page, scale, view?.geometry, view?.caret);
    await this.drawing.refresh(view?.geometry, view?.drawingSelected);
    const caret = view?.caret?.page === page ? view.caret : undefined;
    positionDocumentInput(this.input, scale, caret);
    if (caret && reveal) revealInput(this.input, this.viewport);
  }

  private select(
    client: FoundationClient,
    point: PointerPoint,
    initial: boolean,
    extend: boolean,
    elapsed: number,
    finishedComposition: boolean,
  ): Promise<void> {
    const start = this.host.current(),
      rect = this.canvas.getBoundingClientRect();
    const x = (point.x - rect.left) / start.scale,
      y = (point.y - rect.top) / start.scale;
    this.pendingComment =
      initial && !extend
        ? start.layout.comments.items.find((item) =>
            item.rects.some(
              (rect) =>
                rect.page === start.page &&
                x >= rect.x - 1.5 &&
                x <= rect.x + rect.width + 1.5 &&
                y >= rect.y &&
                y <= rect.y + rect.height,
            ),
          )?.id
        : undefined;
    if (initial) {
      this.pageTime = performance.now();
      this.host.input();
    }
    return this.host.run(async () => {
      if (!initial && elapsed) {
        const current = this.host.current();
        const direction = scrollPointerViewport(
            this.viewport,
            point,
            elapsed,
            this.pageTime,
          ),
          next = current.page + direction;
        if (direction && next >= 0 && next < current.layout.regions.length) {
          await this.host.paint(next);
          this.viewport.scrollTop =
            direction < 0
              ? this.viewport.scrollHeight - this.viewport.clientHeight
              : 0;
          this.pageTime = performance.now();
        }
      }
      const current = this.host.current(),
        frame = current.layout.regions[current.page];
      if (!frame) throw new Error("Unknown page");
      if (
        !initial &&
        current.layout.semantics[current.page]?.lines.length === 0
      )
        return;
      const clamped = clampPointerPoint(
        point,
        this.canvas.getBoundingClientRect(),
        current.scale,
        frame,
      );
      const hit = await client.execute({
        operation: "hitTest",
        // The native commit is ahead of this press in the queue and replaces the preedit layout.
        layoutId:
          initial && !finishedComposition ? start.layout.id : current.layout.id,
        page: initial ? start.page : current.page,
        x: initial ? x : clamped.x,
        y: initial ? y : clamped.y,
      });
      this.host.assertOpen();
      const state = await client.execute({
        operation: "selectDocx",
        revision: current.state.revision,
        selection: pointerDocxSelection(hit, current.state, initial, extend),
      });
      await this.host.selected(state);
    });
  }
}

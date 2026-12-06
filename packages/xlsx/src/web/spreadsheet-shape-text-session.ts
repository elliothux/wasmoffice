import type { DrawRect } from "@open-document/wasm/abi/drawing";
import type { XlsxQuery, XlsxViewport } from "../core/xlsx.js";
import type { XlsxDrawingRegion } from "../core/xlsx-drawing-pointer.js";
import type { XlsxShape } from "../core/xlsx-shapes.js";
import { requireCellCompositionEnd } from "./spreadsheet-input.js";
import { SpreadsheetShapeText } from "./spreadsheet-shape-text.js";
import type { ShapeTextSelection } from "./spreadsheet-drawing-pointer.js";
import type { XlsxClient } from "./xlsx.js";

function paneKey(region: XlsxDrawingRegion, rtl: boolean): string {
  const pane = region.pane;
  return pane ? `${rtl ? pane.x === 0 : pane.x}:${pane.y}` : "";
}

function drawing(
  layout: XlsxViewport | undefined,
  target: { id: string; sheet: string },
) {
  return layout?.sheet === target.sheet
    ? layout.objects.find((item) => item.id === target.id && item.canEditText)
    : undefined;
}

function shapeGeometry(
  region: XlsxDrawingRegion,
  scale: number,
  rotation: number,
) {
  const pixels = ({ x, y, width, height }: DrawRect) => ({
    x: x * scale,
    y: y * scale,
    width: width * scale,
    height: height * scale,
  });
  return {
    ...pixels(region.frame ?? region.rect),
    clip: pixels(region.pane ?? region.clip),
    rotation: rotation / 60000,
    scale,
  };
}

type Host = {
  current(): {
    state: XlsxQuery;
    layout: XlsxViewport | undefined;
    scale: number;
    disabled: boolean;
  };
  enqueue(action: () => Promise<void>): Promise<void>;
  prepare(): Promise<void>;
  commit(returnFocus: boolean): void;
  changed(repaint: boolean): void;
};

export class SpreadsheetShapeTextSession {
  private readonly overlay: SpreadsheetShapeText;
  private target:
    | {
        id: string;
        sheet: string;
        pane: string;
        contentRevision: number;
        shape?: XlsxShape;
      }
    | undefined;
  private paintedId: string | undefined;
  private committing = false;

  constructor(
    holder: HTMLElement,
    private readonly client: XlsxClient,
    private readonly profile: Record<string, string>,
    private readonly host: Host,
  ) {
    this.overlay = new SpreadsheetShapeText(holder, {
      profile,
      changed: () => {
        if (this.overlay.active) {
          const id = this.target?.id;
          const repaint = this.paintedId !== id;
          this.paintedId = id;
          this.host.changed(repaint);
        } else {
          this.target = undefined;
          const repaint = this.paintedId !== undefined;
          this.paintedId = undefined;
          this.host.changed(repaint);
        }
      },
      commit: (returnFocus = false) => this.host.commit(returnFocus),
    });
  }

  get active() {
    return this.overlay.active;
  }

  get composing() {
    return this.overlay.composing;
  }

  get busy() {
    return this.composing || this.committing;
  }

  editingId(sheet: string) {
    return this.target?.sheet === sheet ? this.target.id : undefined;
  }

  setLocale(locale: string) {
    this.overlay.setLocale(locale);
  }

  cancel() {
    this.overlay.cancel(false);
  }

  resume() {
    this.overlay.setSubmitting(false);
  }

  update(layout: XlsxViewport, scale: number) {
    const target = this.target;
    if (!target) return;
    const object = drawing(layout, target);
    const region = object?.regions.find(
      (item) => paneKey(item, layout.rtl) === target.pane,
    );
    this.overlay.update(
      region ? shapeGeometry(region, scale, object?.rotation ?? 0) : undefined,
    );
  }

  seed(selection: ShapeTextSelection): void {
    const target = this.target;
    const { state } = this.host.current();
    if (
      target?.id === selection.id &&
      target.sheet === selection.sheet &&
      target.contentRevision === state.contentRevision &&
      state.sheet === selection.sheet &&
      state.revision === selection.revision
    )
      this.overlay.initialize(selection.text);
  }

  open(id: string, trigger: HTMLElement, text?: string): Promise<void> {
    const { state, layout, scale, disabled } = this.host.current();
    if (disabled || this.active || state.readOnlyReason)
      return Promise.resolve();
    const object = drawing(layout, { id, sheet: state.sheet });
    if (!layout || !object) return Promise.resolve();
    // The drawing button uses its region clip as its holder-relative bounds.
    const region =
      object.regions.find(
        ({ clip }) =>
          Math.abs(parseFloat(trigger.style.left) - clip.x * scale) < 1 &&
          Math.abs(parseFloat(trigger.style.top) - clip.y * scale) < 1,
      ) ?? (object.regions.length === 1 ? object.regions[0] : undefined);
    if (!region) return Promise.resolve();
    const target = {
      id,
      sheet: state.sheet,
      pane: paneKey(region, layout.rtl),
      contentRevision: state.contentRevision,
    };
    this.target = target;
    this.overlay.open(
      target,
      trigger,
      shapeGeometry(region, scale, object.rotation ?? 0),
    );
    if (text !== undefined) this.overlay.initialize(text);
    return this.host
      .enqueue(async () => {
        if (this.target !== target) return;
        if (
          this.host.current().state.contentRevision !== target.contentRevision
        )
          throw new Error("Worksheet shape is no longer editable");
        await this.host.prepare();
        if (this.target !== target) return;
        const { state: current, disabled, layout: shown } = this.host.current();
        if (
          disabled ||
          current.sheet !== target.sheet ||
          !drawing(shown, target)
        )
          throw new Error("Worksheet shape is no longer editable");
        const shapes = await this.client.execute({
          operation: "shapesXlsx",
          revision: current.revision,
          sheet: target.sheet,
          profile: this.profile,
        });
        if (this.target !== target) return;
        const shape = shapes.items.find((item) => item.id === id);
        if (shapes.reason || !shape || shape.kind === "line")
          throw new Error(
            shapes.reason || "Worksheet shape is no longer editable",
          );
        this.target.shape = shape;
        this.target.contentRevision = current.contentRevision;
        this.overlay.initialize(shape.text, shape);
      })
      .catch((error: unknown) => {
        if (this.target === target) this.overlay.cancel(true);
        throw error;
      });
  }

  async commit(returnFocus: boolean): Promise<XlsxQuery | undefined> {
    const target = this.target;
    if (!target) return;
    try {
      requireCellCompositionEnd(this.composing);
      if (!target.shape) return;
      const draft = this.overlay.draft;
      if (!draft) throw new Error("Worksheet shape text is still initializing");
      if (draft.text === draft.originalText) {
        this.overlay.cancel(returnFocus);
        return;
      }
      const { disabled, state } = this.host.current();
      if (
        disabled ||
        state.sheet !== target.sheet ||
        state.contentRevision !== target.contentRevision ||
        draft.id !== target.id ||
        draft.sheet !== target.sheet
      )
        throw new Error("Worksheet shape is no longer editable");
      this.committing = true;
      this.overlay.setSubmitting(true);
      const updated = await this.client.execute({
        operation: "setShapeXlsx",
        revision: state.revision,
        sheet: target.sheet,
        id: target.id,
        settings: { ...target.shape, text: draft.text },
        profile: this.profile,
      });
      if (this.target === target) this.overlay.cancel(returnFocus);
      return updated;
    } finally {
      this.committing = false;
      this.overlay.setSubmitting(false);
    }
  }
}

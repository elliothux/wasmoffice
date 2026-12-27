import type { PptxPrintPaper } from "../core/pptx-output.js";
import { fitPageZoom } from "@wasmoffice/web-core/viewport-zoom";
import type {
  PptxGeometry,
  PptxPoint,
  PptxLayout,
  PptxPrintLayout,
  PptxPointerPreview,
  PptxGuides,
  PptxGuide,
  PptxQuery,
} from "../core/pptx.js";
import { CanvasSurface } from "@wasmoffice/web-core/canvas-surface";
import { isCanvasUnavailableError } from "@wasmoffice/web-core/connection";
import { closeSurfaceBitmaps } from "@wasmoffice/web-core/image";
import { rasterThumbnail } from "@wasmoffice/web-core/thumbnail";
import { needsEditorRecovery } from "@wasmoffice/web-core/frame";
import {
  GestureOverlay,
  type GestureOutline,
} from "@wasmoffice/web-core/gesture-overlay";
import { drawMarqueeRect, type MarqueeRect } from "./presentation-marquee.js";
import type { PptxPresentation } from "../core/pptx-frame.js";
import type { PptxClient } from "./pptx.js";
import {
  adjustmentHandleRadius,
  presentationRotationHandle,
} from "./presentation-selection.js";
import {
  PresentationInputError,
  rethrowRejectedEdit,
} from "./presentation-input-error.js";

function outlineMatrix(points: readonly PptxPoint[]) {
  const [origin, right, , bottom] = points;
  if (!origin || !right || !bottom) return;
  return new DOMMatrix([
    right.x - origin.x,
    right.y - origin.y,
    bottom.x - origin.x,
    bottom.y - origin.y,
    origin.x,
    origin.y,
  ]);
}

export interface PreviewTarget {
  slide: string;
  revision: number;
  signal: AbortSignal;
}

export class PresentationCanvas extends CanvasSurface {
  private gestureOverlay: GestureOverlay | undefined;
  private pointerPreview: PptxPointerPreview | undefined;
  private nodeDrag:
    | {
        id: string;
        offset: PptxPoint | undefined;
        move: (transform: DOMMatrixReadOnly) => boolean;
        restore: () => void;
      }
    | undefined;
  exportDiagnostics: readonly string[] = [];

  constructor(editing = false) {
    super({
      cacheImageSamples: editing,
      cachePathMasks: editing,
      officeImageSampling: true,
    });
  }

  point(event: MouseEvent, scale: number): PptxPoint {
    const rect = this.canvas.getBoundingClientRect();
    return {
      x: (event.clientX - rect.left) / scale,
      y: (event.clientY - rect.top) / scale,
    };
  }
  async exportSlideImage(
    layout: PptxLayout,
    current: { revision: number; slide: string },
    scale: number,
    outputBytes: number,
    maxOutputBytes: number,
    format: "png" | "jpeg",
  ): Promise<Uint8Array> {
    if (layout.revision !== current.revision || layout.slide !== current.slide)
      throw new Error("Slide layout is stale; refresh before exporting");
    return this.exportImage(
      layout,
      0,
      scale,
      outputBytes,
      maxOutputBytes,
      format,
    );
  }
  async exportPageImages(
    client: PptxClient,
    state: PptxQuery,
    profile: Record<string, string>,
    scale: number,
    outputBytes: number,
    hidden: boolean,
    assertOpen: () => void,
    format: "png" | "jpeg",
  ): Promise<Uint8Array[]> {
    const maxOutputBytes = client.inputLimits().exportBytes;
    if (
      !Number.isInteger(outputBytes) ||
      outputBytes < 1 ||
      outputBytes > maxOutputBytes
    )
      throw new Error("Invalid image output budget");
    const { revision, width, height } = state;
    const diagnostics: string[] = [];
    this.exportDiagnostics = diagnostics;
    try {
      const buffers: Uint8Array[] = [];
      let remaining = outputBytes;
      for (const { id: slide, hidden: hiddenSlide } of state.slides) {
        if (!hidden && hiddenSlide) continue;
        assertOpen();
        if (remaining === 0) throw new Error("Image pages exceed byte budget");
        const layout = await (async () => {
          try {
            const keys = await client.execute({
              operation: "previewKeysPptx",
              revision,
              slide,
            });
            for (const failure of await this.prepareKeys(client, keys))
              diagnostics.push(`Slide ${slide}: ${failure}`);
            return await client.execute({
              operation: "previewPptx",
              revision,
              slide,
              profile,
              currentImages: true,
            });
          } catch (error) {
            assertOpen();
            if (needsEditorRecovery(error)) throw error;
            diagnostics.push(`Slide ${slide}: ${String(error)}`);
            return {
              images: [],
              outlines: [],
              regions: [
                {
                  width,
                  height,
                  commands: [
                    {
                      op: "image" as const,
                      image: {
                        key: "",
                        x: 0,
                        y: 0,
                        width,
                        height,
                        interpolate: null,
                      },
                    },
                  ],
                },
              ],
            };
          }
        })();
        const bytes = await this.exportImage(
          layout,
          0,
          scale,
          remaining,
          maxOutputBytes,
          format,
        );
        assertOpen();
        remaining -= bytes.byteLength;
        buffers.push(bytes);
      }
      return buffers;
    } finally {
      if (this.images.size) {
        await this.prepare(client).catch((error: unknown) => {
          diagnostics.push(`Restore slide resources: ${String(error)}`);
        });
      }
    }
  }
  async prepare(
    client: PptxClient,
    all = false,
    hidden = false,
  ): Promise<void> {
    const keys = await client.execute({
      operation: "imageKeysPptx",
      all,
      hidden,
    });
    await this.prepareKeys(client, keys);
  }
  async prepareReveal(
    client: PptxClient,
    { revision }: PptxQuery,
    target: { slide: string; object: string },
  ): Promise<void> {
    if (client.readOnly) return;
    const keys = await client
      .execute({
        operation: "imageKeysPptx",
        all: false,
        hidden: false,
        reveal: { revision, slide: target.slide, object: target.object },
      })
      .catch((error: unknown) => rethrowRejectedEdit("visibility", error));
    try {
      const diagnostics = await this.prepareKeys(client, keys);
      if (diagnostics.length)
        throw new PresentationInputError(diagnostics.join("\n"));
    } catch (error) {
      // Discard any newly decoded siblings and keep the current slide usable.
      await this.prepare(client);
      if (error instanceof DOMException && error.name === "InvalidStateError")
        throw new PresentationInputError(
          "The object's image could not be decoded",
        );
      if (error instanceof PresentationInputError) throw error;
      throw new PresentationInputError(
        error instanceof Error ? error.message : String(error),
      );
    }
  }
  applyPresentation({
    layout,
    bitmaps,
    identities,
    imageScale,
  }: PptxPresentation): PptxLayout {
    for (const [key, identity] of identities) this.imageKeys.set(key, identity);
    this.adoptBitmaps(bitmaps, layout.images, imageScale);
    for (const [key, identity] of this.imageKeys)
      if (!this.images.has(identity)) this.imageKeys.delete(key);
    return layout;
  }
  viewRequest(
    profile: Record<string, string>,
    viewport: HTMLElement,
    state: PptxQuery,
    grid: boolean,
  ) {
    const zoom = this.explicitZoom ?? this.fitZoom(viewport, state);
    const imageScale = (zoom * 96 * window.devicePixelRatio) / 72;
    return {
      profile,
      knownImages: this.knownImagesForScale(imageScale),
      imageScale,
      ...(grid ? { gridScale: (zoom * 96) / 72 } : {}),
    };
  }
  async prepareShow(client: PptxClient): Promise<void> {
    await this.prepareKeys(
      client,
      await client.execute({ operation: "imageKeysShowPptx" }),
    );
  }
  async preview(
    client: PptxClient,
    profile: Record<string, string>,
    { slide, revision, signal: requestSignal }: PreviewTarget,
    signal = requestSignal,
  ): Promise<ImageBitmap> {
    try {
      return await client.previewPptxBackground(
        { slide, revision, profile },
        signal,
      );
    } catch (error) {
      if (!isCanvasUnavailableError(error)) throw error;
      signal?.throwIfAborted();
      const keys = await client.execute({
        operation: "previewKeysPptx",
        slide,
        revision,
      });
      const resources = await client.preparePptxBitmaps({
        keys,
        knownImages: [],
      });
      let layout: PptxPrintLayout;
      try {
        signal?.throwIfAborted();
        layout = await client.execute({
          operation: "previewPptx",
          slide,
          revision,
          profile,
        });
      } catch (layoutError) {
        closeSurfaceBitmaps(resources.bitmaps);
        throw layoutError;
      }
      return rasterThumbnail(
        layout,
        resources.bitmaps,
        signal ?? new AbortController().signal,
        { smoothing: "medium", proportionalStrokes: true },
      );
    }
  }
  private async prepareKeys(
    client: PptxClient,
    keys: string[],
  ): Promise<string[]> {
    const active = new Set(keys);
    this.retainImageKeysLru(active, 16_777_216, 256);
    const { bitmaps, identities, diagnostics } =
      await client.preparePptxBitmaps({
        keys,
        knownImages: this.knownImages(),
      });
    for (const [key, identity] of identities) this.imageKeys.set(key, identity);
    this.adoptBitmaps(bitmaps, [...this.imageKeys.values()]);
    this.retainImageKeysLru(active, 16_777_216, 256);
    return diagnostics ?? [];
  }
  private scene:
    | {
        layout: PptxLayout;
        geometry: PptxGeometry;
        scale: number;
        guides: PptxGuides;
        input: HTMLTextAreaElement;
      }
    | undefined;
  private explicitZoom: number | undefined;
  private marquee: MarqueeRect | undefined;
  get autoZoom(): boolean {
    return this.explicitZoom === undefined;
  }

  setZoom(zoom: number, minimumZoom: number): void {
    if (!Number.isFinite(zoom) || zoom <= 0 || zoom < minimumZoom || zoom > 4)
      throw new Error("Invalid zoom");
    this.explicitZoom = zoom;
  }
  fitToView(): void {
    this.explicitZoom = undefined;
  }
  fitZoom(viewport: HTMLElement, state: PptxQuery): number {
    return fitPageZoom(viewport, state.width, state.height);
  }
  needsLayout(
    layout: PptxLayout | undefined,
    viewport: HTMLElement,
    state: PptxQuery,
  ) {
    const zoom = this.explicitZoom ?? this.fitZoom(viewport, state);
    return (
      !layout ||
      (layout.images.length > 0 &&
        !this.hasImageScale((zoom * 96 * window.devicePixelRatio) / 72))
    );
  }
  override showUnavailable(): void {
    this.restoreNode();
    this.scene = undefined;
    super.showUnavailable();
  }
  get geometry() {
    return this.scene?.geometry;
  }
  get scale() {
    return this.scene?.scale ?? 96 / 72;
  }
  get dragOffset(): PptxPoint | undefined {
    return this.nodeDrag?.offset;
  }
  canPreviewGroupRotation(): boolean {
    const region = this.scene?.layout.regions[0];
    // Native group rotation paints the entire replacement scene per reply.
    return !!region && this.canReplayInteractiveRegion(region);
  }
  translateNode(id: string, offset: PptxPoint): boolean {
    const scene = this.scene;
    if (!scene || this.pointerPreview) return false;
    const { layout, geometry, scale, input, guides } = scene;
    const transform = new DOMMatrix([1, 0, 0, 1, offset.x, offset.y]);
    if (!this.placeNode(id, transform, offset)) return false;
    this.gestureOverlay?.paint(undefined, scale);
    const move = ({ x, y }: PptxPoint) => ({
      x: x + offset.x,
      y: y + offset.y,
    });
    this.drawSelection(
      {
        ...geometry,
        outline: geometry.outline.map(move),
        outlines: geometry.outlines.map((outline) => outline.map(move)),
        handles: geometry.handles.map(move),
        adjustmentHandles: geometry.adjustmentHandles.map((handle) => ({
          ...handle,
          ...move(handle),
        })),
      },
      scale,
      input,
      guides,
      layout.regions[0]!,
    );
    return true;
  }
  private placeNode(
    id: string,
    transform: DOMMatrixReadOnly,
    offset?: PptxPoint,
  ): boolean {
    if (!this.scene) return false;
    if (this.nodeDrag && this.nodeDrag.id !== id) this.restoreNode();
    const drag =
      this.nodeDrag ?? this.beginRetainedTransform(this.scene.layout, id);
    if (!drag) return false;
    if (!drag.move(transform)) {
      this.restoreNode();
      return false;
    }
    this.nodeDrag = { id, offset, move: drag.move, restore: drag.restore };
    return true;
  }
  private restoreNode(): void {
    const drag = this.nodeDrag;
    const scene = this.scene;
    this.nodeDrag = undefined;
    drag?.restore();
    if (!drag || !scene) return;
    const { layout, geometry, scale, input, guides } = scene;
    this.drawSelection(geometry, scale, input, guides, layout.regions[0]!);
  }
  setGesturePreview(outline: GestureOutline | undefined): void {
    if (!outline) this.restoreNode();
    if (outline) this.gestureOverlay ??= new GestureOverlay(this.canvas);
    this.gestureOverlay?.paint(outline, this.scale);
  }
  async paintPointerPreview(
    client: PptxClient,
    preview?: PptxPointerPreview,
    pictureNode?: string,
  ) {
    const scene = this.scene;
    if (!scene || (!preview && !this.pointerPreview)) return;
    const { layout, geometry, scale, input, guides } = scene;
    if (preview && preview.geometry.layoutId !== layout.id) return;
    const repaint = preview?.regions || this.pointerPreview?.regions;
    this.pointerPreview = preview;
    if (preview && pictureNode && !repaint) {
      const original = outlineMatrix(geometry.outline);
      const candidate = outlineMatrix(preview.geometry.outline);
      const transform = original && candidate?.multiply(original.inverse());
      if (
        !transform ||
        ![
          transform.a,
          transform.b,
          transform.c,
          transform.d,
          transform.e,
          transform.f,
        ].every(Number.isFinite) ||
        !this.placeNode(`object:${pictureNode}`, transform)
      )
        this.restoreNode();
    } else this.restoreNode();
    if (repaint)
      await this.drawRetained(
        client,
        preview?.regions ? preview : layout,
        0,
        scale * 0.75,
      );
    if (this.scene === scene && this.pointerPreview === preview) {
      if (preview) this.gestureOverlay?.paint(undefined, scale);
      this.drawSelection(
        preview ? { ...preview.geometry, grid: geometry.grid } : geometry,
        scale,
        input,
        guides,
        layout.regions[0]!,
      );
    }
  }
  async paintAppearancePreview(
    client: PptxClient,
    drawing?: PptxPrintLayout,
  ): Promise<void> {
    const scene = this.scene;
    if (!scene) return;
    const { layout, geometry, scale, input, guides } = scene;
    await this.drawRetained(client, drawing ?? layout, 0, scale * 0.75);
    if (this.scene === scene)
      this.drawSelection(geometry, scale, input, guides, layout.regions[0]!);
  }
  setMarquee(rect: MarqueeRect | undefined): void {
    if (this.marquee === rect) return;
    this.marquee = rect;
    if (!this.scene) return;
    const { layout, geometry, scale, input, guides } = this.scene;
    this.drawSelection(geometry, scale, input, guides, layout.regions[0]!);
  }
  override dispose(): void {
    this.setGesturePreview(undefined);
    this.pointerPreview = undefined;
    this.scene = undefined;
    this.marquee = undefined;
    super.dispose();
  }
  async paintEditor(
    client: PptxClient,
    layout: PptxLayout,
    state: PptxQuery,
    viewport: HTMLElement,
    input: HTMLTextAreaElement,
    grid: boolean,
    redraw: boolean,
    currentDrawing: () => PptxPrintLayout | undefined,
    existing?: PptxGeometry,
  ) {
    this.restoreNode();
    const recoverDrawing = this.pointerPreview?.regions !== undefined;
    this.pointerPreview = undefined;
    const zoom = redraw
      ? (this.explicitZoom ?? this.fitZoom(viewport, state))
      : this.scale * 0.75;
    const scale = (zoom * 96) / 72;
    const geometry =
      existing ??
      (await client.execute({
        operation: "selectionPptx",
        layoutId: layout.id,
        ...(grid ? { gridScale: scale } : {}),
      }));
    const drawing = currentDrawing() ?? (recoverDrawing ? layout : undefined);
    if (drawing) await this.drawRetained(client, drawing, 0, zoom);
    this.drawSelection(geometry, scale, input, state.guides, state);
    this.scene = { layout, geometry, scale, guides: state.guides, input };
  }
  drawSelection(
    geometry: PptxGeometry,
    scale: number,
    input: HTMLTextAreaElement,
    guides: PptxGuides,
    page: Pick<PptxQuery, "width" | "height">,
  ): void {
    const context = this.clearOverlay(scale);
    if (geometry.grid) {
      context.save();
      context.fillStyle = "#94a3b8";
      const unit = 1 / scale;
      for (const point of geometry.grid.points) {
        const x = Math.round(point.x * scale) / scale,
          y = Math.round(point.y * scale) / scale;
        if (geometry.grid.cross) {
          context.fillRect(x - unit, y, 3 * unit, unit);
          context.fillRect(x, y - unit, unit, 3 * unit);
        } else context.fillRect(x, y, unit, unit);
      }
      context.restore();
    }
    const drawLines = (items: PptxGuide[], color: string) => {
      if (!items.length) return;
      context.save();
      context.strokeStyle = color;
      context.lineWidth = 1 / scale;
      context.setLineDash([4 / scale, 4 / scale]);
      const width = this.canvas.getBoundingClientRect().width / scale,
        height = this.canvas.getBoundingClientRect().height / scale;
      context.beginPath();
      for (const guide of items) {
        if (guide.orientation === "horz") {
          context.moveTo(0, guide.position);
          context.lineTo(width, guide.position);
        } else {
          context.moveTo(guide.position, 0);
          context.lineTo(guide.position, height);
        }
      }
      context.stroke();
      context.restore();
    };
    if (guides.visible) drawLines(guides.items, "#dc2626");
    drawLines(geometry.snapLines, "#db2777");
    if (geometry.snapSpacing.length) {
      context.save();
      context.strokeStyle = "#db2777";
      context.lineWidth = 1 / scale;
      const head = 4 / scale;
      for (const mark of geometry.snapSpacing) {
        context.save();
        if (mark.axis === "x") context.translate(0, mark.at);
        else {
          context.translate(mark.at, 0);
          context.rotate(Math.PI / 2);
        }
        context.beginPath();
        context.moveTo(mark.from, 0);
        context.lineTo(mark.to, 0);
        for (const [end, direction] of [
          [mark.from, 1],
          [mark.to, -1],
        ] as const) {
          context.moveTo(end + direction * head, -head);
          context.lineTo(end, 0);
          context.lineTo(end + direction * head, head);
        }
        context.stroke();
        context.restore();
      }
      context.restore();
    }
    const polygon = (points: PptxPoint[]) => {
      context.beginPath();
      for (const [i, point] of points.entries())
        if (i === 0) context.moveTo(point.x, point.y);
        else context.lineTo(point.x, point.y);
      context.closePath();
    };
    if (geometry.snapSize.length) {
      context.save();
      context.strokeStyle = "#db2777";
      context.lineWidth = 1 / scale;
      context.setLineDash([4 / scale, 4 / scale]);
      for (const match of geometry.snapSize) {
        polygon(match.outline);
        context.stroke();
      }
      context.restore();
    }
    context.fillStyle = "rgba(59,130,246,0.25)";
    for (const rect of geometry.rects) {
      polygon(rect);
      context.fill();
    }
    context.strokeStyle = "#2563eb";
    context.lineWidth = 1 / scale;
    for (const outline of geometry.outlines) {
      polygon(outline);
      context.stroke();
    }
    if (geometry.outline.length && geometry.outlines.length !== 1) {
      polygon(geometry.outline);
      context.stroke();
    }
    context.fillStyle = "#ffffff";
    const rotation = presentationRotationHandle(geometry, scale, page);
    if (rotation) {
      context.beginPath();
      context.moveTo(rotation.anchor.x, rotation.anchor.y);
      context.lineTo(rotation.x, rotation.y);
      context.stroke();
      context.beginPath();
      context.arc(rotation.x, rotation.y, 4 / scale, 0, Math.PI * 2);
      context.fill();
      context.stroke();
    }
    for (const point of geometry.handles) {
      const size = 6 / scale;
      context.fillRect(point.x - size / 2, point.y - size / 2, size, size);
      context.strokeRect(point.x - size / 2, point.y - size / 2, size, size);
    }
    context.fillStyle = "#facc15";
    for (const point of geometry.adjustmentHandles) {
      const size = adjustmentHandleRadius / scale;
      context.beginPath();
      context.moveTo(point.x, point.y - size);
      context.lineTo(point.x + size, point.y);
      context.lineTo(point.x, point.y + size);
      context.lineTo(point.x - size, point.y);
      context.closePath();
      context.fill();
      context.stroke();
    }

    const caret = geometry.caret;
    if (caret) {
      input.style.left = `${caret.x * scale}px`;
      input.style.top = `${caret.y * scale}px`;
      input.style.height = `${caret.height * scale}px`;
      context.beginPath();
      context.moveTo(caret.x, caret.y);
      context.lineTo(caret.endX, caret.endY);
      context.stroke();
    } else {
      input.style.left = "0";
      input.style.top = "0";
      input.style.height = "1px";
    }
    if (this.marquee) drawMarqueeRect(context, this.marquee, scale);
  }
  async exportPdf(
    client: PptxClient,
    revision: number,
    profile: Record<string, string>,
    all: boolean,
    hidden: boolean,
    outputBytes: number,
    paper?: PptxPrintPaper,
  ): Promise<Uint8Array> {
    return client.execute({
      operation: "exportPptxPdf",
      revision,
      all,
      hidden,
      outputBytes,
      profile,
      ...(paper === undefined ? {} : { paper }),
    });
  }
}

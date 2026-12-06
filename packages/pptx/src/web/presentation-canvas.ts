import { fitPageZoom } from "@open-document/web-core/viewport-zoom";
import type {
  PptxGeometry,
  PptxPoint,
  PptxLayout,
  PptxPrintLayout,
  PptxGuides,
  PptxGuide,
  PptxQuery,
} from "../core/pptx.js";
import { DocumentError } from "@open-document/wasm/abi/session";
import { CanvasSurface } from "@open-document/web-core/canvas-surface";
import { drawMarqueeRect, type MarqueeRect } from "./presentation-marquee.js";
import { documentFailure } from "@open-document/web-core/connection";
import {
  imageColorPlane,
  materializeImage,
} from "@open-document/web-core/image";
import type { PptxClient } from "./pptx.js";
import {
  adjustmentHandleRadius,
  presentationRotationHandle,
} from "./presentation-selection.js";
import {
  PresentationInputError,
  rethrowRejectedEdit,
} from "./presentation-input-error.js";
import { isLocalSlideEdit } from "./presentation-semantics.js";

export interface PreviewTarget {
  slide: string;
  revision: number;
  signal: AbortSignal;
}

export class PresentationCanvas extends CanvasSurface {
  constructor(editing = false) {
    super(editing, { cacheImageSamples: editing, cachePathMasks: editing });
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
    revision: number,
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
    try {
      await this.prepare(client, true, hidden);
      assertOpen();
      const layout = await client.execute({
        operation: "printLayoutPptx",
        revision,
        all: true,
        hidden,
        profile,
      });
      assertOpen();
      if (layout.revision !== revision)
        throw new Error("Presentation changed before exporting");
      const buffers: Uint8Array[] = [];
      let remaining = outputBytes;
      for (const index of layout.regions.keys()) {
        assertOpen();
        if (remaining === 0) throw new Error("Image pages exceed byte budget");
        const bytes = await this.exportImage(
          layout,
          index,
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
      await this.prepare(client);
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
      await this.prepareKeys(client, keys);
    } catch (error) {
      // Discard any newly decoded siblings and keep the current slide usable.
      await this.prepare(client);
      if (error instanceof DOMException && error.name === "InvalidStateError")
        throw new PresentationInputError(
          "The object's image could not be decoded",
        );
      throw new PresentationInputError(
        error instanceof Error ? error.message : String(error),
      );
    }
  }
  async prepareLayout(
    client: PptxClient,
    profile: Record<string, string>,
    current: PptxQuery,
  ): Promise<PptxLayout> {
    const request = () => client.execute({ operation: "layoutPptx", profile });
    let layout: PptxLayout | undefined;
    if (current.candidateId !== null || isLocalSlideEdit(current)) {
      try {
        layout = await request();
      } catch (error) {
        if (!(error instanceof DocumentError) || error.code !== "missing-image")
          throw error;
      }
    }
    if (!layout) {
      await this.prepare(client).catch((error: unknown) => {
        throw documentFailure("image", error);
      });
      try {
        layout = await request();
      } catch (error) {
        if (!(error instanceof DocumentError) || error.code !== "missing-image")
          throw error;
        // MoonBit evicted an older LRU entry that JS still kept warm; resync active slide keys.
        const keys = await client.execute({
          operation: "imageKeysPptx",
          all: false,
          hidden: false,
        });
        for (const key of keys) this.imageKeys.delete(key);
        await this.prepareKeys(client, keys).catch((prepareError: unknown) => {
          throw documentFailure("image", prepareError);
        });
        layout = await request();
      }
    }
    if (layout.revision !== current.revision || layout.slide !== current.slide)
      throw new Error("Slide changed while preparing layout");
    return layout;
  }
  async prepareShow(client: PptxClient): Promise<void> {
    await this.prepareKeys(
      client,
      await client.execute({ operation: "imageKeysShowPptx" }),
    );
  }
  private previewTail: Promise<void> = Promise.resolve();

  // Decode one thumbnail at a time, while foreground edits can use the worker
  // as soon as its drawing and image resources have been collected.
  preview(
    client: PptxClient,
    profile: Record<string, string>,
    target: PreviewTarget,
    withSession: <T>(read: () => Promise<T>) => Promise<T>,
  ): Promise<Blob> {
    const result = this.previewTail.then(() =>
      PresentationCanvas.preview(client, profile, target, withSession, this),
    );
    this.previewTail = result.then(
      () => {},
      () => {},
    );
    return result;
  }

  static async preview(
    client: PptxClient,
    profile: Record<string, string>,
    { slide, revision, signal }: PreviewTarget,
    withSession: <T>(read: () => Promise<T>) => Promise<T> = (read) => read(),
    displayed?: PresentationCanvas,
  ): Promise<Blob> {
    signal.throwIfAborted();
    const surface = new PresentationCanvas();
    try {
      const limit = Math.min(1_048_576, client.inputLimits().exportBytes);
      const encode = (drawing: PptxPrintLayout, imageSource = surface) =>
        surface.previewImage(drawing, 0, limit, {
          imageSource,
          imageSmoothingQuality: "medium",
        });
      const command = {
        operation: "previewPptx",
        slide,
        revision,
        profile,
      } as const;
      const snapshot = await withSession(async () => {
        signal.throwIfAborted();
        const layout = displayed?.scene?.layout;
        if (
          displayed &&
          layout?.slide === slide &&
          layout.revision === revision
        ) {
          const drawing = await client
            .execute({ ...command, currentImages: true })
            .catch((error: unknown) => {
              if (
                !(error instanceof DocumentError) ||
                error.code !== "missing-image"
              )
                throw error;
              return undefined;
            });
          signal.throwIfAborted();
          if (
            drawing &&
            drawing.images.every((key) => displayed.images.has(key))
          ) {
            // Snapshot committed content while the foreground bitmaps are live.
            // Release the document queue before waiting for PNG encoding.
            return { blob: encode(drawing, displayed) };
          }
        }
        const keys = await client.execute({
          operation: "previewKeysPptx",
          slide,
          revision,
        });
        await surface.prepareKeys(client, keys, { preview: slide }, signal);
        signal.throwIfAborted();
        return { drawing: await client.execute(command) };
      });
      let blob: Blob;
      if (snapshot.blob) blob = await snapshot.blob;
      else {
        signal.throwIfAborted();
        await new Promise<void>((resolve) =>
          requestIdleCallback(() => resolve(), { timeout: 150 }),
        );
        signal.throwIfAborted();
        blob = await encode(snapshot.drawing);
      }
      signal.throwIfAborted();
      return blob;
    } finally {
      surface.dispose();
    }
  }
  private async prepareKeys(
    client: PptxClient,
    keys: string[],
    target: { preview?: string } = {},
    signal?: AbortSignal,
  ): Promise<void> {
    const active = new Set(keys);
    if (target.preview) this.retainImageKeys(active);
    else this.retainImageKeysLru(active, 16_777_216, 256);
    const pending = new Set<Promise<void>>();
    const maxConcurrent = 4;
    let workerTail: Promise<void> = Promise.resolve();
    const onWorker = <T>(work: () => Promise<T>): Promise<T> => {
      const run = workerTail.then(() => {
        signal?.throwIfAborted();
        return work();
      });
      workerTail = run.then(
        () => {},
        () => {},
      );
      return run;
    };
    let firstError: unknown;
    let hasError = false;
    try {
      for (const key of keys) {
        if (hasError) break;
        signal?.throwIfAborted();
        if (this.imageKeys.has(key)) continue;
        while (pending.size >= maxConcurrent) {
          await Promise.race(pending);
          if (hasError) break;
        }
        if (hasError) break;
        signal?.throwIfAborted();
        const image = await onWorker(() =>
          client.execute({
            operation: "prepareImagePptx",
            key,
            ...target,
          }),
        );
        signal?.throwIfAborted();
        if (image.kind === "rgba" && this.images.has(image.key)) {
          this.imageKeys.set(key, image.key);
          continue;
        }
        const task = (async () => {
          const { bitmap, rgba } = await materializeImage(image);
          let colors: ImageBitmap | undefined;
          let identity: string;
          try {
            signal?.throwIfAborted();
            if (image.kind === "rgba") {
              identity = image.key;
              if (!this.images.has(identity)) {
                colors = await imageColorPlane(
                  bitmap.width,
                  bitmap.height,
                  rgba,
                );
                signal?.throwIfAborted();
              }
            } else {
              const registered = onWorker(() =>
                client.execute({
                  operation: "imagePptx",
                  key,
                  ...target,
                  width: bitmap.width,
                  height: bitmap.height,
                  bytes: rgba,
                }),
              );
              const colorPlane = imageColorPlane(
                bitmap.width,
                bitmap.height,
                rgba,
              );
              const [regRes, colorRes] = await Promise.allSettled([
                registered,
                colorPlane,
              ]);
              if (colorRes.status === "fulfilled") colors = colorRes.value;
              if (regRes.status === "rejected") throw regRes.reason;
              if (colorRes.status === "rejected") throw colorRes.reason;
              identity = regRes.value.key;
              signal?.throwIfAborted();
            }
          } catch (error) {
            bitmap.close();
            colors?.close();
            throw error;
          }
          this.cacheImage(identity, bitmap, undefined, colors);
          this.imageKeys.set(key, identity);
        })();
        const tracked = task
          .catch((error: unknown) => {
            if (!hasError) {
              hasError = true;
              firstError = error;
            }
          })
          .finally(() => {
            pending.delete(tracked);
          });
        pending.add(tracked);
      }
      await Promise.all(pending);
      pending.clear();
      if (hasError) throw firstError;
      if (!target.preview) this.retainImageKeysLru(active, 16_777_216, 256);
    } catch (error) {
      await Promise.allSettled(pending);
      throw error;
    }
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
  get geometry() {
    return this.scene?.geometry;
  }
  get scale() {
    return this.scene?.scale ?? 96 / 72;
  }
  paintAppearancePreview(drawing?: PptxPrintLayout): void {
    if (!this.scene) return;
    const { layout, geometry, scale, input, guides } = this.scene;
    this.draw(drawing ?? layout, 0, scale * 0.75);
    this.drawSelection(geometry, scale, input, guides, layout.regions[0]!);
  }
  setMarquee(rect: MarqueeRect | undefined): void {
    this.marquee = rect;
    if (!this.scene) return;
    const { layout, geometry, scale, input, guides } = this.scene;
    this.drawSelection(geometry, scale, input, guides, layout.regions[0]!);
  }
  override dispose(): void {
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
  ) {
    const zoom = redraw
      ? (this.explicitZoom ?? this.fitZoom(viewport, state))
      : this.scale * 0.75;
    const scale = (zoom * 96) / 72;
    const geometry = await client.execute({
      operation: "selectionPptx",
      layoutId: layout.id,
      ...(grid ? { gridScale: scale } : {}),
    });
    const drawing = currentDrawing();
    if (drawing) this.draw(drawing, 0, zoom);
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
  ): Promise<Uint8Array> {
    const prepared = new Set<string>();
    try {
      for (;;) {
        try {
          return await client.execute({
            operation: "exportPptxPdf",
            revision,
            all,
            hidden,
            outputBytes,
            profile,
          });
        } catch (error) {
          if (
            !(error instanceof DocumentError) ||
            error.code !== "missing-image" ||
            !error.part ||
            prepared.has(error.part)
          )
            throw error;
          // Decode browser-only image formats (such as GIF or ICC PNG) on demand.
          const key = error.part;
          prepared.add(key);
          const image = await client.execute({
            operation: "prepareImagePptx",
            key,
          });
          if (image.kind === "encoded") {
            const { bitmap, rgba } = await materializeImage(image);
            try {
              await client.execute({
                operation: "imagePptx",
                key,
                width: bitmap.width,
                height: bitmap.height,
                bytes: rgba,
              });
            } finally {
              bitmap.close();
            }
          }
        }
      }
    } finally {
      if (prepared.size > 0) await this.prepare(client);
    }
  }
}

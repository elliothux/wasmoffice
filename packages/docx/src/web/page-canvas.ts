import type { FoundationClient } from "./foundation.js";
import type { PageLayout } from "../core/preview.js";
import type { DocxSelectionViewRequest } from "../core/docx-hit.js";
import { CanvasSurface } from "@wasmoffice/web-core/canvas-surface";
import type { DocxPresentation } from "../core/docx-frame.js";
import type { DocxSelectionGeometry, DocxHit } from "../core/foundation.js";

/** DOCX image preparation stays with its document host. */
export class PageCanvas extends CanvasSurface {
  private comments: PageLayout["comments"] = { reason: "", items: [] };
  private commentPage = 0;
  setComments(
    comments: PageLayout["comments"],
    page: number,
    scale: number,
  ): void {
    this.comments = comments;
    this.commentPage = page;
    this.clearOverlay(scale);
  }
  override clearOverlay(scale: number): CanvasRenderingContext2D {
    const context = super.clearOverlay(scale);
    context.fillStyle = "rgba(255, 176, 0, 0.25)";
    for (const item of this.comments.items)
      for (const rect of item.rects)
        if (rect.page === this.commentPage)
          context.fillRect(rect.x, rect.y, rect.width, rect.height);
    return context;
  }
  private constructor(private readonly client: FoundationClient) {
    super();
  }
  drawPage(layout: PageLayout, page: number, zoom: number, retained: boolean) {
    return retained
      ? this.drawRetained(this.client, layout, page, zoom)
      : this.draw(layout, page, zoom);
  }
  async preparePage(
    layout: PageLayout,
    page: number,
    zoom: number,
  ): Promise<PageLayout> {
    const imageScale = (zoom * 96 * window.devicePixelRatio) / 72;
    if (
      (layout.paintedPages && !layout.paintedPages.includes(page)) ||
      (layout.images.length && !this.hasImageScale(imageScale))
    )
      return this.show(layout, page, imageScale);
    return layout;
  }
  async layout(
    profile: Record<string, string>,
    selectionView?: DocxSelectionViewRequest,
    viewPage?: number,
    reuseLayoutId?: number,
    imageScale = (96 * window.devicePixelRatio) / 72,
  ) {
    const presentation = await this.client.presentDocx({
      profile,
      knownImages: this.knownImagesForScale(imageScale),
      imageScale,
      selectionView,
      viewPage,
      reuseLayoutId,
    });
    return this.applyPresentation(presentation);
  }
  show(layout: PageLayout, page?: number, imageScale?: number) {
    return this.layout(layout.profile, undefined, page, layout.id, imageScale);
  }
  applyPresentation({
    layout,
    bitmaps,
    imageScale,
  }: DocxPresentation): PageLayout {
    this.adoptBitmaps(bitmaps, layout.images, imageScale);
    return layout;
  }
  drawSelection(
    page: number,
    scale: number,
    geometry: DocxSelectionGeometry | undefined,
    caret: DocxHit | undefined,
  ): void {
    const context = this.clearOverlay(scale);
    context.fillStyle = "rgba(30, 100, 220, 0.25)";
    for (const rect of geometry?.rects ?? []) {
      if (rect.page === page)
        context.fillRect(rect.x, rect.y, rect.width, rect.height);
    }
    if (caret) {
      context.fillStyle = "#174ca0";
      context.fillRect(
        caret.x,
        caret.y,
        caret.horizontal ? caret.height : 1 / scale,
        caret.horizontal ? 1 / scale : caret.height,
      );
    }
  }
  drawRevision(
    geometry: DocxSelectionGeometry,
    page: number,
    scale: number,
    viewport: HTMLElement,
  ): void {
    const context = this.clearOverlay(scale);
    context.fillStyle = "rgba(30, 100, 220, 0.25)";
    for (const rect of geometry.rects)
      if (rect.page === page)
        context.fillRect(rect.x, rect.y, rect.width, rect.height);
    const target = geometry.rects[0]!,
      canvas = this.canvas.getBoundingClientRect(),
      bounds = viewport.getBoundingClientRect();
    viewport.scrollBy({
      top:
        canvas.top - bounds.top + target.y * scale - viewport.clientHeight / 3,
      left:
        canvas.left - bounds.left + target.x * scale - viewport.clientWidth / 3,
    });
  }
  static async create(
    client: FoundationClient,
    signal?: AbortSignal,
  ): Promise<PageCanvas> {
    const surface = new PageCanvas(client);
    try {
      signal?.throwIfAborted();
      return surface;
    } catch (error) {
      surface.dispose();
      throw error;
    }
  }
}

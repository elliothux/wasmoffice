import { downloadBytes } from "@open-document/web-core/download";
import type { FoundationClient } from "./foundation.js";
import type { PageLayout } from "../core/preview.js";
import { observeViewportSize } from "@open-document/web-core/viewport-zoom";
import { fitDocumentWidth } from "./document-elements.js";
import { PageCanvas } from "./page-canvas.js";

/** Read-only page host. Font loading and the DOCX session stay with the caller. */
export class DocumentPreview {
  private readonly text = document.createElement("pre");
  private readonly status = document.createElement("p");
  private readonly previous = document.createElement("button");
  private readonly next = document.createElement("button");
  private readonly container = document.createElement("div");
  private readonly viewport = document.createElement("div");
  private readonly events = new AbortController();
  private readonly attributes: (readonly [string, string | null])[];
  private page = 0;
  private zoom = 1;
  private manualZoom: number | undefined;
  private closed = false;

  private constructor(
    private readonly root: HTMLElement,
    private readonly client: FoundationClient,
    readonly layout: PageLayout,
    private readonly surface: PageCanvas,
  ) {
    this.attributes = ["tabindex", "role", "aria-label"].map((name) => [
      name,
      root.getAttribute(name),
    ]);
    this.previous.textContent = "Previous page";
    this.next.textContent = "Next page";
    this.status.setAttribute("role", "status");
    const { viewport } = this;
    viewport.style.overflow = "auto";
    viewport.style.scrollbarGutter = "stable";
    viewport.style.maxHeight = "80vh";
    viewport.append(surface.canvas);
    const semantic = document.createElement("details");
    const summary = document.createElement("summary");
    summary.textContent = "Page text";
    semantic.append(summary, this.text);
    const diagnostics = document.createElement("ul");
    diagnostics.setAttribute("aria-label", "Document diagnostics");
    for (const message of layout.diagnostics) {
      const item = document.createElement("li");
      item.textContent = message;
      diagnostics.append(item);
    }
    this.container.append(
      this.previous,
      this.next,
      this.status,
      viewport,
      semantic,
      diagnostics,
    );
    root.append(this.container);
    try {
      this.paint();
    } catch (error) {
      this.container.remove();
      throw error;
    }
    root.tabIndex = 0;
    root.setAttribute("role", "region");
    root.setAttribute("aria-label", "Document preview");
    this.previous.addEventListener("click", this.back);
    this.next.addEventListener("click", this.forward);
    root.addEventListener("keydown", this.key);
    observeViewportSize(viewport, this.events.signal, this.resize);
  }

  static async create(
    root: HTMLElement,
    client: FoundationClient,
    profile: Record<string, string>,
    signal?: AbortSignal,
  ): Promise<DocumentPreview> {
    const surface = await PageCanvas.create(client, signal);
    try {
      const layout = await surface.layout(profile);
      signal?.throwIfAborted();
      return new DocumentPreview(root, client, layout, surface);
    } catch (error) {
      surface.dispose();
      throw error;
    }
  }

  private readonly back = (): void => this.goTo(this.page - 1);
  private readonly forward = (): void => this.goTo(this.page + 1);
  private readonly resize = (): void => this.paint();
  private readonly key = (event: KeyboardEvent): void => {
    if (event.target !== this.root) return;
    if (event.key === "PageDown" || event.key === "ArrowRight") this.forward();
    else if (event.key === "PageUp" || event.key === "ArrowLeft") this.back();
    else if (event.key === "+") this.setZoom(Math.min(4, this.zoom + 0.25));
    else if (event.key === "-") {
      if (this.zoom > 0.25) this.setZoom(Math.max(0.25, this.zoom - 0.25));
    } else return;
    event.preventDefault();
  };

  goTo(index: number): void {
    if (this.closed) throw new Error("Preview is disposed");
    if (!Number.isInteger(index)) throw new Error("Invalid page index");
    this.paint(Math.max(0, Math.min(this.layout.regions.length - 1, index)));
  }

  setZoom(zoom: number): void {
    if (this.closed) throw new Error("Preview is disposed");
    if (!Number.isFinite(zoom) || zoom < 0.25 || zoom > 4)
      throw new Error("Invalid zoom");
    this.paint(this.page, zoom);
    this.manualZoom = zoom;
  }

  private paint(index = this.page, manualZoom = this.manualZoom): void {
    const page = this.layout.regions[index];
    if (!page) throw new Error("Unknown page");
    const zoom =
      manualZoom ?? fitDocumentWidth(this.container, this.viewport, page.width);
    this.surface.draw(this.layout, index, zoom);
    this.page = index;
    this.zoom = zoom;
    this.text.textContent =
      this.layout.semantics[index]?.lines
        .map((line) => line.text.replaceAll("\ufffc", "[drawing]"))
        .join("\n") ?? "";
    this.status.textContent = `Page ${this.page + 1} of ${this.layout.regions.length}; ${Math.round(this.zoom * 100)}%`;
    this.previous.disabled = this.page === 0;
    this.next.disabled = this.page === this.layout.regions.length - 1;
  }

  /** The core rejects export after another layout or edit replaces this view. */
  async downloadPdf(
    filename = "document.pdf",
    outputBytes = this.client.inputLimits().exportBytes,
  ): Promise<void> {
    if (this.closed) throw new Error("Preview is disposed");
    const bytes = await this.client.execute({
      operation: "exportPdf",
      outputBytes: outputBytes,
      layoutId: this.layout.id,
    });
    if (this.closed) throw new Error("Preview is disposed");
    downloadBytes(bytes, "application/pdf", filename);
  }

  dispose(): void {
    if (this.closed) return;
    this.closed = true;
    this.root.removeEventListener("keydown", this.key);
    this.events.abort();
    this.previous.removeEventListener("click", this.back);
    this.next.removeEventListener("click", this.forward);
    this.surface.dispose();
    this.container.remove();
    for (const [name, value] of this.attributes) {
      if (value === null) this.root.removeAttribute(name);
      else this.root.setAttribute(name, value);
    }
  }
}

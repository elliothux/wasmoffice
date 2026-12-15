import type { CanvasSurface } from "@wasmoffice/web-core/canvas-surface";
import type { DrawCommand } from "@wasmoffice/wasm/abi/drawing";
import type { PptxShowLayout } from "../core/pptx.js";

export type ShowPoint = { x: number; y: number };
export type ShowDirection = "next" | "previous" | "first" | "last";

export const showNavigationKeys: Readonly<
  Partial<Record<string, ShowDirection>>
> = {
  ArrowRight: "next",
  ArrowDown: "next",
  PageDown: "next",
  ArrowLeft: "previous",
  ArrowUp: "previous",
  PageUp: "previous",
  Home: "first",
  End: "last",
};

export function showPoint(
  canvas: HTMLCanvasElement,
  event: MouseEvent,
): ShowPoint | undefined {
  const { left, top, width, height } = canvas.getBoundingClientRect();
  if (width <= 0 || height <= 0) return;
  const x = (event.clientX - left) / width;
  const y = (event.clientY - top) / height;
  if (x >= 0 && x <= 1 && y >= 0 && y <= 1) return { x, y };
}

export function drawShowSlide(
  surface: CanvasSurface,
  holder: HTMLElement,
  drawing: PptxShowLayout,
  index: number,
  live?: ReadonlyMap<DrawCommand, CanvasImageSource>,
  rasterPixelLimit?: number,
): void {
  const page = drawing.regions[index];
  surface.canvas.hidden = !page;
  if (!page || !holder.clientWidth || !holder.clientHeight) return;
  const scale = Math.min(
    holder.clientWidth / page.width,
    holder.clientHeight / page.height,
  );
  const zoom = (scale * 72) / 96;
  surface.draw(drawing, index, Math.min(4, zoom), live, rasterPixelLimit);
  if (zoom > 4) {
    // Keep the visual fit for small authored pages while bounding the raster.
    surface.canvas.style.width = `${page.width * scale}px`;
    surface.canvas.style.height = `${page.height * scale}px`;
  }
}

export class ShowLaser {
  private readonly dot: HTMLElement;

  constructor(private readonly canvas: HTMLCanvasElement) {
    this.dot = canvas.ownerDocument.createElement("span");
    this.dot.dataset.showLaser = "";
    this.dot.setAttribute("aria-hidden", "true");
    Object.assign(this.dot.style, {
      position: "absolute",
      pointerEvents: "none",
      zIndex: "3",
      width: "10px",
      height: "10px",
      translate: "-50% -50%",
      borderRadius: "50%",
      background: "#fff1ea",
      boxShadow: "0 0 0 2px #fb3548, 0 0 10px 4px #ff3046",
    });
  }

  draw(point: ShowPoint | undefined): void {
    const canvas = this.canvas;
    if (!point || canvas.hidden) {
      this.dot.remove();
      return;
    }
    this.dot.style.left = `${canvas.offsetLeft + canvas.clientWidth * point.x}px`;
    this.dot.style.top = `${canvas.offsetTop + canvas.clientHeight * point.y}px`;
    if (!this.dot.isConnected) canvas.parentElement?.append(this.dot);
  }
}

import { tryCreateCanvas2D, type Canvas2D } from "./canvas-context.js";
const slotSize = 5;
const columns = 70;
const rows = 40;
const sealedFrames = 4;
const slotsPerPage = columns * rows;
export const imageSampleAtlasPixelBudget =
  (sealedFrames + 1) * slotsPerPage * slotSize ** 2;

type Page = {
  context: Canvas2D;
  rows: Map<string, Map<number, number>>;
  used: number;
};

export type ImageSampleSlot = {
  canvas: Canvas2D["canvas"];
  x: number;
  y: number;
};

export class ImageSampleAtlas {
  private readonly identities = new WeakMap<ImageBitmap, number>();
  private nextIdentity = 0;
  private readonly sealed: Page[] = [];
  private writable: Page | undefined;
  private spare: Page | undefined;
  active = false;

  get reserved(): boolean {
    return this.active || this.sealed.length > 0;
  }

  fit(availablePixels: number): void {
    if (this.reserved && availablePixels < imageSampleAtlasPixelBudget)
      this.release();
  }

  private identity(bitmap: ImageBitmap): number {
    let id = this.identities.get(bitmap);
    if (id === undefined)
      this.identities.set(bitmap, (id = ++this.nextIdentity));
    return id;
  }

  family(
    bitmap: ImageBitmap,
    color: ImageBitmap,
    width: number,
    height: number,
    target: Canvas2D["canvas"],
    opacity: number,
    quality: ImageSmoothingQuality,
  ): string {
    return [
      this.identity(bitmap),
      this.identity(color),
      width,
      height,
      target.width,
      target.height,
      opacity,
      quality,
    ].join("/");
  }

  find(row: string, phaseX: number): ImageSampleSlot | undefined {
    for (const { context, rows } of this.sealed) {
      const index = rows.get(row)?.get(phaseX);
      if (index !== undefined)
        return {
          canvas: context.canvas,
          x: (index % columns) * slotSize,
          y: Math.floor(index / columns) * slotSize,
        };
    }
  }

  store(
    row: string,
    phaseX: number,
    sample: Canvas2D["canvas"],
    previous?: ImageSampleSlot,
  ): void {
    if (!this.active) return;
    if (!this.writable) {
      this.writable = this.spare ?? this.createPage();
      this.spare = undefined;
      if (!this.writable) {
        // The caller may still draw a slot from a sealed page this frame.
        this.active = false;
        return;
      }
      this.writable.rows.clear();
      this.writable.used = 0;
      this.writable.context.clearRect(
        0,
        0,
        columns * slotSize,
        rows * slotSize,
      );
    }
    const { context, rows: pageRows, used: index } = this.writable;
    if (index >= slotsPerPage) return;
    let slots = pageRows.get(row);
    if (!slots) {
      slots = new Map();
      pageRows.set(row, slots);
    }
    if (slots.has(phaseX)) return;
    const x = (index % columns) * slotSize;
    const y = Math.floor(index / columns) * slotSize;
    if (previous) {
      const { width, height } = sample;
      context.drawImage(
        previous.canvas,
        previous.x,
        previous.y,
        width,
        height,
        x,
        y,
        width,
        height,
      );
    } else {
      context.drawImage(sample, x, y);
    }
    slots.set(phaseX, index);
    this.writable.used++;
  }

  finish(): void {
    this.active = false;
    if (!this.writable) return;
    this.sealed.unshift(this.writable);
    this.writable = undefined;
    if (this.sealed.length > sealedFrames) this.spare = this.sealed.pop();
  }

  release(): void {
    this.active = false;
    for (const page of [...this.sealed, this.writable, this.spare]) {
      if (page) page.context.canvas.width = page.context.canvas.height = 0;
    }
    this.sealed.length = 0;
    this.writable = this.spare = undefined;
  }

  private createPage(): Page | undefined {
    const created = tryCreateCanvas2D(1, 1);
    if (!created) return;
    const { canvas, context } = created;
    canvas.width = columns * slotSize;
    canvas.height = rows * slotSize;
    const active = canvas.getContext("2d") ?? context;
    active.imageSmoothingEnabled = false;
    return { context: active, rows: new Map(), used: 0 };
  }
}

/** Gate allocation only. Cache lookup and sampling retain the exact doubles. */
export function nearIntegerPitch(value: number): boolean {
  const integer = Math.round(value);
  return Math.abs(value - integer) <= Math.abs(integer) * 2 ** -23;
}

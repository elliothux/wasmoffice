import {
  createCanvas2D,
  type Canvas2D,
  type CanvasBacking,
} from "./canvas-context.js";
import type { DrawCommand } from "@wasmoffice/wasm/abi/drawing";
import {
  nearIntegerPitch,
  type ImageSampleAtlas,
  type ImageSampleSlot,
} from "./drawing-image-atlas.js";
import { drawPatternImage } from "./drawing-tile.js";
import {
  imageClipCoverage,
  imageCoverage,
  imageDeviceEdges,
  type ImageClip,
} from "./image-clip.js";

type ImageCommand = Extract<DrawCommand, { op: "image" }>;

type ImageRun = {
  length: number;
  at: (offset: number) => DrawCommand | undefined;
  preservePixels: ImageCommand["preservePixels"];
  liveImages: ReadonlyMap<DrawCommand, CanvasImageSource>;
  charge: (width: number, height: number) => void;
  atlas?: ImageSampleAtlas | undefined;
};

function sameImageRun(
  next: DrawCommand | undefined,
  image: ImageCommand["image"],
  run: ImageRun,
): next is ImageCommand {
  return (
    next?.op === "image" &&
    !next.crop &&
    next.image.key === image.key &&
    next.image.interpolate === image.interpolate &&
    next.preservePixels === run.preservePixels &&
    next.image.width === image.width &&
    next.image.height === image.height &&
    !run.liveImages.has(next)
  );
}

function atlasForRun(
  run: ImageRun,
  image: ImageCommand["image"],
  context: Canvas2D,
  target: Canvas2D,
  m: DOMMatrix,
  x: number,
  y: number,
  width: number,
  height: number,
): ImageSampleAtlas | undefined {
  if (
    !run.atlas?.active ||
    run.length < 128 ||
    target.canvas.width > 5 ||
    target.canvas.height > 5 ||
    context.globalCompositeOperation !== "source-over" ||
    !nearIntegerPitch(width) ||
    !nearIntegerPitch(height)
  )
    return;
  const next = run.at(1);
  if (!sameImageRun(next, image, run)) return;
  const nx = m.a * next.image.x + m.e;
  const ny = m.d * next.image.y + m.f;
  if (
    !nearIntegerPitch(m.a * (next.image.x - image.x)) ||
    !nearIntegerPitch(m.d * (next.image.y - image.y)) ||
    (nx - Math.floor(nx) === x - Math.floor(x) &&
      ny - Math.floor(ny) === y - Math.floor(y))
  )
    return;
  const { width: canvasWidth, height: canvasHeight } = context.canvas;
  for (let i = 1; i < 128; i++) {
    const cell = run.at(i);
    if (!sameImageRun(cell, image, run)) return;
    const cx = m.a * cell.image.x + m.e;
    const cy = m.d * cell.image.y + m.f;
    if (
      cx < 0 ||
      cy < 0 ||
      cx + width > canvasWidth ||
      cy + height > canvasHeight ||
      !nearIntegerPitch(m.a * (cell.image.x - image.x)) ||
      !nearIntegerPitch(m.d * (cell.image.y - image.y)) ||
      Math.ceil(cx + width) - Math.floor(cx) !== target.canvas.width ||
      Math.ceil(cy + height) - Math.floor(cy) !== target.canvas.height
    )
      return;
  }
  return run.atlas;
}

const readbackLayers = new WeakSet<CanvasBacking>();

/** Canvas readback policy is fixed when its first context is created. */
export function canvasForLayer(
  previous: CanvasBacking | undefined,
  readPixels: boolean,
  doc?: Document,
): CanvasBacking {
  if (!readPixels) {
    if (previous) return previous;
    return createCanvas2D(1, 1, undefined, { doc }).canvas;
  }
  if (previous && readbackLayers.has(previous)) return previous;
  if (previous) previous.width = previous.height = 0;
  const { canvas } = createCanvas2D(
    1,
    1,
    { willReadFrequently: true },
    { doc },
  );
  readbackLayers.add(canvas);
  return canvas;
}

export function imageSmoothing(
  context: Canvas2D,
  bitmap: CanvasImageSource,
  width: number,
  height: number,
  interpolate: boolean | null,
  preservePixels: boolean,
): void {
  if (
    interpolate != null ||
    !preservePixels ||
    !(bitmap instanceof ImageBitmap)
  ) {
    context.imageSmoothingEnabled = interpolate ?? true;
    return;
  }
  const m = context.getTransform();
  // Native noninterpolated images keep source pixels when both axes enlarge.
  context.imageSmoothingEnabled = !(
    ((m.b === 0 && m.c === 0) || (m.a === 0 && m.d === 0)) &&
    Math.hypot(m.a, m.b) * width >= bitmap.width &&
    Math.hypot(m.c, m.d) * height >= bitmap.height
  );
}

function drawColorImage(
  context: Canvas2D,
  bitmap: CanvasImageSource,
  image: ImageCommand["image"],
  createTarget: (width: number, height: number) => Canvas2D,
  sourceColor?: ImageBitmap,
  run?: ImageRun,
): number {
  if (
    !sourceColor ||
    !(bitmap instanceof ImageBitmap) ||
    image.interpolate !== null ||
    !context.imageSmoothingEnabled
  )
    return 0;
  const m = context.getTransform();
  // shortcut: actual source crops, rotation and shear keep Canvas sampling; extend on a native failure.
  if (m.b === 0 && m.c === 0 && m.a > 0 && m.d > 0) {
    if (
      sourceColor.width !== bitmap.width ||
      sourceColor.height !== bitmap.height
    )
      throw new Error("Image color plane dimensions differ");
    const x = m.a * image.x + m.e,
      y = m.d * image.y + m.f,
      width = m.a * image.width,
      height = m.d * image.height,
      left = Math.max(0, Math.floor(x)),
      top = Math.max(0, Math.floor(y)),
      right = Math.min(context.canvas.width, Math.ceil(x + width)),
      bottom = Math.min(context.canvas.height, Math.ceil(y + height));
    if (right <= left || bottom <= top) return 1;
    const target = createTarget(right - left, bottom - top);
    const opacity = context.globalAlpha;
    let sampled = false;
    const sample = (phaseX: number, phaseY: number) => {
      if (sampled)
        target.clearRect(0, 0, target.canvas.width, target.canvas.height);
      sampled = true;
      target.globalAlpha = 1;
      target.globalCompositeOperation = "source-over";
      target.imageSmoothingEnabled = true;
      target.imageSmoothingQuality = context.imageSmoothingQuality;
      target.drawImage(sourceColor, phaseX, phaseY, width, height);
      // Coverage belongs to the mask; RGB samples carry no alpha of their own.
      const colors = target.getImageData(
        0,
        0,
        target.canvas.width,
        target.canvas.height,
      );
      for (let at = 3; at < colors.data.length; at += 4) colors.data[at] = 255;
      target.putImageData(colors, 0, 0);
      target.globalCompositeOperation = "destination-in";
      target.drawImage(bitmap, phaseX, phaseY, width, height);
      if (opacity !== 1) {
        const masked = target.getImageData(
          0,
          0,
          target.canvas.width,
          target.canvas.height,
        );
        for (let at = 3; at < masked.data.length; at += 4)
          masked.data[at] = Math.round(masked.data[at]! * opacity);
        target.putImageData(masked, 0, 0);
      }
    };
    const atlas =
      run &&
      x >= 0 &&
      y >= 0 &&
      x + width <= context.canvas.width &&
      y + height <= context.canvas.height
        ? atlasForRun(run, image, context, target, m, x, y, width, height)
        : undefined;
    let slot: ImageSampleSlot | undefined;
    const family = atlas?.family(
      bitmap,
      sourceColor,
      width,
      height,
      target.canvas,
      opacity,
      context.imageSmoothingQuality,
    );
    let row = "";
    let rowPhase: number | undefined;
    const load = atlas
      ? (px: number, py: number) => {
          // A tile row shares its Y phase; numeric X keys retain exact samples.
          if (rowPhase !== py) {
            rowPhase = py;
            row = family + "/" + py;
          }
          slot = atlas.find(row, px);
          if (!slot) sample(px, py);
          // A reused sample still belongs to this frame when its source page expires.
          atlas.store(row, px, target.canvas, slot);
        }
      : sample;
    const blit = atlas
      ? (dx: number, dy: number) => {
          if (!slot) context.drawImage(target.canvas, dx, dy);
          else {
            const { width, height } = target.canvas;
            context.drawImage(
              slot.canvas,
              slot.x,
              slot.y,
              width,
              height,
              dx,
              dy,
              width,
              height,
            );
          }
        }
      : undefined;
    load(x - left, y - top);
    let consumed = 1;
    context.save();
    try {
      context.resetTransform();
      context.globalAlpha = 1;
      context.imageSmoothingEnabled = false;
      if (blit) blit(left, top);
      else context.drawImage(target.canvas, left, top);
      if (
        run &&
        width > 0 &&
        height > 0 &&
        x >= 0 &&
        y >= 0 &&
        x + width <= context.canvas.width &&
        y + height <= context.canvas.height
      ) {
        let phaseX = x - left,
          phaseY = y - top;
        const tileWidth = target.canvas.width,
          tileHeight = target.canvas.height;
        for (let index = 1; index < run.length; index++) {
          const next = run.at(index);
          if (!sameImageRun(next, image, run)) break;
          const nextX = m.a * next.image.x + m.e,
            nextY = m.d * next.image.y + m.f;
          const nextLeft = Math.floor(nextX),
            nextTop = Math.floor(nextY);
          const right = nextX + width,
            bottom = nextY + height;
          if (
            nextX < 0 ||
            nextY < 0 ||
            right > context.canvas.width ||
            bottom > context.canvas.height ||
            Math.ceil(right) - nextLeft !== tileWidth ||
            Math.ceil(bottom) - nextTop !== tileHeight
          )
            break;
          run.charge(tileWidth, tileHeight);
          // Even very close phases can sample different source pixels.
          if (nextX - nextLeft !== phaseX || nextY - nextTop !== phaseY) {
            phaseX = nextX - nextLeft;
            phaseY = nextY - nextTop;
            load(phaseX, phaseY);
          }
          if (blit) blit(nextLeft, nextTop);
          else context.drawImage(target.canvas, nextLeft, nextTop);
          consumed++;
        }
      }
    } finally {
      context.restore();
    }
    return consumed;
  }
  return 0;
}

function imageClipSamples(pixel: number, start: number, end: number): number {
  if (pixel >= end || pixel + 1 <= start) return 0;
  return (
    Math.min(3, Math.floor((end - pixel) * 4)) -
    Math.max(0, Math.floor((start - pixel) * 4)) +
    1
  );
}

/** Downscaled images average complete source blocks before clipping. */
// shortcut: mixed-axis reductions and rotations keep Canvas sampling; extend on a failing native case.
function drawReducedImage(
  context: Canvas2D,
  bitmap: CanvasImageSource,
  image: ImageCommand["image"],
  createTarget: (width: number, height: number) => Canvas2D,
  sourcePixels?: Uint8Array,
  readSource?: (bitmap: ImageBitmap) => Uint8Array,
  sourceColor?: ImageBitmap,
  clip?: NonNullable<ImageCommand["crop"]>["visible"],
): boolean {
  if (
    (image.interpolate !== false && !readSource) ||
    (!sourcePixels && !readSource) ||
    !(bitmap instanceof ImageBitmap)
  )
    return false;
  const m = context.getTransform();
  if (
    m.b === 0 &&
    m.c === 0 &&
    m.a > 0 &&
    m.d > 0 &&
    m.a * image.width < bitmap.width &&
    m.d * image.height < bitmap.height
  ) {
    const left = Math.floor(m.a * image.x + m.e),
      top = Math.floor(m.d * image.y + m.f),
      width = Math.floor(m.a * (image.x + image.width) + m.e) + 1 - left,
      height = Math.floor(m.d * (image.y + image.height) + m.f) + 1 - top;
    if (
      [left, top, width, height].every(Number.isSafeInteger) &&
      width > 0 &&
      height > 0 &&
      width <= bitmap.width &&
      height <= bitmap.height
    ) {
      const source = sourcePixels ?? readSource?.(bitmap);
      if (!source) return false;
      const colorPlane = sourceColor && readSource?.(sourceColor);
      const colors = colorPlane ?? source;
      const straightColor =
        colorPlane !== undefined || sourcePixels !== undefined;
      if (
        source.length !== bitmap.width * bitmap.height * 4 ||
        colors.length !== source.length
      )
        throw new Error("Invalid source image pixels");
      const clipBounds = clip && {
        left: m.a * clip.x + m.e - left,
        top: m.d * clip.y + m.f - top,
        right: m.a * (clip.x + clip.width) + m.e - left,
        bottom: m.d * (clip.y + clip.height) + m.f - top,
      };
      const horizontalSamples =
        clipBounds &&
        Uint8Array.from({ length: width }, (_, x) =>
          imageClipSamples(x, clipBounds.left, clipBounds.right),
        );
      const pixels = new ImageData(width, height);
      for (let y = 0; y < height; y++) {
        const verticalSamples = clipBounds
          ? imageClipSamples(y, clipBounds.top, clipBounds.bottom)
          : 4;
        if (!verticalSamples) continue;
        const firstY = Math.floor((y * bitmap.height) / height),
          lastY = Math.floor(((y + 1) * bitmap.height) / height);
        for (let x = 0; x < width; x++) {
          const samples = verticalSamples * (horizontalSamples?.[x] ?? 4);
          if (!samples) continue;
          const firstX = Math.floor((x * bitmap.width) / width),
            lastX = Math.floor(((x + 1) * bitmap.width) / width);
          let red = 0,
            green = 0,
            blue = 0,
            alpha = 0;
          for (let py = firstY; py < lastY; py++)
            for (let px = firstX; px < lastX; px++) {
              const at = (py * bitmap.width + px) * 4;
              const coverage = source[at + 3]!;
              const weight = straightColor ? 1 : coverage;
              red += colors[at]! * weight;
              green += colors[at + 1]! * weight;
              blue += colors[at + 2]! * weight;
              alpha += coverage;
            }
          const at = (y * width + x) * 4;
          if (alpha) {
            const count = (lastX - firstX) * (lastY - firstY);
            const divisor = straightColor ? count : alpha;
            pixels.data[at] = Math.floor(red / divisor);
            pixels.data[at + 1] = Math.floor(green / divisor);
            pixels.data[at + 2] = Math.floor(blue / divisor);
            pixels.data[at + 3] = Math.round(
              (Math.floor(alpha / count) * imageCoverage[samples]!) / 255,
            );
          }
        }
      }
      const target = createTarget(width, height);
      target.putImageData(pixels, 0, 0);
      context.save();
      try {
        context.resetTransform();
        context.imageSmoothingEnabled = false;
        context.drawImage(target.canvas, left, top);
      } finally {
        context.restore();
      }
      return true;
    }
  }
  return false;
}

export function drawImage(
  context: Canvas2D,
  bitmap: CanvasImageSource,
  image: ImageCommand["image"],
  nativePatternCell: boolean,
  createTarget: (width: number, height: number) => Canvas2D,
  sourcePixels?: Uint8Array,
  sourceColor?: ImageBitmap,
  run?: ImageRun,
  pdfSampling = false,
): number {
  const consumed = drawColorImage(
    context,
    bitmap,
    image,
    createTarget,
    sourceColor,
    run,
  );
  if (consumed) return consumed;
  if (drawReducedImage(context, bitmap, image, createTarget, sourcePixels))
    return 1;
  if (
    (nativePatternCell || (pdfSampling && image.interpolate === true)) &&
    drawPatternImage(
      context,
      bitmap,
      image,
      createTarget,
      nativePatternCell,
      sourcePixels,
    )
  )
    return 1;
  context.drawImage(bitmap, image.x, image.y, image.width, image.height);
  return 1;
}

export function drawPathClippedImage(
  context: Canvas2D,
  command: ImageCommand,
  clip: ImageClip,
  bitmap: ImageBitmap,
  opacity: number,
  maxPixels: number,
  createTarget: (width: number, height: number) => Canvas2D,
  sourceColor?: ImageBitmap,
): boolean {
  const { image } = command;
  const m = context.getTransform();
  if (command.crop) return false;
  const edges = imageDeviceEdges(m, image);
  if (!edges) return false;
  const [left, top, right, bottom] = edges;
  if (m.a * image.width < bitmap.width || m.d * image.height < bitmap.height)
    return false;
  const x = Math.max(0, left);
  const y = Math.max(0, top);
  const width = Math.min(context.canvas.width, right) - x;
  const height = Math.min(context.canvas.height, bottom) - y;
  if (width <= 0 || height <= 0) return true;
  if (width * height > maxPixels) return false;
  const mask = imageClipCoverage(clip, m, { x, y, width, height });
  if (!mask) return false;
  const target = createTarget(width, height);
  target.globalAlpha = 1;
  target.globalCompositeOperation = "source-over";
  target.imageSmoothingEnabled =
    image.interpolate ??
    (right - left < bitmap.width * 4 && bottom - top < bitmap.height * 4);
  target.imageSmoothingQuality = "low";
  const sample = (source: ImageBitmap) => {
    target.clearRect(0, 0, width, height);
    target.drawImage(source, left - x, top - y, right - left, bottom - top);
    return target.getImageData(0, 0, width, height);
  };
  const alpha = sample(bitmap);
  const pixels = sourceColor ? sample(sourceColor) : alpha;
  for (let pixel = 0; pixel < mask.length; pixel++) {
    const coverage = imageCoverage[mask[pixel]!]!;
    const channel = pixel * 4 + 3;
    pixels.data[channel] = Math.round((alpha.data[channel]! * coverage) / 255);
  }
  target.putImageData(pixels, 0, 0);
  context.save();
  try {
    context.resetTransform();
    context.globalAlpha = opacity;
    context.imageSmoothingEnabled = false;
    context.drawImage(target.canvas, x, y);
  } finally {
    context.restore();
  }
  return true;
}

/** A source crop avoids applying clip-edge coverage twice to the bitmap boundary. */
export function drawCroppedImage(
  context: Canvas2D,
  bitmap: ImageBitmap,
  image: ImageCommand["image"],
  visible: Extract<DrawCommand, { op: "clipRect" }>["rect"],
  createTarget: (width: number, height: number) => Canvas2D,
  sourcePixels?: Uint8Array,
  sourceColor?: ImageBitmap,
): void {
  const { x: left, y: top, width, height } = visible;
  if (width <= 0 || height <= 0) return;
  if (sourcePixels && image.interpolate === false) {
    context.save();
    try {
      context.beginPath();
      context.rect(left, top, width, height);
      context.clip();
      if (drawReducedImage(context, bitmap, image, createTarget, sourcePixels))
        return;
    } finally {
      context.restore();
    }
  }
  if (
    sourceColor &&
    left === image.x &&
    top === image.y &&
    width === image.width &&
    height === image.height &&
    drawColorImage(context, bitmap, image, createTarget, sourceColor)
  ) {
    return;
  }
  context.drawImage(
    bitmap,
    ((left - image.x) * bitmap.width) / image.width,
    ((top - image.y) * bitmap.height) / image.height,
    (width * bitmap.width) / image.width,
    (height * bitmap.height) / image.height,
    left,
    top,
    width,
    height,
  );
}

export function drawImagePlaceholder(
  context: Canvas2D,
  x: number,
  y: number,
  width: number,
  height: number,
): void {
  if (!(width > 0 && height > 0)) return;
  context.save();
  try {
    context.beginPath();
    context.rect(x, y, width, height);
    context.clip();
    context.fillStyle = "#f1f5f9";
    context.fillRect(x, y, width, height);
    context.strokeStyle = "#64748b";
    context.lineWidth = Math.min(width, height) / 40;
    context.strokeRect(x, y, width, height);
    context.beginPath();
    context.moveTo(x, y);
    context.lineTo(x + width, y + height);
    context.moveTo(x + width, y);
    context.lineTo(x, y + height);
    context.stroke();
  } finally {
    context.restore();
  }
}

export function drawImageCommand(
  context: Canvas2D,
  command: ImageCommand,
  images: ReadonlyMap<string, ImageBitmap>,
  liveImages: ReadonlyMap<DrawCommand, CanvasImageSource>,
  imagePixels: ReadonlyMap<string, Uint8Array>,
  imageColors: ReadonlyMap<string, ImageBitmap>,
  opacity: number,
  nativePatternCell: boolean,
  createTarget: (
    width: number,
    height: number,
    readPixels: boolean,
  ) => Canvas2D,
  run?: Pick<ImageRun, "length" | "at" | "charge" | "atlas">,
  officeSampling = false,
  pdfSampling = false,
): number {
  const { image, crop } = command;
  const live = liveImages.get(command);
  const poster = images.get(image.key);
  const bitmap = live ?? poster;
  if (!bitmap) {
    const { x, y, width, height } = crop?.visible ?? image;
    drawImagePlaceholder(context, x, y, width, height);
    return 1;
  }
  if (crop) context.save();
  try {
    context.globalAlpha = opacity;
    if (crop && live) {
      const rect = crop.clip;
      context.beginPath();
      context.rect(rect.x, rect.y, rect.width, rect.height);
      context.clip();
    }
    imageSmoothing(
      context,
      bitmap,
      image.width,
      image.height,
      image.interpolate,
      command.preservePixels === true,
    );
    const pixels = imagePixels.get(image.key);
    const colors = imageColors.get(image.key);
    const readPixels = !!colors && image.interpolate === null;
    const target = (width: number, height: number) =>
      createTarget(width, height, readPixels);
    if (
      officeSampling &&
      !live &&
      image.interpolate === null &&
      bitmap instanceof ImageBitmap &&
      bitmap.width * bitmap.height <= 2_097_152 &&
      drawReducedImage(
        context,
        bitmap,
        image,
        target,
        pixels,
        (source) => {
          const readback = createTarget(source.width, source.height, true);
          readback.globalAlpha = 1;
          readback.globalCompositeOperation = "source-over";
          readback.drawImage(source, 0, 0);
          const { data } = readback.getImageData(
            0,
            0,
            source.width,
            source.height,
          );
          return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
        },
        colors,
        crop?.visible,
      )
    )
      return 1;
    if (crop && !live && poster) {
      drawCroppedImage(
        context,
        poster,
        image,
        crop.visible,
        target,
        pixels,
        colors,
      );
      return 1;
    }
    return drawImage(
      context,
      bitmap,
      image,
      nativePatternCell,
      target,
      pixels,
      colors,
      run && readPixels && context.imageSmoothingEnabled && !crop && !live
        ? { ...run, liveImages, preservePixels: command.preservePixels }
        : undefined,
      pdfSampling && !live && opacity === 1,
    );
  } finally {
    if (crop) context.restore();
  }
}

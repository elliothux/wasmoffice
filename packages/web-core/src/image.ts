import type {
  DrawingBatch,
  ImagePreparation,
  RasterHeader,
} from "@wasmoffice/wasm/abi/drawing";
import {
  replayDrawing,
  SceneReplay,
  type SceneCommandSource,
} from "@wasmoffice/wasm/abi/flat-scene";
import { imageBytes, imageDimension } from "@wasmoffice/wasm/engine-source";
import { DocumentError } from "@wasmoffice/wasm/abi/session";

/** Report a display failure at the resource boundary. */
export function imageDiagnostic(
  signal: AbortSignal,
  key: string,
  error: unknown,
): string {
  signal.throwIfAborted();
  if (
    error instanceof DocumentError &&
    !/^(?:invalid-|unsupported-|missing-)(?:image|pdf|opc|zip|part)|^limit-exceeded$/.test(
      error.code,
    )
  )
    throw error;
  const message = error instanceof Error ? error.message : String(error);
  return `Image ${key}: ${message}`;
}

export interface SurfaceBitmap {
  readonly key: string;
  readonly bitmap: ImageBitmap;
  readonly colors?: ImageBitmap;
  readonly pixels?: Uint8Array;
}

export function visitBitmaps(
  value: unknown,
  visit: (bitmap: ImageBitmap) => void,
): void {
  if (
    typeof ImageBitmap !== "function" ||
    value === null ||
    typeof value !== "object"
  )
    return;
  if (value instanceof ImageBitmap) {
    visit(value);
    return;
  }
  if ("presentation" in value) visitBitmaps(value.presentation, visit);
  if ("scene" in value) visitBitmaps(value.scene, visit);
  if ("views" in value && Array.isArray(value.views))
    for (const view of value.views) visitBitmaps(view, visit);
  if ("bitmaps" in value && Array.isArray(value.bitmaps))
    for (const image of value.bitmaps) {
      if (image.bitmap instanceof ImageBitmap) visit(image.bitmap);
      if (image.colors instanceof ImageBitmap) visit(image.colors);
    }
}

export interface ImageSize {
  width: number;
  height: number;
}

export interface ImageTarget extends ImageSize {
  maxPixels?: number;
  maxEdge?: number;
  retainPixels?: true;
}

function exifOrientation(tiff: DataView): number {
  if (tiff.byteLength < 8) return 1;
  const order = tiff.getUint16(0);
  const little = order === 0x4949;
  if ((!little && order !== 0x4d4d) || tiff.getUint16(2, little) !== 42)
    return 1;
  const directory = tiff.getUint32(4, little);
  if (directory + 2 > tiff.byteLength) return 1;
  const count = tiff.getUint16(directory, little);
  for (
    let i = 0, tag = directory + 2;
    i < count && tag + 12 <= tiff.byteLength;
    i++, tag += 12
  )
    if (
      tiff.getUint16(tag, little) === 0x112 &&
      tiff.getUint16(tag + 2, little) === 3 &&
      tiff.getUint32(tag + 4, little) === 1
    )
      return tiff.getUint16(tag + 8, little);
  return 1;
}

interface ImageOrientation {
  value: number;
  webpExif?: number;
}

function sourceOrientation(bytes: Uint8Array): ImageOrientation {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const exif = (start: number, end: number) => {
    if (view.getUint32(start) === 0x45786966 && end - start >= 6) start += 6;
    return exifOrientation(
      new DataView(view.buffer, view.byteOffset + start, end - start),
    );
  };
  if (bytes[0] === 255 && bytes[1] === 216) {
    for (let at = 2; at + 4 <= bytes.length;) {
      if (bytes[at++] !== 255) break;
      while (bytes[at] === 255) at++;
      const marker = bytes[at++];
      if (marker === 0xda || marker === 0xd9 || at + 2 > bytes.length) break;
      if (
        marker === 1 ||
        (marker !== undefined && marker >= 0xd0 && marker <= 0xd7)
      )
        continue;
      const length = view.getUint16(at);
      if (length < 2 || at + length > bytes.length) break;
      if (
        marker === 0xe1 &&
        length >= 8 &&
        view.getUint32(at + 2) === 0x45786966
      )
        return { value: exif(at + 2, at + length) };
      at += length;
    }
  } else if (bytes[0] === 0x89) {
    for (let at = 8; at + 12 <= bytes.length;) {
      const length = view.getUint32(at);
      const type = view.getUint32(at + 4);
      if (length > bytes.length - at - 12 || type === 0x49444154) break;
      if (type === 0x65584966 && length >= 8)
        return { value: exif(at + 8, at + 8 + length) };
      at += length + 12;
    }
  } else if (
    bytes.length >= 12 &&
    view.getUint32(0) === 0x52494646 &&
    view.getUint32(8) === 0x57454250
  ) {
    for (let at = 12; at + 8 <= bytes.length;) {
      const length = view.getUint32(at + 4, true);
      if (length > bytes.length - at - 8) break;
      if (view.getUint32(at) === 0x45584946 && length >= 8)
        return { value: exif(at + 8, at + 8 + length), webpExif: at };
      at += 8 + length + (length % 2);
    }
  }
  return { value: 1 };
}

function imageOrientation(
  bytes: Uint8Array | Blob,
  header: Exclude<RasterHeader, { error: string }>,
): ImageOrientation {
  return header.allowTranspose && bytes instanceof Uint8Array
    ? sourceOrientation(bytes)
    : { value: 1 };
}

function orientedSize(size: ImageSize, orientation: number): ImageSize {
  return orientation >= 5 && orientation <= 8
    ? { width: size.height, height: size.width }
    : size;
}

function orientWebp(bitmap: ImageBitmap, orientation: number): ImageBitmap {
  const { width, height } = orientedSize(bitmap, orientation);
  const canvas = new OffscreenCanvas(width, height);
  try {
    const context = canvas.getContext("2d");
    if (!context) throw new Error("Canvas is unavailable");
    const transforms: [number, number, number, number, number, number][] = [
      [1, 0, 0, 1, 0, 0],
      [-1, 0, 0, 1, width, 0],
      [-1, 0, 0, -1, width, height],
      [1, 0, 0, -1, 0, height],
      [0, 1, 1, 0, 0, 0],
      [0, 1, -1, 0, width, 0],
      [0, -1, -1, 0, width, height],
      [0, -1, 1, 0, 0, height],
    ];
    context.setTransform(...transforms[orientation - 1]!);
    context.drawImage(bitmap, 0, 0);
    return canvas.transferToImageBitmap();
  } finally {
    canvas.width = canvas.height = 0;
  }
}

export function fitImageSize(
  source: ImageSize,
  target?: ImageTarget,
): ImageSize {
  const { width, height } = source;
  const edge = Math.max(width, height);
  const display = target
    ? Math.max(target.width / width, target.height / height) * edge
    : edge;
  const level = 2 ** Math.ceil(Math.log2(Math.max(64, display)));
  const maxEdge = Math.min(imageDimension, target?.maxEdge ?? imageDimension);
  const maxPixels = Math.min(
    imageBytes / 4,
    target?.maxPixels ?? imageBytes / 4,
  );
  const scale = Math.min(
    1,
    maxEdge / edge,
    level / edge,
    Math.sqrt(maxPixels / width / height),
  );
  const w = Math.max(1, Math.floor(width * scale));
  const h = Math.max(1, Math.floor(height * scale));
  return w >= h
    ? { width: Math.min(w, Math.floor(maxPixels / h)), height: h }
    : { width: w, height: Math.min(h, Math.floor(maxPixels / w)) };
}

/** Collect the full source footprint, including the part outside an image crop. */
export function imageTargets(
  layout: DrawingBatch,
  pixelsPerPoint: number,
): Map<string, ImageTarget> {
  const targets = new Map<string, ImageTarget>();
  const collect = (source: SceneCommandSource, base: DOMMatrixReadOnly) => {
    const replay = source instanceof SceneReplay ? source : undefined;
    const scopes: DOMMatrixReadOnly[] = [];
    let matrix = base;
    for (let i = 0; ; i++) {
      const command = replay
        ? replay.next()
        : source instanceof SceneReplay
          ? undefined
          : source[i];
      if (!command) break;
      switch (command.op) {
        case "transform": {
          const { a, b, c, d, e, f } = command.matrix;
          scopes.push(matrix);
          matrix = matrix.multiply(new DOMMatrixReadOnly([a, b, c, d, e, f]));
          break;
        }
        case "clipRect":
        case "clipPath":
          scopes.push(matrix);
          break;
        case "restore":
          matrix = scopes.pop() ?? base;
          break;
        case "tile": {
          const { a, b, c, d, e, f } = command.matrix;
          collect(
            command.commands,
            matrix.multiply(new DOMMatrixReadOnly([a, b, c, d, e, f])),
          );
          break;
        }
        case "layer":
        case "chartTile":
          collect(command.commands, matrix);
          break;
        case "mask":
          collect(command.mask, matrix);
          collect(command.commands, matrix);
          break;
        case "image": {
          const { key, width, height } = command.image;
          const previous = targets.get(key);
          targets.set(key, {
            width: Math.max(
              previous?.width ?? 0,
              width * Math.hypot(matrix.a, matrix.b),
            ),
            height: Math.max(
              previous?.height ?? 0,
              height * Math.hypot(matrix.c, matrix.d),
            ),
            ...(previous?.retainPixels || command.image.interpolate === false
              ? { retainPixels: true }
              : {}),
          });
        }
      }
    }
  };
  const base = new DOMMatrixReadOnly([
    pixelsPerPoint,
    0,
    0,
    pixelsPerPoint,
    0,
    0,
  ]);
  for (const region of layout.regions) collect(replayDrawing(region), base);
  const total = [...targets.values()].reduce(
    (sum, size) => sum + Math.min(imageBytes / 4, size.width * size.height),
    0,
  );
  const shrink = Math.min(1, Math.sqrt(imageBytes / 4 / total));
  for (const size of targets.values()) {
    size.width *= shrink;
    size.height *= shrink;
    size.maxPixels = Math.max(4096, Math.round(size.width * size.height));
  }
  return targets;
}

/** Decode only raster bytes whose dimensions were validated by the core. */
export async function decodeImage(
  bytes: Uint8Array | Blob,
  header: RasterHeader,
  signal?: AbortSignal,
  size?: ImageSize,
  target?: ImageTarget,
): Promise<{ bitmap: ImageBitmap; rgba: Uint8Array }> {
  const bitmap = await decodeBitmap(bytes, header, signal, size, target);
  const canvas =
    typeof OffscreenCanvas === "function"
      ? new OffscreenCanvas(bitmap.width, bitmap.height)
      : document.createElement("canvas");
  try {
    signal?.throwIfAborted();
    canvas.width = bitmap.width;
    canvas.height = bitmap.height;
    const context = canvas.getContext("2d", { willReadFrequently: true });
    if (!context) throw new Error("Canvas is unavailable");
    context.drawImage(bitmap, 0, 0);
    return {
      bitmap,
      rgba: new Uint8Array(
        context.getImageData(0, 0, bitmap.width, bitmap.height).data,
      ),
    };
  } catch (error) {
    bitmap.close();
    throw error;
  } finally {
    canvas.width = canvas.height = 0;
  }
}

export function closeSurfaceBitmaps(bitmaps: readonly SurfaceBitmap[]): void {
  for (const { bitmap, colors } of bitmaps) {
    bitmap.close();
    colors?.close();
  }
}

export async function decodeBitmap(
  bytes: Uint8Array | Blob,
  header: RasterHeader,
  signal?: AbortSignal,
  size?: ImageSize,
  target?: ImageTarget,
): Promise<ImageBitmap> {
  if ("error" in header) throw new Error(header.error);
  const orientation = imageOrientation(bytes, header);
  const source = orientedSize(header, orientation.value);
  const output = size ?? fitImageSize(source, target);
  if (
    !Number.isSafeInteger(output.width) ||
    !Number.isSafeInteger(output.height) ||
    output.width < 1 ||
    output.height < 1 ||
    output.width > Math.min(source.width, imageDimension) ||
    output.height > Math.min(source.height, imageDimension) ||
    output.width * output.height * 4 > imageBytes
  )
    throw new Error("Invalid image preview dimensions");
  return decodeRaster(
    bytes,
    header,
    orientation,
    signal,
    output.width === source.width && output.height === source.height
      ? undefined
      : output,
  );
}

/** Decode original samples when a pixel operation requires their exact grid. */
export async function decodeSourceBitmap(
  bytes: Uint8Array | Blob,
  header: RasterHeader,
  signal?: AbortSignal,
  size?: ImageSize,
): Promise<ImageBitmap> {
  if ("error" in header) throw new Error(header.error);
  return decodeRaster(
    bytes,
    header,
    imageOrientation(bytes, header),
    signal,
    size,
  );
}

async function decodeRaster(
  bytes: Uint8Array | Blob,
  header: Exclude<RasterHeader, { error: string }>,
  { value, webpExif }: ImageOrientation,
  signal?: AbortSignal,
  size?: ImageSize,
): Promise<ImageBitmap> {
  signal?.throwIfAborted();
  const manual = webpExif !== undefined && value >= 2 && value <= 8;
  let blob: Blob;
  if (bytes instanceof Blob) {
    blob = bytes;
  } else {
    const input = new Uint8Array(bytes);
    if (manual) {
      // Chromium can ignore WebP EXIF. Remove it from the temporary decode copy.
      input.set([0x4a, 0x55, 0x4e, 0x4b], webpExif);
      if (
        input[12] === 0x56 &&
        input[13] === 0x50 &&
        input[14] === 0x38 &&
        input[15] === 0x58
      )
        input[20] = input[20]! & ~8;
    }
    blob = new Blob([input.buffer]);
  }
  const resize = manual && size ? orientedSize(size, value) : size;
  const bitmap = await createImageBitmap(blob, {
    imageOrientation: header.allowTranspose && !manual ? "from-image" : "none",
    ...(resize && {
      resizeWidth: resize.width,
      resizeHeight: resize.height,
      resizeQuality: "medium",
    }),
  });
  try {
    signal?.throwIfAborted();
    const expected = resize ?? (manual ? header : orientedSize(header, value));
    if (bitmap.width !== expected.width || bitmap.height !== expected.height)
      throw new Error("Decoded image dimensions differ from its header");
    if (manual) {
      const oriented = orientWebp(bitmap, value);
      bitmap.close();
      return oriented;
    }
    return bitmap;
  } catch (error) {
    bitmap.close();
    throw error;
  }
}

/** Check a raster that still needs host decoding without reading back pixels. */
export async function verifyEncodedImage(
  bytes: Uint8Array,
  header: RasterHeader,
  signal?: AbortSignal,
): Promise<void> {
  if ("coreVerified" in header && header.coreVerified) {
    signal?.throwIfAborted();
    return;
  }
  const bitmap = await decodeBitmap(bytes, header, signal);
  bitmap.close();
}

export function imageBitmapFromPixels(
  width: number,
  height: number,
  bytes: Uint8Array,
  size?: ImageSize,
): Promise<ImageBitmap> {
  return createImageBitmap(
    new ImageData(new Uint8ClampedArray(bytes), width, height),
    size && (size.width !== width || size.height !== height)
      ? {
          resizeWidth: size.width,
          resizeHeight: size.height,
          resizeQuality: "medium",
        }
      : undefined,
  );
}

export async function materializeImage(
  image: ImagePreparation,
  signal?: AbortSignal,
  target?: ImageTarget,
): Promise<{ bitmap: ImageBitmap; rgba: Uint8Array }> {
  signal?.throwIfAborted();
  if (image.kind === "encoded") {
    return decodeImage(image.bytes, image.header, signal, undefined, target);
  }
  return {
    bitmap: await imageBitmapFromPixels(image.width, image.height, image.bytes),
    rgba: image.bytes,
  };
}

/** Office PDF colors use white at zero alpha and an independently sampled mask. */
export async function imageColorPlane(
  width: number,
  height: number,
  rgba: Uint8Array,
): Promise<ImageBitmap | undefined> {
  if (
    !Number.isSafeInteger(width) ||
    !Number.isSafeInteger(height) ||
    width < 1 ||
    height < 1 ||
    width > imageDimension ||
    height > imageDimension ||
    rgba.length > imageBytes ||
    rgba.length !== width * height * 4
  )
    throw new Error("Invalid image color plane dimensions or pixels");
  if (rgba.every((byte, at) => at % 4 !== 3 || byte === 255)) return;
  const colors = new Uint8ClampedArray(rgba);
  for (let at = 0; at < colors.length; at += 4) {
    if (colors[at + 3] === 0)
      colors[at] = colors[at + 1] = colors[at + 2] = 255;
    colors[at + 3] = 255;
  }
  return createImageBitmap(new ImageData(colors, width, height));
}

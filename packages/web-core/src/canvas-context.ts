import { DocumentError } from "@wasmoffice/wasm/abi/session";

export type CanvasBacking = HTMLCanvasElement | OffscreenCanvas;
export type Canvas2D =
  CanvasRenderingContext2D | OffscreenCanvasRenderingContext2D;

export const canvasUnavailableCode = "canvas-unavailable";

export interface CreatedCanvas2D {
  readonly canvas: CanvasBacking;
  readonly context: Canvas2D;
}

export interface CanvasCreateOptions {
  readonly preferDom?: boolean | undefined;
  readonly doc?: Document | undefined;
}

export function canvasUnavailableError(
  message: string,
  cause?: unknown,
): DocumentError {
  return new DocumentError(
    canvasUnavailableCode,
    message,
    "",
    -1,
    "draw",
    cause === undefined ? undefined : { cause },
  );
}

export function isCanvasUnavailableError(error: unknown): boolean {
  return (
    error !== null &&
    typeof error === "object" &&
    "name" in error &&
    error.name === "DocumentError" &&
    "code" in error &&
    error.code === canvasUnavailableCode
  );
}

export function isOffscreenCanvas(
  canvas: CanvasBacking,
): canvas is OffscreenCanvas {
  return (
    typeof OffscreenCanvas === "function" && canvas instanceof OffscreenCanvas
  );
}

function getContext2D(
  canvas: CanvasBacking,
  contextOptions?: CanvasRenderingContext2DSettings,
): Canvas2D | null {
  try {
    return contextOptions
      ? canvas.getContext("2d", contextOptions)
      : canvas.getContext("2d");
  } catch {
    return null;
  }
}

function tryOffscreenCanvas2D(
  width: number,
  height: number,
  contextOptions?: CanvasRenderingContext2DSettings,
): CreatedCanvas2D | undefined {
  if (typeof OffscreenCanvas !== "function") return undefined;
  try {
    const canvas = new OffscreenCanvas(width, height);
    const context = getContext2D(canvas, contextOptions);
    if (context) return { canvas, context };
    canvas.width = canvas.height = 0;
  } catch {
    return undefined;
  }
  return undefined;
}

function tryDomCanvas2D(
  width: number,
  height: number,
  contextOptions?: CanvasRenderingContext2DSettings,
  doc?: Document,
): CreatedCanvas2D | undefined {
  const targetDoc =
    doc ??
    (typeof document === "object" && document !== null ? document : undefined);
  if (!targetDoc || typeof targetDoc.createElement !== "function")
    return undefined;
  try {
    const canvas = targetDoc.createElement("canvas");
    canvas.width = width;
    canvas.height = height;
    const context = getContext2D(canvas, contextOptions);
    if (context) return { canvas, context };
    canvas.width = canvas.height = 0;
  } catch {
    return undefined;
  }
  return undefined;
}

export function tryCreateCanvas2D(
  width: number,
  height: number,
  contextOptions?: CanvasRenderingContext2DSettings,
  options?: CanvasCreateOptions,
): CreatedCanvas2D | undefined {
  return options?.preferDom
    ? (tryDomCanvas2D(width, height, contextOptions, options.doc) ??
        tryOffscreenCanvas2D(width, height, contextOptions))
    : (tryOffscreenCanvas2D(width, height, contextOptions) ??
        tryDomCanvas2D(width, height, contextOptions, options?.doc));
}

export function createCanvas2D(
  width: number,
  height: number,
  contextOptions?: CanvasRenderingContext2DSettings,
  options?: CanvasCreateOptions,
): CreatedCanvas2D {
  const created = tryCreateCanvas2D(width, height, contextOptions, options);
  if (created) return created;
  const hasDom = Boolean(
    options?.doc ?? (typeof document === "object" && document !== null),
  );
  throw canvasUnavailableError(
    hasDom
      ? "2D canvas context is unavailable"
      : "OffscreenCanvas 2D context is unavailable in Worker",
  );
}

export function tryTransferControlToOffscreen(
  canvas: HTMLCanvasElement,
): OffscreenCanvas | undefined {
  if (
    typeof OffscreenCanvas !== "function" ||
    typeof canvas.transferControlToOffscreen !== "function"
  )
    return undefined;
  try {
    return canvas.transferControlToOffscreen();
  } catch {
    return undefined;
  }
}

export async function canvasToImageBitmap(
  canvas: CanvasBacking,
): Promise<ImageBitmap> {
  if (
    isOffscreenCanvas(canvas) &&
    typeof canvas.transferToImageBitmap === "function"
  ) {
    try {
      const bitmap = canvas.transferToImageBitmap();
      if (typeof ImageBitmap === "function" && bitmap instanceof ImageBitmap)
        return bitmap;
    } catch {
      // Fall back to createImageBitmap when transferToImageBitmap is unsupported or throws.
    }
  }
  if (typeof createImageBitmap === "function") {
    try {
      return await createImageBitmap(canvas);
    } catch (cause) {
      throw canvasUnavailableError("Canvas bitmap transfer failed", cause);
    }
  }
  throw canvasUnavailableError("Canvas bitmap transfer is unavailable");
}

export async function canvasToBlob(
  canvas: CanvasBacking,
  type: string,
  quality?: number,
): Promise<Blob> {
  if (isOffscreenCanvas(canvas) && typeof canvas.convertToBlob === "function") {
    return canvas.convertToBlob(
      quality === undefined ? { type } : { type, quality },
    );
  }
  if ("toBlob" in canvas && typeof canvas.toBlob === "function") {
    return new Promise<Blob>((resolve, reject) =>
      canvas.toBlob(
        (value) => {
          if (value) resolve(value);
          else reject(new Error("Image encoding failed"));
        },
        type,
        quality,
      ),
    );
  }
  throw canvasUnavailableError("Canvas image encoding is unavailable");
}

let coarseCoverage: boolean | undefined;

export function hasCoarseCanvasCoverage(): boolean {
  if (coarseCoverage !== undefined) return coarseCoverage;
  if (typeof Path2D !== "function") return false;
  const created = tryCreateCanvas2D(20, 20);
  if (!created) return false;
  const { canvas, context: sample } = created;
  try {
    // A curved outline distinguishes quantized multisampling from analytic coverage.
    sample.fill(
      new Path2D("M 1.25 12.5 Q 2.5 1.25 12 1.75 C 19 3 17 16.25 7.5 18 Z"),
    );
    const pixels = sample.getImageData(0, 0, 20, 20).data;
    const levels = new Set<number>();
    for (let i = 3; i < pixels.length && levels.size < 8; i += 4) {
      const alpha = pixels[i]!;
      if (alpha > 0 && alpha < 255) levels.add(alpha);
    }
    coarseCoverage = levels.size > 0 && levels.size < 8;
    return coarseCoverage;
  } catch {
    return false;
  } finally {
    canvas.width = canvas.height = 0;
  }
}

import { DocumentError } from "@wasmoffice/wasm";
import type { Pdf } from "./pdf.js";
import {
  defaultRenderBudgetLimits,
  resolveRenderBudgetLimits,
  type RenderBudgetLimits,
} from "./raster/index.js";

export interface NodeOcrImageProviderContext {
  readonly pageId: string;
  readonly pageIndex: number;
  readonly pageNumber: number;
  readonly width: number;
  readonly height: number;
  readonly rotation: number;
  readonly maxPixels: number;
  readonly usedPixels: number;
  readonly remainingPixels: number;
  readonly pageCount: number;
  readonly remainingPages: number;
}

export interface NodeOcrImageResult {
  readonly imageWidth?: number | undefined;
  readonly imageHeight?: number | undefined;
  readonly imageBytes?: Uint8Array | undefined;
}

export type NodeOcrImageProvider = (
  pageId: string,
  signal: AbortSignal,
  context: NodeOcrImageProviderContext,
) => Promise<NodeOcrImageResult>;

export interface BoundedPdfOcrImageProviderOptions {
  readonly scale?: number | undefined;
  readonly maxEdge?: number | undefined;
  readonly output?: "png" | "rgba" | undefined;
  readonly background?: "white" | "transparent" | undefined;
  readonly strictFonts?: boolean | undefined;
  readonly limits?: Partial<RenderBudgetLimits> | undefined;
  readonly onExceedBudget?: "downscale" | "reject" | undefined;
}

export function assertOcrMaxPixelsBudget(maxPixels: number): void {
  if (!Number.isSafeInteger(maxPixels) || maxPixels <= 0) {
    throw new DocumentError(
      "invalid-budget",
      `budgets.maxPixels must be a positive safe integer (got ${String(maxPixels)})`,
      "",
      -1,
      "input",
    );
  }
}

function assertPositiveSafeInteger(value: number, name: string): number {
  if (
    typeof value !== "number" ||
    !Number.isFinite(value) ||
    !Number.isSafeInteger(value) ||
    value <= 0
  ) {
    throw new DocumentError(
      "invalid-operation",
      `${name} must be a positive finite safe integer (got ${String(value)})`,
      "",
      -1,
      "input",
    );
  }
  return value;
}

export function resolveOcrImagePixels(
  pageWidth: number,
  pageHeight: number,
  image: NodeOcrImageResult | undefined,
): number {
  if (image?.imageWidth !== undefined) {
    assertPositiveSafeInteger(image.imageWidth, "imageWidth");
  }
  if (image?.imageHeight !== undefined) {
    assertPositiveSafeInteger(image.imageHeight, "imageHeight");
  }
  const pxW = image?.imageWidth ?? Math.ceil(pageWidth);
  const pxH = image?.imageHeight ?? Math.ceil(pageHeight);
  if (!Number.isFinite(pxW) || !Number.isFinite(pxH) || pxW <= 0 || pxH <= 0) {
    throw new DocumentError(
      "invalid-operation",
      `OCR image dimensions must be positive finite numbers (got ${pxW}x${pxH})`,
      "",
      -1,
      "input",
    );
  }
  if (
    !Number.isSafeInteger(pxW) ||
    !Number.isSafeInteger(pxH) ||
    pxW > Math.floor(Number.MAX_SAFE_INTEGER / pxH)
  ) {
    throw new DocumentError(
      "limit-exceeded",
      `OCR pixel count ${pxW}x${pxH} overflows safe integer`,
      "",
      -1,
      "input",
    );
  }
  return pxW * pxH;
}

function safePixelProduct(
  pixelWidth: number,
  pixelHeight: number,
): number | undefined {
  if (
    !Number.isSafeInteger(pixelWidth) ||
    !Number.isSafeInteger(pixelHeight) ||
    pixelWidth <= 0 ||
    pixelHeight <= 0 ||
    pixelWidth > Math.floor(Number.MAX_SAFE_INTEGER / pixelHeight)
  ) {
    return undefined;
  }
  return pixelWidth * pixelHeight;
}

function estimateRenderPixels(
  width: number,
  height: number,
  scale: number,
  maxEdge: number | undefined,
): number | undefined {
  if (maxEdge !== undefined) {
    const maxLogical = Math.max(width, height);
    const scaleFactor = Math.min(scale, maxEdge / maxLogical);
    const maxEdgeInt = Math.max(1, Math.floor(maxEdge));
    const pixelWidth = Math.max(
      1,
      Math.min(maxEdgeInt, Math.round(width * scaleFactor)),
    );
    const pixelHeight = Math.max(
      1,
      Math.min(maxEdgeInt, Math.round(height * scaleFactor)),
    );
    return safePixelProduct(pixelWidth, pixelHeight);
  }
  const pixelWidth = Math.max(1, Math.ceil(width * scale));
  const pixelHeight = Math.max(1, Math.ceil(height * scale));
  return safePixelProduct(pixelWidth, pixelHeight);
}

function fitScaleToPixelBudget(
  width: number,
  height: number,
  requestedScale: number,
  maxEdge: number | undefined,
  effectiveMaxPixels: number,
): number {
  const initialPixels = estimateRenderPixels(
    width,
    height,
    requestedScale,
    maxEdge,
  );
  if (initialPixels !== undefined && initialPixels <= effectiveMaxPixels) {
    return requestedScale;
  }

  const effectiveInitialScale =
    maxEdge !== undefined
      ? Math.min(requestedScale, maxEdge / Math.max(width, height))
      : requestedScale;
  const areaScale = Math.sqrt(effectiveMaxPixels / width) / Math.sqrt(height);
  const axisBound = Math.min(
    effectiveMaxPixels / width,
    effectiveMaxPixels / height,
  );
  const hi = Math.min(effectiveInitialScale, areaScale, axisBound);
  if (!Number.isFinite(hi) || hi <= 0) {
    throw new DocumentError(
      "limit-exceeded",
      `Page dimensions (${width}x${height}) cannot fit within remaining pixel budget (${effectiveMaxPixels})`,
      "",
      -1,
      "draw",
    );
  }

  const hiPixels = estimateRenderPixels(width, height, hi, maxEdge);
  if (hiPixels !== undefined && hiPixels <= effectiveMaxPixels) {
    return hi;
  }

  const minPixels = estimateRenderPixels(
    width,
    height,
    Number.MIN_VALUE,
    maxEdge,
  );
  if (minPixels === undefined || minPixels > effectiveMaxPixels) {
    throw new DocumentError(
      "limit-exceeded",
      `Page dimensions (${width}x${height}) cannot fit within remaining pixel budget (${effectiveMaxPixels})`,
      "",
      -1,
      "draw",
    );
  }

  let lo = Number.MIN_VALUE;
  let upper = hi;
  for (let i = 0; i < 64; i++) {
    const mid = lo + (upper - lo) / 2;
    if (mid === lo || mid === upper) break;
    const midPixels = estimateRenderPixels(width, height, mid, maxEdge);
    if (midPixels !== undefined && midPixels <= effectiveMaxPixels) {
      lo = mid;
    } else {
      upper = mid;
    }
  }
  return lo;
}

/**
 * Creates a PDF OCR `imageProvider` that respects `context.remainingPixels` before rendering.
 * Defaults to `"downscale"` mode, shrinking `scale` when the estimated bitmap exceeds budget.
 */
export function createBoundedPdfOcrImageProvider(
  pdf: Pdf,
  options?: BoundedPdfOcrImageProviderOptions,
): NodeOcrImageProvider {
  const requestedScale = options?.scale ?? 1;
  if (!Number.isFinite(requestedScale) || requestedScale <= 0) {
    throw new DocumentError(
      "invalid-operation",
      `Render scale must be a positive finite number (got ${String(requestedScale)})`,
      "",
      -1,
      "draw",
    );
  }
  const maxEdge = options?.maxEdge;
  if (maxEdge !== undefined && (!Number.isFinite(maxEdge) || maxEdge <= 0)) {
    throw new DocumentError(
      "invalid-operation",
      `Render maxEdge must be a positive finite number (got ${String(maxEdge)})`,
      "",
      -1,
      "draw",
    );
  }
  const onExceedBudget = options?.onExceedBudget ?? "downscale";
  if (onExceedBudget !== "downscale" && onExceedBudget !== "reject") {
    throw new DocumentError(
      "invalid-operation",
      `Unsupported onExceedBudget policy: ${String(onExceedBudget)}`,
      "",
      -1,
      "draw",
    );
  }
  const resolvedLimits = resolveRenderBudgetLimits(options?.limits);
  const configuredMaxPixels =
    options?.limits?.maxPixels ?? defaultRenderBudgetLimits.maxPixels;
  const output = options?.output ?? "png";
  const background = options?.background;
  const strictFonts = options?.strictFonts;

  return async (
    _pageId: string,
    signal: AbortSignal,
    context: NodeOcrImageProviderContext,
  ): Promise<NodeOcrImageResult> => {
    signal.throwIfAborted();
    if (!Number.isSafeInteger(context.remainingPixels)) {
      throw new DocumentError(
        "invalid-budget",
        `remainingPixels must be a safe integer (got ${String(context.remainingPixels)})`,
        "",
        -1,
        "draw",
      );
    }
    const effectiveMaxPixels = Math.min(
      context.remainingPixels,
      configuredMaxPixels,
    );
    if (effectiveMaxPixels < 1) {
      throw new DocumentError(
        "limit-exceeded",
        `Remaining OCR pixel budget (${context.remainingPixels}) cannot fit a 1x1 page render`,
        "",
        -1,
        "draw",
      );
    }
    if (
      !Number.isFinite(context.width) ||
      !Number.isFinite(context.height) ||
      context.width <= 0 ||
      context.height <= 0
    ) {
      throw new DocumentError(
        "invalid-operation",
        `PDF page dimensions must be positive finite numbers (got ${context.width}x${context.height})`,
        "",
        -1,
        "draw",
      );
    }

    const scale =
      onExceedBudget === "downscale"
        ? fitScaleToPixelBudget(
            context.width,
            context.height,
            requestedScale,
            maxEdge,
            effectiveMaxPixels,
          )
        : requestedScale;

    const rendered = await pdf.render({
      target: { kind: "page", page: context.pageNumber },
      scale,
      ...(maxEdge !== undefined ? { maxEdge } : {}),
      output,
      ...(background !== undefined ? { background } : {}),
      ...(strictFonts !== undefined ? { strictFonts } : {}),
      limits: { ...resolvedLimits, maxPixels: effectiveMaxPixels },
      signal,
    });
    return {
      imageWidth: rendered.width,
      imageHeight: rendered.height,
      imageBytes: rendered.bytes,
    };
  };
}

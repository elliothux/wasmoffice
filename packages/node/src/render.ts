import { DocumentError } from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import type { PptxQuery } from "@wasmoffice/pptx/core";
import type { PdfQuery } from "@wasmoffice/pdf/core";
import { abortedError, checkAborted, type NodeCallOptions } from "./io.js";
import type { NodeSessionHandle } from "./pool.js";
import { closedSessionError } from "./pool-worker.js";
import {
  resolveRenderBudgetLimits,
  type RenderBudgetLimits,
} from "./raster/index.js";
import type {
  RenderRasterReply,
  RenderRasterRequest,
  WorkerRenderTarget,
} from "./worker-raster.js";

export interface RenderRect {
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
}

export type RenderTarget =
  | {
      readonly kind: "page";
      readonly page: number;
      readonly rect?: RenderRect | undefined;
    }
  | {
      readonly kind: "slide";
      readonly slide: number;
      readonly rect?: RenderRect | undefined;
    }
  | {
      readonly kind: "sheet";
      readonly sheetId: string;
      readonly range?: string | undefined;
    }
  | {
      readonly kind: "sheetPage";
      readonly sheetId: string;
      readonly page: number;
      readonly range?: string | undefined;
    };

export interface RenderTransform {
  readonly a: number;
  readonly b: number;
  readonly c: number;
  readonly d: number;
  readonly e: number;
  readonly f: number;
}

export interface RenderFontSubstitution {
  readonly requested: string;
  readonly resolved: string | null;
  readonly reason: string;
}

export interface RenderDegradation {
  readonly code: string;
  readonly part?: string | undefined;
  readonly object?: string | undefined;
  readonly message: string;
}

export interface RenderedImage {
  readonly format: OfficeFormat;
  readonly target: RenderTarget;
  readonly revision: number;
  readonly width: number;
  readonly height: number;
  readonly output: "png" | "rgba";
  readonly background: "white" | "transparent";
  readonly stride: number;
  readonly transform: RenderTransform;
  readonly fontSubstitutions: readonly RenderFontSubstitution[];
  readonly degradations: readonly RenderDegradation[];
  readonly bytes: Uint8Array;
}

export interface RenderOptions extends NodeCallOptions {
  readonly target: RenderTarget;
  readonly output?: "png" | "rgba" | undefined;
  readonly background?: "white" | "transparent" | undefined;
  readonly scale?: number | undefined;
  readonly maxEdge?: number | undefined;
  readonly strictFonts?: boolean | undefined;
  readonly allowHidden?: boolean | undefined;
  readonly limits?: Partial<RenderBudgetLimits> | undefined;
}

export interface RenderThumbnailOptions extends NodeCallOptions {
  readonly maxEdge?: number | undefined;
  readonly output?: "png" | "rgba" | undefined;
  readonly background?: "white" | "transparent" | undefined;
  readonly strictFonts?: boolean | undefined;
  readonly allowHidden?: boolean | undefined;
  readonly sheetId?: string | undefined;
  readonly range?: string | undefined;
  readonly page?: number | undefined;
  readonly slide?: number | undefined;
  readonly limits?: Partial<RenderBudgetLimits> | undefined;
}

export interface RenderPagesOptions extends NodeCallOptions {
  readonly from?: number | undefined;
  readonly to?: number | undefined;
  readonly output?: "png" | "rgba" | undefined;
  readonly background?: "white" | "transparent" | undefined;
  readonly scale?: number | undefined;
  readonly maxEdge?: number | undefined;
  readonly strictFonts?: boolean | undefined;
  readonly allowHidden?: boolean | undefined;
  readonly sheetId?: string | undefined;
  readonly range?: string | undefined;
  readonly limits?: Partial<RenderBudgetLimits> | undefined;
}

function invalidRenderOp(message: string): DocumentError {
  return new DocumentError("invalid-operation", message, "", -1, "draw");
}

function validateOutputAndBackground(
  output: "png" | "rgba" | undefined,
  background: "white" | "transparent" | undefined,
): {
  readonly output: "png" | "rgba";
  readonly background: "white" | "transparent";
} {
  const resolvedOutput = output ?? "png";
  if (resolvedOutput !== "png" && resolvedOutput !== "rgba") {
    throw invalidRenderOp(`Unsupported render output: ${String(output)}`);
  }
  const resolvedBackground = background ?? "white";
  if (resolvedBackground !== "white" && resolvedBackground !== "transparent") {
    throw invalidRenderOp(
      `Unsupported render background: ${String(background)}`,
    );
  }
  return { output: resolvedOutput, background: resolvedBackground };
}

function validateScaleAndMaxEdge(
  scale: number | undefined,
  maxEdge: number | undefined,
): void {
  if (scale !== undefined && (!Number.isFinite(scale) || scale <= 0)) {
    throw invalidRenderOp(
      `Render scale must be a positive finite number (got ${scale})`,
    );
  }
  if (maxEdge !== undefined && (!Number.isFinite(maxEdge) || maxEdge <= 0)) {
    throw invalidRenderOp(
      `Render maxEdge must be a positive finite number (got ${maxEdge})`,
    );
  }
}

function validateRect(rect: RenderRect | undefined): void {
  if (rect === undefined) return;
  if (
    !Number.isFinite(rect.x) ||
    !Number.isFinite(rect.y) ||
    !Number.isFinite(rect.width) ||
    !Number.isFinite(rect.height) ||
    rect.width <= 0 ||
    rect.height <= 0
  ) {
    throw invalidRenderOp(
      "Render rect requires finite coordinates and positive width and height",
    );
  }
}

function validatePositiveIndex(value: number, label: string): void {
  if (!Number.isSafeInteger(value) || value < 1) {
    throw invalidRenderOp(`${label} must be a 1-based positive integer`);
  }
}

function validateTargetForFormat(
  format: OfficeFormat,
  target: RenderTarget,
): WorkerRenderTarget {
  switch (format) {
    case "docx":
    case "pdf": {
      if (target.kind !== "page") {
        throw invalidRenderOp(
          `Format "${format}" requires a "page" render target, got "${target.kind}"`,
        );
      }
      validatePositiveIndex(target.page, "target.page");
      validateRect(target.rect);
      return {
        kind: "page",
        page: target.page,
        ...(target.rect !== undefined ? { rect: target.rect } : {}),
      };
    }
    case "pptx": {
      if (target.kind !== "slide") {
        throw invalidRenderOp(
          `Format "pptx" requires a "slide" render target, got "${target.kind}"`,
        );
      }
      validatePositiveIndex(target.slide, "target.slide");
      validateRect(target.rect);
      return {
        kind: "slide",
        slide: target.slide,
        ...(target.rect !== undefined ? { rect: target.rect } : {}),
      };
    }
    case "xlsx": {
      if (target.kind === "sheet") {
        if (typeof target.sheetId !== "string" || target.sheetId.length === 0) {
          throw invalidRenderOp(
            'XLSX "sheet" target requires a non-empty sheetId',
          );
        }
        return {
          kind: "sheet",
          sheetId: target.sheetId,
          ...(target.range !== undefined ? { range: target.range } : {}),
        };
      }
      if (target.kind === "sheetPage") {
        if (typeof target.sheetId !== "string" || target.sheetId.length === 0) {
          throw invalidRenderOp(
            'XLSX "sheetPage" target requires a non-empty sheetId',
          );
        }
        validatePositiveIndex(target.page, "target.page");
        return {
          kind: "sheetPage",
          sheetId: target.sheetId,
          page: target.page,
          ...(target.range !== undefined ? { range: target.range } : {}),
        };
      }
      throw invalidRenderOp(
        `Format "xlsx" requires a "sheet" or "sheetPage" render target, got "${target.kind}"`,
      );
    }
  }
}

function normalizeRectFromMeta(raw: unknown): RenderRect | undefined {
  if (typeof raw !== "object" || raw === null) return undefined;
  const r = raw as Record<string, unknown>;
  if (
    typeof r.x === "number" &&
    typeof r.y === "number" &&
    typeof r.width === "number" &&
    typeof r.height === "number"
  ) {
    return { x: r.x, y: r.y, width: r.width, height: r.height };
  }
  return undefined;
}

function normalizeReturnedTarget(
  format: OfficeFormat,
  metaTarget: Record<string, unknown>,
  fallback?: RenderTarget,
): RenderTarget {
  const kind = metaTarget.kind;
  if ((format === "docx" || format === "pdf") && kind === "page") {
    const page =
      typeof metaTarget.page === "number"
        ? metaTarget.page
        : fallback?.kind === "page"
          ? fallback.page
          : 1;
    const rect =
      normalizeRectFromMeta(metaTarget.rect) ??
      (fallback?.kind === "page" ? fallback.rect : undefined);
    return { kind: "page", page, ...(rect !== undefined ? { rect } : {}) };
  }
  if (format === "pptx" && kind === "slide") {
    const slide =
      typeof metaTarget.slide === "number"
        ? metaTarget.slide
        : fallback?.kind === "slide"
          ? fallback.slide
          : 1;
    const rect =
      normalizeRectFromMeta(metaTarget.rect) ??
      (fallback?.kind === "slide" ? fallback.rect : undefined);
    return { kind: "slide", slide, ...(rect !== undefined ? { rect } : {}) };
  }
  if (format === "xlsx" && kind === "sheetPage") {
    const sheetId =
      typeof metaTarget.sheetId === "string"
        ? metaTarget.sheetId
        : fallback?.kind === "sheetPage"
          ? fallback.sheetId
          : "";
    const page =
      typeof metaTarget.page === "number"
        ? metaTarget.page
        : fallback?.kind === "sheetPage"
          ? fallback.page
          : 1;
    const range =
      typeof metaTarget.range === "string"
        ? metaTarget.range
        : fallback?.kind === "sheetPage"
          ? fallback.range
          : undefined;
    return {
      kind: "sheetPage",
      sheetId,
      page,
      ...(range !== undefined ? { range } : {}),
    };
  }
  if (format === "xlsx") {
    const sheetId =
      typeof metaTarget.sheetId === "string"
        ? metaTarget.sheetId
        : fallback?.kind === "sheet"
          ? fallback.sheetId
          : "";
    const range =
      typeof metaTarget.range === "string"
        ? metaTarget.range
        : fallback?.kind === "sheet"
          ? fallback.range
          : undefined;
    return {
      kind: "sheet",
      sheetId,
      ...(range !== undefined ? { range } : {}),
    };
  }
  return (
    fallback ?? {
      kind: "page",
      page: 1,
    }
  );
}

function toRenderedImage(
  format: OfficeFormat,
  reply: RenderRasterReply,
  fallbackTarget?: RenderTarget,
): RenderedImage {
  return {
    format,
    target: normalizeReturnedTarget(format, reply.target, fallbackTarget),
    revision: reply.revision,
    width: reply.width,
    height: reply.height,
    output: reply.output,
    background: reply.background,
    stride: reply.stride,
    transform: reply.transform,
    fontSubstitutions: reply.fontSubstitutions,
    degradations: reply.degradations,
    bytes: new Uint8Array(reply.bytes),
  };
}

/** Render a specific page, slide, worksheet range, or printed worksheet page without DOM/browser. */
export async function renderTarget(
  handle: NodeSessionHandle,
  options: RenderOptions,
): Promise<RenderedImage> {
  checkAborted(options.signal);
  if (handle.isClosed) throw closedSessionError();
  const { output, background } = validateOutputAndBackground(
    options.output,
    options.background,
  );
  validateScaleAndMaxEdge(options.scale, options.maxEdge);
  const limits = resolveRenderBudgetLimits(options.limits);
  const workerTarget = validateTargetForFormat(handle.format, options.target);
  const request: RenderRasterRequest = {
    target: workerTarget,
    output,
    background,
    ...(options.scale !== undefined ? { scale: options.scale } : {}),
    ...(options.maxEdge !== undefined ? { maxEdge: options.maxEdge } : {}),
    strictFonts: options.strictFonts ?? false,
    allowHidden: options.allowHidden ?? false,
    limits,
  };
  const reply = await handle.renderRaster(
    request,
    options.signal !== undefined ? { signal: options.signal } : undefined,
  );
  return toRenderedImage(handle.format, reply, options.target);
}

/** Render a proportional bounded thumbnail (default `maxEdge: 320`) of the primary target. */
export async function renderThumbnail(
  handle: NodeSessionHandle,
  options?: RenderThumbnailOptions,
): Promise<RenderedImage> {
  checkAborted(options?.signal);
  if (handle.isClosed) throw closedSessionError();
  const { output, background } = validateOutputAndBackground(
    options?.output,
    options?.background,
  );
  const maxEdge = options?.maxEdge ?? 320;
  validateScaleAndMaxEdge(undefined, maxEdge);
  const limits = resolveRenderBudgetLimits(options?.limits);

  let workerTarget: WorkerRenderTarget;
  if (handle.format === "docx" || handle.format === "pdf") {
    const page = options?.page ?? 1;
    validatePositiveIndex(page, "page");
    workerTarget = { kind: "page", page };
  } else if (handle.format === "pptx") {
    if (options?.slide !== undefined) {
      validatePositiveIndex(options.slide, "slide");
    }
    workerTarget = {
      kind: "slide",
      ...(options?.slide !== undefined ? { slide: options.slide } : {}),
    };
  } else {
    workerTarget = {
      kind: "sheet",
      ...(options?.sheetId !== undefined ? { sheetId: options.sheetId } : {}),
      ...(options?.range !== undefined ? { range: options.range } : {}),
      maxRows: 40,
      maxCols: 16,
    };
  }

  const request: RenderRasterRequest = {
    target: workerTarget,
    output,
    background,
    maxEdge,
    strictFonts: options?.strictFonts ?? false,
    allowHidden: options?.allowHidden ?? false,
    limits,
  };
  const reply = await handle.renderRaster(
    request,
    options?.signal !== undefined ? { signal: options.signal } : undefined,
  );
  return toRenderedImage(handle.format, reply);
}

/**
 * Pull-driven `AsyncIterable<RenderedImage>` across a 1-based inclusive range.
 * Zero prefetch: each page/slide is rendered only when `next()` is called.
 * Pins `handle.revision` and `handle.fontGeneration` at stream creation.
 */
export function renderPages(
  handle: NodeSessionHandle,
  options?: RenderPagesOptions,
): AsyncIterable<RenderedImage> {
  const pinnedRevision = handle.revision;
  const pinnedFontGeneration = handle.fontGeneration;
  const callerSignal = options?.signal;
  const streamController = new AbortController();

  const onCallerAbort = () => {
    streamController.abort(callerSignal?.reason);
  };
  if (callerSignal) {
    if (callerSignal.aborted) {
      streamController.abort(callerSignal.reason);
    } else {
      callerSignal.addEventListener("abort", onCallerAbort, { once: true });
    }
  }

  let finished = false;
  let initialized = false;
  let targetsQueue: WorkerRenderTarget[] = [];
  let cursor = 0;
  let currentPage = 1;
  let effectiveTo: number | undefined;
  let validatedLimits: ReturnType<typeof resolveRenderBudgetLimits> | undefined;
  let output: "png" | "rgba" = "png";
  let background: "white" | "transparent" = "white";

  const cleanup = () => {
    finished = true;
    callerSignal?.removeEventListener("abort", onCallerAbort);
  };

  const assertStillValid = () => {
    if (handle.isClosed) {
      cleanup();
      throw closedSessionError();
    }
    if (callerSignal?.aborted || streamController.signal.aborted) {
      cleanup();
      throw abortedError();
    }
    if (
      handle.revision !== pinnedRevision ||
      handle.fontGeneration !== pinnedFontGeneration
    ) {
      cleanup();
      throw new DocumentError(
        "stale-session",
        "Document revision or font generation changed during renderPages stream",
        "",
        -1,
        "draw",
      );
    }
  };

  const initialize = async () => {
    const ob = validateOutputAndBackground(
      options?.output,
      options?.background,
    );
    output = ob.output;
    background = ob.background;
    validateScaleAndMaxEdge(options?.scale, options?.maxEdge);
    validatedLimits = resolveRenderBudgetLimits(options?.limits);
    const maxPages = validatedLimits.maxStreamPages;

    const from = options?.from ?? 1;
    validatePositiveIndex(from, "from");
    const to = options?.to;
    if (to !== undefined) {
      validatePositiveIndex(to, "to");
      if (to < from) {
        throw invalidRenderOp(
          `renderPages "to" (${to}) must be >= "from" (${from})`,
        );
      }
      if (to - from + 1 > maxPages) {
        throw new DocumentError(
          "limit-exceeded",
          `Requested page count (${to - from + 1}) exceeds maxStreamPages (${maxPages})`,
          "",
          -1,
          "draw",
        );
      }
    }

    if (handle.format === "xlsx") {
      if (
        typeof options?.sheetId !== "string" ||
        options.sheetId.length === 0
      ) {
        throw invalidRenderOp(
          "renderPages for xlsx requires a non-empty sheetId and explicit print pagination setup",
        );
      }
      currentPage = from;
      effectiveTo = to;
    } else if (handle.format === "pdf") {
      const q = await handle.executeRaw<PdfQuery>(
        { operation: "queryPdf" },
        { signal: streamController.signal },
      );
      assertStillValid();
      const total = q.pages.length;
      if (total === 0 || from > total) {
        throw new DocumentError(
          "invalid-page",
          `PDF start page ${from} is out of range 1..${total}`,
          "",
          -1,
          "draw",
        );
      }
      const resolvedTo = to ?? total;
      if (resolvedTo > total) {
        throw new DocumentError(
          "invalid-page",
          `PDF end page ${resolvedTo} exceeds pageCount ${total}`,
          "",
          -1,
          "draw",
        );
      }
      if (resolvedTo - from + 1 > maxPages) {
        throw new DocumentError(
          "limit-exceeded",
          `Requested page count (${resolvedTo - from + 1}) exceeds maxStreamPages (${maxPages})`,
          "",
          -1,
          "draw",
        );
      }
      currentPage = from;
      effectiveTo = resolvedTo;
    } else if (handle.format === "pptx") {
      const q = await handle.executeRaw<PptxQuery>(
        { operation: "queryPptx" },
        { signal: streamController.signal },
      );
      assertStillValid();
      const total = q.slides.length;
      const allowHidden = options?.allowHidden ?? false;
      if (to === undefined && options?.from === undefined) {
        targetsQueue = [];
        for (let i = 0; i < total; i++) {
          const slide = q.slides[i]!;
          if (allowHidden || !slide.hidden) {
            targetsQueue.push({ kind: "slide", slide: i + 1 });
          }
        }
        if (targetsQueue.length === 0) {
          throw new DocumentError(
            "no-visible-target",
            "Presentation has no visible slides",
            "",
            -1,
            "draw",
          );
        }
        if (targetsQueue.length > maxPages) {
          throw new DocumentError(
            "limit-exceeded",
            `Requested slide count (${targetsQueue.length}) exceeds maxStreamPages (${maxPages})`,
            "",
            -1,
            "draw",
          );
        }
      } else {
        if (from > total) {
          throw new DocumentError(
            "invalid-slide",
            `Slide start ${from} is out of range 1..${total}`,
            "",
            -1,
            "draw",
          );
        }
        const resolvedTo = to ?? total;
        if (resolvedTo > total) {
          throw new DocumentError(
            "invalid-slide",
            `Slide end ${resolvedTo} exceeds slideCount ${total}`,
            "",
            -1,
            "draw",
          );
        }
        if (resolvedTo - from + 1 > maxPages) {
          throw new DocumentError(
            "limit-exceeded",
            `Requested slide count (${resolvedTo - from + 1}) exceeds maxStreamPages (${maxPages})`,
            "",
            -1,
            "draw",
          );
        }
        targetsQueue = [];
        for (let s = from; s <= resolvedTo; s++) {
          targetsQueue.push({ kind: "slide", slide: s });
        }
      }
    } else {
      // docx: pageCount comes back with page `from` (zero extra layout calls).
      currentPage = from;
      effectiveTo = to;
    }

    initialized = true;
  };

  return {
    [Symbol.asyncIterator](): AsyncIterator<RenderedImage> {
      return {
        async next(): Promise<IteratorResult<RenderedImage>> {
          if (finished) return { value: undefined, done: true };
          assertStillValid();

          if (!initialized) {
            await initialize();
            assertStillValid();
          }

          let workerTarget: WorkerRenderTarget;
          if (handle.format === "pptx") {
            if (cursor >= targetsQueue.length) {
              cleanup();
              return { value: undefined, done: true };
            }
            workerTarget = targetsQueue[cursor]!;
          } else if (handle.format === "xlsx") {
            if (effectiveTo !== undefined && currentPage > effectiveTo) {
              cleanup();
              return { value: undefined, done: true };
            }
            workerTarget = {
              kind: "sheetPage",
              sheetId: options!.sheetId!,
              page: currentPage,
              ...(options?.range !== undefined ? { range: options.range } : {}),
            };
          } else {
            if (effectiveTo !== undefined && currentPage > effectiveTo) {
              cleanup();
              return { value: undefined, done: true };
            }
            workerTarget = { kind: "page", page: currentPage };
          }

          const request: RenderRasterRequest = {
            target: workerTarget,
            output,
            background,
            ...(options?.scale !== undefined ? { scale: options.scale } : {}),
            ...(options?.maxEdge !== undefined
              ? { maxEdge: options.maxEdge }
              : {}),
            strictFonts: options?.strictFonts ?? false,
            allowHidden: options?.allowHidden ?? false,
            ...(validatedLimits !== undefined
              ? { limits: validatedLimits }
              : {}),
          };

          const reply = await handle.renderRaster(request, {
            signal: streamController.signal,
          });
          assertStillValid();

          if (
            (handle.format === "docx" || handle.format === "xlsx") &&
            effectiveTo === undefined &&
            reply.totalCount !== undefined
          ) {
            const from = options?.from ?? 1;
            const maxPages = validatedLimits!.maxStreamPages;
            if (reply.totalCount - from + 1 > maxPages) {
              cleanup();
              throw new DocumentError(
                "limit-exceeded",
                `Total page count (${reply.totalCount - from + 1}) exceeds maxStreamPages (${maxPages})`,
                "",
                -1,
                "draw",
              );
            }
            effectiveTo = reply.totalCount;
          }

          if (handle.format === "pptx") {
            cursor += 1;
            if (cursor >= targetsQueue.length) {
              cleanup();
            }
          } else {
            currentPage += 1;
            if (effectiveTo !== undefined && currentPage > effectiveTo) {
              cleanup();
            }
          }

          return {
            value: toRenderedImage(handle.format, reply),
            done: false,
          };
        },

        async return(): Promise<IteratorResult<RenderedImage>> {
          streamController.abort(abortedError());
          cleanup();
          return { value: undefined, done: true };
        },
      };
    },
  };
}

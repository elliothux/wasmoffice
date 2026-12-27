import { DocumentError } from "@wasmoffice/wasm";
import type { FoundationSession } from "@wasmoffice/docx/core";
import type { XlsxSession } from "@wasmoffice/xlsx/core";
import type { PptxSession } from "@wasmoffice/pptx/core";
import type { PdfLayout, PdfQuery, PdfSession } from "@wasmoffice/pdf/core";
import type {
  DecodedRasterImage,
  WorkingSetLease,
  WorkingSetTracker,
} from "./raster/index.js";
import type {
  WorkerBudgetLease,
  WorkerRasterHost,
  WorkerRasterSessionEntry,
} from "./worker-raster.js";

const MAX_REQUEST_INT32 = 0x7fffffff;

export interface RenderImageMeta {
  readonly key: string;
  readonly width?: number | undefined;
  readonly height?: number | undefined;
  readonly rawBytes?: number | undefined;
}

function positiveSafeInt(value: unknown): number | undefined {
  return typeof value === "number" && Number.isSafeInteger(value) && value > 0
    ? value
    : undefined;
}

function nonNegativeSafeInt(value: unknown): number | undefined {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0
    ? value
    : undefined;
}

export function extractImageEntries(
  raw: unknown,
  rawDimensions?: unknown,
): readonly RenderImageMeta[] {
  if (!Array.isArray(raw)) return [];
  const dimsByKey = new Map<
    string,
    {
      readonly width?: number | undefined;
      readonly height?: number | undefined;
      readonly rawBytes?: number | undefined;
    }
  >();
  if (Array.isArray(rawDimensions)) {
    for (const dim of rawDimensions) {
      if (typeof dim === "object" && dim !== null && "key" in dim) {
        const obj = dim as {
          key?: unknown;
          width?: unknown;
          height?: unknown;
          rawBytes?: unknown;
        };
        if (typeof obj.key === "string" && obj.key.length > 0) {
          const width = positiveSafeInt(obj.width);
          const height = positiveSafeInt(obj.height);
          const rawBytes = nonNegativeSafeInt(obj.rawBytes);
          if (
            (width !== undefined && height !== undefined) ||
            rawBytes !== undefined
          ) {
            dimsByKey.set(obj.key, {
              ...(width !== undefined && height !== undefined
                ? { width, height }
                : {}),
              ...(rawBytes !== undefined ? { rawBytes } : {}),
            });
          }
        }
      }
    }
  }
  const entries: RenderImageMeta[] = [];
  for (const item of raw) {
    if (typeof item === "string" && item.length > 0) {
      const dims = dimsByKey.get(item);
      entries.push({
        key: item,
        ...(dims?.width !== undefined ? { width: dims.width } : {}),
        ...(dims?.height !== undefined ? { height: dims.height } : {}),
        rawBytes: dims?.rawBytes ?? 0,
      });
    } else if (typeof item === "object" && item !== null && "key" in item) {
      const obj = item as {
        key?: unknown;
        width?: unknown;
        height?: unknown;
        rawBytes?: unknown;
      };
      if (typeof obj.key === "string" && obj.key.length > 0) {
        const fallback = dimsByKey.get(obj.key);
        const width = positiveSafeInt(obj.width) ?? fallback?.width;
        const height = positiveSafeInt(obj.height) ?? fallback?.height;
        const rawBytes =
          nonNegativeSafeInt(obj.rawBytes) ?? fallback?.rawBytes ?? 0;
        entries.push({
          key: obj.key,
          ...(width !== undefined ? { width } : {}),
          ...(height !== undefined ? { height } : {}),
          rawBytes,
        });
      }
    }
  }
  return entries;
}

function estimateRgbaBytes(key: string, width: number, height: number): number {
  if (
    width > Math.floor(Number.MAX_SAFE_INTEGER / height) ||
    width * height > Math.floor(Number.MAX_SAFE_INTEGER / 4)
  ) {
    throw new DocumentError(
      "limit-exceeded",
      `Image "${key}" dimensions (${width}x${height}) overflow RGBA working-set budget`,
      key,
      -1,
      "image",
    );
  }
  return width * height * 4;
}

function checkCancelled(
  signal: AbortSignal,
  cancelFlag: Int32Array | undefined,
): void {
  if (signal.aborted || (cancelFlag && Atomics.load(cancelFlag, 0) !== 0)) {
    throw new DocumentError("aborted", "Operation was aborted", "", -1, "draw");
  }
}

export async function decodeTargetImages(
  entry: WorkerRasterSessionEntry,
  imageEntries: readonly RenderImageMeta[],
  metaTarget: Record<string, unknown>,
  revision: number,
  profile: Record<string, string>,
  signal: AbortSignal,
  host: WorkerRasterHost,
  tracker: WorkingSetTracker,
  lease: WorkerBudgetLease,
  surfaceBytes: number,
  imageLeases: WorkingSetLease[],
  cancelFlag: Int32Array | undefined,
  pdfLayoutId?: number,
): Promise<Map<string, DecodedRasterImage>> {
  const decoded = new Map<string, DecodedRasterImage>();
  if (imageEntries.length === 0) return decoded;

  const computeImageMaxBytes = (): number => {
    const trackerHeadroom = Math.max(0, tracker.remainingBytes - surfaceBytes);
    const poolHeadroom = Math.max(
      0,
      lease.bytes - tracker.liveBytes + lease.availableBytes - surfaceBytes,
    );
    return Math.min(MAX_REQUEST_INT32, trackerHeadroom, poolHeadroom);
  };

  const expandPoolForLiveBytes = async (): Promise<void> => {
    const needed =
      tracker.liveBytes > Number.MAX_SAFE_INTEGER - surfaceBytes
        ? Number.MAX_SAFE_INTEGER
        : tracker.liveBytes + surfaceBytes;
    await lease.expandTo(needed);
  };

  const recordImage = async (
    key: string,
    width: number,
    height: number,
    rgba: Uint8Array,
  ): Promise<void> => {
    const imgLease = tracker.reserve(rgba.byteLength, `image:${key}`);
    try {
      await expandPoolForLiveBytes();
    } catch (error) {
      imgLease.release();
      throw error;
    }
    imageLeases.push(imgLease);
    decoded.set(key, { width, height, rgba });
  };

  const decodeOfficeImage = async (
    meta: RenderImageMeta,
    decode: (maxBytes: number) => Promise<{
      readonly width: number;
      readonly height: number;
      readonly bytes: Uint8Array;
    }>,
  ): Promise<void> => {
    checkCancelled(signal, cancelFlag);
    const hasDims = meta.width !== undefined && meta.height !== undefined;
    const estimatedBytes = hasDims
      ? estimateRgbaBytes(meta.key, meta.width!, meta.height!)
      : undefined;
    let preLease: WorkingSetLease | undefined;
    let scratchLease: WorkingSetLease | undefined;
    let maxBytes: number;
    if (estimatedBytes !== undefined) {
      const scratchBytes = meta.rawBytes ?? 0;
      if (estimatedBytes > Number.MAX_SAFE_INTEGER - scratchBytes) {
        throw new DocumentError(
          "limit-exceeded",
          `Image "${meta.key}" peak working set (${estimatedBytes} + ${scratchBytes} bytes) overflows budget`,
          meta.key,
          -1,
          "image",
        );
      }
      const peakBytes = estimatedBytes + scratchBytes;
      if (peakBytes > Math.max(0, tracker.remainingBytes - surfaceBytes)) {
        throw new DocumentError(
          "limit-exceeded",
          `Working set for image:${meta.key} (${tracker.liveBytes} + ${peakBytes} + ${surfaceBytes} bytes) exceeds maxWorkingSetBytes ${tracker.limitBytes}`,
          meta.key,
          -1,
          "image",
        );
      }
      preLease = tracker.reserve(estimatedBytes, `image:${meta.key}`);
      if (scratchBytes > 0) {
        try {
          scratchLease = tracker.reserve(
            scratchBytes,
            `image-scratch:${meta.key}`,
          );
        } catch (error) {
          preLease.release();
          throw error;
        }
      }
      try {
        await expandPoolForLiveBytes();
      } catch (error) {
        scratchLease?.release();
        preLease.release();
        throw error;
      }
      maxBytes = Math.min(MAX_REQUEST_INT32, peakBytes);
    } else {
      maxBytes = computeImageMaxBytes();
    }
    let px: {
      readonly width: number;
      readonly height: number;
      readonly bytes: Uint8Array;
    };
    try {
      px = await decode(maxBytes);
    } catch (error) {
      preLease?.release();
      throw error;
    } finally {
      scratchLease?.release();
    }
    if (preLease && px.bytes.byteLength === estimatedBytes) {
      imageLeases.push(preLease);
      decoded.set(meta.key, {
        width: px.width,
        height: px.height,
        rgba: px.bytes,
      });
    } else {
      preLease?.release();
      await recordImage(meta.key, px.width, px.height, px.bytes);
    }
  };

  if (entry.format === "docx") {
    const s = entry.session as FoundationSession;
    for (const meta of imageEntries) {
      await decodeOfficeImage(meta, (maxBytes) =>
        host.runWithRanges(entry, signal, () =>
          s.execute({
            operation: "decodeDocxImageRgba",
            key: meta.key,
            maxBytes,
          }),
        ),
      );
    }
    return decoded;
  }
  if (entry.format === "xlsx") {
    const s = entry.session as XlsxSession;
    for (const meta of imageEntries) {
      await decodeOfficeImage(meta, (maxBytes) =>
        host.runWithRanges(entry, signal, () =>
          s.execute({
            operation: "decodeXlsxImageRgba",
            key: meta.key,
            maxBytes,
          }),
        ),
      );
    }
    return decoded;
  }
  if (entry.format === "pptx") {
    const s = entry.session as PptxSession;
    for (const meta of imageEntries) {
      await decodeOfficeImage(meta, (maxBytes) =>
        host.runWithRanges(entry, signal, () =>
          s.execute({
            operation: "decodePptxImageRgba",
            key: meta.key,
            maxBytes,
          }),
        ),
      );
    }
    return decoded;
  }

  const s = entry.session as PdfSession;
  let activeLayoutId = pdfLayoutId;
  let tempLayoutId: number | undefined;
  if (activeLayoutId === undefined) {
    let pageId = typeof metaTarget.pageId === "string" ? metaTarget.pageId : "";
    if (!pageId) {
      const q = await host.runWithRanges(
        entry,
        signal,
        () => s.execute({ operation: "queryPdf" }) as PdfQuery,
      );
      const pageIdx =
        typeof metaTarget.page === "number" ? metaTarget.page - 1 : 0;
      pageId = q.pages[pageIdx]?.id ?? q.pages[0]?.id ?? "";
    }
    const layout = await host.runWithRanges(
      entry,
      signal,
      () =>
        s.execute({
          operation: "renderPdfPage",
          revision,
          page: pageId,
          profile,
          activate: false,
          reuse: true,
        }) as PdfLayout,
    );
    activeLayoutId = layout.id;
    if (!layout.reused) tempLayoutId = layout.id;
  }
  try {
    const layoutId = activeLayoutId;
    for (const meta of imageEntries) {
      await decodeOfficeImage(meta, async (maxBytes) => {
        const img = await host.runWithRanges(entry, signal, () =>
          s.execute({
            operation: "imagePdf",
            layoutId,
            key: meta.key,
            maxBytes,
            requireRgba: true,
          }),
        );
        if (img.kind !== "rgba") {
          throw new DocumentError(
            "unsupported-image",
            `PDF image "${meta.key}" uses ${img.kind} encoding without core RGBA decoding`,
            meta.key,
            -1,
            "image",
          );
        }
        return {
          width: img.width,
          height: img.height,
          bytes: img.bytes,
        };
      });
    }
  } finally {
    if (tempLayoutId !== undefined) {
      try {
        s.execute({ operation: "releasePdfView", layoutId: tempLayoutId });
      } catch {
        // Ignore secondary cleanup error.
      }
    }
  }
  return decoded;
}

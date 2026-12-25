import {
  ViewportResourceBudget,
  type ResourceReloadDiagnostic,
  type ViewportResourceLoader,
} from "@wasmoffice/web-core/viewport-resource-budget";
import type { PptxInputLimits } from "../core/pptx.js";
import { memoryMediaBytes, storedMediaBytes } from "../core/pptx-media.js";

const defaultMediaBudgetBytes = 64 * 1024 * 1024;

export interface PresentationMediaBudgetOptions {
  readonly maxBytes?: number | undefined;
}

/**
 * Coordinates PPTX decoded media retention, `pptxPinnedImages` pinning,
 * active-slide prefetch cancellation, and retryable reload diagnostics.
 */
export class PresentationMediaBudget {
  readonly budget: ViewportResourceBudget<ImageBitmap>;
  private corePinned = new Set<string>();
  private extraPinned = new Set<string>();
  private pinGeneration = 0;

  constructor(options: PresentationMediaBudgetOptions = {}) {
    this.budget = new ViewportResourceBudget<ImageBitmap>({
      maxBytes: options.maxBytes ?? defaultMediaBudgetBytes,
      dispose: (bitmap) => bitmap.close(),
    });
  }

  private applyPins(): void {
    const merged = new Set<string>(this.corePinned);
    for (const key of this.extraPinned) merged.add(key);
    this.budget.setPinnedKeys(merged);
  }

  setExtraPinnedKeys(keys: Iterable<string>): void {
    this.extraPinned = new Set(keys);
    this.applyPins();
  }

  /** Fetch and apply pinned master/layout/active/unsaved image keys without failing read-only views. */
  async syncPinnedKeys(
    fetchPinned: () => Promise<readonly string[]>,
    extraKeys?: Iterable<string> | undefined,
  ): Promise<readonly string[]> {
    if (extraKeys !== undefined) {
      this.extraPinned = new Set(extraKeys);
    }
    const generation = ++this.pinGeneration;
    try {
      const keys = await fetchPinned();
      if (generation !== this.pinGeneration || this.budget.isDisposed) {
        return [...this.corePinned];
      }
      this.corePinned = new Set(keys);
      this.applyPins();
      return keys;
    } catch {
      if (generation === this.pinGeneration && !this.budget.isDisposed) {
        this.applyPins();
      }
      return [...this.corePinned];
    }
  }

  /** Update retained slide window and abort in-flight prefetches for out-of-window slides. */
  setSlideWindow(
    activeSlideIndex: number,
    neighborSlideIndices: Iterable<number> = [],
  ): number {
    const previousInflight = this.budget.stats().inflight;
    this.budget.setActiveWindow(activeSlideIndex, neighborSlideIndices);
    return Math.max(0, previousInflight - this.budget.stats().inflight);
  }

  /**
   * Prefetch and cache a slide preview bitmap under the byte budget.
   * Aborts automatically when the slide leaves the active window or `signal` aborts.
   */
  async prefetchPreview(
    key: string,
    slideIndex: number,
    requestSignal: AbortSignal,
    load: (signal: AbortSignal) => Promise<ImageBitmap>,
  ): Promise<ImageBitmap> {
    const loader: ViewportResourceLoader<ImageBitmap> = async (
      budgetSignal,
    ) => {
      const combined = AbortSignal.any([requestSignal, budgetSignal]);
      try {
        const bitmap = await load(combined);
        const bytes = Math.max(0, bitmap.width * bitmap.height * 4);
        return { resource: bitmap, bytes };
      } catch (error: unknown) {
        if (requestSignal.aborted) {
          throw new DOMException("Slide preview cancelled", "AbortError");
        }
        throw error;
      }
    };
    const cached = await this.budget.acquire(key, slideIndex, loader);
    requestSignal.throwIfAborted();
    return createImageBitmap(cached);
  }

  retry(key: string): Promise<ImageBitmap> {
    return this.budget.retry(key);
  }

  diagnostics(): readonly ResourceReloadDiagnostic[] {
    return this.budget.diagnostics();
  }

  diagnosticMessages(): readonly string[] {
    return this.budget
      .diagnostics()
      .map((diag) =>
        diag.retryable
          ? `Media reload failed for ${diag.key} (attempt ${diag.attempts}, retryable): ${diag.message}`
          : `Media budget pressure: ${diag.message}`,
      );
  }

  clearDiagnostics(): void {
    this.budget.clearDiagnostics();
  }

  /** Update slide window from presentation state and refresh pinned keys in the background. */
  syncSlideWindowAndPins(
    slides: readonly { readonly id: string }[],
    activeSlide: string,
    fetchPinned: () => Promise<readonly string[]>,
    extraKeys?: Iterable<string> | undefined,
  ): void {
    const active = Math.max(
      0,
      slides.findIndex((item) => item.id === activeSlide),
    );
    const neighbors = [active - 1, active + 1].filter(
      (i) => i >= 0 && i < slides.length && i !== active,
    );
    this.setSlideWindow(active, neighbors);
    void this.syncPinnedKeys(fetchPinned, extraKeys).catch(() => {});
  }

  mergeDiagnostics(
    base: readonly string[],
    exportDiagnostics: readonly string[],
  ): readonly string[] {
    const media = this.diagnosticMessages();
    return exportDiagnostics.length || media.length
      ? [...base, ...exportDiagnostics, ...media]
      : base;
  }

  dispose(): void {
    this.pinGeneration++;
    this.corePinned.clear();
    this.extraPinned.clear();
    this.budget.dispose();
  }
}

/** Decode local bytes or a file. No source URL from a document enters this path. */
async function decodeMedia<T>(
  source: Uint8Array | Blob,
  contentType: string,
  byteLimit: number,
  signal: AbortSignal | undefined,
  use: (video: HTMLVideoElement) => T | Promise<T>,
): Promise<T> {
  signal?.throwIfAborted();
  const size = source instanceof Blob ? source.size : source.byteLength;
  if (!size || size > byteLimit)
    throw new Error(`Media input must contain 1 to ${byteLimit} bytes`);
  const video = document.createElement("video");
  if (!video.canPlayType(contentType))
    throw new Error(`This browser cannot decode ${contentType}`);
  const url = URL.createObjectURL(
    source instanceof Blob
      ? source.type === contentType
        ? source
        : new Blob([source], { type: contentType })
      : new Blob([new Uint8Array(source).buffer], { type: contentType }),
  );
  video.preload = "auto";
  video.muted = true;
  video.playsInline = true;
  try {
    await new Promise<void>((resolve, reject) => {
      let dataReady = false;
      let frameReady = false;
      let frameCallback: number | undefined;
      const done = (error?: Error) => {
        clearTimeout(timer);
        if (frameCallback !== undefined)
          video.cancelVideoFrameCallback(frameCallback);
        video.removeEventListener("loadeddata", ready);
        video.removeEventListener("error", failed);
        signal?.removeEventListener("abort", aborted);
        if (error) reject(error);
        else resolve();
      };
      const complete = () => {
        if (dataReady && (!video.videoWidth || frameReady)) done();
      };
      const ready = () => {
        dataReady = true;
        complete();
      };
      const failed = () =>
        done(new Error(`Media decoding failed (${video.error?.code ?? 0})`));
      const aborted = () => done(new Error("Media decoding cancelled"));
      const timer = setTimeout(
        () => done(new Error("Media decoding timed out")),
        10000,
      );
      video.addEventListener("loadeddata", ready, { once: true });
      video.addEventListener("error", failed, { once: true });
      signal?.addEventListener("abort", aborted, { once: true });
      // loadeddata can precede availability of a drawable frame in Chromium.
      // Register before loading so a paused video's first frame is observed.
      frameCallback = video.requestVideoFrameCallback(() => {
        frameReady = true;
        complete();
      });
      video.src = url;
      video.load();
    });
    signal?.throwIfAborted();
    if (
      video.videoWidth > 4096 ||
      video.videoHeight > 4096 ||
      video.videoWidth * video.videoHeight > 16777216
    )
      throw new Error("Decoded media frame exceeds budget");
    return await use(video);
  } finally {
    video.pause();
    video.removeAttribute("src");
    video.load();
    URL.revokeObjectURL(url);
  }
}

function mediaContainer(bytes: Uint8Array): string {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  return bytes.length >= 16 && view.getUint32(4) === 0x66747970
    ? "video/mp4"
    : bytes.length >= 8 && view.getUint32(0) === 0x1a45dfa3
      ? "video/webm"
      : bytes.length >= 44 &&
          view.getUint32(0) === 0x52494646 &&
          view.getUint32(8) === 0x57415645
        ? "audio/wav"
        : bytes.length >= 4 &&
            (view.getUint32(0) >>> 8 === 0x494433 ||
              (view.getUint16(0) & 0xffe0) === 0xffe0)
          ? "audio/mpeg"
          : "";
}

export function verifyPresentationMedia(
  bytes: Uint8Array,
  kind: "audio" | "video",
  contentType: string,
  limits: PptxInputLimits,
  signal?: AbortSignal,
): Promise<void> {
  return decodeMedia(bytes, contentType, limits.mediaBytes, signal, (video) => {
    if (video.videoWidth > 0 !== (kind === "video"))
      throw new Error("Decoded media kind differs from the declared kind");
  });
}

async function presentationPoster(
  source: Uint8Array | Blob,
  type: string,
  limit: number,
  limits: PptxInputLimits,
  signal: AbortSignal | undefined,
): Promise<{
  kind: "audio" | "video";
  contentType: string;
  poster: Uint8Array;
}> {
  return decodeMedia(source, type, limit, signal, async (video) => {
    const kind = video.videoWidth ? "video" : "audio";
    const contentType =
      kind === "audio" ? type.replace("video/", "audio/") : type;
    const canvas = document.createElement("canvas");
    try {
      const scale = Math.min(
        1,
        1920 / (video.videoWidth || 240),
        1080 / (video.videoHeight || 96),
      );
      canvas.width = Math.max(1, Math.round((video.videoWidth || 240) * scale));
      canvas.height = Math.max(
        1,
        Math.round((video.videoHeight || 96) * scale),
      );
      const context = canvas.getContext("2d");
      if (!context) throw new Error("Canvas is unavailable");
      if (kind === "video")
        context.drawImage(video, 0, 0, canvas.width, canvas.height);
      else {
        context.fillStyle = "#334155";
        context.fillRect(0, 0, canvas.width, canvas.height);
        context.fillStyle = "#ffffff";
        context.beginPath();
        context.moveTo(106, 24);
        context.lineTo(142, 48);
        context.lineTo(106, 72);
        context.fill();
      }
      const blob = await new Promise<Blob>((resolve, reject) =>
        canvas.toBlob(
          (value) =>
            value
              ? resolve(value)
              : reject(new Error("Media poster encoding failed")),
          "image/png",
        ),
      );
      if (blob.size > limits.imageBytes)
        throw new Error("Media poster exceeds byte budget");
      signal?.throwIfAborted();
      return {
        kind,
        contentType,
        poster: new Uint8Array(await blob.arrayBuffer()),
      };
    } finally {
      canvas.width = canvas.height = 0;
    }
  });
}

/** Generate the static poster from the first decoded frame, or an audio play symbol. */
export async function preparePresentationMedia(
  bytes: Uint8Array,
  limits: PptxInputLimits,
  signal?: AbortSignal,
): Promise<{
  kind: "audio" | "video";
  contentType: string;
  poster: Uint8Array;
}> {
  const type = mediaContainer(bytes);
  if (!type) throw new Error("Unsupported media container");
  return presentationPoster(bytes, type, limits.mediaBytes, limits, signal);
}

/** Poster and kind for a clip that stays a file. The file itself is not copied. */
export async function preparePresentationFile(
  file: Blob,
  limits: PptxInputLimits,
  signal?: AbortSignal,
): Promise<{
  kind: "audio" | "video";
  contentType: string;
  poster: Uint8Array;
}> {
  if (file.size <= memoryMediaBytes)
    throw new Error("Media that fits in memory must use the byte insert");
  const header = new Uint8Array(await file.slice(0, 64).arrayBuffer());
  const type = mediaContainer(header);
  if (!type) throw new Error("Unsupported media container");
  return presentationPoster(file, type, storedMediaBytes, limits, signal);
}

export function verifyPresentationFile(
  file: Blob,
  kind: "audio" | "video",
  contentType: string,
  signal?: AbortSignal,
): Promise<void> {
  return decodeMedia(file, contentType, storedMediaBytes, signal, (video) => {
    if (video.videoWidth > 0 !== (kind === "video"))
      throw new Error("Decoded media kind differs from the declared kind");
  });
}

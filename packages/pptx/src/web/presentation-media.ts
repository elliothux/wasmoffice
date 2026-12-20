import type { PptxInputLimits } from "../core/pptx.js";
import { memoryMediaBytes, storedMediaBytes } from "../core/pptx-media.js";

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

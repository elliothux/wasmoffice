import { pptxMediaVolumeMax } from "@wasmoffice/wasm/engine-source";
import { integer, record } from "@wasmoffice/wasm/abi/validation";

export interface PptxFragmentMedia<Bytes = string> {
  kind: "audio" | "video";
  contentType: string;
  /** Local media with the same byte limits as insertion. */
  bytes: Bytes;
}

export interface PptxMediaPlayback {
  loop: boolean;
  /** Native OOXML volume units, from 0 to 100000. */
  volume: number;
  mute: boolean;
}
export function checkMediaPlayback(value: unknown): void {
  const settings = record(value);
  if (
    typeof settings.loop !== "boolean" ||
    !integer(settings.volume, 0, pptxMediaVolumeMax) ||
    typeof settings.mute !== "boolean" ||
    Object.keys(settings).length !== 3 ||
    Object.keys(settings).some(
      (key) => !["loop", "volume", "mute"].includes(key),
    )
  )
    throw new Error("Invalid media playback settings");
}
export interface PptxMedia {
  kind: "audio" | "video";
  key: string;
  contentType: string;
  poster: string | null;
  reason: string;
}

function mediaTypes(kind: "audio" | "video"): readonly string[] {
  return kind === "audio"
    ? ["audio/wav", "audio/mpeg", "audio/mp4", "audio/webm"]
    : ["video/mp4", "video/webm"];
}

export const memoryMediaBytes = 268435456;
export const storedMediaBytes = 2147483648;

function externalGeometry(
  value: Record<string, unknown>,
  placement: boolean,
): void {
  if (!placement) return;
  for (const key of ["x", "y", "width", "height"])
    if (
      typeof value[key] !== "number" ||
      !Number.isFinite(value[key]) ||
      (value[key] as number) > 14400 ||
      (value[key] as number) < (key === "x" || key === "y" ? -14400 : 0.1)
    )
      throw new Error("Invalid PPTX media placement");
}

/** A file larger than the in-memory media budget stays a Blob. The header form is the worker's. */
export function checkPptxExternalMedia(value: unknown): void {
  const change = record(value);
  const placement = change.action === "insertExternalMedia";
  const kind =
    change.kind === "audio" || change.kind === "video"
      ? change.kind
      : undefined;
  if (
    (!placement && change.action !== "fillExternalMedia") ||
    !kind ||
    typeof change.contentType !== "string" ||
    !mediaTypes(kind).includes(change.contentType) ||
    !(change.poster instanceof Uint8Array) ||
    !change.poster.length
  )
    throw new Error("Invalid PPTX media input");
  externalGeometry(change, placement);
  const file = change.file;
  const header = change.header;
  if (file instanceof Blob) {
    if (file.size <= memoryMediaBytes || file.size > storedMediaBytes)
      throw new Error(
        file.size > storedMediaBytes || !file.size
          ? "Media input must contain 1 to 2147483648 bytes"
          : "Media that fits in memory must use the byte insert",
      );
    return;
  }
  if (
    !(header instanceof Uint8Array) ||
    header.length < 4 ||
    header.length > 64 ||
    typeof change.size !== "number" ||
    !Number.isSafeInteger(change.size) ||
    change.size <= 268435456 ||
    change.size > storedMediaBytes ||
    typeof change.crc !== "number" ||
    !Number.isSafeInteger(change.crc) ||
    change.crc < 0 ||
    change.crc > 4294967295 ||
    typeof change.token !== "string" ||
    !/^[A-Za-z0-9_-]{1,80}$/.test(change.token)
  )
    throw new Error("Invalid PPTX media input");
}

export function checkPptxMediaInput(value: unknown): void {
  const change = record(value);
  const placement = change.action === "insertMedia";
  const keys = [
    "action",
    "kind",
    "contentType",
    "bytes",
    "poster",
    ...(placement ? ["x", "y", "width", "height"] : []),
  ];
  if (
    (!placement && change.action !== "fillMedia") ||
    (change.kind !== "audio" && change.kind !== "video") ||
    typeof change.contentType !== "string" ||
    !mediaTypes(change.kind).includes(change.contentType) ||
    !(change.bytes instanceof Uint8Array) ||
    !change.bytes.length ||
    !(change.poster instanceof Uint8Array) ||
    !change.poster.length ||
    Object.keys(change).length !== keys.length ||
    Object.keys(change).some((key) => !keys.includes(key))
  )
    throw new Error("Invalid PPTX media input");
  for (const key of placement ? ["x", "y", "width", "height"] : [])
    if (
      typeof change[key] !== "number" ||
      !Number.isFinite(change[key]) ||
      change[key] > 14400 ||
      change[key] < (key === "x" || key === "y" ? -14400 : 0.1)
    )
      throw new Error("Invalid PPTX media placement");
}

import type { PptxQuery } from "../core/pptx.js";
import { crc32Blob } from "./crc32.js";

const files = new Map<string, Blob>();

export function clearExternalMedia(): void {
  files.clear();
}

export function externalMediaFile(part: string): Blob | undefined {
  return files.get(part);
}

export async function readExternalMedia(
  part: string,
  at: number,
  length: number,
): Promise<Uint8Array> {
  const file = files.get(part);
  if (!file) throw new Error("Save is missing external media");
  const bytes = new Uint8Array(await file.slice(at, at + length).arrayBuffer());
  if (bytes.byteLength !== length)
    throw new Error("External media read was short");
  return bytes;
}

export function mediaKeys(query: PptxQuery): string[] {
  return query.objects.flatMap((object) =>
    object.media?.key ? [object.media.key] : [],
  );
}

export function rememberExternalMedia(
  keys: readonly string[],
  file: Blob,
): void {
  for (const key of keys) files.set(key, file);
}

export async function describeExternalMedia(
  file: Blob,
  revision: number,
  signal?: AbortSignal,
): Promise<{ header: Uint8Array; size: number; crc: number; token: string }> {
  if (!file.size || file.size > 2147483648)
    throw new Error("Media input must contain 1 to 2147483648 bytes");
  const header = new Uint8Array(await file.slice(0, 64).arrayBuffer());
  if (header.byteLength < 4) throw new Error("Invalid PPTX media input");
  const crc = await crc32Blob(file, signal);
  return {
    header,
    size: file.size,
    crc,
    token: `m${revision.toString(36)}-${file.size.toString(36)}-${crc.toString(36)}`,
  };
}

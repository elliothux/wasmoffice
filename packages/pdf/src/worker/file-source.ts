import {
  fileRangeSource,
  type HttpRangeFile,
  type RangeSource,
} from "@wasmoffice/wasm/range-source";
import type { PdfRangeStats } from "../headless.js";
import { DocumentError } from "@wasmoffice/wasm/abi/session";

const blockBytes = 1024;
const cacheBlocks = 4096;

/** Coalesce nearby reads while retaining at most 4 MiB of independent blocks. */
export function pdfFileSource(
  file: Blob | HttpRangeFile,
): RangeSource & { stats: PdfRangeStats } {
  const raw = fileRangeSource(file);
  const stats = { bytesRead: 0, reads: 0 };
  async function fetch(
    offset: number,
    length: number,
    signal?: AbortSignal,
  ): Promise<Uint8Array> {
    const bytes = await raw.read(offset, length, signal);
    signal?.throwIfAborted();
    stats.bytesRead += bytes.length;
    stats.reads += 1;
    return bytes;
  }
  const cache = new Map<number, Uint8Array>();
  async function block(
    offset: number,
    signal?: AbortSignal,
  ): Promise<Uint8Array> {
    const cached = cache.get(offset);
    if (cached) {
      cache.delete(offset);
      cache.set(offset, cached);
      return cached;
    }
    const length = Math.min(blockBytes, raw.size - offset);
    const bytes = await fetch(offset, length, signal);
    if (bytes.length !== length)
      throw new DocumentError(
        "truncated-source",
        "Incomplete source block",
        "",
        offset,
      );
    if (cache.size >= cacheBlocks) {
      const oldest = cache.keys().next();
      if (!oldest.done) cache.delete(oldest.value);
    }
    cache.set(offset, bytes);
    return bytes;
  }
  return {
    size: raw.size,
    stats,
    async read(offset, length, signal) {
      if (length > 8 * blockBytes) return fetch(offset, length, signal);
      const start = offset - (offset % blockBytes);
      const first = await block(start, signal);
      const local = offset - start;
      const left = first.subarray(local, local + length);
      if (left.length === length) return left;
      const bytes = new Uint8Array(length);
      bytes.set(left);
      for (let copied = left.length; copied < length;) {
        const part = (await block(offset + copied, signal)).subarray(
          0,
          length - copied,
        );
        bytes.set(part, copied);
        copied += part.length;
      }
      return bytes;
    },
  };
}

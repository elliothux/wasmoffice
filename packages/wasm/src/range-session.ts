import { DocumentError } from "./abi/session.js";
import { readSourceRanges, type RangeSource } from "./range-source.js";

/** Bytes the host actually fetched, separate from the engine's index progress. */
export interface RangeReadStats {
  fileBytes: number;
  bytesRead: number;
  rangeReads: number;
  indexMs: number;
  targetMs: number;
  indexedRows: number;
  indexComplete: boolean;
}

export interface CoalescedRead {
  source: RangeSource;
  stats: RangeReadStats;
  invalidate(): void;
}

const generations = new WeakMap<object, number>();

/** Merge adjacent range requests into one slice and drop that cache for a new session. */
export function coalescedRangeSource(file: Blob, owner: object): CoalescedRead {
  const generation = (generations.get(owner) ?? 0) + 1;
  generations.set(owner, generation);
  const stats: RangeReadStats = {
    fileBytes: file.size,
    bytesRead: 0,
    rangeReads: 0,
    indexMs: 0,
    targetMs: 0,
    indexedRows: 0,
    indexComplete: false,
  };
  let cachedOffset = 0;
  let cached: Uint8Array | null = null;
  const windowLimit = 1024 * 1024;
  const source: RangeSource = {
    size: file.size,
    async read(offset, length) {
      if ((generations.get(owner) ?? 0) !== generation) {
        cached = null;
        throw new DocumentError(
          "invalid-operation",
          "Stale source range",
          "",
          offset,
        );
      }
      if (
        cached &&
        offset >= cachedOffset &&
        offset + length <= cachedOffset + cached.byteLength
      ) {
        return cached.subarray(
          offset - cachedOffset,
          offset - cachedOffset + length,
        );
      }
      const room = file.size - offset;
      const window = Math.min(windowLimit, room, Math.max(length, 256 * 1024));
      if (!Number.isSafeInteger(window) || window < length) {
        throw new DocumentError(
          "invalid-source",
          "Invalid source range",
          "",
          offset,
        );
      }
      const bytes = new Uint8Array(
        await file.slice(offset, offset + window).arrayBuffer(),
      );
      if ((generations.get(owner) ?? 0) !== generation) {
        cached = null;
        throw new DocumentError(
          "invalid-operation",
          "Stale source range",
          "",
          offset,
        );
      }
      if (bytes.byteLength !== window) {
        throw new DocumentError(
          "truncated-source",
          "Incomplete source range",
          "",
          offset,
        );
      }
      stats.bytesRead += bytes.byteLength;
      stats.rangeReads += 1;
      cachedOffset = offset;
      cached = bytes;
      return bytes.subarray(0, length);
    },
  };
  return {
    source,
    stats,
    invalidate() {
      cached = null;
      if ((generations.get(owner) ?? 0) === generation) {
        generations.set(owner, generation + 1);
      }
    },
  };
}

/** Retry a missing byte range, and treat row indexing as progress rather than failure. */
export async function readDocumentRanges<T>(
  source: RangeSource,
  run: () => T,
  supply: (bytes: Uint8Array) => void,
): Promise<T> {
  let previous = "";
  for (;;) {
    try {
      return await readSourceRanges(source, run, supply);
    } catch (error) {
      if (
        !(error instanceof DocumentError) ||
        error.code !== "row-index-required"
      ) {
        throw error;
      }
      const key = `${error.part}:${error.offset}`;
      if (key === previous) throw error;
      previous = key;
    }
  }
}

export interface StreamChunk {
  offset: string;
  bytes: Uint8Array;
  more: boolean;
  validated: boolean;
}

export interface StreamSaveSession {
  beginStream(): void;
  pullStream(): StreamChunk;
  cancelStream(): void;
  supplyRange(bytes: Uint8Array): void;
}

/** Keep output uncommitted until the writer reports that the package was validated. */
export async function streamSave(
  session: StreamSaveSession,
  source: RangeSource | undefined,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const begin = () => session.beginStream();
  if (source) {
    await readDocumentRanges(source, begin, (bytes) =>
      session.supplyRange(bytes),
    );
  } else begin();
  const chunks: Uint8Array[] = [];
  try {
    for (;;) {
      signal?.throwIfAborted();
      const pull = () => session.pullStream();
      const piece = source
        ? await readDocumentRanges(source, pull, (bytes) =>
            session.supplyRange(bytes),
          )
        : pull();
      if (piece.bytes.byteLength > 0) chunks.push(piece.bytes.slice());
      if (!piece.more) {
        if (!piece.validated) {
          throw new DocumentError(
            "invalid-operation",
            "Save was not validated",
            "",
            -1,
          );
        }
        break;
      }
    }
  } catch (error) {
    try {
      session.cancelStream();
    } catch {
      // A failed pull may already have cleared the writer.
    }
    throw error;
  }
  let size = 0;
  for (const chunk of chunks) size += chunk.byteLength;
  const output = new Uint8Array(size);
  let at = 0;
  for (const chunk of chunks) {
    output.set(chunk, at);
    at += chunk.byteLength;
  }
  return output;
}

import { DocumentError } from "./abi/session.js";
import {
  fileRangeSource,
  readSourceRanges,
  type HttpRangeFile,
  type RangeSource,
} from "./range-source.js";

/** Bytes the host actually fetched, separate from the engine's index progress. */
export interface RangeReadStats {
  fileBytes: number;
  bytesRead: number;
  rangeReads: number;
  indexMs: number;
  targetMs: number;
  indexedRows: number;
  indexComplete: boolean;
  peakCacheBytes: number;
  peakRangeBytes?: number;
  peakEntryCacheBytes?: number;
  peakInflateBufferBytes?: number;
  compressedReadBytes?: number;
  inflatedBytes?: number;
  rereadInflatedBytes?: number;
  peakRowBlockBytes?: number;
  peakDictionaryBytes?: number;
  peakOutputBufferBytes?: number;
  scanBytes?: number;
  residentBytes?: number;
  materializedSheet?: boolean;
  recoveryHits?: number;
}

export interface EngineReaderMetrics {
  peakRangeBytes: number;
  peakEntryCacheBytes: number;
  peakInflateBufferBytes: number;
  compressedReadBytes: number;
  inflatedBytes: number;
  rereadInflatedBytes: number;
  peakRowBlockBytes: number;
  peakDictionaryBytes: number;
  peakOutputBufferBytes: number;
  scanBytes: number;
  residentBytes: number;
  materializedSheet: boolean;
  recoveryHits: number;
}

export interface CoalescedRead {
  source: RangeSource;
  file: Blob | HttpRangeFile;
  raw: RangeSource;
  stats: RangeReadStats;
  invalidate(): void;
}

const generations = new WeakMap<object, number>();

interface FetchedSpan {
  offset: number;
  bytes: Uint8Array;
}

function covered(
  spans: readonly FetchedSpan[],
  offset: number,
  length: number,
): Uint8Array | null {
  for (const span of spans) {
    const start = offset - span.offset;
    if (start >= 0 && length <= span.bytes.byteLength - start) {
      return span.bytes.subarray(start, start + length);
    }
  }
  let at = 0;
  while (at < length) {
    const pos = offset + at;
    const span = spans.find(
      (item) => pos >= item.offset && pos < item.offset + item.bytes.byteLength,
    );
    if (!span) return null;
    at += Math.min(length - at, span.bytes.byteLength - (pos - span.offset));
  }
  const out = new Uint8Array(length);
  at = 0;
  while (at < length) {
    const pos = offset + at;
    const span = spans.find(
      (item) => pos >= item.offset && pos < item.offset + item.bytes.byteLength,
    );
    if (!span) return null;
    const start = pos - span.offset;
    const count = Math.min(length - at, span.bytes.byteLength - start);
    out.set(span.bytes.subarray(start, start + count), at);
    at += count;
  }
  return out;
}

/** Merge adjacent range requests within a bounded cache. */
export function coalescedRangeSource(
  file: Blob | HttpRangeFile,
  owner: object,
): CoalescedRead {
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
    peakCacheBytes: 0,
  };
  const spans: FetchedSpan[] = [];
  const windowLimit = 1024 * 1024;
  const cacheLimit = 32 * windowLimit;
  const input = fileRangeSource(file);
  const stale = (offset: number): DocumentError => {
    spans.splice(0, spans.length);
    return new DocumentError(
      "invalid-operation",
      "Stale source range",
      "",
      offset,
    );
  };
  const raw: RangeSource = {
    size: file.size,
    async read(offset, length, signal) {
      signal?.throwIfAborted();
      if ((generations.get(owner) ?? 0) !== generation) throw stale(offset);
      const bytes = await input.read(offset, length, signal);
      signal?.throwIfAborted();
      if ((generations.get(owner) ?? 0) !== generation) throw stale(offset);
      if (bytes.byteLength !== length)
        throw new DocumentError(
          "truncated-source",
          "Incomplete source range",
          "",
          offset,
        );
      stats.bytesRead += bytes.byteLength;
      stats.rangeReads += 1;
      return bytes;
    },
  };
  const source: RangeSource = {
    size: file.size,
    async read(offset, length, signal) {
      signal?.throwIfAborted();
      if ((generations.get(owner) ?? 0) !== generation) throw stale(offset);
      if (length > windowLimit) return raw.read(offset, length, signal);
      for (let attempt = 0; attempt < 64; attempt += 1) {
        const hit = covered(spans, offset, length);
        if (hit) return hit;
        let fetchAt = offset;
        let moved = true;
        while (moved) {
          moved = false;
          for (const span of spans) {
            const spanEnd = span.offset + span.bytes.byteLength;
            if (fetchAt >= span.offset && fetchAt < spanEnd) {
              fetchAt = spanEnd;
              moved = true;
            }
          }
        }
        let fetchEnd = Math.min(
          file.size,
          Math.max(offset + length, fetchAt + 256 * 1024),
          fetchAt + windowLimit,
        );
        for (const span of spans) {
          if (span.offset > fetchAt && span.offset < fetchEnd) {
            fetchEnd = span.offset;
          }
        }
        const window = fetchEnd - fetchAt;
        if (!Number.isSafeInteger(window) || window <= 0) break;
        let retained = spans.reduce(
          (total, span) => total + span.bytes.length,
          0,
        );
        while (retained + window > cacheLimit) {
          const index = spans.findIndex(
            (span) =>
              span.offset >= offset + length ||
              span.offset + span.bytes.length <= offset,
          );
          if (index < 0) return raw.read(offset, length, signal);
          retained -= spans.splice(index, 1)[0]!.bytes.length;
        }
        const bytes = await raw.read(fetchAt, window, signal);
        spans.push({ offset: fetchAt, bytes });
        stats.peakCacheBytes = Math.max(
          stats.peakCacheBytes,
          retained + window,
        );
      }
      throw new DocumentError(
        "invalid-source",
        "Invalid source range",
        "",
        offset,
      );
    },
  };
  return {
    source,
    file,
    raw,
    stats,
    invalidate() {
      spans.splice(0, spans.length);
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
  signal?: AbortSignal,
): Promise<T> {
  let previous = "";
  for (;;) {
    try {
      return await readSourceRanges(source, run, supply, signal);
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
  /** Owned output that stays valid after the next pull. */
  bytes: Uint8Array;
  more: boolean;
  validated: boolean;
  /** When set, `bytes` is empty and the host copies this slice of an external file. */
  host?: boolean;
  hostPart?: string;
  hostAt?: string;
  hostBytes?: number;
}

export interface StreamSaveSession {
  beginStream(): void;
  pullStream(): StreamChunk;
  cancelStream(): void;
  supplyRange(bytes: Uint8Array): void;
}

type ReadHostSpan = (
  part: string,
  at: number,
  length: number,
) => Promise<Uint8Array>;

/** Keep output uncommitted until the writer reports that the package was validated. */
export async function writeStreamSave(
  session: StreamSaveSession,
  source: RangeSource | undefined,
  write: (bytes: Uint8Array) => void | Promise<void>,
  signal?: AbortSignal,
  readHost?: ReadHostSpan,
): Promise<void> {
  try {
    const supply = (bytes: Uint8Array) => session.supplyRange(bytes);
    const begin = () => session.beginStream();
    if (source) await readDocumentRanges(source, begin, supply, signal);
    else begin();
    for (;;) {
      signal?.throwIfAborted();
      const pull = () => session.pullStream();
      const piece = source
        ? await readDocumentRanges(source, pull, supply, signal)
        : pull();
      if (piece.host) {
        if (!readHost) throw new Error("Save is missing external media");
        const at = Number(piece.hostAt);
        const length = piece.hostBytes ?? 0;
        if (
          !piece.hostPart ||
          !Number.isSafeInteger(at) ||
          !Number.isSafeInteger(length) ||
          at < 0 ||
          length < 0
        )
          throw new Error("Invalid external media span");
        const bytes = await readHost(piece.hostPart, at, length);
        if (bytes.byteLength !== length)
          throw new Error("External media read was short");
        if (length > 0) await write(bytes);
      } else if (piece.bytes.byteLength > 0) await write(piece.bytes);
      if (!piece.more) {
        if (!piece.validated) {
          throw new DocumentError(
            "invalid-operation",
            "Save was not validated",
            "",
            -1,
          );
        }
        return;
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
}

export async function streamSave(
  session: StreamSaveSession,
  source: RangeSource | undefined,
  signal?: AbortSignal,
  {
    maxBytes = Infinity,
    readHost,
  }: {
    maxBytes?: number;
    readHost?: ReadHostSpan;
  } = {},
): Promise<Uint8Array> {
  const chunks: Uint8Array[] = [];
  let size = 0;
  await writeStreamSave(
    session,
    source,
    (chunk) => {
      size += chunk.byteLength;
      if (size > maxBytes)
        throw new Error("Package exceeds the in-memory save");
      chunks.push(chunk);
    },
    signal,
    readHost,
  );
  const output = new Uint8Array(size);
  let at = 0;
  for (const chunk of chunks) {
    output.set(chunk, at);
    at += chunk.byteLength;
  }
  return output;
}

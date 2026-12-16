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

function remember(
  spans: FetchedSpan[],
  offset: number,
  bytes: Uint8Array,
): void {
  let start = offset;
  let merged = bytes;
  const kept: FetchedSpan[] = [];
  for (const span of spans) {
    const spanEnd = span.offset + span.bytes.byteLength;
    const mergedEnd = start + merged.byteLength;
    if (spanEnd < start || span.offset > mergedEnd) {
      kept.push(span);
      continue;
    }
    const nextStart = Math.min(start, span.offset);
    const nextEnd = Math.max(mergedEnd, spanEnd);
    const combined = new Uint8Array(nextEnd - nextStart);
    combined.set(span.bytes, span.offset - nextStart);
    combined.set(merged, start - nextStart);
    start = nextStart;
    merged = combined;
  }
  kept.push({ offset: start, bytes: merged });
  kept.sort((left, right) => left.offset - right.offset);
  spans.splice(0, spans.length, ...kept);
}

/** Merge adjacent range requests and never fetch a file byte twice. */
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
  const spans: FetchedSpan[] = [];
  const windowLimit = 1024 * 1024;
  const stale = (offset: number): DocumentError => {
    spans.splice(0, spans.length);
    return new DocumentError(
      "invalid-operation",
      "Stale source range",
      "",
      offset,
    );
  };
  const source: RangeSource = {
    size: file.size,
    async read(offset, length) {
      if ((generations.get(owner) ?? 0) !== generation) throw stale(offset);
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
        const bytes = new Uint8Array(
          await file.slice(fetchAt, fetchEnd).arrayBuffer(),
        );
        if ((generations.get(owner) ?? 0) !== generation) throw stale(offset);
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
        remember(spans, fetchAt, bytes);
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

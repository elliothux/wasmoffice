import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import type { Budget } from "@wasmoffice/wasm/abi/session";
import {
  coalescedRangeSource,
  readDocumentRanges,
  streamSave,
  type CoalescedRead,
  type RangeReadStats,
} from "@wasmoffice/wasm/range-session";
import type { XlsxSession } from "../core/xlsx-session.js";

export type XlsxFileCommand =
  | { operation: "fileBudgetXlsx" }
  | {
      operation: "openXlsxFile";
      file: Blob | HttpRangeFile;
      budget?: Budget;
      date?: string;
      row?: number;
    }
  | { operation: "rangeStatsXlsx" };

const opened = new WeakMap<XlsxSession, CoalescedRead>();

export function xlsxRangeStats(session: XlsxSession): RangeReadStats | null {
  const read = opened.get(session);
  return read ? { ...read.stats, ...session.readerMetrics() } : null;
}

export async function openXlsxFile(
  session: XlsxSession,
  file: Blob | HttpRangeFile,
  budget?: Budget,
  date?: string,
  row?: number,
  signal?: AbortSignal,
): Promise<unknown> {
  const read = coalescedRangeSource(file, session);
  opened.set(session, read);
  const chosen = budget ?? session.fileBudget();
  session.startReader(file.size, chosen, date);
  const indexStarted = performance.now();
  try {
    const index = await readDocumentRanges(
      read.source,
      () => session.indexReader(),
      (bytes) => session.supplyRange(bytes),
      signal,
    );
    read.stats.indexMs = performance.now() - indexStarted;
    read.stats.indexedRows = index.indexedRows;
    read.stats.indexComplete = index.complete;
    const targetStarted = performance.now();
    const query = await readDocumentRanges(
      read.source,
      () => session.targetReader(row),
      (bytes) => session.supplyRange(bytes),
      signal,
    );
    read.stats.targetMs = performance.now() - targetStarted;
    return query;
  } catch (error) {
    read.invalidate();
    opened.delete(session);
    session.cancelRange();
    throw error;
  }
}

export async function saveXlsxStream(
  session: XlsxSession,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const source = opened.get(session)?.source;
  return streamSave(
    {
      beginStream: () => session.beginStream(),
      pullStream: () => session.pullStream(),
      cancelStream: () => session.cancelStream(),
      supplyRange: (bytes) => session.supplyRange(bytes),
    },
    source,
    signal,
  );
}

export function openedXlsx(session: XlsxSession): CoalescedRead | undefined {
  return opened.get(session);
}

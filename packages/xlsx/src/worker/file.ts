import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import type { Budget } from "@wasmoffice/wasm/abi/session";
import { writeSavePort } from "@wasmoffice/web-core/save-port";
import {
  coalescedRangeSource,
  readDocumentRanges,
  streamSave,
  writeStreamSave,
  type CoalescedRead,
  type RangeReadStats,
  type StreamSaveSession,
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
  | { operation: "rangeStatsXlsx" }
  | { operation: "saveXlsxStream"; revision: number; port: MessagePort };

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
  const chosen = budget ?? session.fileBudget();
  session.startReader(file.size, chosen, date);
  const read = coalescedRangeSource(file, session);
  opened.set(session, read);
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

export function clearOpenedXlsx(session: XlsxSession): void {
  opened.get(session)?.invalidate();
  opened.delete(session);
}

function saveSource(session: XlsxSession, revision: number) {
  const source = opened.get(session)?.raw;
  const stream: StreamSaveSession = {
    beginStream: () => session.beginStream(revision),
    pullStream: () => session.pullStream(),
    cancelStream: () => session.cancelStream(),
    supplyRange: (bytes: Uint8Array) => session.supplyRange(bytes),
  };
  return { stream, source };
}

export function saveXlsxBytes(
  session: XlsxSession,
  revision: number,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const { stream, source } = saveSource(session, revision);
  return streamSave(stream, source, signal);
}

export async function saveXlsxToPort(
  session: XlsxSession,
  revision: number,
  port: MessagePort,
  signal?: AbortSignal,
): Promise<void> {
  const { stream, source } = saveSource(session, revision);
  await writeSavePort(port, signal, (emit, saveSignal) =>
    writeStreamSave(stream, source, emit, saveSignal),
  );
}

export function openedXlsx(session: XlsxSession): CoalescedRead | undefined {
  return opened.get(session);
}

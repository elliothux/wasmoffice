import { DocumentError, type Budget } from "@wasmoffice/wasm/abi/session";
import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import {
  coalescedRangeSource,
  readDocumentRanges,
  streamSave,
  type CoalescedRead,
  type RangeReadStats,
} from "@wasmoffice/wasm/range-session";
import type { FoundationSession } from "../core/docx-session.js";

export type DocxFileCommand =
  | { operation: "fileBudgetDocx" }
  | {
      operation: "openDocxFile";
      file: Blob | HttpRangeFile;
      budget?: Budget;
    }
  | { operation: "rangeStatsDocx" };

const opened = new WeakMap<FoundationSession, CoalescedRead>();

export function docxRangeStats(
  session: FoundationSession,
): RangeReadStats | null {
  const read = opened.get(session);
  return read ? { ...read.stats, ...session.readerMetrics() } : null;
}

export async function openDocxFile(
  session: FoundationSession,
  file: Blob | HttpRangeFile,
  budget?: Budget,
  signal?: AbortSignal,
): Promise<unknown> {
  const read = coalescedRangeSource(file, session);
  opened.set(session, read);
  const chosen = budget ?? session.fileBudget();
  session.startReader(file.size, chosen);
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
      () => session.targetReader(),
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

export async function saveDocxStream(
  session: FoundationSession,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const source = opened.get(session)?.source;
  try {
    return await streamSave(
      {
        beginStream: () => session.beginStream(),
        pullStream: () => session.pullStream(),
        cancelStream: () => session.cancelStream(),
        supplyRange: (bytes) => session.supplyRange(bytes),
      },
      source,
      signal,
    );
  } catch (error) {
    if (
      error instanceof DocumentError &&
      error.code === "unsupported-package"
    ) {
      return session.execute({ operation: "saveDocx" });
    }
    throw error;
  }
}

export async function readDocxFile<T>(
  session: FoundationSession,
  run: () => T,
  signal: AbortSignal,
): Promise<T> {
  const read = opened.get(session);
  if (!read) return run();
  try {
    return await readDocumentRanges(
      read.source,
      run,
      (bytes) => session.supplyRange(bytes),
      signal,
    );
  } catch (error) {
    session.cancelRange();
    throw error;
  }
}

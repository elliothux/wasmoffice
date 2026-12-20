import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import { DocumentError, type Budget } from "@wasmoffice/wasm/abi/session";
import {
  coalescedRangeSource,
  readDocumentRanges,
  type CoalescedRead,
  type RangeReadStats,
} from "@wasmoffice/wasm/range-session";
import type { PptxSession } from "../core/pptx.js";

export type PptxFileCommand =
  | { operation: "fileBudgetPptx" }
  | {
      operation: "openPptxFile";
      file: Blob | HttpRangeFile;
      budget?: Budget;
      dateTime?: string;
    }
  | { operation: "rangeStatsPptx" }
  | { operation: "savePptxStream"; revision: number; port: MessagePort };

const opened = new WeakMap<PptxSession, CoalescedRead>();

export function pptxRangeStats(session: PptxSession): RangeReadStats | null {
  const read = opened.get(session);
  return read ? { ...read.stats, ...session.readerMetrics() } : null;
}

export function rememberPptxFile(
  session: PptxSession,
  file: Blob | HttpRangeFile,
): CoalescedRead {
  const read = coalescedRangeSource(file, session);
  opened.set(session, read);
  return read;
}

export function openedPptx(session: PptxSession): CoalescedRead | undefined {
  return opened.get(session);
}

export function forgetPptxFile(session: PptxSession): void {
  opened.get(session)?.invalidate();
  opened.delete(session);
}

export async function readPptxAsset(
  read: CoalescedRead,
  { offset, length }: { offset: number; length: number },
  signal?: AbortSignal,
): Promise<Blob> {
  if (read.file instanceof Blob)
    return read.file.slice(offset, offset + length);
  if (length > 256 * 1024 * 1024)
    throw new DocumentError(
      "budget-exceeded",
      "Remote asset exceeds the materialization budget",
      "",
      offset,
    );
  const parts: Uint8Array<ArrayBuffer>[] = [];
  for (let at = 0; at < length; at += 1024 * 1024) {
    const bytes = await read.raw.read(
      offset + at,
      Math.min(1024 * 1024, length - at),
      signal,
    );
    parts.push(
      bytes.buffer instanceof ArrayBuffer
        ? new Uint8Array(bytes.buffer, bytes.byteOffset, bytes.byteLength)
        : new Uint8Array(bytes),
    );
  }
  signal?.throwIfAborted();
  return new Blob(parts);
}

/** Fill each exact range requested by the engine before resuming it. */
export async function readPptxFile<T>(
  session: PptxSession,
  run: () => T,
  signal?: AbortSignal,
): Promise<T> {
  const read = opened.get(session);
  if (!read) throw new Error("PPTX file is not open");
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

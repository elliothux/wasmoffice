import type { Budget } from "@wasmoffice/wasm/abi/session";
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
      file: Blob;
      budget?: Budget;
      dateTime?: string;
    }
  | { operation: "rangeStatsPptx" }
  | { operation: "savePptxStream"; revision: number; port: MessagePort };

const opened = new WeakMap<PptxSession, CoalescedRead>();

export function pptxRangeStats(session: PptxSession): RangeReadStats | null {
  return opened.get(session)?.stats ?? null;
}

export function rememberPptxFile(
  session: PptxSession,
  file: Blob,
): CoalescedRead {
  const read = coalescedRangeSource(file, session);
  opened.set(session, read);
  return read;
}

export function openedPptx(session: PptxSession): CoalescedRead | undefined {
  return opened.get(session);
}

/** Fill each exact range requested by the engine before resuming it. */
export async function readPptxFile<T>(
  session: PptxSession,
  run: () => T,
): Promise<T> {
  const read = opened.get(session);
  if (!read) throw new Error("PPTX file is not open");
  try {
    return await readDocumentRanges(read.source, run, (bytes) =>
      session.supplyRange(bytes),
    );
  } catch (error) {
    session.cancelRange();
    throw error;
  }
}

import { writeSavePort } from "@wasmoffice/web-core/save-port";
import { streamSave, writeStreamSave } from "@wasmoffice/wasm/range-session";
import type { PptxSession } from "../core/pptx.js";
import { openedPptx } from "./file.js";
import { readExternalMedia } from "./external-media.js";

const memorySaveBytes = 32 * 1024 * 1024;

function saveSource(session: PptxSession, revision: number) {
  const opened = openedPptx(session);
  return {
    stream: {
      beginStream: () => session.beginStream(revision),
      pullStream: () => session.pullStream(),
      cancelStream: () => session.cancelStream(),
      supplyRange: (bytes: Uint8Array) => session.supplyRange(bytes),
    },
    source: opened?.raw,
  };
}

/** Packages up to 32 MiB stay in memory. Larger packages are streamed to the host. */
export function savePptxBytes(
  session: PptxSession,
  revision: number,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const { stream, source } = saveSource(session, revision);
  return streamSave(stream, source, signal, {
    maxBytes: memorySaveBytes,
    readHost: readExternalMedia,
  });
}

export async function savePptxToPort(
  session: PptxSession,
  revision: number,
  port: MessagePort,
  signal?: AbortSignal,
): Promise<void> {
  const { stream, source } = saveSource(session, revision);
  await writeSavePort(port, signal, (emit, saveSignal) =>
    writeStreamSave(stream, source, emit, saveSignal, readExternalMedia),
  );
}

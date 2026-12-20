import { writeStreamSave } from "@wasmoffice/wasm/range-session";
import { blobRangeSource } from "@wasmoffice/wasm/range-source";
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
    // The coalesced reader retains every byte. A save must not keep the package.
    source: opened ? blobRangeSource(opened.file) : undefined,
  };
}

/** Packages up to 32 MiB stay in memory. Larger packages are streamed to the host. */
export async function savePptxBytes(
  session: PptxSession,
  revision: number,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const { stream, source } = saveSource(session, revision);
  const parts: Uint8Array[] = [];
  let total = 0;
  await writeStreamSave(
    stream,
    source,
    (chunk) => {
      const copy = chunk.slice();
      total += copy.byteLength;
      if (total > memorySaveBytes)
        throw new Error("Package exceeds the in-memory save");
      parts.push(copy);
    },
    signal,
    readExternalMedia,
  );
  const out = new Uint8Array(total);
  let at = 0;
  for (const part of parts) {
    out.set(part, at);
    at += part.byteLength;
  }
  return out;
}

export async function savePptxToPort(
  session: PptxSession,
  revision: number,
  port: MessagePort,
  signal?: AbortSignal,
): Promise<void> {
  const { stream, source } = saveSource(session, revision);
  let pending: (() => void) | undefined;
  let cancelled = signal?.aborted ?? false;
  const wake = () => {
    pending?.();
    pending = undefined;
  };
  const abort = () => {
    cancelled = true;
    wake();
  };
  const onMessage = (event: MessageEvent<unknown>) => {
    const data = event.data;
    if (
      data !== null &&
      typeof data === "object" &&
      "cancel" in data &&
      data.cancel
    )
      cancelled = true;
    wake();
  };
  signal?.addEventListener("abort", abort, { once: true });
  port.addEventListener("message", onMessage);
  port.start();
  const ack = () =>
    new Promise<void>((resolve) => {
      if (cancelled) resolve();
      else pending = resolve;
    });
  try {
    await writeStreamSave(
      stream,
      source,
      async (chunk) => {
        if (cancelled || signal?.aborted)
          throw new DOMException("Save was cancelled", "AbortError");
        const copy = chunk.slice();
        port.postMessage(copy, [copy.buffer]);
        await ack();
        if (cancelled || signal?.aborted)
          throw new DOMException("Save was cancelled", "AbortError");
      },
      signal,
      readExternalMedia,
    );
    port.postMessage({ done: true });
  } catch (error) {
    port.postMessage({
      error: error instanceof Error ? error.message : String(error),
    });
    throw error;
  } finally {
    signal?.removeEventListener("abort", abort);
    port.removeEventListener("message", onMessage);
    port.close();
  }
}

/** Send each block only when the receiver has acknowledged the preceding block. */
export async function writeSavePort(
  port: MessagePort,
  signal: AbortSignal | undefined,
  write: (emit: (chunk: Uint8Array) => Promise<void>) => Promise<void>,
): Promise<void> {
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
    await write(async (chunk) => {
      if (cancelled || signal?.aborted)
        throw new DOMException("Save was cancelled", "AbortError");
      const copy = chunk.slice();
      port.postMessage(copy, [copy.buffer]);
      await ack();
      if (cancelled || signal?.aborted)
        throw new DOMException("Save was cancelled", "AbortError");
    });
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

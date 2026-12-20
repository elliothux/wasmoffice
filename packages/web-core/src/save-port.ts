/** Send each block only when the receiver has acknowledged the preceding block. */
export async function writeSavePort(
  port: MessagePort,
  signal: AbortSignal | undefined,
  write: (
    emit: (chunk: Uint8Array) => Promise<void>,
    signal: AbortSignal,
  ) => Promise<void>,
): Promise<void> {
  let pending: (() => void) | undefined;
  const controller = new AbortController();
  const wake = () => {
    pending?.();
    pending = undefined;
  };
  const abort = () => {
    controller.abort(signal?.reason);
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
      abort();
    wake();
  };
  signal?.addEventListener("abort", abort, { once: true });
  if (signal?.aborted) abort();
  port.addEventListener("message", onMessage);
  port.start();
  const ack = () =>
    new Promise<void>((resolve) => {
      if (controller.signal.aborted) resolve();
      else pending = resolve;
    });
  try {
    await write(async (chunk) => {
      controller.signal.throwIfAborted();
      const copy = chunk.slice();
      port.postMessage(copy, [copy.buffer]);
      await ack();
      controller.signal.throwIfAborted();
    }, controller.signal);
    controller.signal.throwIfAborted();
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

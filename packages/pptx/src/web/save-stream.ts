/** The next read acknowledges the previous chunk after the sink has written it. */
export function openSaveStream(
  request: (port: MessagePort) => Promise<unknown>,
): ReadableStream<Uint8Array> {
  const channel = new MessageChannel();
  const port = channel.port1;
  let stopped = false;
  let done: Promise<unknown> | undefined;
  let fail: (error: unknown) => void;
  let settleRead: (() => void) | undefined;
  return new ReadableStream(
    {
      start(controller) {
        fail = (error: unknown) => {
          if (stopped) return;
          stopped = true;
          port.close();
          controller.error(error);
          settleRead?.();
        };
        port.onmessage = (event: MessageEvent<unknown>) => {
          const message = event.data;
          if (message instanceof Uint8Array) {
            controller.enqueue(message);
            settleRead?.();
          } else if (
            message !== null &&
            typeof message === "object" &&
            "done" in message &&
            message.done === true
          ) {
            void done?.then(() => {
              if (stopped) return;
              stopped = true;
              port.close();
              controller.close();
              settleRead?.();
            }, fail);
          } else {
            fail(
              new Error(
                message !== null &&
                  typeof message === "object" &&
                  "error" in message
                  ? String(message.error)
                  : "Invalid save stream response",
              ),
            );
          }
        };
      },
      pull() {
        return new Promise<void>((resolve) => {
          settleRead = resolve;
          if (done) port.postMessage({ ack: true });
          else {
            done = request(channel.port2);
            void done.catch(fail);
          }
        });
      },
      cancel() {
        stopped = true;
        if (done) port.postMessage({ cancel: true });
        else channel.port2.close();
        port.close();
        settleRead?.();
      },
    },
    { highWaterMark: 0 },
  );
}

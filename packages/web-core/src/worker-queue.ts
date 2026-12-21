import { cancelledResponse, type Request, type Response } from "./protocol.js";

interface Entry<Operation> {
  request: Request<Operation>;
  abort: AbortController;
  cancelled: boolean;
}

export const workerYield = Symbol("foreground work");

/** The queue owns command order within one Worker document. */
export class WorkerQueue<Operation> {
  private readonly interactive: Entry<Operation>[] = [];
  private readonly viewport = new Map<string, Entry<Operation>>();
  private readonly background: Entry<Operation>[] = [];
  private active: Entry<Operation> | undefined;
  private scheduled = false;
  private readonly channel =
    typeof MessageChannel === "function" ? new MessageChannel() : undefined;

  constructor(
    private readonly run: (
      request: Request<Operation>,
      signal: AbortSignal,
    ) => Promise<void>,
    private readonly respond: (response: Response) => void,
  ) {
    if (this.channel) {
      this.channel.port1.onmessage = () => {
        this.scheduled = false;
        void this.drain();
      };
      for (const port of [this.channel.port1, this.channel.port2]) {
        if ("unref" in port && typeof port.unref === "function") port.unref();
      }
    }
  }

  push(request: Request<Operation>): void {
    const entry = { request, abort: new AbortController(), cancelled: false };
    if (
      request.lane !== "background" &&
      this.active?.request.lane === "background"
    )
      this.active.abort.abort(workerYield);
    switch (request.lane) {
      case "viewport": {
        const key = request.coalesce ?? "viewport";
        const replaced = this.viewport.get(key);
        if (replaced) this.respond(cancelledResponse(replaced.request.id));
        const active = this.active;
        if (
          active?.request.lane === "viewport" &&
          (active.request.coalesce ?? "viewport") === key
        )
          active.abort.abort();
        this.viewport.set(key, entry);
        break;
      }
      case "background":
        this.background.push(entry);
        break;
      default:
        this.interactive.push(entry);
    }
    this.schedule();
  }

  cancel(id: number): void {
    if (this.active?.request.id === id) {
      this.active.cancelled = true;
      this.active.abort.abort();
      return;
    }
    for (const lane of [this.background, this.interactive]) {
      const index = lane.findIndex(({ request }) => request.id === id);
      if (index < 0) continue;
      lane.splice(index, 1);
      this.respond(cancelledResponse(id));
      return;
    }
    for (const [key, entry] of this.viewport) {
      if (entry.request.id !== id) continue;
      this.viewport.delete(key);
      this.respond(cancelledResponse(id));
      return;
    }
  }

  private schedule(): void {
    if (this.active || this.scheduled) return;
    this.scheduled = true;
    // Yield a macrotask so already posted messages can supersede a viewport or
    // cancel background work before the next synchronous Wasm entry.
    if (this.channel) {
      this.channel.port2.postMessage(null);
      return;
    }
    setTimeout(() => {
      this.scheduled = false;
      void this.drain();
    }, 0);
  }

  private async drain(): Promise<void> {
    let entry = this.interactive.shift();
    if (!entry) {
      const viewport = this.viewport.entries().next();
      if (!viewport.done) {
        const [key, queued] = viewport.value;
        this.viewport.delete(key);
        entry = queued;
      }
    }
    entry ??= this.background.shift();
    if (!entry) return;
    this.active = entry;
    try {
      await this.run(entry.request, entry.abort.signal);
    } finally {
      if (entry.abort.signal.reason === workerYield) {
        if (entry.cancelled) this.respond(cancelledResponse(entry.request.id));
        else
          this.background.unshift({ ...entry, abort: new AbortController() });
      }
      this.active = undefined;
      if (
        this.interactive.length ||
        this.viewport.size ||
        this.background.length
      )
        this.schedule();
    }
  }
}

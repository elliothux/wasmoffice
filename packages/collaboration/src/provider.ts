import { CollaborationError } from "./protocol.js";
import {
  WS_OPEN_STATE,
  cancelTimeout,
  createWebSocketClient,
  raceWithAbort,
  scheduleTimeout,
  type RuntimeWebSocket,
  type TimerHandle,
} from "./runtime.js";
import type {
  BackoffOptions,
  CollaborationProvider,
  CollaborationProviderEvent,
  CollaborationProviderEventHandler,
  ProviderConnectOptions,
} from "./types.js";

export const DEFAULT_WS_HIGH_WATER_MARK = 1_048_576;
export const DEFAULT_WS_LOW_WATER_MARK = 262_144;
export const DEFAULT_BACKOFF_BASE_MS = 250;
export const DEFAULT_BACKOFF_MAX_MS = 15_000;
export const DEFAULT_BACKOFF_JITTER_RATIO = 0.25;

export function isAuthFailureClose(
  code: number | undefined,
  reason: string | undefined,
): boolean {
  if (code === 4401 || code === 4403) {
    return true;
  }
  if (code === 1008 && reason !== undefined) {
    const lower = reason.toLowerCase();
    return (
      lower.includes("auth") ||
      lower.includes("unauthorized") ||
      lower.includes("forbidden") ||
      lower.includes("token") ||
      lower.includes("revoked")
    );
  }
  return false;
}

export function computeBackoffDelay(
  attempt: number,
  options?: BackoffOptions,
  randomFn: () => number = Math.random,
): number {
  const baseMs = Math.max(10, options?.baseMs ?? DEFAULT_BACKOFF_BASE_MS);
  const maxMs = Math.max(baseMs, options?.maxMs ?? DEFAULT_BACKOFF_MAX_MS);
  const jitterRatio = Math.min(
    1,
    Math.max(0, options?.jitterRatio ?? DEFAULT_BACKOFF_JITTER_RATIO),
  );
  const exp = Math.min(30, Math.max(0, attempt));
  const capped = Math.min(maxMs, baseMs * 2 ** exp);
  const r = Math.min(1, Math.max(0, randomFn()));
  const jitter = (r * 2 - 1) * jitterRatio * capped;
  return Math.max(10, Math.min(maxMs, Math.round(capped + jitter)));
}

export interface WebSocketProviderOptions {
  readonly url: string;
  readonly protocols?: readonly string[] | undefined;
  readonly highWaterMarkBytes?: number | undefined;
  readonly lowWaterMarkBytes?: number | undefined;
  readonly drainPollMs?: number | undefined;
}

function appendTokenQuery(
  url: string,
  documentId: string,
  token: string,
): string {
  const sep = url.includes("?") ? "&" : "?";
  return `${url}${sep}documentId=${encodeURIComponent(documentId)}&token=${encodeURIComponent(token)}`;
}

/**
 * Default transport backed by globalThis.WebSocket. Enforces connection-generation
 * callback guards, bufferedAmount backpressure with drain notifications, and auth
 * close-code detection.
 */
export function createWebSocketProvider(
  options: WebSocketProviderOptions,
): CollaborationProvider {
  const highWater = options.highWaterMarkBytes ?? DEFAULT_WS_HIGH_WATER_MARK;
  const lowWater = Math.min(
    highWater,
    options.lowWaterMarkBytes ?? DEFAULT_WS_LOW_WATER_MARK,
  );
  const drainPollMs = Math.max(5, options.drainPollMs ?? 25);

  const handlers = new Set<CollaborationProviderEventHandler>();
  let socket: RuntimeWebSocket | null = null;
  let connGen = 0;
  let backpressured = false;
  let drainTimer: TimerHandle | null = null;

  const emit = (event: CollaborationProviderEvent): void => {
    for (const handler of Array.from(handlers)) {
      handler(event);
    }
  };

  const clearDrainTimer = (): void => {
    cancelTimeout(drainTimer);
    drainTimer = null;
  };

  const scheduleDrainCheck = (gen: number): void => {
    if (drainTimer !== null || gen !== connGen || socket === null) {
      return;
    }
    drainTimer = scheduleTimeout(() => {
      drainTimer = null;
      if (gen !== connGen || socket === null) {
        return;
      }
      if (socket.readyState !== WS_OPEN_STATE) {
        backpressured = false;
        return;
      }
      if (socket.bufferedAmount <= lowWater) {
        backpressured = false;
        emit({ type: "drain" });
      } else {
        scheduleDrainCheck(gen);
      }
    }, drainPollMs);
  };

  const closeCurrentSocket = (code?: number, reason?: string): void => {
    clearDrainTimer();
    backpressured = false;
    const prev = socket;
    socket = null;
    if (prev !== null) {
      prev.onopen = null;
      prev.onmessage = null;
      prev.onerror = null;
      prev.onclose = null;
      try {
        prev.close(code, reason);
      } catch {
        // Ignore close errors on already-closed sockets.
      }
    }
  };

  return {
    async connect(connectOptions: ProviderConnectOptions): Promise<void> {
      connGen += 1;
      const myGen = connGen;
      closeCurrentSocket(1000, "reconnect");

      const fullUrl = appendTokenQuery(
        options.url,
        connectOptions.documentId,
        connectOptions.token,
      );
      const ws = createWebSocketClient(fullUrl, options.protocols);
      ws.binaryType = "arraybuffer";
      socket = ws;

      const openPromise = new Promise<void>((resolve, reject) => {
        let settled = false;

        ws.onopen = (): void => {
          if (myGen !== connGen) {
            return;
          }
          if (!settled) {
            settled = true;
            resolve();
          }
          emit({ type: "open" });
        };

        ws.onmessage = (event): void => {
          if (myGen !== connGen) {
            return;
          }
          const data = event.data;
          if (data instanceof ArrayBuffer) {
            emit({ type: "message", frame: new Uint8Array(data) });
          } else if (data instanceof Uint8Array) {
            emit({ type: "message", frame: data.slice() });
          } else {
            emit({
              type: "error",
              error: new CollaborationError(
                "unsupported",
                "WebSocket received non-binary frame; expected WOCB ArrayBuffer",
              ),
            });
          }
        };

        ws.onerror = (): void => {
          if (myGen !== connGen) {
            return;
          }
          const err = new CollaborationError(
            "storage-unavailable",
            "WebSocket transport error",
            {
              retryable: true,
            },
          );
          emit({ type: "error", error: err });
        };

        ws.onclose = (event): void => {
          if (myGen !== connGen) {
            return;
          }
          clearDrainTimer();
          backpressured = false;
          socket = null;
          const authFailed = isAuthFailureClose(event.code, event.reason);
          if (!settled) {
            settled = true;
            reject(
              new CollaborationError(
                authFailed ? "forbidden" : "storage-unavailable",
                event.reason || `WebSocket closed (${event.code})`,
                { retryable: !authFailed },
              ),
            );
          }
          emit({
            type: "close",
            code: event.code,
            reason: event.reason,
            authFailed,
          });
        };
      });

      await raceWithAbort(openPromise, connectOptions.signal);
    },

    send(frame: Uint8Array): boolean {
      const ws = socket;
      if (ws === null || ws.readyState !== WS_OPEN_STATE) {
        return false;
      }
      if (backpressured || ws.bufferedAmount + frame.byteLength > highWater) {
        backpressured = true;
        scheduleDrainCheck(connGen);
        return false;
      }
      try {
        ws.send(frame);
        return true;
      } catch {
        return false;
      }
    },

    onEvent(handler: CollaborationProviderEventHandler): () => void {
      handlers.add(handler);
      return () => {
        handlers.delete(handler);
      };
    },

    async close(reason?: string): Promise<void> {
      connGen += 1;
      closeCurrentSocket(1000, reason ?? "client-close");
    },
  };
}

export interface ManagedTransportCallbacks {
  readonly onOpen: (connGen: number) => void;
  readonly onMessage: (frame: Uint8Array, connGen: number) => void;
  readonly onDrain: (connGen: number) => void;
  readonly onClose: (
    info: {
      readonly code?: number | undefined;
      readonly reason?: string | undefined;
      readonly authFailed: boolean;
    },
    connGen: number,
  ) => void;
  readonly onError: (error: Error, connGen: number) => void;
}

/**
 * Wraps a CollaborationProvider with strict connection-generation filtering
 * so callbacks from superseded connections can never mutate current room state.
 */
export class ManagedTransport {
  readonly #provider: CollaborationProvider;
  readonly #callbacks: ManagedTransportCallbacks;
  #connGen = 0;
  #activeUnsubscribe: (() => void) | null = null;
  #open = false;
  #disposed = false;

  constructor(
    provider: CollaborationProvider,
    callbacks: ManagedTransportCallbacks,
  ) {
    this.#provider = provider;
    this.#callbacks = callbacks;
  }

  get connectionGeneration(): number {
    return this.#connGen;
  }

  get isOpen(): boolean {
    return this.#open && !this.#disposed;
  }

  async connect(options: ProviderConnectOptions): Promise<number> {
    if (this.#disposed) {
      throw new CollaborationError("forbidden", "Transport is disposed", {
        retryable: false,
      });
    }
    this.#connGen += 1;
    const myGen = this.#connGen;
    this.#open = false;

    if (this.#activeUnsubscribe !== null) {
      this.#activeUnsubscribe();
      this.#activeUnsubscribe = null;
    }

    const unsub = this.#provider.onEvent((event) => {
      if (this.#disposed || myGen !== this.#connGen) {
        return;
      }
      switch (event.type) {
        case "open":
          this.#open = true;
          this.#callbacks.onOpen(myGen);
          break;
        case "message":
          this.#callbacks.onMessage(event.frame, myGen);
          break;
        case "drain":
          this.#callbacks.onDrain(myGen);
          break;
        case "close": {
          this.#open = false;
          const authFailed =
            event.authFailed === true ||
            isAuthFailureClose(event.code, event.reason);
          this.#callbacks.onClose(
            {
              code: event.code,
              reason: event.reason,
              authFailed,
            },
            myGen,
          );
          break;
        }
        case "error":
          this.#callbacks.onError(event.error, myGen);
          break;
      }
    });
    this.#activeUnsubscribe = unsub;

    try {
      await this.#provider.connect(options);
      if (myGen === this.#connGen && !this.#disposed) {
        this.#open = true;
      }
      return myGen;
    } catch (error) {
      if (myGen === this.#connGen) {
        this.#open = false;
      }
      throw error;
    }
  }

  /**
   * Sends a WOCB frame. Ownership transfers ONLY when this returns true.
   * For backpressured TX frames, the caller keeps the record in its pending log
   * and re-encodes on drain or reconnect.
   */
  sendFrame(frame: Uint8Array): boolean {
    if (this.#disposed || !this.#open) {
      return false;
    }
    return this.#provider.send(frame);
  }

  async close(reason?: string): Promise<void> {
    this.#connGen += 1;
    this.#open = false;
    if (this.#activeUnsubscribe !== null) {
      this.#activeUnsubscribe();
      this.#activeUnsubscribe = null;
    }
    await this.#provider.close(reason);
  }

  async dispose(): Promise<void> {
    if (this.#disposed) {
      return;
    }
    this.#disposed = true;
    await this.close("dispose");
  }
}

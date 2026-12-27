import { useCallback, useEffect, useSyncExternalStore } from "react";
import type { LiveSessionSnapshot, LiveSseEvent } from "../live-protocol.js";
import { resolveApiBase } from "./dsh-client-types.js";

export type LiveConnectionState =
  "idle" | "connecting" | "live" | "reconnecting";

export interface LiveStoreState {
  readonly snapshot: LiveSessionSnapshot | undefined;
  readonly connection: LiveConnectionState;
}

const RECONNECT_DELAYS_MS: readonly number[] = [1_000, 2_000, 5_000, 10_000];

const IDLE_STATE: LiveStoreState = Object.freeze({
  snapshot: undefined,
  connection: "idle",
});

interface SessionStoreEntry {
  readonly sessionId: string;
  state: LiveStoreState;
  readonly listeners: Set<() => void>;
  source: EventSource | null;
  retryTimer: number | null;
  retryAttempt: number;
  fetchAbort: AbortController | null;
}

const entries = new Map<string, SessionStoreEntry>();

function notify(entry: SessionStoreEntry): void {
  for (const listener of entry.listeners) {
    listener();
  }
}

function setEntryState(entry: SessionStoreEntry, next: LiveStoreState): void {
  entry.state = next;
  notify(entry);
}

function clearRetry(entry: SessionStoreEntry): void {
  if (entry.retryTimer !== null) {
    window.clearTimeout(entry.retryTimer);
    entry.retryTimer = null;
  }
}

function closeStream(entry: SessionStoreEntry): void {
  clearRetry(entry);
  entry.fetchAbort?.abort();
  entry.fetchAbort = null;
  if (entry.source) {
    entry.source.close();
    entry.source = null;
  }
}

async function fetchSnapshot(entry: SessionStoreEntry): Promise<void> {
  if (typeof fetch === "undefined") return;
  entry.fetchAbort?.abort();
  const controller = new AbortController();
  entry.fetchAbort = controller;
  const url = `${resolveApiBase()}/state?sessionId=${encodeURIComponent(entry.sessionId)}`;
  try {
    const res = await fetch(url, {
      cache: "no-store",
      signal: controller.signal,
    });
    if (!res.ok) return;
    const snapshot = (await res.json()) as LiveSessionSnapshot;
    if (entry.listeners.size === 0 || controller.signal.aborted) return;
    setEntryState(entry, {
      snapshot,
      connection:
        entry.source?.readyState === 1 ? "live" : entry.state.connection,
    });
  } catch {
    /* Transient network error; SSE retry loop will recover. */
  } finally {
    if (entry.fetchAbort === controller) {
      entry.fetchAbort = null;
    }
  }
}

function handleSseMessage(entry: SessionStoreEntry, raw: string): void {
  try {
    const event = JSON.parse(raw) as LiveSseEvent;
    if (
      event.type === "snapshot" ||
      event.type === "state" ||
      event.type === "document_updated"
    ) {
      entry.retryAttempt = 0;
      setEntryState(entry, {
        snapshot: event.snapshot,
        connection: "live",
      });
    }
  } catch {
    /* Ignore malformed SSE payloads. */
  }
}

function scheduleReconnect(entry: SessionStoreEntry): void {
  if (entry.listeners.size === 0 || entry.retryTimer !== null) return;
  const delay =
    RECONNECT_DELAYS_MS[
      Math.min(entry.retryAttempt, RECONNECT_DELAYS_MS.length - 1)
    ] ?? 10_000;
  entry.retryAttempt += 1;
  setEntryState(entry, {
    snapshot: entry.state.snapshot,
    connection: "reconnecting",
  });
  entry.retryTimer = window.setTimeout(() => {
    entry.retryTimer = null;
    if (entry.listeners.size > 0) connectStream(entry);
  }, delay);
}

function connectStream(entry: SessionStoreEntry): void {
  if (entry.listeners.size === 0 || typeof EventSource === "undefined") return;
  if (entry.source) {
    entry.source.close();
    entry.source = null;
  }
  clearRetry(entry);
  setEntryState(entry, {
    snapshot: entry.state.snapshot,
    connection: entry.retryAttempt > 0 ? "reconnecting" : "connecting",
  });
  const url = `${resolveApiBase()}/events?sessionId=${encodeURIComponent(entry.sessionId)}`;
  const source = new EventSource(url);
  entry.source = source;

  const onEvent = (ev: MessageEvent<string>) => {
    handleSseMessage(entry, ev.data);
  };
  source.addEventListener("snapshot", onEvent);
  source.addEventListener("state", onEvent);
  source.addEventListener("document_updated", onEvent);
  source.onopen = () => {
    if (entry.source !== source) return;
    entry.retryAttempt = 0;
    setEntryState(entry, {
      snapshot: entry.state.snapshot,
      connection: "live",
    });
  };
  source.onerror = () => {
    if (entry.source !== source) return;
    source.close();
    entry.source = null;
    scheduleReconnect(entry);
  };
}

function getEntry(sessionId: string): SessionStoreEntry {
  let entry = entries.get(sessionId);
  if (!entry) {
    entry = {
      sessionId,
      state: IDLE_STATE,
      listeners: new Set(),
      source: null,
      retryTimer: null,
      retryAttempt: 0,
      fetchAbort: null,
    };
    entries.set(sessionId, entry);
  }
  return entry;
}

/** Subscribe to live WasmOffice host state and SSE updates for one DSH session. */
export function useWasmOfficeLive(
  sessionId: string | undefined,
): LiveStoreState & {
  readonly refresh: () => void;
} {
  const subscribe = useCallback(
    (onStoreChange: () => void) => {
      if (!sessionId) return () => {};
      const entry = getEntry(sessionId);
      entry.listeners.add(onStoreChange);
      if (entry.listeners.size === 1) {
        void fetchSnapshot(entry);
        connectStream(entry);
      }
      return () => {
        entry.listeners.delete(onStoreChange);
        if (entry.listeners.size === 0) {
          closeStream(entry);
        }
      };
    },
    [sessionId],
  );

  const getSnapshot = useCallback(() => {
    if (!sessionId) return IDLE_STATE;
    return entries.get(sessionId)?.state ?? IDLE_STATE;
  }, [sessionId]);

  const state = useSyncExternalStore(subscribe, getSnapshot, () => IDLE_STATE);

  const refresh = useCallback(() => {
    if (!sessionId) return;
    void fetchSnapshot(getEntry(sessionId));
  }, [sessionId]);

  useEffect(() => {
    if (!sessionId) return;
    const onVisibility = () => {
      if (document.visibilityState === "visible") {
        const entry = entries.get(sessionId);
        if (entry && entry.listeners.size > 0 && !entry.source) {
          void fetchSnapshot(entry);
          connectStream(entry);
        }
      }
    };
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [sessionId]);

  return {
    snapshot: state.snapshot,
    connection: state.connection,
    refresh,
  };
}

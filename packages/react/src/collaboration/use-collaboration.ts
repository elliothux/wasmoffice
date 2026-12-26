import { useCallback, useSyncExternalStore } from "react";
import type {
  CollaborationRoomEvent,
  CollaborationRoomLike,
  CollaborationSnapshot,
} from "./types.js";

const EMPTY_PEERS = Object.freeze([]);
const EMPTY_CONFLICTS = Object.freeze([]);
const EMPTY_BRANCHES = Object.freeze([]);
const EMPTY_CAPABILITIES = Object.freeze([]);

/** Cached stable disconnected snapshot returned during SSR or when no room is bound. */
export const DISCONNECTED_COLLABORATION_SNAPSHOT: CollaborationSnapshot =
  Object.freeze({
    connectionState: "disconnected",
    documentId: "",
    tenantId: "",
    generation: 0n,
    capabilities: EMPTY_CAPABILITIES,
    readOnly: true,
    pendingCount: 0,
    pendingBytes: 0,
    localRevision: 0,
    journalSeq: 0n,
    serverSeq: 0n,
    savedSeq: 0n,
    peers: EMPTY_PEERS,
    overflowPeerCount: 0,
    conflicts: EMPTY_CONFLICTS,
    branches: EMPTY_BRANCHES,
    followingReplicaId: null,
    error: null,
    sharePresence: false,
  });

const ROOM_EVENTS: readonly CollaborationRoomEvent[] = [
  "status",
  "presence",
  "conflict",
  "error",
  "save",
  "remoteCommit",
];

const noopUnsubscribe = (): void => {};

function getServerDisconnectedSnapshot(): CollaborationSnapshot {
  return DISCONNECTED_COLLABORATION_SNAPSHOT;
}

/**
 * Subscribe to a host-owned collaboration room handle safely under React 19
 * StrictMode and SSR. Never connects, disconnects, or disposes the room.
 */
export function useCollaboration(
  room: CollaborationRoomLike | null | undefined,
): CollaborationSnapshot {
  const subscribe = useCallback(
    (onStoreChange: () => void): (() => void) => {
      if (!room) return noopUnsubscribe;
      let active = true;
      const notify = () => {
        if (active) onStoreChange();
      };
      const unsubscribers = ROOM_EVENTS.map((event) => room.on(event, notify));
      return () => {
        if (!active) return;
        active = false;
        for (const unsubscribe of unsubscribers) {
          unsubscribe();
        }
      };
    },
    [room],
  );

  const getSnapshot = useCallback((): CollaborationSnapshot => {
    return room ? room.getSnapshot() : DISCONNECTED_COLLABORATION_SNAPSHOT;
  }, [room]);

  return useSyncExternalStore(
    subscribe,
    getSnapshot,
    getServerDisconnectedSnapshot,
  );
}

import type { Readable } from "svelte/store";
import {
  DISCONNECTED_COLLABORATION_SNAPSHOT,
  type CollaborationRoomEvent,
  type CollaborationRoomLike,
  type CollaborationSnapshot,
} from "@wasmoffice/react/collaboration";

const ROOM_EVENTS: readonly CollaborationRoomEvent[] = [
  "status",
  "presence",
  "conflict",
  "error",
  "save",
  "remoteCommit",
];

export interface CollaborationSnapshotStore extends Readable<CollaborationSnapshot> {
  getSnapshot(): CollaborationSnapshot;
}

/**
 * Expose a host-owned collaboration room handle as a Svelte readable store (`$snapshot`).
 * Never connects, disconnects, or disposes the room.
 */
export function useCollaboration(
  room: CollaborationRoomLike | null | undefined,
): CollaborationSnapshotStore {
  return {
    getSnapshot: () =>
      room ? room.getSnapshot() : DISCONNECTED_COLLABORATION_SNAPSHOT,
    subscribe(run) {
      if (!room) {
        run(DISCONNECTED_COLLABORATION_SNAPSHOT);
        return () => {};
      }
      let active = true;
      const notify = () => {
        if (active) run(room.getSnapshot());
      };
      notify();
      const unsubscribers = ROOM_EVENTS.map((event) => room.on(event, notify));
      return () => {
        if (!active) return;
        active = false;
        for (const unsubscribe of unsubscribers) {
          unsubscribe();
        }
      };
    },
  };
}

import { createEffect, createSignal, onCleanup, type Accessor } from "solid-js";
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

function resolveRoom(
  input:
    | CollaborationRoomLike
    | null
    | undefined
    | Accessor<CollaborationRoomLike | null | undefined>,
): CollaborationRoomLike | null | undefined {
  return typeof input === "function" ? input() : input;
}

/**
 * Subscribe to a host-owned collaboration room handle as a Solid `Accessor`.
 * Never connects, disconnects, or disposes the room.
 */
export function useCollaboration(
  room:
    | CollaborationRoomLike
    | null
    | undefined
    | Accessor<CollaborationRoomLike | null | undefined>,
): Accessor<CollaborationSnapshot> {
  const initial = resolveRoom(room);
  const [snapshot, setSnapshot] = createSignal<CollaborationSnapshot>(
    initial ? initial.getSnapshot() : DISCONNECTED_COLLABORATION_SNAPSHOT,
  );

  createEffect(() => {
    const activeRoom = resolveRoom(room);
    if (!activeRoom) {
      setSnapshot(DISCONNECTED_COLLABORATION_SNAPSHOT);
      return;
    }
    let alive = true;
    const sync = () => {
      if (alive) setSnapshot(activeRoom.getSnapshot());
    };
    sync();
    const unsubscribers = ROOM_EVENTS.map((event) =>
      activeRoom.on(event, sync),
    );
    onCleanup(() => {
      if (!alive) return;
      alive = false;
      for (const unsubscribe of unsubscribers) {
        unsubscribe();
      }
    });
  });

  return snapshot;
}

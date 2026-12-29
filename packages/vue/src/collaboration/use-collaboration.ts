import {
  readonly,
  shallowRef,
  toValue,
  watchEffect,
  type MaybeRefOrGetter,
  type ShallowRef,
} from "vue";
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

/**
 * Subscribe to a host-owned collaboration room handle inside Vue 3 reactivity.
 * Never connects, disconnects, or disposes the room.
 */
export function useCollaboration(
  room: MaybeRefOrGetter<CollaborationRoomLike | null | undefined>,
): Readonly<ShallowRef<CollaborationSnapshot>> {
  const initial = toValue(room);
  const snapshot = shallowRef<CollaborationSnapshot>(
    initial ? initial.getSnapshot() : DISCONNECTED_COLLABORATION_SNAPSHOT,
  );

  watchEffect((onCleanup) => {
    const activeRoom = toValue(room);
    if (!activeRoom) {
      snapshot.value = DISCONNECTED_COLLABORATION_SNAPSHOT;
      return;
    }
    let alive = true;
    const sync = () => {
      if (alive) snapshot.value = activeRoom.getSnapshot();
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

  return readonly(snapshot);
}

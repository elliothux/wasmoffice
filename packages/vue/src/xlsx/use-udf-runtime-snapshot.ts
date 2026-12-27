import {
  readonly,
  shallowRef,
  toValue,
  watchEffect,
  type MaybeRefOrGetter,
  type ShallowRef,
} from "vue";
import type { UdfRuntimeSnapshot } from "@wasmoffice/web-core/udf-runtime";

export interface UdfSnapshotSource {
  getSnapshot(): UdfRuntimeSnapshot;
  subscribe(listener: () => void): () => void;
}

/** Subscribes Vue components to live `UdfRuntime` evaluation and cache state snapshots. */
export function useUdfRuntimeSnapshot(
  source: MaybeRefOrGetter<UdfSnapshotSource>,
): Readonly<ShallowRef<UdfRuntimeSnapshot>> {
  const snapshot = shallowRef<UdfRuntimeSnapshot>(
    toValue(source).getSnapshot(),
  );

  watchEffect((onCleanup) => {
    const active = toValue(source);
    let alive = true;
    const sync = () => {
      if (alive) snapshot.value = active.getSnapshot();
    };
    sync();
    const unsubscribe = active.subscribe(sync);
    onCleanup(() => {
      if (!alive) return;
      alive = false;
      unsubscribe();
    });
  });

  return readonly(snapshot);
}

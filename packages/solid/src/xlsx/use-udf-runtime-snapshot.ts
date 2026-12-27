import { createEffect, createSignal, onCleanup, type Accessor } from "solid-js";
import type { UdfRuntimeSnapshot } from "@wasmoffice/web-core/udf-runtime";

export interface UdfSnapshotSource {
  getSnapshot(): UdfRuntimeSnapshot;
  subscribe(listener: () => void): () => void;
}

function resolveSource(
  input: UdfSnapshotSource | Accessor<UdfSnapshotSource>,
): UdfSnapshotSource {
  return typeof input === "function" ? input() : input;
}

/** Subscribes Solid components to live `UdfRuntime` evaluation and cache state snapshots. */
export function useUdfRuntimeSnapshot(
  source: UdfSnapshotSource | Accessor<UdfSnapshotSource>,
): Accessor<UdfRuntimeSnapshot> {
  const [snapshot, setSnapshot] = createSignal<UdfRuntimeSnapshot>(
    resolveSource(source).getSnapshot(),
  );

  createEffect(() => {
    const active = resolveSource(source);
    let alive = true;
    const sync = () => {
      if (alive) setSnapshot(active.getSnapshot());
    };
    sync();
    const unsubscribe = active.subscribe(sync);
    onCleanup(() => {
      if (!alive) return;
      alive = false;
      unsubscribe();
    });
  });

  return snapshot;
}

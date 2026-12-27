import type { Readable } from "svelte/store";
import type { UdfRuntimeSnapshot } from "@wasmoffice/web-core/udf-runtime";

export interface UdfSnapshotSource {
  getSnapshot(): UdfRuntimeSnapshot;
  subscribe(listener: () => void): () => void;
}

export interface UdfSnapshotStore extends Readable<UdfRuntimeSnapshot> {
  getSnapshot(): UdfRuntimeSnapshot;
}

/** Exposes live `UdfRuntime` snapshots as a Svelte readable store (`$snapshot`). */
export function useUdfRuntimeSnapshot(
  source: UdfSnapshotSource,
): UdfSnapshotStore {
  return {
    getSnapshot: () => source.getSnapshot(),
    subscribe(run) {
      run(source.getSnapshot());
      return source.subscribe(() => {
        run(source.getSnapshot());
      });
    },
  };
}

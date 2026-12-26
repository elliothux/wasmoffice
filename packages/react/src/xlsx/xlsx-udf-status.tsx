import { useSyncExternalStore } from "react";
import type {
  UdfCacheState,
  UdfRuntimeSnapshot,
} from "@wasmoffice/web-core/udf-runtime";

export interface UdfSnapshotSource {
  getSnapshot(): UdfRuntimeSnapshot;
  subscribe(listener: () => void): () => void;
}

export interface XlsxUdfStatusProps {
  readonly snapshot: UdfRuntimeSnapshot;
  readonly onCancel?: (() => void) | undefined;
  readonly label?: string | undefined;
  readonly className?: string | undefined;
}

const cacheStateLabels: Readonly<Record<UdfCacheState, string>> = {
  "valid-cache": "Valid cache",
  "stale-cache": "Stale cache",
  uncalculated: "Uncalculated",
};

/** Subscribes React components to live `UdfRuntime` evaluation and cache state snapshots. */
export function useUdfRuntimeSnapshot(
  source: UdfSnapshotSource,
): UdfRuntimeSnapshot {
  return useSyncExternalStore(
    (onChange) => source.subscribe(onChange),
    () => source.getSnapshot(),
    () => source.getSnapshot(),
  );
}

/** Displays pending UDF rounds, cache freshness badges, cancel control, and persistent-cache policy. */
export function XlsxUdfStatus({
  snapshot,
  onCancel,
  label = "Custom function status",
  className,
}: XlsxUdfStatusProps) {
  const isBusy =
    snapshot.status === "evaluating" || snapshot.status === "suspended";
  const cacheLabel = cacheStateLabels[snapshot.cacheState];
  const persistLabel = snapshot.allowPersistentCache
    ? "Persistent cache: allowed"
    : "Persistent cache: disabled";
  const classes = className
    ? `wasmoffice-xlsx-udf-status ${className}`
    : "wasmoffice-xlsx-udf-status";

  return (
    <div
      role="status"
      aria-live="polite"
      aria-label={label}
      className={classes}
      data-udf-status={snapshot.status}
      data-cache-state={snapshot.cacheState}
      data-persistent-cache={
        snapshot.allowPersistentCache ? "allowed" : "disabled"
      }
    >
      <span className="wasmoffice-xlsx-udf-round">
        {isBusy
          ? `Round ${snapshot.currentRound} (${snapshot.pendingCallCount} pending)`
          : snapshot.completedRounds > 0
            ? `${snapshot.completedRounds} rounds (${snapshot.evaluatedCallCount} calls)`
            : "Idle"}
      </span>
      <span
        className="wasmoffice-xlsx-udf-cache-badge"
        data-cache-state={snapshot.cacheState}
      >
        {cacheLabel}
      </span>
      <span
        className="wasmoffice-xlsx-udf-persist-indicator"
        data-persistent-cache={
          snapshot.allowPersistentCache ? "allowed" : "disabled"
        }
      >
        {persistLabel}
      </span>
      {isBusy && onCancel ? (
        <button
          type="button"
          className="wasmoffice-xlsx-udf-cancel"
          onClick={onCancel}
        >
          Cancel
        </button>
      ) : null}
      {snapshot.lastError ? (
        <span role="alert" className="wasmoffice-xlsx-udf-error">
          {snapshot.lastError}
        </span>
      ) : null}
    </div>
  );
}

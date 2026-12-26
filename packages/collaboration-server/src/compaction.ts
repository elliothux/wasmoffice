import { CollaborationError } from "./protocol.js";
import { createMemorySource, throwIfAborted } from "./storage-types.js";
import type {
  ImmutableSource,
  SnapshotRecord,
  StorageAdapter,
  StorageScope,
} from "./storage-types.js";

export const DEFAULT_COMPACTION_TAIL_BATCHES = 1_000;
export const DEFAULT_COMPACTION_TAIL_BYTES = 16 * 1024 * 1024; // 16 MiB
export const DEFAULT_OFFLINE_DAYS = 30;

export interface CompactionThresholds {
  readonly maxTailBatches: number;
  readonly maxTailBytes: number;
}

export interface TombstoneGcProof {
  readonly oldestReconnectableSeq: bigint | null;
  readonly hasActiveUndoDependencies: boolean;
  readonly hasPendingDependencies: boolean;
  readonly hasLiveAnchors: boolean;
  readonly offlineWindowExpired: boolean;
}

export interface TombstoneGcDecision {
  readonly allowGc: boolean;
  readonly reason: string;
  readonly recommendControlledGenerationBump: boolean;
}

export interface CompactRoomInput {
  readonly storage: StorageAdapter;
  readonly scope: StorageScope;
  readonly fence: bigint;
  readonly throughSeq: bigint;
  readonly baseVersion: string;
  readonly expectedSnapshotId: string | null;
  readonly buildSnapshot: (input: {
    readonly scope: StorageScope;
    readonly previousSnapshot: SnapshotRecord | null;
    readonly throughSeq: bigint;
    readonly baseVersion: string;
  }) => Promise<Uint8Array | ImmutableSource>;
  readonly verifySnapshot?:
    | ((input: {
        readonly scope: StorageScope;
        readonly snapshotSource: ImmutableSource;
        readonly throughSeq: bigint;
        readonly baseVersion: string;
      }) => Promise<void>)
    | undefined;
  readonly tombstoneProof?: TombstoneGcProof | undefined;
  readonly maxRetainedBytes?: number | undefined;
  readonly currentRetainedBytes?: number | undefined;
}

export interface CompactionResult {
  readonly snapshotId: string;
  readonly previousSnapshotId: string | null;
  readonly throughSeq: bigint;
  readonly baseVersion: string;
  readonly digest: string;
  readonly logTrimEligibleThrough: bigint;
  readonly tombstoneGc: TombstoneGcDecision;
}

export function resolveCompactionThresholds(
  partial?: Partial<CompactionThresholds>,
): CompactionThresholds {
  const maxTailBatches =
    partial?.maxTailBatches ?? DEFAULT_COMPACTION_TAIL_BATCHES;
  const maxTailBytes = partial?.maxTailBytes ?? DEFAULT_COMPACTION_TAIL_BYTES;
  if (!Number.isInteger(maxTailBatches) || maxTailBatches < 1) {
    throw new CollaborationError(
      "unsupported",
      "compaction maxTailBatches must be >= 1",
    );
  }
  if (!Number.isInteger(maxTailBytes) || maxTailBytes < 1) {
    throw new CollaborationError(
      "unsupported",
      "compaction maxTailBytes must be >= 1",
    );
  }
  return { maxTailBatches, maxTailBytes };
}

export function shouldCompact(
  tailBatches: number,
  tailBytes: number,
  thresholds: CompactionThresholds,
): boolean {
  return (
    tailBatches >= thresholds.maxTailBatches ||
    tailBytes >= thresholds.maxTailBytes
  );
}

/**
 * Separates log trimming from CRDT tombstone GC. Tombstones may only be collected
 * when every reconnectable peer, undo stack, pending dependency, and anchor no
 * longer requires legacy IDs.
 */
export function evaluateTombstoneGc(
  throughSeq: bigint,
  proof: TombstoneGcProof | undefined,
  currentRetainedBytes?: number,
  maxRetainedBytes?: number,
): TombstoneGcDecision {
  const overBudget =
    currentRetainedBytes !== undefined &&
    maxRetainedBytes !== undefined &&
    currentRetainedBytes > maxRetainedBytes;

  if (!proof) {
    return {
      allowGc: false,
      reason: "no-retention-proof-provided",
      recommendControlledGenerationBump: overBudget,
    };
  }
  if (proof.hasActiveUndoDependencies) {
    return {
      allowGc: false,
      reason: "active-undo-dependencies",
      recommendControlledGenerationBump: overBudget,
    };
  }
  if (proof.hasPendingDependencies) {
    return {
      allowGc: false,
      reason: "pending-causal-dependencies",
      recommendControlledGenerationBump: overBudget,
    };
  }
  if (proof.hasLiveAnchors) {
    return {
      allowGc: false,
      reason: "live-relative-anchors",
      recommendControlledGenerationBump: overBudget,
    };
  }
  if (
    !proof.offlineWindowExpired &&
    (proof.oldestReconnectableSeq === null ||
      proof.oldestReconnectableSeq <= throughSeq)
  ) {
    return {
      allowGc: false,
      reason: "reconnectable-peers-within-window",
      recommendControlledGenerationBump: overBudget,
    };
  }
  return {
    allowGc: true,
    reason: "proven-unreachable",
    recommendControlledGenerationBump: false,
  };
}

export async function compactRoom(
  input: CompactRoomInput,
): Promise<CompactionResult> {
  throwIfAborted(input.scope.signal);

  const previousSnapshot = await input.storage.loadSnapshot(input.scope);
  if (
    previousSnapshot &&
    previousSnapshot.snapshotId !== input.expectedSnapshotId
  ) {
    throw new CollaborationError(
      "conflict",
      `Snapshot changed before compaction: expected ${String(input.expectedSnapshotId)}, found ${previousSnapshot.snapshotId}`,
      { recovery: "reload-snapshot" },
    );
  }

  const built = await input.buildSnapshot({
    scope: input.scope,
    previousSnapshot,
    throughSeq: input.throughSeq,
    baseVersion: input.baseVersion,
  });
  const snapshotSource: ImmutableSource =
    built instanceof Uint8Array ? createMemorySource(built) : built;

  // Verify the new snapshot in isolation BEFORE switching the room pointer.
  if (input.verifySnapshot) {
    await input.verifySnapshot({
      scope: input.scope,
      snapshotSource,
      throughSeq: input.throughSeq,
      baseVersion: input.baseVersion,
    });
  }

  throwIfAborted(input.scope.signal);

  const saved = await input.storage.saveSnapshot({
    ...input.scope,
    source: snapshotSource,
    baseVersion: input.baseVersion,
    throughSeq: input.throughSeq,
    expectedSnapshotId: previousSnapshot ? previousSnapshot.snapshotId : null,
    fence: input.fence,
  });

  // Always retain the previous valid snapshot and the tail needed to recover it.
  const logTrimEligibleThrough = previousSnapshot
    ? previousSnapshot.throughSeq
    : 0n;
  const tombstoneGc = evaluateTombstoneGc(
    input.throughSeq,
    input.tombstoneProof,
    input.currentRetainedBytes,
    input.maxRetainedBytes,
  );

  return {
    snapshotId: saved.snapshotId,
    previousSnapshotId: previousSnapshot ? previousSnapshot.snapshotId : null,
    throughSeq: saved.throughSeq,
    baseVersion: saved.baseVersion,
    digest: saved.digest,
    logTrimEligibleThrough,
    tombstoneGc,
  };
}

import type { TxMessage } from "./messages.js";
import type { PresenceManager } from "./presence.js";
import { ChunkAssembler, CollaborationError } from "./protocol.js";
import { cancelTimeout, type TimerHandle } from "./runtime.js";
import {
  DEFAULT_COLLABORATION_BUDGET,
  type BranchItem,
  type CollaborationBudget,
  type CollaborationCapability,
  type CollaborationErrorSnapshot,
  type CollaborationEventMap,
  type CollaborationEventName,
  type CollaborationFormat,
  type CollaborationJournalHook,
  type CollaborationSnapshot,
  type ConflictItem,
  type ConnectionState,
  type EditorBindingHandle,
  type FlushReceipt,
  type PeerInfo,
  type PendingTransaction,
  type SaveReceipt,
} from "./types.js";

export interface FlushWaiter {
  readonly remaining: Set<string>;
  readonly flushedTxIds: readonly string[];
  readonly resolve: (receipt: FlushReceipt) => void;
  readonly reject: (error: Error) => void;
  readonly timer: TimerHandle | null;
}

export interface SaveWaiter {
  readonly requestId: string;
  readonly targetSeq: bigint;
  readonly resolve: (receipt: SaveReceipt) => void;
  readonly reject: (error: Error) => void;
  readonly timer: TimerHandle | null;
}

type ListenerSet = {
  [K in CollaborationEventName]: Set<
    (payload: CollaborationEventMap[K]) => void
  >;
};

export interface RoomStateInit {
  readonly documentId: string;
  readonly replicaId: string;
  readonly actorId: string;
  readonly format: CollaborationFormat | null;
  readonly version: string | null;
  readonly budget?: Partial<CollaborationBudget> | undefined;
  readonly journal?: CollaborationJournalHook | undefined;
}

/**
 * Owns mutable collaboration room state, immutable snapshot caching (safe for
 * useSyncExternalStore), event listener sets, and waiter registries.
 */
export class RoomState {
  readonly documentId: string;
  readonly journal: CollaborationJournalHook | undefined;
  readonly pending = new Map<string, PendingTransaction>();
  readonly appliedTxIds = new Set<string>();
  readonly outOfOrder = new Map<bigint, TxMessage>();
  readonly conflicts: ConflictItem[] = [];
  readonly branches: BranchItem[] = [];
  readonly quarantinedTxIds = new Set<string>();
  readonly quarantinedPayloads = new Map<string, PendingTransaction>();
  readonly flushWaiters = new Set<FlushWaiter>();
  readonly saveWaiters = new Map<string, SaveWaiter>();
  readonly chunkAssembler = new ChunkAssembler();

  readonly listeners: ListenerSet = {
    status: new Set(),
    presence: new Set(),
    conflict: new Set(),
    error: new Set(),
    save: new Set(),
    remoteCommit: new Set(),
  };

  budget: CollaborationBudget;
  replicaId: string;
  actorId: string;
  nextCounter = 1n;

  connectionState: ConnectionState = "idle";
  tenantId: string | null = null;
  generation: string | null = null;
  format: CollaborationFormat | null;
  version: string | null;
  capabilities: readonly CollaborationCapability[] = [];
  pendingBytes = 0;
  outOfOrderBytes = 0;
  localRevision = 0n;
  journalSeq = 0n;
  serverSeq = 0n;
  savedSeq = 0n;
  fileVersion: string | null = null;
  peers: readonly PeerInfo[] = [];
  overflowPeerCount = 0;
  followingReplicaId: string | null = null;
  errorSnapshot: CollaborationErrorSnapshot | null = null;

  manualDisconnect = false;
  disposed = false;
  reconnectAttempt = 0;
  reconnectTimer: TimerHandle | null = null;
  gapTimer: TimerHandle | null = null;
  connectPromise: Promise<void> | null = null;
  connectResolve: (() => void) | null = null;
  connectReject: ((err: Error) => void) | null = null;
  boundEditor: EditorBindingHandle | null = null;
  presenceManager: PresenceManager | null = null;

  #snapshotDirty = true;
  #cachedSnapshot: CollaborationSnapshot;

  constructor(init: RoomStateInit) {
    this.documentId = init.documentId;
    this.journal = init.journal;
    this.replicaId = init.replicaId;
    this.actorId = init.actorId;
    this.format = init.format;
    this.version = init.version;
    this.budget = {
      ...DEFAULT_COLLABORATION_BUDGET,
      ...init.budget,
    };
    this.#cachedSnapshot = this.#buildSnapshot();
    this.#snapshotDirty = false;
  }

  computeReadOnly(): boolean {
    if (
      this.connectionState === "revoked" ||
      this.connectionState === "disposed"
    ) {
      return true;
    }
    if (this.capabilities.length === 0) {
      return false;
    }
    return !this.capabilities.includes("edit");
  }

  markDirty(): void {
    this.#snapshotDirty = true;
  }

  getSnapshot(): CollaborationSnapshot {
    if (this.#snapshotDirty) {
      this.#cachedSnapshot = this.#buildSnapshot();
      this.#snapshotDirty = false;
    }
    return this.#cachedSnapshot;
  }

  emit<E extends CollaborationEventName>(
    event: E,
    payload: CollaborationEventMap[E],
  ): void {
    if (this.disposed && event !== "status") {
      return;
    }
    for (const listener of Array.from(this.listeners[event])) {
      listener(payload);
    }
  }

  emitStatus(): void {
    this.markDirty();
    this.emit("status", {
      documentId: this.documentId,
      generation: this.generation,
      connectionState: this.connectionState,
      snapshot: this.getSnapshot(),
    });
  }

  setStatus(
    nextState: ConnectionState,
    err?: CollaborationErrorSnapshot | null,
  ): void {
    const prev = this.connectionState;
    this.connectionState = nextState;
    if (err !== undefined) {
      this.errorSnapshot = err;
    } else if (nextState === "connected") {
      this.errorSnapshot = null;
    }
    this.markDirty();
    if (prev !== nextState || err !== undefined) {
      this.emit("status", {
        documentId: this.documentId,
        generation: this.generation,
        connectionState: nextState,
        snapshot: this.getSnapshot(),
      });
    }
  }

  reportError(err: CollaborationError): void {
    const snap: CollaborationErrorSnapshot = {
      code: err.code,
      message: err.message,
      retryable: err.retryable,
      txId: err.txId,
    };
    this.errorSnapshot = snap;
    this.markDirty();
    this.emit("error", {
      documentId: this.documentId,
      generation: this.generation,
      error: snap,
    });
  }

  stopReconnect(): void {
    cancelTimeout(this.reconnectTimer);
    this.reconnectTimer = null;
  }

  clearGapTimer(): void {
    cancelTimeout(this.gapTimer);
    this.gapTimer = null;
  }

  resetSentFlags(): void {
    for (const [id, tx] of this.pending.entries()) {
      if (tx.sent) {
        this.pending.set(id, { ...tx, sent: false });
      }
    }
  }

  resolveConnectWaiters(): void {
    const resolve = this.connectResolve;
    this.connectPromise = null;
    this.connectResolve = null;
    this.connectReject = null;
    if (resolve !== null) {
      resolve();
    }
  }

  rejectConnectWaiters(err: Error): void {
    const reject = this.connectReject;
    this.connectPromise = null;
    this.connectResolve = null;
    this.connectReject = null;
    if (reject !== null) {
      reject(err);
    }
  }

  rejectAllSaveWaiters(err: Error): void {
    for (const waiter of this.saveWaiters.values()) {
      cancelTimeout(waiter.timer);
      waiter.reject(err);
    }
    this.saveWaiters.clear();
  }

  rejectAllFlushWaiters(err: Error): void {
    for (const waiter of this.flushWaiters) {
      cancelTimeout(waiter.timer);
      waiter.reject(err);
    }
    this.flushWaiters.clear();
  }

  notifyFlushWaitersOnAck(txId: string): void {
    for (const waiter of Array.from(this.flushWaiters)) {
      if (!waiter.remaining.delete(txId)) {
        continue;
      }
      if (waiter.remaining.size === 0) {
        cancelTimeout(waiter.timer);
        this.flushWaiters.delete(waiter);
        waiter.resolve({
          documentId: this.documentId,
          generation: this.generation ?? "",
          serverSeq: this.serverSeq,
          flushedTxIds: waiter.flushedTxIds,
        });
      }
    }
  }

  notifyFlushWaitersOnReject(
    rejectedIds: ReadonlySet<string>,
    err: CollaborationError,
  ): void {
    for (const waiter of Array.from(this.flushWaiters)) {
      let hit = false;
      for (const id of rejectedIds) {
        if (waiter.remaining.has(id)) {
          hit = true;
          break;
        }
      }
      if (hit) {
        cancelTimeout(waiter.timer);
        this.flushWaiters.delete(waiter);
        waiter.reject(
          new CollaborationError(err.code, err.message, {
            retryable: false,
            txId: err.txId,
            detail: `unacknowledged:${Array.from(waiter.remaining).join(",")}`,
          }),
        );
      }
    }
  }

  clearListeners(): void {
    this.listeners.status.clear();
    this.listeners.presence.clear();
    this.listeners.conflict.clear();
    this.listeners.error.clear();
    this.listeners.save.clear();
    this.listeners.remoteCommit.clear();
  }

  #buildSnapshot(): CollaborationSnapshot {
    return Object.freeze({
      connectionState: this.connectionState,
      documentId: this.documentId,
      tenantId: this.tenantId,
      generation: this.generation,
      format: this.format,
      version: this.version,
      capabilities: Object.freeze([...this.capabilities]),
      readOnly: this.computeReadOnly(),
      pendingCount: this.pending.size,
      pendingBytes: this.pendingBytes,
      localRevision: this.localRevision,
      journalSeq: this.journalSeq,
      serverSeq: this.serverSeq,
      savedSeq: this.savedSeq,
      fileVersion: this.fileVersion,
      peers: this.peers,
      overflowPeerCount: this.overflowPeerCount,
      conflicts: Object.freeze([...this.conflicts]),
      branches: Object.freeze([...this.branches]),
      followingReplicaId: this.followingReplicaId,
      error: this.errorSnapshot,
      sharePresence: this.presenceManager?.sharePresence ?? true,
    });
  }
}

export function collectQuarantinedTxIds(
  state: RoomState,
  rootTxId: string,
): Set<string> {
  const toQuarantine = new Set<string>([rootTxId]);
  const rootTx = state.pending.get(rootTxId);
  const affectedReplica = rootTx?.replicaId ?? null;
  const affectedCounter = rootTx?.counter ?? null;

  let added = true;
  while (added) {
    added = false;
    for (const tx of state.pending.values()) {
      if (toQuarantine.has(tx.txId)) {
        continue;
      }
      const sameReplicaLater =
        affectedReplica !== null &&
        affectedCounter !== null &&
        tx.replicaId === affectedReplica &&
        tx.counter > affectedCounter;
      const dependsOnQuarantined = tx.dependsOn.some((dep) => {
        for (const qid of toQuarantine) {
          const qtx =
            state.pending.get(qid) ?? state.quarantinedPayloads.get(qid);
          if (
            qtx !== undefined &&
            qtx.replicaId === dep.replicaId &&
            qtx.counter === dep.counter
          ) {
            return true;
          }
        }
        return false;
      });
      if (sameReplicaLater || dependsOnQuarantined) {
        toQuarantine.add(tx.txId);
        added = true;
      }
    }
  }
  return toQuarantine;
}

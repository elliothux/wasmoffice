import {
  encodeGapFrame,
  encodeSyncFrame,
  parseAckFrame,
  parseGapFrame,
  parseRejectFrame,
  parseSyncFrame,
  parseTxFrame,
  parseWelcomeFrame,
  type RejectMessage,
  type TxMessage,
} from "./messages.js";
import {
  CollaborationError,
  MessageType,
  type DecodedFrame,
} from "./protocol.js";
import { collectQuarantinedTxIds, type RoomState } from "./room-state.js";
import { cancelTimeout, createRandomId, monotonicNow } from "./runtime.js";
import type { BranchItem, CommitSummary, ConflictItem } from "./types.js";

export interface RoomDispatchDeps {
  readonly state: RoomState;
  readonly sendFrame: (frame: Uint8Array) => boolean;
  readonly pumpPendingQueue: () => void;
  readonly scheduleGapRecovery: () => void;
  readonly applyRemoteFrame: (frameBytes: Uint8Array) => Promise<void>;
}

async function deliverRemoteTx(state: RoomState, tx: TxMessage): Promise<void> {
  if (state.appliedTxIds.has(tx.txId)) {
    return;
  }
  state.appliedTxIds.add(tx.txId);
  const summary: CommitSummary = {
    documentId: tx.documentId,
    generation: tx.generation,
    txId: tx.txId,
    actorId: tx.actorId,
    replicaId: tx.replicaId,
    serverSeq: tx.serverSeq ?? state.serverSeq,
    digest: tx.digest,
    payload: tx.payload,
    targets: tx.targets,
    attachments: tx.attachments,
    kind: tx.kind,
  };
  if (state.boundEditor !== null) {
    await state.boundEditor.applyRemoteCommit(summary);
  }
  state.emit("remoteCommit", {
    documentId: state.documentId,
    generation: state.generation,
    commit: summary,
  });
}

async function drainContiguousOutOfOrder(state: RoomState): Promise<void> {
  while (!state.disposed) {
    const nextExpected = state.serverSeq + 1n;
    const buffered = state.outOfOrder.get(nextExpected);
    if (buffered === undefined) {
      break;
    }
    state.outOfOrder.delete(nextExpected);
    state.outOfOrderBytes -= buffered.payload.byteLength;
    state.serverSeq = nextExpected;
    state.markDirty();
    await deliverRemoteTx(state, buffered);
  }
  if (state.outOfOrder.size === 0) {
    state.clearGapTimer();
  }
}

async function handleReject(
  state: RoomState,
  msg: RejectMessage,
): Promise<void> {
  if (msg.requestId !== null) {
    const saveWaiter = state.saveWaiters.get(msg.requestId);
    if (saveWaiter !== undefined) {
      cancelTimeout(saveWaiter.timer);
      state.saveWaiters.delete(msg.requestId);
      saveWaiter.reject(
        new CollaborationError(msg.code, msg.message, {
          retryable: msg.retryable,
        }),
      );
    }
  }

  if (msg.code === "forbidden" && msg.txId === null) {
    const err = new CollaborationError("forbidden", msg.message, {
      retryable: false,
    });
    state.stopReconnect();
    state.setStatus("revoked", {
      code: err.code,
      message: err.message,
      retryable: false,
    });
    state.boundEditor?.setReadOnly?.(true);
    state.emit("error", {
      documentId: state.documentId,
      generation: state.generation,
      error: state.errorSnapshot!,
    });
    return;
  }

  if (msg.txId === null) {
    const err = new CollaborationError(msg.code, msg.message, {
      retryable: msg.retryable,
    });
    state.reportError(err);
    if (msg.code === "wrong-generation" && state.connectReject !== null) {
      state.rejectConnectWaiters(err);
    }
    return;
  }

  const rootTx = state.pending.get(msg.txId);
  const affectedReplica = rootTx?.replicaId ?? null;
  const toQuarantine = collectQuarantinedTxIds(state, msg.txId);
  const branchId = msg.branchId ?? createRandomId("branch");
  const quarantinedIds: string[] = [];

  for (const qid of toQuarantine) {
    const tx = state.pending.get(qid);
    if (tx !== undefined) {
      state.pending.delete(qid);
      state.pendingBytes -= tx.byteLength;
      state.quarantinedPayloads.set(qid, tx);
    }
    state.quarantinedTxIds.add(qid);
    quarantinedIds.push(qid);
    if (state.journal !== undefined) {
      await state.journal.quarantine({
        txId: qid,
        generation: msg.generation,
        branchId,
        reason: msg.message,
        code: msg.code,
      });
    }
  }

  // Rotate replicaId after quarantine so subsequent writes never accumulate on a quarantined replica.
  if (affectedReplica !== null && affectedReplica === state.replicaId) {
    state.replicaId = createRandomId("rep");
    state.nextCounter = 1n;
  }

  const branch: BranchItem = {
    branchId,
    replicaId: affectedReplica ?? state.replicaId,
    txIds: Object.freeze(quarantinedIds),
    reason: msg.message,
    code: msg.code,
    previewId: msg.previewId ?? undefined,
    createdAtMs: monotonicNow(),
    quarantined: true,
  };
  state.branches.push(branch);

  const conflict: ConflictItem = {
    id: createRandomId("conflict"),
    branchId,
    kind: msg.code === "conflict" ? "cell-value" : "rejected-branch",
    txId: msg.txId,
    targets: msg.targets.length > 0 ? msg.targets : (rootTx?.targets ?? []),
    message: msg.message,
    code: msg.code,
    previewId: msg.previewId ?? undefined,
    candidates: msg.candidates,
    createdAtMs: monotonicNow(),
  };
  state.conflicts.push(conflict);
  state.markDirty();

  const err = new CollaborationError(msg.code, msg.message, {
    retryable: false,
    txId: msg.txId,
  });
  state.notifyFlushWaitersOnReject(toQuarantine, err);
  state.emit("conflict", {
    documentId: state.documentId,
    generation: state.generation,
    conflict,
    branch,
  });
  state.reportError(err);
}

export async function dispatchDecodedFrame(
  deps: RoomDispatchDeps,
  frame: DecodedFrame,
): Promise<void> {
  const { state } = deps;
  if (state.disposed) {
    return;
  }

  switch (frame.msgType) {
    case MessageType.WELCOME: {
      const welcome = parseWelcomeFrame(frame);
      if (welcome.documentId !== state.documentId) {
        return;
      }
      if (
        state.generation !== null &&
        welcome.generation !== state.generation
      ) {
        state.outOfOrder.clear();
        state.outOfOrderBytes = 0;
        state.appliedTxIds.clear();
        state.chunkAssembler.clear(state.generation);
        state.clearGapTimer();
      }
      state.generation = welcome.generation;
      state.tenantId = welcome.tenantId;
      state.format = welcome.format ?? state.format;
      state.version = welcome.version ?? state.version;
      state.actorId = welcome.actorId ?? state.actorId;
      state.capabilities = welcome.capabilities;
      if (welcome.fileVersion !== null) {
        state.fileVersion = welcome.fileVersion;
      }
      if (welcome.savedSeq > state.savedSeq) {
        state.savedSeq = welcome.savedSeq;
      }
      if (
        welcome.maxFrameBytes !== undefined ||
        welcome.maxBatchSteps !== undefined
      ) {
        state.budget = {
          ...state.budget,
          maxFrameBytes: welcome.maxFrameBytes ?? state.budget.maxFrameBytes,
          maxBatchSteps: welcome.maxBatchSteps ?? state.budget.maxBatchSteps,
        };
      }
      state.presenceManager?.setGeneration(state.generation);
      state.boundEditor?.setReadOnly?.(state.computeReadOnly());
      state.resetSentFlags();
      state.setStatus("syncing");
      deps.sendFrame(
        encodeSyncFrame({
          documentId: state.documentId,
          generation: state.generation,
          afterSeq: state.serverSeq,
          maxFrameBytes: state.budget.maxFrameBytes,
        }),
      );
      return;
    }

    case MessageType.SYNC: {
      const sync = parseSyncFrame(frame);
      if (
        sync.documentId !== state.documentId ||
        (state.generation !== null && sync.generation !== state.generation)
      ) {
        return;
      }
      if (sync.capabilities !== null) {
        state.capabilities = sync.capabilities;
        state.boundEditor?.setReadOnly?.(state.computeReadOnly());
      }
      const rawCount = frame.metadata["count"];
      const hasCount =
        typeof rawCount === "number" &&
        Number.isInteger(rawCount) &&
        rawCount >= 0;
      const hasSnapshot =
        sync.payload.byteLength > 0 ||
        (frame.metadata["throughSeq"] !== undefined &&
          frame.metadata["throughSeq"] !== null);
      // Never advance past unapplied TX frames advertised by a sync reply or a save receipt.
      const canAdvanceServerSeq =
        sync.saveReceipt === null &&
        (hasSnapshot || (hasCount && rawCount === 0));
      if (canAdvanceServerSeq && sync.serverSeq > state.serverSeq) {
        state.serverSeq = sync.serverSeq;
      }
      if (sync.saveReceipt !== null) {
        // Stale save receipt guard: never regress savedSeq/fileVersion or emit stale receipt.
        const isFresh = sync.saveReceipt.savedSeq >= state.savedSeq;
        if (isFresh) {
          state.savedSeq = sync.saveReceipt.savedSeq;
          state.fileVersion = sync.saveReceipt.fileVersion;
          state.markDirty();
          state.emit("save", {
            documentId: state.documentId,
            generation: state.generation,
            receipt: sync.saveReceipt,
          });
        }
        if (sync.requestId !== null) {
          const waiter = state.saveWaiters.get(sync.requestId);
          if (waiter !== undefined) {
            cancelTimeout(waiter.timer);
            state.saveWaiters.delete(sync.requestId);
            waiter.resolve(sync.saveReceipt);
          }
        }
        return;
      }
      if (sync.savedSeq > state.savedSeq) {
        state.savedSeq = sync.savedSeq;
      }
      if (sync.fileVersion !== null) {
        state.fileVersion = sync.fileVersion;
      }
      state.reconnectAttempt = 0;
      state.setStatus("connected");
      state.presenceManager?.onConnected();
      deps.pumpPendingQueue();
      state.resolveConnectWaiters();
      return;
    }

    case MessageType.TX: {
      const tx = parseTxFrame(frame);
      if (
        tx.documentId !== state.documentId ||
        state.generation === null ||
        tx.generation !== state.generation ||
        state.quarantinedTxIds.has(tx.txId)
      ) {
        return;
      }
      if (tx.serverSeq === null) {
        await deliverRemoteTx(state, tx);
        return;
      }
      if (tx.serverSeq <= state.serverSeq) {
        return;
      }
      const expected = state.serverSeq + 1n;
      if (tx.serverSeq === expected) {
        state.serverSeq = tx.serverSeq;
        state.markDirty();
        await deliverRemoteTx(state, tx);
        await drainContiguousOutOfOrder(state);
      } else {
        if (
          state.outOfOrder.size < state.budget.maxPendingBatches &&
          state.outOfOrderBytes + tx.payload.byteLength <=
            state.budget.maxPendingBytes &&
          !state.outOfOrder.has(tx.serverSeq)
        ) {
          state.outOfOrder.set(tx.serverSeq, tx);
          state.outOfOrderBytes += tx.payload.byteLength;
        }
        deps.sendFrame(
          encodeGapFrame(
            state.documentId,
            state.generation,
            expected,
            tx.serverSeq - 1n,
            state.budget.maxFrameBytes,
          ),
        );
        deps.scheduleGapRecovery();
      }
      return;
    }

    case MessageType.ACK: {
      const ack = parseAckFrame(frame);
      if (
        ack.documentId !== state.documentId ||
        state.generation === null ||
        ack.generation !== state.generation
      ) {
        return;
      }
      const tx = state.pending.get(ack.txId);
      if (tx === undefined) {
        if (ack.serverSeq > state.serverSeq) {
          state.serverSeq = ack.serverSeq;
          state.markDirty();
        }
        return;
      }
      if (tx.generation !== ack.generation || tx.digest !== ack.digest) {
        state.reportError(
          new CollaborationError(
            "conflict",
            `ACK digest mismatch for txId ${ack.txId}`,
            {
              txId: ack.txId,
              retryable: false,
            },
          ),
        );
        return;
      }
      // Durability invariant: persist receipt to journal BEFORE removing pending entry.
      if (state.journal !== undefined) {
        await state.journal.recordReceipt({
          txId: ack.txId,
          generation: ack.generation,
          digest: ack.digest,
          serverSeq: ack.serverSeq,
          receivedAtMs: ack.acceptedAtMs ?? monotonicNow(),
        });
      }
      state.pending.delete(ack.txId);
      state.pendingBytes -= tx.byteLength;
      state.appliedTxIds.add(ack.txId);
      if (ack.serverSeq > state.serverSeq) {
        state.serverSeq = ack.serverSeq;
      }
      state.emitStatus();
      state.notifyFlushWaitersOnAck(ack.txId);
      return;
    }

    case MessageType.GAP: {
      const gap = parseGapFrame(frame);
      if (
        gap.documentId !== state.documentId ||
        state.generation === null ||
        gap.generation !== state.generation
      ) {
        return;
      }
      state.resetSentFlags();
      deps.pumpPendingQueue();
      return;
    }

    case MessageType.REJECT: {
      const reject = parseRejectFrame(frame);
      if (reject.documentId !== state.documentId) {
        return;
      }
      if (
        state.generation !== null &&
        reject.generation !== state.generation &&
        reject.code !== "wrong-generation"
      ) {
        return;
      }
      await handleReject(state, reject);
      return;
    }

    case MessageType.CHUNK: {
      const assembled = state.chunkAssembler.add(frame);
      if (assembled === null) {
        return;
      }
      if (
        state.generation !== null &&
        assembled.generation !== state.generation
      ) {
        return;
      }
      if (assembled.kind === "frame") {
        await deps.applyRemoteFrame(assembled.payload);
      }
      return;
    }

    case MessageType.PRESENCE: {
      state.presenceManager?.applyRemoteFrame(frame);
      return;
    }
  }
}

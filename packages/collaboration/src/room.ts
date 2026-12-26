import { sha256Hex } from "./digest.js";
import {
  encodeHelloFrame,
  encodeSyncFrame,
  encodeTxFrame,
} from "./messages.js";
import { PresenceManager } from "./presence.js";
import {
  CollaborationError,
  decodeFrame,
  isCollaborationError,
} from "./protocol.js";
import {
  ManagedTransport,
  computeBackoffDelay,
  createWebSocketProvider,
} from "./provider.js";
import { dispatchDecodedFrame } from "./room-dispatch.js";
import { RoomState, type FlushWaiter } from "./room-state.js";
import {
  cancelTimeout,
  createRandomId,
  monotonicNow,
  raceWithAbort,
  scheduleTimeout,
  throwIfAborted,
  type AbortSignalLike,
} from "./runtime.js";
import type {
  CollaborationCapability,
  CollaborationEventMap,
  CollaborationEventName,
  CollaborationOptions,
  CollaborationRoom,
  ConflictResolutionResult,
  EditorBindingHandle,
  ExportLocalCopyResult,
  FlushReceipt,
  LocalTransactionInput,
  PendingTransaction,
  PresenceState,
  ResolveConflictOptions,
  SaveOptions,
  SaveReceipt,
  UndoRedoOptions,
} from "./types.js";

export function createCollaboration(
  options: CollaborationOptions,
): CollaborationRoom {
  if (
    "url" in options &&
    options.url !== undefined &&
    "provider" in options &&
    options.provider !== undefined
  ) {
    throw new CollaborationError(
      "unsupported",
      "Options 'url' and 'provider' are mutually exclusive",
    );
  }
  if (
    (!("url" in options) || options.url === undefined) &&
    (!("provider" in options) || options.provider === undefined)
  ) {
    throw new CollaborationError(
      "unsupported",
      "Either 'url' or 'provider' must be provided",
    );
  }

  const initialReplicaId = options.replicaId ?? createRandomId("rep");
  const state = new RoomState({
    documentId: options.documentId,
    replicaId: initialReplicaId,
    actorId: options.actorId ?? initialReplicaId,
    format: options.format ?? null,
    version: options.version ?? null,
    budget: options.budget,
    journal: options.journal,
  });

  const sessionId = createRandomId("sess");
  const autoReconnect = options.autoReconnect ?? true;
  const flushTimeoutMs = options.flushTimeoutMs ?? 30_000;
  const saveTimeoutMs = options.saveTimeoutMs ?? 30_000;
  const randomFn = options.random ?? Math.random;

  const provider =
    options.provider ??
    createWebSocketProvider({
      url: options.url,
      protocols: options.protocols,
      highWaterMarkBytes: options.wsHighWaterMarkBytes,
      lowWaterMarkBytes: options.wsLowWaterMarkBytes,
    });

  const presenceManager = new PresenceManager({
    documentId: state.documentId,
    replicaId: state.replicaId,
    sessionId,
    actorId: state.actorId,
    displayName: options.displayName,
    color: options.color,
    isAgent: options.isAgent,
    sharePresence: options.sharePresence ?? true,
    coalesceMs: state.budget.presenceCoalesceMs,
    heartbeatMs: state.budget.presenceHeartbeatMs,
    expiryMs: state.budget.presenceExpiryMs,
    maxPresenceBytes: state.budget.maxPresenceBytes,
    maxPresencePeers: state.budget.maxPresencePeers,
    sendFrame: (frame) => transport.sendFrame(frame),
    onChange: (change) => {
      state.peers = change.peers;
      state.overflowPeerCount = change.overflowPeerCount;
      if (
        state.followingReplicaId !== null &&
        change.left.includes(state.followingReplicaId)
      ) {
        state.followingReplicaId = null;
      }
      state.markDirty();
      state.emit("presence", {
        documentId: state.documentId,
        generation: state.generation,
        peers: change.peers,
        overflowPeerCount: change.overflowPeerCount,
        joined: change.joined,
        left: change.left,
      });
    },
  });
  state.presenceManager = presenceManager;

  const transport = new ManagedTransport(provider, {
    onOpen: () => {},
    onMessage: (frame) => {
      void applyRemoteFrame(frame).catch((error: unknown) => {
        const err = isCollaborationError(error)
          ? error
          : new CollaborationError(
              "unsupported",
              error instanceof Error ? error.message : String(error),
              { cause: error },
            );
        state.reportError(err);
      });
    },
    onDrain: () => pumpPendingQueue(),
    onClose: (info) => {
      presenceManager.stopTimers();
      if (state.disposed || state.manualDisconnect) {
        return;
      }
      if (info.authFailed) {
        const err = new CollaborationError(
          "forbidden",
          info.reason || "Authentication failed",
          {
            retryable: false,
          },
        );
        state.stopReconnect();
        state.setStatus("revoked", {
          code: err.code,
          message: err.message,
          retryable: false,
        });
        state.boundEditor?.setReadOnly?.(true);
        state.rejectConnectWaiters(err);
        state.rejectAllSaveWaiters(err);
        state.emit("error", {
          documentId: state.documentId,
          generation: state.generation,
          error: state.errorSnapshot!,
        });
        return;
      }
      state.setStatus("offline");
      if (autoReconnect) {
        scheduleReconnect();
      }
    },
    onError: (err) => {
      if (state.disposed) {
        return;
      }
      state.reportError(
        isCollaborationError(err)
          ? err
          : new CollaborationError("storage-unavailable", err.message, {
              retryable: true,
            }),
      );
    },
  });

  function scheduleReconnect(): void {
    if (
      state.disposed ||
      state.manualDisconnect ||
      state.connectionState === "revoked" ||
      state.reconnectTimer !== null
    ) {
      return;
    }
    const maxAttempts = options.backoff?.maxAttempts;
    if (maxAttempts !== undefined && state.reconnectAttempt >= maxAttempts) {
      state.setStatus("error", {
        code: "storage-unavailable",
        message: "Reconnect attempts exhausted",
        retryable: true,
      });
      return;
    }
    const delay = computeBackoffDelay(
      state.reconnectAttempt,
      options.backoff,
      randomFn,
    );
    state.reconnectAttempt += 1;
    state.setStatus("reconnecting");
    state.reconnectTimer = scheduleTimeout(() => {
      state.reconnectTimer = null;
      if (
        state.disposed ||
        state.manualDisconnect ||
        state.connectionState === "revoked"
      ) {
        return;
      }
      void startConnect().catch(() => {});
    }, delay);
  }

  function pumpPendingQueue(): void {
    if (
      state.disposed ||
      !transport.isOpen ||
      state.connectionState !== "connected"
    ) {
      return;
    }
    for (const tx of state.pending.values()) {
      if (tx.sent) {
        continue;
      }
      const frame = encodeTxFrame(
        state.documentId,
        tx,
        state.budget.maxFrameBytes,
      );
      if (!transport.sendFrame(frame)) {
        break;
      }
      state.pending.set(tx.txId, { ...tx, sent: true });
    }
  }

  function scheduleGapRecovery(): void {
    if (state.gapTimer !== null || state.disposed) {
      return;
    }
    state.gapTimer = scheduleTimeout(() => {
      state.gapTimer = null;
      if (state.disposed || !transport.isOpen || state.generation === null) {
        return;
      }
      transport.sendFrame(
        encodeSyncFrame({
          documentId: state.documentId,
          generation: state.generation,
          afterSeq: state.serverSeq,
          maxFrameBytes: state.budget.maxFrameBytes,
        }),
      );
    }, state.budget.gapWaitMs);
  }

  async function applyRemoteFrame(frameBytes: Uint8Array): Promise<void> {
    if (state.disposed) {
      return;
    }
    const decoded = decodeFrame(frameBytes, {
      maxFrameBytes: state.budget.maxFrameBytes,
      maxPresenceBytes: state.budget.maxPresenceBytes,
    });
    await dispatchDecodedFrame(
      {
        state,
        sendFrame: (f) => transport.sendFrame(f),
        pumpPendingQueue,
        scheduleGapRecovery,
        applyRemoteFrame,
      },
      decoded,
    );
  }

  function startConnect(): Promise<void> {
    if (state.disposed) {
      return Promise.reject(
        new CollaborationError("forbidden", "Room is disposed", {
          retryable: false,
        }),
      );
    }
    if (state.connectionState === "revoked") {
      return Promise.reject(
        new CollaborationError("forbidden", "Session revoked", {
          retryable: false,
        }),
      );
    }
    if (state.connectPromise !== null) {
      return state.connectPromise;
    }
    if (state.connectionState === "connected" && transport.isOpen) {
      return Promise.resolve();
    }

    state.manualDisconnect = false;
    state.stopReconnect();
    state.setStatus(state.generation === null ? "connecting" : "reconnecting");

    state.connectPromise = new Promise<void>((resolve, reject) => {
      state.connectResolve = resolve;
      state.connectReject = reject;
      void (async () => {
        try {
          const token = await options.getToken();
          if (state.disposed) {
            throw new CollaborationError(
              "forbidden",
              "Room disposed during connect",
              {
                retryable: false,
              },
            );
          }
          if (typeof token !== "string" || token.length === 0) {
            throw new CollaborationError("forbidden", "Empty access token", {
              retryable: false,
            });
          }
          await transport.connect({
            documentId: state.documentId,
            token,
            replicaId: state.replicaId,
          });
          transport.sendFrame(
            encodeHelloFrame({
              documentId: state.documentId,
              replicaId: state.replicaId,
              token,
              generation: state.generation,
              format: state.format,
              version: state.version,
              lastServerSeq: state.serverSeq,
              budget: state.budget,
            }),
          );
        } catch (error: unknown) {
          const collabErr = isCollaborationError(error)
            ? error
            : new CollaborationError(
                "storage-unavailable",
                error instanceof Error ? error.message : String(error),
                { retryable: true, cause: error },
              );
          if (collabErr.code === "forbidden") {
            state.stopReconnect();
            state.setStatus("revoked", {
              code: collabErr.code,
              message: collabErr.message,
              retryable: false,
            });
            state.boundEditor?.setReadOnly?.(true);
            state.emit("error", {
              documentId: state.documentId,
              generation: state.generation,
              error: state.errorSnapshot!,
            });
          } else {
            state.setStatus("offline", {
              code: collabErr.code,
              message: collabErr.message,
              retryable: collabErr.retryable,
            });
            state.emit("error", {
              documentId: state.documentId,
              generation: state.generation,
              error: state.errorSnapshot!,
            });
            if (autoReconnect && !state.manualDisconnect && !state.disposed) {
              scheduleReconnect();
            }
          }
          state.rejectConnectWaiters(collabErr);
        }
      })();
    });

    return state.connectPromise;
  }

  async function submitLocalTransaction(
    input: LocalTransactionInput,
  ): Promise<PendingTransaction> {
    if (state.disposed) {
      throw new CollaborationError("forbidden", "Room is disposed", {
        retryable: false,
      });
    }
    if (state.connectionState === "revoked") {
      throw new CollaborationError(
        "forbidden",
        "Session revoked; writes blocked",
        {
          retryable: false,
        },
      );
    }
    const kind = input.kind ?? "edit";
    if (state.capabilities.length > 0) {
      const requiredCap: CollaborationCapability =
        kind === "comment" ? "comment" : "edit";
      if (
        !state.capabilities.includes(requiredCap) &&
        !state.capabilities.includes("edit")
      ) {
        throw new CollaborationError(
          "forbidden",
          `Missing "${requiredCap}" capability`,
          {
            retryable: false,
          },
        );
      }
    }
    if (state.generation === null) {
      throw new CollaborationError(
        "wrong-generation",
        "Cannot submit transaction before negotiating document generation",
        { retryable: true },
      );
    }
    if (input.stepCount < 1 || input.stepCount > state.budget.maxBatchSteps) {
      throw new CollaborationError(
        "limit-exceeded",
        `Transaction stepCount ${input.stepCount} outside 1..${state.budget.maxBatchSteps}`,
      );
    }
    if (state.pending.size >= state.budget.maxPendingBatches) {
      throw new CollaborationError(
        "limit-exceeded",
        `Pending queue full (${state.budget.maxPendingBatches} batches)`,
      );
    }
    const byteLength = input.payload.byteLength;
    if (state.pendingBytes + byteLength > state.budget.maxPendingBytes) {
      throw new CollaborationError(
        "limit-exceeded",
        `Pending queue byte budget exceeded (${state.budget.maxPendingBytes} bytes)`,
      );
    }
    if (byteLength > state.budget.maxFrameBytes) {
      throw new CollaborationError(
        "limit-exceeded",
        `Transaction payload (${byteLength} bytes) exceeds maxFrameBytes (${state.budget.maxFrameBytes})`,
      );
    }

    const counter = state.nextCounter;
    const txId = input.txId ?? `${state.replicaId}:${counter.toString(10)}`;
    if (state.pending.has(txId) || state.quarantinedTxIds.has(txId)) {
      throw new CollaborationError(
        "conflict",
        `Transaction ID already used: ${txId}`,
        { txId },
      );
    }
    const digest = sha256Hex(input.payload);
    const createdAtMs = monotonicNow();
    const baseServerSeq = input.baseServerSeq ?? state.serverSeq;
    const targets = input.targets
      ? Object.freeze([...input.targets])
      : Object.freeze([]);
    const dependsOn = input.dependsOn
      ? Object.freeze([...input.dependsOn])
      : Object.freeze([]);
    const attachments = input.attachments
      ? Object.freeze([...input.attachments])
      : Object.freeze([]);

    let assignedJournalSeq = state.journalSeq + 1n;
    if (state.journal !== undefined) {
      try {
        assignedJournalSeq = await state.journal.recordPending({
          txId,
          replicaId: state.replicaId,
          counter,
          generation: state.generation,
          digest,
          payload: input.payload,
          targets,
          baseServerSeq,
          dependsOn,
          attachments,
          kind,
          stepCount: input.stepCount,
          createdAtMs,
        });
      } catch (error: unknown) {
        const err = isCollaborationError(error)
          ? error
          : new CollaborationError(
              "storage-unavailable",
              `Failed to persist transaction ${txId} to recovery journal`,
              { txId, retryable: true, cause: error },
            );
        state.reportError(err);
        throw err;
      }
    }

    state.nextCounter = counter + 1n;
    state.journalSeq =
      assignedJournalSeq > state.journalSeq
        ? assignedJournalSeq
        : state.journalSeq;
    state.localRevision += 1n;

    const tx: PendingTransaction = {
      txId,
      replicaId: state.replicaId,
      counter,
      generation: state.generation,
      digest,
      payload: input.payload.slice(),
      byteLength,
      stepCount: input.stepCount,
      targets,
      baseServerSeq,
      dependsOn,
      attachments,
      kind,
      journalSeq: assignedJournalSeq,
      createdAtMs,
      sent: false,
    };

    const encoded = encodeTxFrame(
      state.documentId,
      tx,
      state.budget.maxFrameBytes,
    );
    state.pending.set(txId, tx);
    state.pendingBytes += byteLength;

    if (
      state.connectionState === "connected" &&
      transport.isOpen &&
      transport.sendFrame(encoded)
    ) {
      state.pending.set(txId, { ...tx, sent: true });
    }
    state.emitStatus();
    return state.pending.get(txId) ?? tx;
  }

  async function flush(flushOptions?: {
    readonly signal?: AbortSignalLike | undefined;
  }): Promise<FlushReceipt> {
    throwIfAborted(flushOptions?.signal);
    if (state.disposed) {
      throw new CollaborationError("forbidden", "Room is disposed", {
        retryable: false,
      });
    }
    const frozenIds = Array.from(state.pending.keys());
    if (frozenIds.length === 0) {
      return {
        documentId: state.documentId,
        generation: state.generation ?? "",
        serverSeq: state.serverSeq,
        flushedTxIds: [],
      };
    }
    pumpPendingQueue();

    const waitPromise = new Promise<FlushReceipt>((resolve, reject) => {
      const timer = scheduleTimeout(() => {
        state.flushWaiters.delete(waiter);
        reject(
          new CollaborationError(
            "storage-unavailable",
            `Flush timed out with ${waiter.remaining.size} unacknowledged transaction(s)`,
            {
              retryable: true,
              detail: `unacknowledged:${Array.from(waiter.remaining).join(",")}`,
            },
          ),
        );
      }, flushTimeoutMs);
      const waiter: FlushWaiter = {
        remaining: new Set(frozenIds),
        flushedTxIds: Object.freeze(frozenIds),
        resolve,
        reject,
        timer,
      };
      state.flushWaiters.add(waiter);
    });
    return raceWithAbort(waitPromise, flushOptions?.signal);
  }

  async function save(saveOptions?: SaveOptions): Promise<SaveReceipt> {
    throwIfAborted(saveOptions?.signal);
    if (state.disposed) {
      throw new CollaborationError("forbidden", "Room is disposed", {
        retryable: false,
      });
    }
    if (state.connectionState === "revoked") {
      throw new CollaborationError(
        "forbidden",
        "Session revoked; save blocked",
        {
          retryable: false,
        },
      );
    }
    if (state.capabilities.length > 0 && !state.capabilities.includes("save")) {
      throw new CollaborationError("forbidden", "Missing 'save' capability", {
        retryable: false,
      });
    }
    if (state.generation === null || !transport.isOpen) {
      throw new CollaborationError(
        "storage-unavailable",
        "Not connected to authoritative room",
        {
          retryable: true,
        },
      );
    }

    const targetSeq = saveOptions?.through ?? state.serverSeq;
    const requestId = createRandomId("save");
    const syncFrame = encodeSyncFrame({
      documentId: state.documentId,
      generation: state.generation,
      afterSeq: state.serverSeq,
      action: "save",
      requestId,
      throughSeq: targetSeq,
      maxFrameBytes: state.budget.maxFrameBytes,
    });

    const waitPromise = new Promise<SaveReceipt>((resolve, reject) => {
      const timer = scheduleTimeout(() => {
        state.saveWaiters.delete(requestId);
        reject(
          new CollaborationError(
            "storage-unavailable",
            "Save request timed out",
            {
              retryable: true,
            },
          ),
        );
      }, saveTimeoutMs);
      state.saveWaiters.set(requestId, {
        requestId,
        targetSeq,
        resolve,
        reject,
        timer,
      });
      if (!transport.sendFrame(syncFrame)) {
        cancelTimeout(timer);
        state.saveWaiters.delete(requestId);
        reject(
          new CollaborationError(
            "storage-unavailable",
            "Transport backpressured; retry save",
            {
              retryable: true,
            },
          ),
        );
      }
    });
    return raceWithAbort(waitPromise, saveOptions?.signal);
  }

  async function exportLocalCopy(exportOptions?: {
    readonly signal?: AbortSignalLike | undefined;
  }): Promise<ExportLocalCopyResult> {
    throwIfAborted(exportOptions?.signal);
    if (
      state.capabilities.length > 0 &&
      !state.capabilities.includes("export") &&
      !state.capabilities.includes("read")
    ) {
      throw new CollaborationError(
        "forbidden",
        "Missing 'export' or 'read' capability",
        {
          retryable: false,
        },
      );
    }
    let bytes: Uint8Array;
    if (state.boundEditor?.exportLocalCopy !== undefined) {
      bytes = await state.boundEditor.exportLocalCopy(exportOptions);
    } else if (options.exportLocalCopy !== undefined) {
      bytes = await options.exportLocalCopy(exportOptions);
    } else {
      throw new CollaborationError(
        "unsupported",
        "No local copy exporter is bound to this room",
      );
    }
    return {
      documentId: state.documentId,
      generation: state.generation ?? "",
      format: state.format,
      bytes,
      digest: sha256Hex(bytes),
      localRevision: state.localRevision,
      serverSeq: state.serverSeq,
    };
  }

  async function resolveConflict(
    resolveOptions: ResolveConflictOptions,
  ): Promise<ConflictResolutionResult> {
    throwIfAborted(resolveOptions.signal);
    const branchIdx = state.branches.findIndex(
      (b) => b.branchId === resolveOptions.branchId,
    );
    const branch = branchIdx >= 0 ? state.branches[branchIdx] : undefined;
    if (branch === undefined) {
      throw new CollaborationError(
        "conflict",
        `Unknown branchId: ${resolveOptions.branchId}`,
      );
    }
    if (resolveOptions.action === "keep-branch") {
      return {
        branchId: branch.branchId,
        action: "keep-branch",
        resolved: false,
      };
    }

    let submittedTxId: string | undefined;
    if (resolveOptions.action === "reapply") {
      if (
        branch.previewId !== undefined &&
        resolveOptions.previewId !== branch.previewId
      ) {
        throw new CollaborationError(
          "conflict",
          `Stale previewId for branch ${branch.branchId}; refresh preview before reapplying`,
        );
      }
      if (state.boundEditor?.buildReapplyTransaction === undefined) {
        throw new CollaborationError(
          "unsupported",
          "Bound editor does not support reapply preview",
        );
      }
      const nextInput = await state.boundEditor.buildReapplyTransaction(
        branch.branchId,
        resolveOptions.previewId,
        resolveOptions.candidateIds,
      );
      if (nextInput === null) {
        throw new CollaborationError(
          "conflict",
          `Nothing to reapply for branch ${branch.branchId}`,
        );
      }
      const submitted = await submitLocalTransaction({
        ...nextInput,
        kind: "reapply",
        txId: undefined,
      });
      submittedTxId = submitted.txId;
    }

    state.branches.splice(branchIdx, 1);
    for (let i = state.conflicts.length - 1; i >= 0; i -= 1) {
      if (state.conflicts[i]?.branchId === branch.branchId) {
        state.conflicts.splice(i, 1);
      }
    }
    state.emitStatus();
    return {
      branchId: branch.branchId,
      action: resolveOptions.action,
      resolved: true,
      submittedTxId,
    };
  }

  async function undo(
    undoOptions?: UndoRedoOptions,
  ): Promise<PendingTransaction | null> {
    throwIfAborted(undoOptions?.signal);
    const txInput = await state.boundEditor?.buildUndoTransaction?.(
      undoOptions?.transactionId,
    );
    return txInput
      ? submitLocalTransaction({ ...txInput, kind: "undo", txId: undefined })
      : null;
  }

  async function redo(
    redoOptions?: UndoRedoOptions,
  ): Promise<PendingTransaction | null> {
    throwIfAborted(redoOptions?.signal);
    const txInput = await state.boundEditor?.buildRedoTransaction?.(
      redoOptions?.transactionId,
    );
    return txInput
      ? submitLocalTransaction({ ...txInput, kind: "redo", txId: undefined })
      : null;
  }

  return {
    connect(connectOptions?: {
      readonly signal?: AbortSignalLike | undefined;
    }): Promise<void> {
      return raceWithAbort(startConnect(), connectOptions?.signal);
    },
    getSnapshot: () => state.getSnapshot(),
    on<E extends CollaborationEventName>(
      event: E,
      listener: (payload: CollaborationEventMap[E]) => void,
    ): () => void {
      state.listeners[event].add(listener);
      return () => {
        state.listeners[event].delete(listener);
      };
    },
    submitLocalTransaction,
    applyRemoteFrame,
    flush,
    save,
    exportLocalCopy,
    resolveConflict,
    undo,
    redo,
    setPresence: (presence: PresenceState | null) =>
      presenceManager.setLocalPresence(presence),
    setSharePresence(share: boolean): void {
      presenceManager.setSharePresence(share);
      state.emitStatus();
    },
    follow(targetReplicaId: string): void {
      if (
        state.disposed ||
        targetReplicaId === state.replicaId ||
        state.followingReplicaId === targetReplicaId
      ) {
        return;
      }
      state.followingReplicaId = targetReplicaId;
      state.emitStatus();
    },
    stopFollowing(): void {
      if (state.followingReplicaId === null) {
        return;
      }
      state.followingReplicaId = null;
      state.emitStatus();
    },
    bindEditor(handle: EditorBindingHandle): void {
      if (state.disposed) {
        throw new CollaborationError(
          "forbidden",
          "Cannot bind editor to a disposed room",
          {
            retryable: false,
          },
        );
      }
      if (state.boundEditor === handle) {
        return;
      }
      if (
        state.boundEditor !== null &&
        handle.readOnly !== true &&
        state.boundEditor.readOnly !== true
      ) {
        throw new CollaborationError(
          "conflict",
          "Only one writable editor instance may bind to a collaboration room handle at a time",
        );
      }
      state.boundEditor = handle;
      handle.setReadOnly?.(state.computeReadOnly());
    },
    unbindEditor(handle: EditorBindingHandle): void {
      if (state.boundEditor === handle) {
        state.boundEditor = null;
        handle.onDetach?.();
      }
    },
    async disconnect(): Promise<void> {
      if (state.disposed) {
        return;
      }
      state.manualDisconnect = true;
      state.stopReconnect();
      state.clearGapTimer();
      presenceManager.stopTimers();
      state.resetSentFlags();
      await transport.close("disconnect");
      state.setStatus("offline");
    },
    async dispose(): Promise<void> {
      if (state.disposed) {
        return;
      }
      state.disposed = true;
      state.manualDisconnect = true;
      state.stopReconnect();
      state.clearGapTimer();
      presenceManager.dispose();
      state.chunkAssembler.clear();
      const disposedErr = new CollaborationError("forbidden", "Room disposed", {
        retryable: false,
      });
      state.rejectConnectWaiters(disposedErr);
      state.rejectAllFlushWaiters(disposedErr);
      state.rejectAllSaveWaiters(disposedErr);
      if (state.boundEditor !== null) {
        const handle = state.boundEditor;
        state.boundEditor = null;
        handle.onDetach?.();
      }
      await transport.dispose();
      state.connectionState = "disposed";
      state.markDirty();
      state.clearListeners();
    },
  };
}

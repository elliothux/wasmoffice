import { randomUUID } from "node:crypto";
import {
  assertValidByteBudget,
  checkAborted,
  maxNodeByteBudget,
  type NodeCallOptions,
} from "./io.js";
import {
  COLLABORATION_BATCH_SCHEMA,
  COLLABORATION_SNAPSHOT_SCHEMA,
  DEFAULT_MAX_BATCH_STEPS,
  DEFAULT_MAX_UPDATE_BYTES,
  encoder,
  err,
  sha256Hex,
  type CollaborationApplyRemoteResult,
  type CollaborationBatchOp,
  type CollaborationBatchPayload,
  type CollaborationCandidate,
  type CollaborationCapability,
  type CollaborationCommitAck,
  type CollaborationExportFileOptions,
  type CollaborationExportSnapshotResult,
  type CollaborationGrant,
  type CollaborationPrepareOptions,
  type CollaborationSeed,
  type CollaborationSource,
  type CollaborativeDocumentSession,
  type CollaborativeExportLocalCopyLike,
  type CollaborativeFlushReceiptLike,
  type CollaborativeLocalTransactionInputLike,
  type CollaborativePendingTxLike,
  type CollaborativeRoomLike,
  type CollaborativeRoomSnapshotLike,
  type CollaborativeSaveReceiptLike,
  type CollabWasmSessionLike,
  type CommittedRecord,
  type CreateCollaborationSeedOptions,
  type NodeCollaborationReplica,
  type OpenCollaborationReplicaOptions,
  type OpenCollaborativeDocumentOptions,
  type PendingRecord,
} from "./collaboration-types.js";
import {
  assertGrantAllowsOps,
  encodeCollaborationBatch,
  neededCap,
  normalizeA1Cell,
  opFormat,
  opTarget,
  validateBatchOp,
} from "./collaboration-ops.js";
import {
  applyOpToWasm,
  decodeAndParseEnvelope,
  exportFileWithOps,
  initWasmSession,
  loadCollabRuntime,
  loadXlsxSheets,
  readSessionDigest,
  resolveFormat,
  resolveSourceBytes,
} from "./collaboration-runtime.js";

export {
  COLLABORATION_BATCH_SCHEMA,
  COLLABORATION_SNAPSHOT_SCHEMA,
  encodeCollaborationBatch,
  type CollaborationApplyRemoteResult,
  type CollaborationBatchOp,
  type CollaborationBatchPayload,
  type CollaborationCandidate,
  type CollaborationCapability,
  type CollaborationCommitAck,
  type CollaborationExportFileOptions,
  type CollaborationExportSnapshotResult,
  type CollaborationGrant,
  type CollaborationPrepareOptions,
  type CollaborationSeed,
  type CollaborationSource,
  type CollaborativeDocumentSession,
  type CollaborativeExportLocalCopyLike,
  type CollaborativeFlushReceiptLike,
  type CollaborativeLocalTransactionInputLike,
  type CollaborativePendingTxLike,
  type CollaborativeRoomLike,
  type CollaborativeRoomSnapshotLike,
  type CollaborativeSaveReceiptLike,
  type CreateCollaborationSeedOptions,
  type NodeCollaborationReplica,
  type OpenCollaborationReplicaOptions,
  type OpenCollaborativeDocumentOptions,
};

/** Create a deterministic initial collaboration seed lazily using `collaboration.wasm`. */
export async function createCollaborationSeed(
  source: CollaborationSource,
  options: CreateCollaborationSeedOptions,
): Promise<CollaborationSeed> {
  checkAborted(options.signal);
  if (typeof options.generation !== "string" || options.generation.length === 0)
    throw err("wrong-generation", "Seed generation must be a non-empty string");
  const maxBytes =
    options.maxBytes !== undefined
      ? assertValidByteBudget(options.maxBytes, "maxBytes")
      : maxNodeByteBudget;
  const { bytes, inferred } = await resolveSourceBytes(
    source,
    maxBytes,
    options.signal,
  );
  const format = resolveFormat(bytes, options.format, inferred);
  const xlsxSheets =
    format === "xlsx" ? await loadXlsxSheets(bytes, options.signal) : [];
  const runtime = await loadCollabRuntime(options.signal);
  const session = initWasmSession(
    runtime,
    format,
    options.generation,
    "seed",
    "seed",
    xlsxSheets,
    options.signal,
  );
  try {
    const digest = sha256Hex(bytes);
    const stateDigest = readSessionDigest(session, options.signal);
    const stateVector =
      format === "docx"
        ? (session.call(
            { operation: "docxEncodeStateVector" },
            [],
            options.signal,
          ).outputs[0] ?? new Uint8Array(0))
        : encoder.encode(
            JSON.stringify({
              format,
              generation: options.generation,
              sheets: xlsxSheets,
            }),
          );
    const seedUpdate =
      format === "docx"
        ? (session.call({ operation: "docxEncodeDiff" }, [], options.signal)
            .outputs[0] ?? new Uint8Array(0))
        : new Uint8Array(0);
    const snapshotBytes = encoder.encode(
      JSON.stringify({
        schema: COLLABORATION_SNAPSHOT_SCHEMA,
        format,
        generation: options.generation,
        throughSeq: "0",
        baseDigest: digest,
        stateDigest,
        xlsxSheets,
        committed: [],
      }),
    );
    return {
      generation: options.generation,
      format,
      digest,
      size: bytes.byteLength,
      stateVector: stateVector.slice(),
      seedUpdate: seedUpdate.slice(),
      snapshotBytes,
    };
  } finally {
    session.close();
  }
}

/** Open an isolated Node/server collaboration replica backed lazily by `collaboration.wasm`. */
export async function openCollaborationReplica(
  source: CollaborationSource,
  options: OpenCollaborationReplicaOptions,
): Promise<NodeCollaborationReplica> {
  checkAborted(options.signal);
  if (typeof options.replicaId !== "string" || options.replicaId.length === 0)
    throw err("invalid-operation", "replicaId must be a non-empty string");
  const maxBytes =
    options.maxBytes !== undefined
      ? assertValidByteBudget(options.maxBytes, "maxBytes")
      : maxNodeByteBudget;
  const defaultMaxUpdate = options.maxUpdateBytes ?? DEFAULT_MAX_UPDATE_BYTES;
  const defaultMaxSteps = options.maxBatchSteps ?? DEFAULT_MAX_BATCH_STEPS;
  const { bytes: baseBytes, inferred } = await resolveSourceBytes(
    source,
    maxBytes,
    options.signal,
  );
  const actualDigest = sha256Hex(baseBytes);
  if (options.seed.digest && options.seed.digest !== actualDigest) {
    throw err(
      "conflict",
      `Source digest mismatch: expected ${options.seed.digest}, got ${actualDigest}`,
      "open",
    );
  }
  const format = resolveFormat(baseBytes, options.seed.format, inferred);
  const generation = options.seed.generation;
  const replicaId = options.replicaId;
  const actorId = options.actorId ?? replicaId;
  const replicaCaps: readonly CollaborationCapability[] =
    options.capabilities ?? [
      "read",
      "comment",
      "edit",
      "manage",
      "save",
      "export",
    ];
  const initialSheets =
    format === "xlsx"
      ? [...(await loadXlsxSheets(baseBytes, options.signal))]
      : [];
  const runtime = await loadCollabRuntime(options.signal);

  const committed: CommittedRecord[] = [];
  const receipts = new Map<string, CollaborationCommitAck>();
  const pending = new Map<string, PendingRecord>();
  let highestSeq = 0n;
  let closed = false;

  const assertOpen = (): void => {
    if (closed) throw err("closed-session", "Collaboration replica is closed");
  };
  const buildReplay = (
    extraOps: readonly CollaborationBatchOp[],
    signal?: AbortSignal,
  ): {
    readonly session: CollabWasmSessionLike;
    readonly stateDigest: string;
  } => {
    const sheets = initialSheets.map((s) => ({ ...s }));
    const session = initWasmSession(
      runtime,
      format,
      generation,
      replicaId,
      actorId,
      sheets,
      signal,
    );
    try {
      for (const entry of committed)
        for (const op of entry.ops) applyOpToWasm(session, op, sheets, signal);
      for (const op of extraOps) applyOpToWasm(session, op, sheets, signal);
      return { session, stateDigest: readSessionDigest(session, signal) };
    } catch (error) {
      session.close();
      throw error;
    }
  };
  const insertCommitted = (rec: CommittedRecord): void => {
    committed.push(rec);
    committed.sort((a, b) =>
      a.serverSeq < b.serverSeq ? -1 : a.serverSeq > b.serverSeq ? 1 : 0,
    );
    if (rec.serverSeq > highestSeq) highestSeq = rec.serverSeq;
    receipts.set(rec.txId, {
      txId: rec.txId,
      digest: rec.digest,
      serverSeq: rec.serverSeq,
    });
  };

  return {
    format,
    generation,
    replicaId,
    get isClosed(): boolean {
      return closed;
    },

    async prepare(
      update: Uint8Array,
      prepareOptions: CollaborationPrepareOptions,
    ): Promise<CollaborationCandidate> {
      assertOpen();
      checkAborted(prepareOptions.signal);
      const { batch, payload, digest } = decodeAndParseEnvelope(
        runtime,
        update,
        format,
        generation,
        prepareOptions.maxUpdateBytes ?? defaultMaxUpdate,
        prepareOptions.maxBatchSteps ?? defaultMaxSteps,
        prepareOptions.signal,
      );
      const existing = receipts.get(batch.txId);
      if (existing && existing.digest !== digest)
        throw err(
          "conflict",
          `txId "${batch.txId}" already committed with different digest`,
        );
      assertGrantAllowsOps(
        prepareOptions.grant,
        replicaCaps,
        generation,
        batch.ops,
      );
      const { session, stateDigest } = buildReplay(
        batch.ops,
        prepareOptions.signal,
      );
      const id = `cand-${randomUUID()}`;
      const candidate: CollaborationCandidate = {
        id,
        txId: batch.txId,
        digest,
        ...(prepareOptions.serverSeqHint !== undefined
          ? { serverSeqHint: prepareOptions.serverSeqHint }
          : {}),
        delta: payload.slice(),
        summary: {
          format,
          generation,
          opCount: batch.ops.length,
          targets: batch.ops.map(opTarget),
          stateDigest,
        },
      };
      pending.set(id, { candidate, ops: batch.ops, payload, session });
      return candidate;
    },

    async confirm(
      candidateId: string,
      ack: CollaborationCommitAck,
    ): Promise<CollaborationCommitAck> {
      assertOpen();
      const entry = pending.get(candidateId);
      if (!entry)
        throw err(
          "invalid-operation",
          `Unknown or already finalized candidate: ${candidateId}`,
        );
      if (ack.txId !== entry.candidate.txId)
        throw err(
          "conflict",
          `Confirm txId "${ack.txId}" does not match candidate txId "${entry.candidate.txId}"`,
        );
      if (ack.digest !== entry.candidate.digest)
        throw err("conflict", `Confirm digest mismatch for txId "${ack.txId}"`);
      if (ack.serverSeq < 0n)
        throw err("invalid-operation", "serverSeq must be non-negative");
      pending.delete(candidateId);
      entry.session.close();
      const existing = receipts.get(ack.txId);
      if (existing) {
        if (existing.digest !== ack.digest)
          throw err(
            "conflict",
            `txId "${ack.txId}" already committed with different digest`,
          );
        return existing;
      }
      insertCommitted({
        txId: ack.txId,
        digest: ack.digest,
        serverSeq: ack.serverSeq,
        payload: entry.payload,
        ops: entry.ops,
      });
      return { txId: ack.txId, digest: ack.digest, serverSeq: ack.serverSeq };
    },

    async discard(candidateId: string): Promise<void> {
      const entry = pending.get(candidateId);
      if (!entry) return;
      pending.delete(candidateId);
      entry.session.close();
    },

    async applyRemote(
      envelope: Uint8Array,
      applyOptions?: NodeCallOptions,
    ): Promise<CollaborationApplyRemoteResult> {
      assertOpen();
      checkAborted(applyOptions?.signal);
      const { batch, payload, digest, serverSeq } = decodeAndParseEnvelope(
        runtime,
        envelope,
        format,
        generation,
        defaultMaxUpdate,
        defaultMaxSteps,
        applyOptions?.signal,
      );
      const existing = receipts.get(batch.txId);
      if (existing) {
        if (existing.digest !== digest)
          throw err(
            "conflict",
            `txId "${batch.txId}" already committed with different digest`,
          );
        return { ...existing, applied: false };
      }
      const { session } = buildReplay(batch.ops, applyOptions?.signal);
      session.close();
      const seq = serverSeq ?? highestSeq + 1n;
      insertCommitted({
        txId: batch.txId,
        digest,
        serverSeq: seq,
        payload,
        ops: batch.ops,
      });
      return { txId: batch.txId, digest, serverSeq: seq, applied: true };
    },

    async exportFile(
      exportOptions?: CollaborationExportFileOptions,
    ): Promise<Uint8Array> {
      assertOpen();
      checkAborted(exportOptions?.signal);
      const ops: CollaborationBatchOp[] = [];
      for (const entry of committed) {
        if (
          exportOptions?.through !== undefined &&
          entry.serverSeq > exportOptions.through
        )
          break;
        ops.push(...entry.ops);
      }
      return await exportFileWithOps(
        format,
        baseBytes,
        ops,
        exportOptions?.signal,
      );
    },

    async exportSnapshot(
      exportOptions?: NodeCallOptions,
    ): Promise<CollaborationExportSnapshotResult> {
      assertOpen();
      checkAborted(exportOptions?.signal);
      const { session, stateDigest } = buildReplay([], exportOptions?.signal);
      session.close();
      const bytes = encoder.encode(
        JSON.stringify({
          schema: COLLABORATION_SNAPSHOT_SCHEMA,
          format,
          generation,
          throughSeq: highestSeq.toString(10),
          baseDigest: actualDigest,
          stateDigest,
          xlsxSheets: initialSheets,
          committed: committed.map((e) => ({
            txId: e.txId,
            digest: e.digest,
            serverSeq: e.serverSeq.toString(10),
            ops: e.ops,
          })),
        }),
      );
      return { bytes, throughSeq: highestSeq, digest: sha256Hex(bytes) };
    },

    async close(): Promise<void> {
      if (closed) return;
      closed = true;
      for (const entry of pending.values()) entry.session.close();
      pending.clear();
    },
  };
}

/** Wrap a `CollaborationRoom` as a restricted headless/Agent session forbidding direct file-overwrite `save()`. */
export function openCollaborativeDocument(
  room: CollaborativeRoomLike,
  options?: OpenCollaborativeDocumentOptions,
): CollaborativeDocumentSession {
  checkAborted(options?.signal);
  let closed = false;
  const filter =
    options?.allowedCapabilities !== undefined
      ? new Set(options.allowedCapabilities)
      : undefined;
  const assertOpen = (): void => {
    if (closed)
      throw err("closed-session", "Collaborative document session is closed");
  };
  const caps = (): readonly CollaborationCapability[] => {
    const all = room.getSnapshot().capabilities;
    return filter ? all.filter((c) => filter.has(c)) : all;
  };
  const assertCap = (
    need: CollaborationCapability,
    action: string,
    stage: "input" | "save" = "input",
  ): void => {
    if (need === "edit" && room.getSnapshot().readOnly)
      throw err(
        "forbidden",
        `Read-only collaborative session cannot execute ${action}`,
        stage,
      );
    if (!caps().includes(need))
      throw err(
        "forbidden",
        `Missing "${need}" capability for ${action}`,
        stage,
      );
  };
  const submitOps = async (
    ops: readonly CollaborationBatchOp[],
    opts?: NodeCallOptions & {
      readonly txId?: string | undefined;
      readonly targets?: readonly string[] | undefined;
    },
  ): Promise<CollaborativePendingTxLike> => {
    assertOpen();
    checkAborted(opts?.signal);
    if (ops.length === 0)
      throw err("invalid-operation", "ops must not be empty");
    const snap = room.getSnapshot();
    if (!snap.format)
      throw err(
        "conflict",
        "Collaborative room has no verified document format yet",
      );
    if (!snap.generation)
      throw err("conflict", "Collaborative room has no active generation yet");
    let hasEdit = false;
    let hasComment = false;
    for (const raw of ops) {
      const op = validateBatchOp(raw);
      if (opFormat(op) !== snap.format)
        throw err(
          "conflict",
          `Op "${op.op}" does not match room format "${snap.format}"`,
        );
      if (neededCap(op) === "comment") hasComment = true;
      else hasEdit = true;
    }
    if (hasEdit) assertCap("edit", "submitOps");
    else if (
      hasComment &&
      !caps().includes("comment") &&
      !caps().includes("edit")
    ) {
      throw err(
        "forbidden",
        'Missing "comment" or "edit" capability for comment ops',
      );
    }
    const txId = opts?.txId ?? `tx-${randomUUID()}`;
    const payload = encoder.encode(
      JSON.stringify({
        schema: COLLABORATION_BATCH_SCHEMA,
        format: snap.format,
        generation: snap.generation,
        txId,
        ops,
      }),
    );
    return await room.submitLocalTransaction({
      payload,
      stepCount: ops.length,
      targets: opts?.targets ?? ops.map(opTarget),
      kind: hasEdit ? "edit" : "comment",
      txId,
    });
  };

  return {
    mode: "collaborative" as const,
    get documentId() {
      return room.getSnapshot().documentId;
    },
    get format() {
      return room.getSnapshot().format;
    },
    get revision() {
      return Number(room.getSnapshot().localRevision);
    },
    get capabilities() {
      return caps();
    },
    get readOnly() {
      return room.getSnapshot().readOnly || !caps().includes("edit");
    },
    get isClosed() {
      return closed;
    },
    getSnapshot: () => room.getSnapshot(),
    async submitTransaction(input, callOpts) {
      assertOpen();
      checkAborted(callOpts?.signal);
      if (input.kind === "comment") {
        if (!caps().includes("comment") && !caps().includes("edit"))
          throw err(
            "forbidden",
            'Missing "comment" or "edit" capability for comment transaction',
          );
      } else {
        assertCap("edit", "submitTransaction");
      }
      return await room.submitLocalTransaction(input);
    },
    submitOps,
    setCell: (sheet, cell, value, callOpts) =>
      submitOps(
        [
          {
            op: "xlsxSetCell",
            sheetId: sheet,
            cell: normalizeA1Cell(cell),
            value,
          },
        ],
        callOpts,
      ),
    setFormula: (sheet, cell, formula, callOpts) =>
      submitOps(
        [
          {
            op: "xlsxSetFormula",
            sheetId: sheet,
            cell: normalizeA1Cell(cell),
            formula: formula.startsWith("=") ? formula : `=${formula}`,
          },
        ],
        callOpts,
      ),
    async flush(callOpts) {
      assertOpen();
      checkAborted(callOpts?.signal);
      return await room.flush(callOpts);
    },
    save: () =>
      Promise.reject(
        err(
          "forbidden",
          "Direct file-overwrite save() is forbidden on collaborative documents; use saveRoom() or exportLocalCopy().",
          "save",
        ),
      ),
    async saveRoom(callOpts) {
      assertOpen();
      checkAborted(callOpts?.signal);
      assertCap("save", "saveRoom", "save");
      return await room.save(callOpts);
    },
    async saveBytes(callOpts) {
      assertOpen();
      checkAborted(callOpts?.signal);
      if (!caps().includes("export") && !caps().includes("read"))
        throw err(
          "forbidden",
          'Missing "export" or "read" capability for saveBytes()',
          "save",
        );
      return (await room.exportLocalCopy(callOpts)).bytes;
    },
    async exportLocalCopy(callOpts) {
      assertOpen();
      checkAborted(callOpts?.signal);
      if (!caps().includes("export") && !caps().includes("read"))
        throw err(
          "forbidden",
          'Missing "export" or "read" capability for exportLocalCopy()',
          "save",
        );
      return await room.exportLocalCopy(callOpts);
    },
    async undo(callOpts) {
      assertOpen();
      checkAborted(callOpts?.signal);
      assertCap("edit", "undo");
      return await room.undo(callOpts);
    },
    async redo(callOpts) {
      assertOpen();
      checkAborted(callOpts?.signal);
      assertCap("edit", "redo");
      return await room.redo(callOpts);
    },
    async close() {
      closed = true;
    },
  };
}

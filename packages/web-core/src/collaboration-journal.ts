import type { RecoveryPoint } from "./protocol.js";
import type { JournalEntry, JournalHead } from "./recovery-storage.js";

export const COLLAB_MAX_PENDING_BATCHES = 128;
export const COLLAB_MAX_PENDING_BYTES = 8 * 1024 * 1024;

/** Lifecycle state of a locally authored collaborative transaction. */
export type CollaborationTxJournalStatus =
  "local-unsaved" | "journaled-local" | "pending-ack" | "acked" | "quarantined";

/** Durable server acknowledgment receipt verified before dropping pending work. */
export interface CollaborationDurableReceipt {
  readonly txId: string;
  readonly digest: string;
  readonly generation: bigint;
  readonly serverSeq: bigint;
  readonly replicaId?: string | undefined;
  readonly receivedAt: number;
}

/** Record linking an outgoing collaborative transaction ID to a recovery journal sequence. */
export interface CollaborationTxJournalRecord {
  readonly txId: string;
  readonly journalSeq: bigint;
  readonly digest: string;
  readonly generation: bigint;
  readonly replicaId: string;
  readonly bytes: number;
  readonly createdAt: number;
  readonly status: CollaborationTxJournalStatus;
  readonly recoveryPoint?: RecoveryPoint | undefined;
  readonly receipt?: CollaborationDurableReceipt | undefined;
  readonly quarantineReason?: string | undefined;
  readonly quarantineCode?: string | undefined;
}

/** Serialized form using canonical decimal strings for lossless bigint persistence. */
export interface SerializedCollaborationTxRecord {
  readonly txId: string;
  readonly journalSeq: string;
  readonly digest: string;
  readonly generation: string;
  readonly replicaId: string;
  readonly bytes: number;
  readonly createdAt: number;
  readonly status: CollaborationTxJournalStatus;
  readonly recoveryPoint?: RecoveryPoint | undefined;
  readonly receipt?:
    | {
        readonly txId: string;
        readonly digest: string;
        readonly generation: string;
        readonly serverSeq: string;
        readonly replicaId?: string | undefined;
        readonly receivedAt: number;
      }
    | undefined;
  readonly quarantineReason?: string | undefined;
  readonly quarantineCode?: string | undefined;
}

/** Snapshot of transaction-to-journal linkage counts for UI status bars. */
export interface CollaborationJournalLinkageSnapshot {
  readonly localUnsavedCount: number;
  readonly journaledLocalCount: number;
  readonly pendingAckCount: number;
  readonly quarantinedCount: number;
  readonly ackedCount: number;
  readonly pendingBytes: number;
  readonly highestJournalSeq: bigint;
  readonly highestAckedServerSeq: bigint;
}

/** Result returned when recording a durable receipt against a pending entry. */
export type RecordReceiptResult =
  | {
      readonly ok: true;
      readonly record: CollaborationTxJournalRecord;
      readonly droppedPending: boolean;
    }
  | {
      readonly ok: false;
      readonly reason:
        | "unknown-tx"
        | "digest-mismatch"
        | "generation-mismatch"
        | "replica-mismatch"
        | "receipt-persist-failed";
      readonly error?: unknown;
    };

/** Inputs for verifying replica counter uniqueness during crash/journal recovery. */
export interface RecoveryReplicaCheckInput {
  readonly replicaId: string;
  readonly lastPersistedCounter: bigint;
  readonly journalTailCounter?: bigint | undefined;
  readonly serverKnownMaxCounter?: bigint | undefined;
  readonly counterProofToken?: string | undefined;
  readonly journalCorrupted?: boolean | undefined;
  readonly recoveredFromJournal?: boolean | undefined;
  readonly generateReplicaId?: (() => string) | undefined;
}

/** Output of replica counter uniqueness check. */
export interface RecoveryReplicaCheckResult {
  readonly replicaId: string;
  readonly rotated: boolean;
  readonly safeCounter: bigint;
  readonly reason:
    | "proven-unique"
    | "journal-corrupted"
    | "missing-counter-proof"
    | "counter-rollback"
    | "server-ahead"
    | "invalid-counter";
}

/** Result of reconciling local linkage records with a recovery `JournalHead`. */
export interface JournalHeadReconciliation {
  readonly journalTailSequence: number;
  readonly savedSequence: number;
  readonly unsavedEntries: boolean;
  readonly unackedRecordCount: number;
  readonly quarantinedRecordCount: number;
}

/** Optional persistence callbacks allowing hosts to commit receipts atomically. */
export interface CollaborationJournalTrackerOptions {
  readonly maxPendingBatches?: number | undefined;
  readonly maxPendingBytes?: number | undefined;
  readonly persistReceipt?:
    | ((
        receipt: CollaborationDurableReceipt,
        record: CollaborationTxJournalRecord,
      ) => boolean | void)
    | undefined;
  readonly now?: (() => number) | undefined;
}

function defaultGenerateReplicaId(): string {
  if (
    typeof crypto !== "undefined" &&
    typeof crypto.randomUUID === "function"
  ) {
    return crypto.randomUUID();
  }
  const bytes = new Uint8Array(16);
  if (
    typeof crypto !== "undefined" &&
    typeof crypto.getRandomValues === "function"
  ) {
    crypto.getRandomValues(bytes);
  } else {
    for (let i = 0; i < bytes.length; i += 1) {
      bytes[i] = Math.floor(Math.random() * 256);
    }
  }
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

function parseBigIntDecimal(value: string): bigint {
  if (!/^(?:0|[1-9][0-9]*)$/.test(value)) {
    throw new Error(`Invalid canonical decimal bigint: "${value}"`);
  }
  return BigInt(value);
}

/**
 * Verify whether a recovered replica's transaction counter uniqueness can be
 * proven. Whenever uniqueness is uncertain, returns a freshly generated
 * `replicaId` with counter reset to `0n` so concurrent/replayed writes never
 * collide on `(replicaId, counter)`.
 */
export function verifyRecoveryReplicaCounter(
  input: RecoveryReplicaCheckInput,
): RecoveryReplicaCheckResult {
  const rotate = (
    reason: Exclude<RecoveryReplicaCheckResult["reason"], "proven-unique">,
  ): RecoveryReplicaCheckResult => ({
    replicaId: (input.generateReplicaId ?? defaultGenerateReplicaId)(),
    rotated: true,
    safeCounter: 0n,
    reason,
  });

  if (input.lastPersistedCounter < 0n) {
    return rotate("invalid-counter");
  }
  if (input.journalCorrupted) {
    return rotate("journal-corrupted");
  }
  if (
    input.journalTailCounter !== undefined &&
    input.journalTailCounter < input.lastPersistedCounter
  ) {
    return rotate("counter-rollback");
  }
  if (
    input.serverKnownMaxCounter !== undefined &&
    input.serverKnownMaxCounter > input.lastPersistedCounter
  ) {
    return rotate("server-ahead");
  }
  if (
    input.recoveredFromJournal &&
    (!input.counterProofToken || input.counterProofToken.trim().length === 0)
  ) {
    return rotate("missing-counter-proof");
  }

  const base =
    input.journalTailCounter !== undefined &&
    input.journalTailCounter > input.lastPersistedCounter
      ? input.journalTailCounter
      : input.lastPersistedCounter;

  return {
    replicaId: input.replicaId,
    rotated: false,
    safeCounter: base + 1n,
    reason: "proven-unique",
  };
}

/**
 * Returns `true` only when a file-save receipt covers the current local tail.
 * Prevents stale save receipts from clearing newer edits made during save.
 */
export function isSaveReceiptFresh(
  receiptSavedSeq: bigint,
  localTailSeq: bigint,
): boolean {
  return receiptSavedSeq >= localTailSeq;
}

/**
 * Link a confirmed recovery `JournalEntry` to a collaborative `txId`.
 * Returns the canonical `journalSeq` as `bigint` alongside entry digest bytes.
 */
export function createLinkFromJournalEntry(
  entry: Pick<JournalEntry, "after" | "bytes" | "digest">,
  meta: {
    readonly txId: string;
    readonly generation: bigint;
    readonly replicaId: string;
    readonly createdAt?: number | undefined;
  },
): CollaborationTxJournalRecord {
  return {
    txId: meta.txId,
    journalSeq: BigInt(entry.after.sequence),
    digest: entry.digest,
    generation: meta.generation,
    replicaId: meta.replicaId,
    bytes: entry.bytes,
    createdAt: meta.createdAt ?? Date.now(),
    status: "journaled-local",
    recoveryPoint: entry.after,
  };
}

/**
 * Tracks atomic `txId <-> journalSeq` linkage for collaborative editing:
 * - enforces pending batch and byte budgets
 * - records durable receipts BEFORE dropping pending entries
 * - quarantines rejected `txId`s so they never silently re-enter sync
 * - exports/imports losslessly using canonical decimal strings
 */
export class CollaborationJournalTracker {
  private readonly pendingByTxId = new Map<
    string,
    CollaborationTxJournalRecord
  >();
  private readonly txIdByJournalSeq = new Map<bigint, string>();
  private readonly receiptsByTxId = new Map<
    string,
    CollaborationDurableReceipt
  >();
  private readonly quarantinedByTxId = new Map<
    string,
    CollaborationTxJournalRecord
  >();
  private readonly maxPendingBatches: number;
  private readonly maxPendingBytes: number;
  private readonly persistReceipt:
    | ((
        receipt: CollaborationDurableReceipt,
        record: CollaborationTxJournalRecord,
      ) => boolean | void)
    | undefined;
  private readonly now: () => number;

  private pendingBytes = 0;
  private highestJournalSeq = 0n;
  private highestAckedServerSeq = 0n;

  constructor(options?: CollaborationJournalTrackerOptions) {
    this.maxPendingBatches =
      options?.maxPendingBatches ?? COLLAB_MAX_PENDING_BATCHES;
    this.maxPendingBytes = options?.maxPendingBytes ?? COLLAB_MAX_PENDING_BYTES;
    this.persistReceipt = options?.persistReceipt;
    this.now = options?.now ?? (() => Date.now());
  }

  /** Register a newly authored transaction linked to its local `journalSeq`. */
  trackPending(input: {
    readonly txId: string;
    readonly journalSeq: bigint;
    readonly digest: string;
    readonly generation: bigint;
    readonly replicaId: string;
    readonly bytes: number;
    readonly journaled?: boolean | undefined;
    readonly recoveryPoint?: RecoveryPoint | undefined;
  }):
    | { readonly ok: true; readonly record: CollaborationTxJournalRecord }
    | {
        readonly ok: false;
        readonly reason:
          | "already-quarantined"
          | "duplicate-tx-conflict"
          | "duplicate-journal-seq"
          | "limit-exceeded";
      } {
    if (this.quarantinedByTxId.has(input.txId)) {
      return { ok: false, reason: "already-quarantined" };
    }

    const existing = this.pendingByTxId.get(input.txId);
    if (existing) {
      if (
        existing.digest === input.digest &&
        existing.generation === input.generation &&
        existing.journalSeq === input.journalSeq
      ) {
        return { ok: true, record: existing };
      }
      return { ok: false, reason: "duplicate-tx-conflict" };
    }

    const seqOwner = this.txIdByJournalSeq.get(input.journalSeq);
    if (seqOwner && seqOwner !== input.txId) {
      return { ok: false, reason: "duplicate-journal-seq" };
    }

    if (
      this.pendingByTxId.size + 1 > this.maxPendingBatches ||
      this.pendingBytes + input.bytes > this.maxPendingBytes
    ) {
      return { ok: false, reason: "limit-exceeded" };
    }

    const record: CollaborationTxJournalRecord = {
      txId: input.txId,
      journalSeq: input.journalSeq,
      digest: input.digest,
      generation: input.generation,
      replicaId: input.replicaId,
      bytes: input.bytes,
      createdAt: this.now(),
      status: input.journaled === false ? "local-unsaved" : "journaled-local",
      ...(input.recoveryPoint !== undefined
        ? { recoveryPoint: input.recoveryPoint }
        : {}),
    };

    this.pendingByTxId.set(record.txId, record);
    this.txIdByJournalSeq.set(record.journalSeq, record.txId);
    this.pendingBytes += record.bytes;
    if (record.journalSeq > this.highestJournalSeq) {
      this.highestJournalSeq = record.journalSeq;
    }
    return { ok: true, record };
  }

  /** Transition a tracked entry from `local-unsaved` to `journaled-local`. */
  markJournaled(txId: string): boolean {
    const existing = this.pendingByTxId.get(txId);
    if (!existing || existing.status !== "local-unsaved") return false;
    this.pendingByTxId.set(txId, { ...existing, status: "journaled-local" });
    return true;
  }

  /** Transition a tracked entry to `pending-ack` once sent over the wire. */
  markPendingAck(txId: string): boolean {
    const existing = this.pendingByTxId.get(txId);
    if (!existing || this.quarantinedByTxId.has(txId)) return false;
    if (existing.status === "pending-ack") return true;
    this.pendingByTxId.set(txId, { ...existing, status: "pending-ack" });
    return true;
  }

  /**
   * Verify and persist a durable receipt BEFORE removing the pending entry.
   * If receipt validation or persistence fails, the pending entry stays intact.
   */
  recordDurableReceipt(
    receipt: CollaborationDurableReceipt,
  ): RecordReceiptResult {
    const existing = this.pendingByTxId.get(receipt.txId);
    if (!existing) {
      const priorReceipt = this.receiptsByTxId.get(receipt.txId);
      if (
        priorReceipt &&
        priorReceipt.digest === receipt.digest &&
        priorReceipt.generation === receipt.generation
      ) {
        return {
          ok: true,
          record: {
            txId: priorReceipt.txId,
            journalSeq: 0n,
            digest: priorReceipt.digest,
            generation: priorReceipt.generation,
            replicaId: priorReceipt.replicaId ?? "",
            bytes: 0,
            createdAt: priorReceipt.receivedAt,
            status: "acked",
            receipt: priorReceipt,
          },
          droppedPending: false,
        };
      }
      return { ok: false, reason: "unknown-tx" };
    }

    if (existing.generation !== receipt.generation) {
      return { ok: false, reason: "generation-mismatch" };
    }
    if (existing.digest !== receipt.digest) {
      return { ok: false, reason: "digest-mismatch" };
    }
    if (
      receipt.replicaId !== undefined &&
      receipt.replicaId !== existing.replicaId
    ) {
      return { ok: false, reason: "replica-mismatch" };
    }

    const ackedRecord: CollaborationTxJournalRecord = {
      ...existing,
      status: "acked",
      receipt,
    };

    if (this.persistReceipt) {
      try {
        const persisted = this.persistReceipt(receipt, ackedRecord);
        if (persisted === false) {
          return { ok: false, reason: "receipt-persist-failed" };
        }
      } catch (error) {
        return { ok: false, reason: "receipt-persist-failed", error };
      }
    }

    // Durable receipt recorded first; now drop the pending record safely.
    this.receiptsByTxId.set(receipt.txId, receipt);
    if (receipt.serverSeq > this.highestAckedServerSeq) {
      this.highestAckedServerSeq = receipt.serverSeq;
    }
    this.pendingByTxId.delete(existing.txId);
    this.txIdByJournalSeq.delete(existing.journalSeq);
    this.pendingBytes = Math.max(0, this.pendingBytes - existing.bytes);
    return { ok: true, record: ackedRecord, droppedPending: true };
  }

  /**
   * Quarantine a rejected transaction (and optional dependent transactions) so
   * none of them can silently mix back into outgoing sync queues.
   */
  quarantineTransaction(
    txId: string,
    reason: string,
    options?: {
      readonly code?: string | undefined;
      readonly dependentTxIds?: readonly string[] | undefined;
    },
  ): readonly CollaborationTxJournalRecord[] {
    const quarantined: CollaborationTxJournalRecord[] = [];
    const targets = [txId, ...(options?.dependentTxIds ?? [])];

    for (const id of targets) {
      const already = this.quarantinedByTxId.get(id);
      if (already) {
        quarantined.push(already);
        continue;
      }
      const pending = this.pendingByTxId.get(id);
      if (!pending) continue;

      this.pendingByTxId.delete(id);
      this.txIdByJournalSeq.delete(pending.journalSeq);
      this.pendingBytes = Math.max(0, this.pendingBytes - pending.bytes);

      const next: CollaborationTxJournalRecord = {
        ...pending,
        status: "quarantined",
        quarantineReason: reason,
        ...(options?.code !== undefined
          ? { quarantineCode: options.code }
          : {}),
      };
      this.quarantinedByTxId.set(id, next);
      quarantined.push(next);
    }

    return quarantined;
  }

  /**
   * Prevent rejected `txId`s from re-entering sync. Reapplying rejected work
   * must allocate a brand-new `txId` after previewing.
   */
  attemptResubmit(txId: string):
    | { readonly allowed: true }
    | {
        readonly allowed: false;
        readonly reason: "quarantined-requires-new-tx";
      } {
    if (this.quarantinedByTxId.has(txId)) {
      return { allowed: false, reason: "quarantined-requires-new-tx" };
    }
    return { allowed: true };
  }

  /** Discard a quarantined record only after explicit user confirmation. */
  discardQuarantined(txId: string, confirmed: boolean): boolean {
    if (!confirmed) return false;
    return this.quarantinedByTxId.delete(txId);
  }

  lookupPendingByTxId(txId: string): CollaborationTxJournalRecord | undefined {
    return this.pendingByTxId.get(txId);
  }

  lookupPendingByJournalSeq(
    journalSeq: bigint,
  ): CollaborationTxJournalRecord | undefined {
    const txId = this.txIdByJournalSeq.get(journalSeq);
    return txId ? this.pendingByTxId.get(txId) : undefined;
  }

  lookupReceipt(txId: string): CollaborationDurableReceipt | undefined {
    return this.receiptsByTxId.get(txId);
  }

  isQuarantined(txId: string): boolean {
    return this.quarantinedByTxId.has(txId);
  }

  /** Return strictly non-quarantined pending records sorted by `journalSeq`. */
  getSyncablePending(): readonly CollaborationTxJournalRecord[] {
    return Array.from(this.pendingByTxId.values()).sort((a, b) =>
      a.journalSeq < b.journalSeq ? -1 : a.journalSeq > b.journalSeq ? 1 : 0,
    );
  }

  getQuarantined(): readonly CollaborationTxJournalRecord[] {
    return Array.from(this.quarantinedByTxId.values());
  }

  reconcileWithJournalHead(
    head: Pick<JournalHead, "tail" | "savedSequence">,
  ): JournalHeadReconciliation {
    return {
      journalTailSequence: head.tail.sequence,
      savedSequence: head.savedSequence,
      unsavedEntries: head.tail.sequence > head.savedSequence,
      unackedRecordCount: this.pendingByTxId.size,
      quarantinedRecordCount: this.quarantinedByTxId.size,
    };
  }

  getSnapshot(): CollaborationJournalLinkageSnapshot {
    let localUnsavedCount = 0;
    let journaledLocalCount = 0;
    let pendingAckCount = 0;
    for (const record of this.pendingByTxId.values()) {
      if (record.status === "local-unsaved") localUnsavedCount += 1;
      else if (record.status === "journaled-local") journaledLocalCount += 1;
      else if (record.status === "pending-ack") pendingAckCount += 1;
    }
    return {
      localUnsavedCount,
      journaledLocalCount,
      pendingAckCount,
      quarantinedCount: this.quarantinedByTxId.size,
      ackedCount: this.receiptsByTxId.size,
      pendingBytes: this.pendingBytes,
      highestJournalSeq: this.highestJournalSeq,
      highestAckedServerSeq: this.highestAckedServerSeq,
    };
  }

  exportState(): {
    readonly pending: readonly SerializedCollaborationTxRecord[];
    readonly quarantined: readonly SerializedCollaborationTxRecord[];
    readonly highestJournalSeq: string;
    readonly highestAckedServerSeq: string;
  } {
    const serialize = (
      record: CollaborationTxJournalRecord,
    ): SerializedCollaborationTxRecord => ({
      txId: record.txId,
      journalSeq: record.journalSeq.toString(10),
      digest: record.digest,
      generation: record.generation.toString(10),
      replicaId: record.replicaId,
      bytes: record.bytes,
      createdAt: record.createdAt,
      status: record.status,
      ...(record.recoveryPoint !== undefined
        ? { recoveryPoint: record.recoveryPoint }
        : {}),
      ...(record.receipt !== undefined
        ? {
            receipt: {
              txId: record.receipt.txId,
              digest: record.receipt.digest,
              generation: record.receipt.generation.toString(10),
              serverSeq: record.receipt.serverSeq.toString(10),
              ...(record.receipt.replicaId !== undefined
                ? { replicaId: record.receipt.replicaId }
                : {}),
              receivedAt: record.receipt.receivedAt,
            },
          }
        : {}),
      ...(record.quarantineReason !== undefined
        ? { quarantineReason: record.quarantineReason }
        : {}),
      ...(record.quarantineCode !== undefined
        ? { quarantineCode: record.quarantineCode }
        : {}),
    });

    return {
      pending: Array.from(this.pendingByTxId.values(), serialize),
      quarantined: Array.from(this.quarantinedByTxId.values(), serialize),
      highestJournalSeq: this.highestJournalSeq.toString(10),
      highestAckedServerSeq: this.highestAckedServerSeq.toString(10),
    };
  }

  importState(state: {
    readonly pending: readonly SerializedCollaborationTxRecord[];
    readonly quarantined: readonly SerializedCollaborationTxRecord[];
    readonly highestJournalSeq: string;
    readonly highestAckedServerSeq: string;
  }): void {
    this.pendingByTxId.clear();
    this.txIdByJournalSeq.clear();
    this.quarantinedByTxId.clear();
    this.pendingBytes = 0;

    const deserialize = (
      item: SerializedCollaborationTxRecord,
    ): CollaborationTxJournalRecord => ({
      txId: item.txId,
      journalSeq: parseBigIntDecimal(item.journalSeq),
      digest: item.digest,
      generation: parseBigIntDecimal(item.generation),
      replicaId: item.replicaId,
      bytes: item.bytes,
      createdAt: item.createdAt,
      status: item.status,
      ...(item.recoveryPoint !== undefined
        ? { recoveryPoint: item.recoveryPoint }
        : {}),
      ...(item.receipt !== undefined
        ? {
            receipt: {
              txId: item.receipt.txId,
              digest: item.receipt.digest,
              generation: parseBigIntDecimal(item.receipt.generation),
              serverSeq: parseBigIntDecimal(item.receipt.serverSeq),
              ...(item.receipt.replicaId !== undefined
                ? { replicaId: item.receipt.replicaId }
                : {}),
              receivedAt: item.receipt.receivedAt,
            },
          }
        : {}),
      ...(item.quarantineReason !== undefined
        ? { quarantineReason: item.quarantineReason }
        : {}),
      ...(item.quarantineCode !== undefined
        ? { quarantineCode: item.quarantineCode }
        : {}),
    });

    for (const item of state.pending) {
      const record = deserialize(item);
      this.pendingByTxId.set(record.txId, record);
      this.txIdByJournalSeq.set(record.journalSeq, record.txId);
      this.pendingBytes += record.bytes;
    }
    for (const item of state.quarantined) {
      const record = deserialize(item);
      this.quarantinedByTxId.set(record.txId, record);
    }
    this.highestJournalSeq = parseBigIntDecimal(state.highestJournalSeq);
    this.highestAckedServerSeq = parseBigIntDecimal(
      state.highestAckedServerSeq,
    );
  }
}

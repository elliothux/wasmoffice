import { CollaborationError } from "./protocol.js";
import type {
  CollaborationJournalHook,
  JournalCounterState,
  JournalPendingEntry,
  JournalQuarantineEntry,
  JournalReceiptEntry,
} from "./types.js";

export interface MemoryJournalHook extends CollaborationJournalHook {
  getJournalSeqByTxId(txId: string): bigint | null;
  getTxIdByJournalSeq(journalSeq: bigint): string | null;
  getReceipt(txId: string): JournalReceiptEntry | null;
  getQuarantined(txId: string): JournalQuarantineEntry | null;
  getLatestJournalSeq(): bigint;
}

/**
 * In-memory recovery journal hook implementing atomic txId <-> journalSeq mapping,
 * receipt-before-removal durability tracking, quarantine persistence, and safe
 * replica counter verification.
 */
export function createMemoryJournalHook(): MemoryJournalHook {
  let nextSeq = 1n;
  const pendingByTx = new Map<
    string,
    JournalPendingEntry & { readonly journalSeq: bigint }
  >();
  const txBySeq = new Map<bigint, string>();
  const seqByTx = new Map<string, bigint>();
  const receipts = new Map<string, JournalReceiptEntry>();
  const quarantined = new Map<string, JournalQuarantineEntry>();
  const maxCounterByReplica = new Map<string, bigint>();

  return {
    async recordPending(entry: JournalPendingEntry): Promise<bigint> {
      const existing = pendingByTx.get(entry.txId);
      if (existing !== undefined) {
        if (
          existing.digest !== entry.digest ||
          existing.generation !== entry.generation
        ) {
          throw new CollaborationError(
            "conflict",
            `Journal already contains txId ${entry.txId} with different digest or generation`,
            { txId: entry.txId },
          );
        }
        return existing.journalSeq;
      }

      const journalSeq = nextSeq;
      nextSeq += 1n;
      const stored = { ...entry, journalSeq };
      pendingByTx.set(entry.txId, stored);
      seqByTx.set(entry.txId, journalSeq);
      txBySeq.set(journalSeq, entry.txId);

      const prevMax = maxCounterByReplica.get(entry.replicaId);
      if (prevMax === undefined || entry.counter > prevMax) {
        maxCounterByReplica.set(entry.replicaId, entry.counter);
      }
      return journalSeq;
    },

    async recordReceipt(receipt: JournalReceiptEntry): Promise<void> {
      const prior = receipts.get(receipt.txId);
      if (prior !== undefined) {
        if (
          prior.digest !== receipt.digest ||
          prior.generation !== receipt.generation
        ) {
          throw new CollaborationError(
            "conflict",
            `Receipt conflict for txId ${receipt.txId}`,
            { txId: receipt.txId },
          );
        }
        return;
      }
      receipts.set(receipt.txId, { ...receipt });
      pendingByTx.delete(receipt.txId);
    },

    async quarantine(entry: JournalQuarantineEntry): Promise<void> {
      quarantined.set(entry.txId, { ...entry });
      pendingByTx.delete(entry.txId);
    },

    async loadPending(): Promise<
      readonly (JournalPendingEntry & { readonly journalSeq: bigint })[]
    > {
      return [...pendingByTx.values()].sort((a, b) =>
        a.journalSeq < b.journalSeq ? -1 : a.journalSeq > b.journalSeq ? 1 : 0,
      );
    },

    async getCounterState(
      replicaId: string,
    ): Promise<JournalCounterState | null> {
      const lastCounter = maxCounterByReplica.get(replicaId);
      if (lastCounter === undefined) {
        return null;
      }
      return { lastCounter, verified: true };
    },

    getJournalSeqByTxId(txId: string): bigint | null {
      return seqByTx.get(txId) ?? null;
    },

    getTxIdByJournalSeq(journalSeq: bigint): string | null {
      return txBySeq.get(journalSeq) ?? null;
    },

    getReceipt(txId: string): JournalReceiptEntry | null {
      return receipts.get(txId) ?? null;
    },

    getQuarantined(txId: string): JournalQuarantineEntry | null {
      return quarantined.get(txId) ?? null;
    },

    getLatestJournalSeq(): bigint {
      return nextSeq - 1n;
    },
  };
}

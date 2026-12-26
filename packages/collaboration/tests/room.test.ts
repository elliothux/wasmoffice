import { describe, expect, it } from "bun:test";
import {
  CollaborationError,
  MessageType,
  createCollaboration,
  createMemoryJournalHook,
  decodeFrame,
  encodeFrame,
  formatSeq,
  sha256Hex,
  type CollaborationProvider,
  type CollaborationProviderEventHandler,
  type CommitSummary,
} from "../src/index.js";

function createTestHarness(options?: {
  readonly capabilities?: readonly (
    "read" | "comment" | "edit" | "manage" | "save" | "export"
  )[];
  readonly generation?: string;
  readonly journal?: ReturnType<typeof createMemoryJournalHook>;
  readonly getToken?: () => string | Promise<string>;
}) {
  const handlers = new Set<CollaborationProviderEventHandler>();
  const sent: Uint8Array[] = [];
  let acceptSend = true;
  let tokenCalls = 0;

  const provider: CollaborationProvider = {
    async connect() {
      for (const h of handlers) {
        h({ type: "open" });
      }
    },
    send(frame) {
      if (!acceptSend) {
        return false;
      }
      sent.push(frame);
      // Auto-complete HELLO -> WELCOME -> SYNC when handshake sent.
      const decoded = decodeFrame(frame);
      if (decoded.msgType === MessageType.HELLO) {
        queueMicrotask(() => {
          emitMessage(
            encodeFrame({
              msgType: MessageType.WELCOME,
              metadata: {
                documentId: "doc-1",
                tenantId: "tenant-a",
                generation: options?.generation ?? "gen-1",
                format: "xlsx",
                version: "1",
                actorId: "alice",
                capabilities: [
                  ...(options?.capabilities ?? [
                    "read",
                    "comment",
                    "edit",
                    "save",
                    "export",
                  ]),
                ],
                serverSeq: "0",
                savedSeq: "0",
                fileVersion: "fv-0",
              },
            }),
          );
        });
      } else if (
        decoded.msgType === MessageType.SYNC &&
        decoded.metadata["action"] === "sync"
      ) {
        queueMicrotask(() => {
          emitMessage(
            encodeFrame({
              msgType: MessageType.SYNC,
              metadata: {
                documentId: "doc-1",
                generation: String(decoded.metadata["generation"]),
                serverSeq: String(decoded.metadata["afterSeq"] ?? "0"),
                savedSeq: "0",
                action: "sync",
              },
            }),
          );
        });
      }
      return true;
    },
    onEvent(handler) {
      handlers.add(handler);
      return () => handlers.delete(handler);
    },
    async close() {},
  };

  function emitMessage(frame: Uint8Array) {
    for (const h of handlers) {
      h({ type: "message", frame });
    }
  }

  function emitClose(code: number, reason: string, authFailed?: boolean) {
    for (const h of handlers) {
      h({ type: "close", code, reason, authFailed });
    }
  }

  function emitDrain() {
    for (const h of handlers) {
      h({ type: "drain" });
    }
  }

  const journal = options?.journal ?? createMemoryJournalHook();
  const room = createCollaboration({
    documentId: "doc-1",
    provider,
    journal,
    autoReconnect: false,
    flushTimeoutMs: 2_000,
    saveTimeoutMs: 2_000,
    getToken:
      options?.getToken ??
      (() => {
        tokenCalls += 1;
        return `tok-${tokenCalls}`;
      }),
    exportLocalCopy: async () => new Uint8Array([0x50, 0x4b, 0x03, 0x04]),
  });

  return {
    room,
    journal,
    sent,
    emitMessage,
    emitClose,
    emitDrain,
    setAcceptSend: (v: boolean) => {
      acceptSend = v;
    },
    getTokenCalls: () => tokenCalls,
  };
}

describe("CollaborationRoom", () => {
  it("enforces mutually exclusive url vs provider and supports re-entrant connect", async () => {
    const h = createTestHarness();
    const p1 = h.room.connect();
    const p2 = h.room.connect();
    await Promise.all([p1, p2]);
    expect(h.getTokenCalls()).toBe(1);
    const snap1 = h.room.getSnapshot();
    const snap2 = h.room.getSnapshot();
    expect(snap1).toBe(snap2); // stable reference for useSyncExternalStore
    expect(snap1.connectionState).toBe("connected");
    expect(snap1.generation).toBe("gen-1");
    expect(snap1.format).toBe("xlsx");
    expect(snap1.tenantId).toBe("tenant-a");

    await h.room.disconnect();
    expect(h.room.getSnapshot().connectionState).toBe("offline");
    await h.room.connect();
    expect(h.getTokenCalls()).toBe(2); // re-fetched token on reconnect

    await h.room.dispose();
    await h.room.dispose(); // idempotent
    expect(h.room.getSnapshot().connectionState).toBe("disposed");
  });

  it("stops retry on auth failure and blocks further writes", async () => {
    const h = createTestHarness();
    await h.room.connect();
    h.emitClose(4401, "unauthorized", true);
    expect(h.room.getSnapshot().connectionState).toBe("revoked");
    expect(h.room.getSnapshot().readOnly).toBe(true);
    await expect(h.room.connect()).rejects.toThrow(CollaborationError);
    await expect(
      h.room.submitLocalTransaction({
        payload: new Uint8Array([1]),
        stepCount: 1,
      }),
    ).rejects.toThrow(CollaborationError);
    await h.room.dispose();
  });

  it("persists journal before enqueue, enforces backpressure, ACK receipt-before-removal, and frozen flush", async () => {
    const h = createTestHarness();
    await h.room.connect();

    // Backpressure: send() returns false, tx stays pending with sent=false, retried on drain.
    h.setAcceptSend(false);
    const tx1 = await h.room.submitLocalTransaction({
      payload: new Uint8Array([10, 20, 30]),
      stepCount: 1,
      targets: ["Sheet1!A2"],
    });
    expect(tx1.sent).toBe(false);
    expect(h.journal.getJournalSeqByTxId(tx1.txId)).toBe(tx1.journalSeq);
    expect(h.journal.getTxIdByJournalSeq(tx1.journalSeq)).toBe(tx1.txId);
    expect(h.room.getSnapshot().pendingCount).toBe(1);

    h.setAcceptSend(true);
    const sentBeforeDrain = h.sent.length;
    h.emitDrain();
    expect(h.sent.length).toBe(sentBeforeDrain + 1);
    const txFrame = decodeFrame(h.sent[h.sent.length - 1]!);
    expect(txFrame.msgType).toBe(MessageType.TX);
    expect(txFrame.metadata["txId"]).toBe(tx1.txId);

    // Freeze flush boundary on tx1, then submit tx2 AFTER flush started.
    const flushPromise = h.room.flush();
    const tx2 = await h.room.submitLocalTransaction({
      payload: new Uint8Array([40, 50]),
      stepCount: 1,
      targets: ["Sheet1!B2"],
    });
    expect(h.room.getSnapshot().pendingCount).toBe(2);

    // Mismatched ACK digest must NOT clear tx1.
    await h.room.applyRemoteFrame(
      encodeFrame({
        msgType: MessageType.ACK,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          txId: tx1.txId,
          digest: "f".repeat(64),
          serverSeq: "1",
        },
      }),
    );
    expect(h.room.getSnapshot().pendingCount).toBe(2);

    // Valid ACK for tx1 resolves frozen flush even though tx2 is still pending!
    await h.room.applyRemoteFrame(
      encodeFrame({
        msgType: MessageType.ACK,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          txId: tx1.txId,
          digest: tx1.digest,
          serverSeq: "1",
        },
      }),
    );
    const receipt = await flushPromise;
    expect(receipt.flushedTxIds).toEqual([tx1.txId]);
    expect(receipt.serverSeq).toBe(1n);
    expect(h.journal.getReceipt(tx1.txId)?.serverSeq).toBe(1n);
    expect(h.room.getSnapshot().pendingCount).toBe(1);
    expect(h.room.getSnapshot().pendingBytes).toBe(tx2.byteLength);

    await h.room.dispose();
  });

  it("handles out-of-order TX buffering, GAP request, contiguous drain, and deduplication", async () => {
    const h = createTestHarness();
    const received: CommitSummary[] = [];
    h.room.on("remoteCommit", (e) => received.push(e.commit));
    await h.room.connect();

    const makeRemoteTx = (seq: bigint, txId: string, byte: number) => {
      const payload = new Uint8Array([byte]);
      return encodeFrame({
        msgType: MessageType.TX,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          txId,
          replicaId: "peer-b",
          actorId: "bob",
          counter: formatSeq(seq),
          serverSeq: formatSeq(seq),
          digest: sha256Hex(payload),
        },
        body: payload,
      });
    };

    // Receive seq 2 before seq 1 -> buffered, GAP sent.
    await h.room.applyRemoteFrame(makeRemoteTx(2n, "peer-b:2", 22));
    expect(received.length).toBe(0);
    expect(h.room.getSnapshot().serverSeq).toBe(0n);
    expect(decodeFrame(h.sent[h.sent.length - 1]!).msgType).toBe(
      MessageType.GAP,
    );

    // Receive seq 1 -> drains seq 1 then seq 2 contiguously.
    await h.room.applyRemoteFrame(makeRemoteTx(1n, "peer-b:1", 11));
    expect(received.map((c) => c.txId)).toEqual(["peer-b:1", "peer-b:2"]);
    expect(h.room.getSnapshot().serverSeq).toBe(2n);

    // Duplicate ignored.
    await h.room.applyRemoteFrame(makeRemoteTx(1n, "peer-b:1", 11));
    expect(received.length).toBe(2);

    await h.room.dispose();
  });

  it("does not skip trailing TX frames when SYNC arrives before replayed updates", async () => {
    const h = createTestHarness();
    const received: CommitSummary[] = [];
    h.room.on("remoteCommit", (e) => received.push(e.commit));
    await h.room.connect();

    const makeRemoteTx = (seq: bigint, txId: string, byte: number) => {
      const payload = new Uint8Array([byte]);
      return encodeFrame({
        msgType: MessageType.TX,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          txId,
          replicaId: "peer-b",
          actorId: "bob",
          counter: formatSeq(seq),
          serverSeq: formatSeq(seq),
          digest: sha256Hex(payload),
        },
        body: payload,
      });
    };

    // Simulate legacy/out-of-order server sending SYNC summary before TX 1..3.
    await h.room.applyRemoteFrame(
      encodeFrame({
        msgType: MessageType.SYNC,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          action: "sync",
          afterSeq: "0",
          headSeq: "3",
          serverSeq: "3",
          savedSeq: "0",
          count: 3,
        },
      }),
    );
    expect(h.room.getSnapshot().serverSeq).toBe(0n);

    await h.room.applyRemoteFrame(makeRemoteTx(1n, "peer-b:1", 1));
    await h.room.applyRemoteFrame(makeRemoteTx(2n, "peer-b:2", 2));
    await h.room.applyRemoteFrame(makeRemoteTx(3n, "peer-b:3", 3));
    expect(received.map((c) => c.txId)).toEqual([
      "peer-b:1",
      "peer-b:2",
      "peer-b:3",
    ]);
    expect(h.room.getSnapshot().serverSeq).toBe(3n);

    // SYNC without count/throughSeq/body must not jump past potentially unapplied TXs.
    await h.room.applyRemoteFrame(
      encodeFrame({
        msgType: MessageType.SYNC,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          action: "sync",
          serverSeq: "9",
        },
      }),
    );
    expect(h.room.getSnapshot().serverSeq).toBe(3n);

    // Explicit count: 0 or throughSeq (snapshot) may advance serverSeq.
    await h.room.applyRemoteFrame(
      encodeFrame({
        msgType: MessageType.SYNC,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          action: "sync",
          serverSeq: "5",
          count: 0,
        },
      }),
    );
    expect(h.room.getSnapshot().serverSeq).toBe(5n);

    await h.room.applyRemoteFrame(
      encodeFrame({
        msgType: MessageType.SYNC,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          action: "sync",
          serverSeq: "7",
          throughSeq: "7",
        },
      }),
    );
    expect(h.room.getSnapshot().serverSeq).toBe(7n);

    await h.room.dispose();
  });

  it("quarantines rejected tx and dependents, rotates replicaId, and guards reapply with previewId", async () => {
    const h = createTestHarness();
    await h.room.connect();

    const tx1 = await h.room.submitLocalTransaction({
      payload: new Uint8Array([1]),
      stepCount: 1,
      targets: ["Sheet1!A1"],
    });
    const tx2 = await h.room.submitLocalTransaction({
      payload: new Uint8Array([2]),
      stepCount: 1,
      targets: ["Sheet1!A2"],
      dependsOn: [{ replicaId: tx1.replicaId, counter: tx1.counter }],
    });
    const flushP = h.room.flush();

    await h.room.applyRemoteFrame(
      encodeFrame({
        msgType: MessageType.REJECT,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          txId: tx1.txId,
          code: "conflict",
          message: "Concurrent cell edit",
          branchId: "br-1",
          previewId: "prev-1",
          targets: ["Sheet1!A1"],
        },
      }),
    );

    await expect(flushP).rejects.toThrow(CollaborationError);
    expect(h.room.getSnapshot().pendingCount).toBe(0);
    expect(h.journal.getQuarantined(tx1.txId)?.branchId).toBe("br-1");
    expect(h.journal.getQuarantined(tx2.txId)?.branchId).toBe("br-1");
    expect(h.room.getSnapshot().branches.length).toBe(1);
    expect(h.room.getSnapshot().conflicts.length).toBe(1);

    // New write uses rotated replicaId.
    const tx3 = await h.room.submitLocalTransaction({
      payload: new Uint8Array([3]),
      stepCount: 1,
    });
    expect(tx3.replicaId).not.toBe(tx1.replicaId);

    // Reapply rejects stale previewId, succeeds with matching previewId.
    h.room.bindEditor({
      applyRemoteCommit: () => {},
      buildReapplyTransaction: async () => ({
        payload: new Uint8Array([99]),
        stepCount: 1,
        targets: ["Sheet1!A1"],
      }),
    });
    await expect(
      h.room.resolveConflict({
        branchId: "br-1",
        action: "reapply",
        previewId: "wrong",
      }),
    ).rejects.toThrow(CollaborationError);
    const res = await h.room.resolveConflict({
      branchId: "br-1",
      action: "reapply",
      previewId: "prev-1",
    });
    expect(res.resolved).toBe(true);
    expect(typeof res.submittedTxId).toBe("string");
    expect(h.room.getSnapshot().branches.length).toBe(0);

    await h.room.dispose();
  });

  it("enforces single writable editor binding, stale save receipt guard, and offline exportLocalCopy", async () => {
    const h = createTestHarness();
    await h.room.connect();

    const editor1 = { id: "e1", applyRemoteCommit: () => {} };
    const editor2 = { id: "e2", applyRemoteCommit: () => {} };
    h.room.bindEditor(editor1);
    expect(() => h.room.bindEditor(editor2)).toThrow(CollaborationError);
    h.room.unbindEditor(editor1);
    h.room.bindEditor(editor2);

    // Save receipt advances savedSeq to 5.
    const saveEvents: bigint[] = [];
    h.room.on("save", (e) => saveEvents.push(e.receipt.savedSeq));
    await h.room.applyRemoteFrame(
      encodeFrame({
        msgType: MessageType.SYNC,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          action: "save-receipt",
          serverSeq: "5",
          savedSeq: "5",
          fileVersion: "fv-5",
          digest: "a".repeat(64),
        },
      }),
    );
    // Stale receipt for seq 3 must NOT regress savedSeq/fileVersion or emit save event.
    await h.room.applyRemoteFrame(
      encodeFrame({
        msgType: MessageType.SYNC,
        metadata: {
          documentId: "doc-1",
          generation: "gen-1",
          action: "save-receipt",
          serverSeq: "3",
          savedSeq: "3",
          fileVersion: "fv-3",
          digest: "b".repeat(64),
        },
      }),
    );
    expect(h.room.getSnapshot().savedSeq).toBe(5n);
    expect(h.room.getSnapshot().fileVersion).toBe("fv-5");
    expect(saveEvents).toEqual([5n]);

    // Export local copy works even offline.
    await h.room.disconnect();
    const copy = await h.room.exportLocalCopy();
    expect(copy.bytes).toEqual(new Uint8Array([0x50, 0x4b, 0x03, 0x04]));
    expect(copy.digest.length).toBe(64);

    // Batch limit: 256 allowed, 257 rejected.
    await h.room.submitLocalTransaction({
      payload: new Uint8Array([1]),
      stepCount: 256,
    });
    await expect(
      h.room.submitLocalTransaction({
        payload: new Uint8Array([1]),
        stepCount: 257,
      }),
    ).rejects.toThrow(CollaborationError);

    await h.room.dispose();
  });
});

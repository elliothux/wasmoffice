import { describe, expect, it } from "bun:test";
import {
  CollaborationError,
  ManagedTransport,
  PresenceManager,
  computeBackoffDelay,
  decodeFrame,
  decodePresenceFrame,
  encodePresenceFrame,
  isAuthFailureClose,
  sanitizePresenceState,
  type CollaborationProvider,
  type CollaborationProviderEventHandler,
  type PresenceChange,
} from "../src/index.js";

function createFakeProvider() {
  const handlers = new Set<CollaborationProviderEventHandler>();
  const sent: Uint8Array[] = [];
  let acceptSend = true;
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
      return true;
    },
    onEvent(handler) {
      handlers.add(handler);
      return () => handlers.delete(handler);
    },
    async close() {},
  };
  return {
    provider,
    sent,
    setAcceptSend: (v: boolean) => {
      acceptSend = v;
    },
    emit: (event: Parameters<CollaborationProviderEventHandler>[0]) => {
      for (const h of handlers) {
        h(event);
      }
    },
  };
}

describe("presence", () => {
  it("round-trips all 4 format RelativeSelection variants and strips/rejects forbidden keys", () => {
    const selections = [
      {
        format: "docx" as const,
        storyId: "body",
        anchor: { itemId: "a1", offset: 3, assoc: "after" as const },
        focus: { itemId: "a1", offset: 5, assoc: "before" as const },
      },
      {
        format: "xlsx" as const,
        sheetId: "sheet-1",
        rowIds: ["r1", "r2"],
        colIds: ["c1"],
        activeRowId: "r1",
        activeColId: "c1",
        direction: "forward" as const,
      },
      {
        format: "pptx" as const,
        slideId: "slide-1",
        objectIds: ["shape-1"],
        x: 120.5,
        y: 80.25,
      },
      {
        format: "pdf" as const,
        pageId: "page-2",
        rect: [10, 20, 100, 40] as const,
      },
    ];

    for (const selection of selections) {
      const encoded = encodePresenceFrame({
        documentId: "doc-1",
        generation: "g-1",
        replicaId: "rep-1",
        sessionId: "sess-1",
        actorId: "alice",
        seq: 7n,
        state: {
          selection,
          activity: "agent-working",
          toolCategory: "cell-format",
          displayName: "Agent",
          isAgent: true,
        },
      });
      const decoded = decodePresenceFrame(decodeFrame(encoded), 1_000);
      expect(decoded.peer?.selection).toEqual(selection);
      expect(decoded.peer?.isAgent).toBe(true);
      expect(decoded.peer?.toolCategory).toBe("cell-format");
    }

    expect(() =>
      sanitizePresenceState({
        selection: null,
        activity: "agent-working",
        ...({ prompt: "secret prompt" } as Record<string, unknown>),
      }),
    ).toThrow(CollaborationError);
    expect(() =>
      sanitizePresenceState({
        selection: null,
        activity: "editing",
        ...({ clipboard: "copied secret" } as Record<string, unknown>),
      }),
    ).toThrow(CollaborationError);
  });

  it("enforces stale session/seq/generation rejection, 45s expiry, leave clear, 100 peer cap, and backpressure drop", () => {
    let now = 100;
    const sent: Uint8Array[] = [];
    let allowSend = true;
    const changes: PresenceChange[] = [];

    const mgr = new PresenceManager({
      documentId: "doc-1",
      replicaId: "self",
      sessionId: "s-self",
      actorId: "self",
      sharePresence: true,
      coalesceMs: 15,
      heartbeatMs: 5_000,
      expiryMs: 45_000,
      maxPresencePeers: 100,
      sendFrame: (frame) => {
        if (!allowSend) {
          return false;
        }
        sent.push(frame);
        return true;
      },
      onChange: (change) => changes.push(change),
      now: () => now,
    });
    mgr.setGeneration("g-1");

    // Wrong generation rejected.
    const wrongGen = encodePresenceFrame({
      documentId: "doc-1",
      generation: "g-old",
      replicaId: "p1",
      sessionId: "s1",
      actorId: "alice",
      seq: 1n,
      state: { selection: null, activity: "viewing" },
    });
    expect(mgr.applyRemoteFrame(decodeFrame(wrongGen))).toBe(false);

    // Valid peer update.
    const mk = (
      replicaId: string,
      sessionId: string,
      seq: bigint,
      leaving = false,
    ) =>
      decodeFrame(
        encodePresenceFrame({
          documentId: "doc-1",
          generation: "g-1",
          replicaId,
          sessionId,
          actorId: replicaId,
          seq,
          leaving,
          state: leaving ? null : { selection: null, activity: "editing" },
        }),
      );

    expect(mgr.applyRemoteFrame(mk("p1", "s1", 2n))).toBe(true);
    expect(mgr.applyRemoteFrame(mk("p1", "s1", 2n))).toBe(false); // dup seq
    expect(mgr.applyRemoteFrame(mk("p1", "s1", 1n))).toBe(false); // older seq
    expect(mgr.applyRemoteFrame(mk("p1", "s1", 3n, true))).toBe(true); // leave
    expect(mgr.peers.length).toBe(0);
    // Cannot resurrect closed session even with higher seq.
    expect(mgr.applyRemoteFrame(mk("p1", "s1", 4n))).toBe(false);
    expect(mgr.peers.length).toBe(0);

    // 100 peer cap with overflowPeerCount folding.
    for (let i = 0; i < 105; i += 1) {
      mgr.applyRemoteFrame(mk(`peer-${String(i).padStart(3, "0")}`, "s1", 1n));
    }
    expect(mgr.peers.length).toBe(100);
    expect(mgr.overflowPeerCount).toBe(5);

    // 45s expiry removes stale peers.
    now += 45_001;
    const expired = mgr.expireStale(now);
    expect(expired.length).toBe(100);
    expect(mgr.peers.length).toBe(0);

    // Backpressure silently drops outgoing presence without throwing.
    allowSend = false;
    mgr.setLocalPresence({ selection: null, activity: "editing" });
    mgr.setLocalPresence(null); // immediate leave attempted, dropped safely
    expect(sent.length).toBe(0);
    expect(changes.length).toBeGreaterThan(0);

    mgr.dispose();
  });
});

describe("provider and backoff", () => {
  it("computes bounded jittered exponential backoff and identifies auth close codes", () => {
    const low = computeBackoffDelay(
      0,
      { baseMs: 100, maxMs: 1000, jitterRatio: 0.25 },
      () => 0,
    );
    const high = computeBackoffDelay(
      0,
      { baseMs: 100, maxMs: 1000, jitterRatio: 0.25 },
      () => 1,
    );
    expect(low).toBe(75);
    expect(high).toBe(125);
    expect(
      computeBackoffDelay(20, { baseMs: 100, maxMs: 1000, jitterRatio: 0 }),
    ).toBe(1000);

    expect(isAuthFailureClose(4401, "")).toBe(true);
    expect(isAuthFailureClose(4403, "")).toBe(true);
    expect(isAuthFailureClose(1008, "Token expired")).toBe(true);
    expect(isAuthFailureClose(1006, "network drop")).toBe(false);
  });

  it("ignores callbacks from superseded connection generations in ManagedTransport", async () => {
    const fake1 = createFakeProvider();
    const events: string[] = [];
    const transport = new ManagedTransport(fake1.provider, {
      onOpen: (g) => events.push(`open:${g}`),
      onMessage: (_f, g) => events.push(`msg:${g}`),
      onDrain: (g) => events.push(`drain:${g}`),
      onClose: (_i, g) => events.push(`close:${g}`),
      onError: (_e, g) => events.push(`err:${g}`),
    });

    await transport.connect({
      documentId: "doc-1",
      token: "t1",
      replicaId: "r1",
    });
    expect(events).toEqual(["open:1"]);
    fake1.setAcceptSend(false);
    expect(transport.sendFrame(new Uint8Array([1, 2, 3]))).toBe(false);
    await transport.close("swap");
    fake1.emit({ type: "message", frame: new Uint8Array([9]) }); // stale after close
    expect(events).toEqual(["open:1"]);
    await transport.dispose();
  });
});

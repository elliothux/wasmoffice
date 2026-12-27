import { describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { isCliEntrypoint, runCli } from "../src/cli.js";
import { evaluateTombstoneGc } from "../src/compaction.js";
import { validateConfig } from "../src/config.js";
import {
  computeSha256Hex,
  decodeFrame,
  encodeFrame,
  MessageType,
} from "../src/protocol.js";
import { createCollaborationServer } from "../src/server.js";
import { createMemoryStorage } from "../src/storage-memory.js";
import { readAllSource } from "../src/storage-types.js";

function openWsClient(url: string) {
  const ws = new WebSocket(url);
  ws.binaryType = "arraybuffer";
  const inbox: ReturnType<typeof decodeFrame>[] = [];
  const waiters: Array<(f: ReturnType<typeof decodeFrame>) => void> = [];
  let closed = false;
  const closePromise = new Promise<CloseEvent>((resolve) => {
    ws.addEventListener("close", (ev) => {
      closed = true;
      resolve(ev);
    });
  });
  ws.addEventListener("message", (ev) => {
    const bytes = new Uint8Array(ev.data as ArrayBuffer);
    const frame = decodeFrame(bytes);
    const waiter = waiters.shift();
    if (waiter) waiter(frame);
    else inbox.push(frame);
  });
  return {
    open: new Promise<void>((resolve, reject) => {
      ws.addEventListener("open", () => resolve());
      ws.addEventListener("error", (err) => reject(err));
    }),
    send(frame: Uint8Array) {
      ws.send(frame);
    },
    nextFrame(): Promise<ReturnType<typeof decodeFrame>> {
      const queued = inbox.shift();
      if (queued) return Promise.resolve(queued);
      return new Promise((resolve) => waiters.push(resolve));
    },
    close() {
      if (!closed) ws.close();
      return closePromise;
    },
    closePromise,
  };
}

describe("CollaborationServer, compaction, HTTP endpoints, and CLI", () => {
  test("end-to-end auth fail-closed, TX commit/dedup, validateUpdate reject, revoke quarantine, save prefix freeze, restore generation bump", async () => {
    const storage = createMemoryStorage();
    await storage.seedDocument({
      tenantId: "t1",
      documentId: "book1",
      version: "v0",
      bytes: new TextEncoder().encode("seed-xlsx"),
      format: "xlsx",
    });

    let allowEditA = true;
    const logs: string[] = [];
    const server = createCollaborationServer({
      mode: "authoritative",
      storage,
      logger: {
        log(entry) {
          logs.push(JSON.stringify(entry));
        },
      },
      authenticate: ({ token }) => {
        if (token === "secret-token-a")
          return { actorId: "alice", tenantId: "t1" };
        if (token === "secret-token-b")
          return { actorId: "bob", tenantId: "t1" };
        return null;
      },
      authorize: ({ action, principal }) => {
        if (action === "edit" && principal.actorId === "alice") {
          return {
            allowed: allowEditA,
            reason: allowEditA ? undefined : "revoked",
          };
        }
        return { allowed: true };
      },
      validateUpdate: async ({ txId }) => {
        if (txId === "tx-bad") {
          return {
            accepted: false,
            code: "conflict",
            reason: "invalid cell op",
          };
        }
        return { accepted: true };
      },
      exportSave: async ({ baseDocument, throughSeq }) =>
        new TextEncoder().encode(
          `${new TextDecoder().decode(await readAllSource(baseDocument.source))}+saved:${throughSeq}`,
        ),
      buildSnapshot: async ({ throughSeq }) =>
        new TextEncoder().encode(`snap:${throughSeq}`),
    });

    const bound = await server.listen(0, "127.0.0.1");
    const httpBase = `http://127.0.0.1:${bound.port}`;
    try {
      // /healthz & /readyz
      expect((await fetch(`${httpBase}/healthz`)).status).toBe(200);
      expect((await fetch(`${httpBase}/readyz`)).status).toBe(200);

      // Fail-closed auth on bad token
      const badClient = openWsClient(`${bound.address}/collaboration`);
      await badClient.open;
      badClient.send(
        encodeFrame({
          msgType: MessageType.HELLO,
          metadata: {
            token: "wrong-secret",
            documentId: "book1",
            replicaId: "r-bad",
          },
        }),
      );
      const rej = await badClient.nextFrame();
      expect(rej.msgType).toBe(MessageType.REJECT);
      expect(rej.metadata.code).toBe("forbidden");
      await badClient.closePromise;

      // Connect Alice & Bob
      const alice = openWsClient(`${bound.address}/collaboration`);
      const bob = openWsClient(`${bound.address}/collaboration`);
      await Promise.all([alice.open, bob.open]);

      alice.send(
        encodeFrame({
          msgType: MessageType.HELLO,
          metadata: {
            token: "secret-token-a",
            documentId: "book1",
            replicaId: "r-a",
          },
        }),
      );
      bob.send(
        encodeFrame({
          msgType: MessageType.HELLO,
          metadata: {
            token: "secret-token-b",
            documentId: "book1",
            replicaId: "r-b",
          },
        }),
      );
      const wA = await alice.nextFrame();
      const wB = await bob.nextFrame();
      expect(wA.msgType).toBe(MessageType.WELCOME);
      expect(wB.msgType).toBe(MessageType.WELCOME);
      expect(wA.metadata.generation).toBe("1");

      // Valid TX from Alice -> ACK to Alice + TX broadcast to Bob
      const payload1 = new TextEncoder().encode("A2=10");
      const digest1 = computeSha256Hex(payload1);
      alice.send(
        encodeFrame({
          msgType: MessageType.TX,
          metadata: { txId: "tx-1", generation: "1", digest: digest1 },
          body: payload1,
        }),
      );
      const ack1 = await alice.nextFrame();
      expect(ack1.msgType).toBe(MessageType.ACK);
      expect(ack1.metadata.serverSeq).toBe("1");
      expect(ack1.metadata.documentId).toBe("book1");
      const bc1 = await bob.nextFrame();
      expect(bc1.msgType).toBe(MessageType.TX);
      expect(bc1.metadata.serverSeq).toBe("1");
      expect(bc1.metadata.documentId).toBe("book1");

      // Retry same txId -> deduplicated ACK
      alice.send(
        encodeFrame({
          msgType: MessageType.TX,
          metadata: { txId: "tx-1", generation: "1", digest: digest1 },
          body: payload1,
        }),
      );
      const ackDedup = await alice.nextFrame();
      expect(ackDedup.msgType).toBe(MessageType.ACK);
      expect(ackDedup.metadata.serverSeq).toBe("1");

      // Isolated validateUpdate rejects tx-bad
      alice.send(
        encodeFrame({
          msgType: MessageType.TX,
          metadata: { txId: "tx-bad", generation: "1" },
          body: new TextEncoder().encode("bad"),
        }),
      );
      const badAck = await alice.nextFrame();
      expect(badAck.msgType).toBe(MessageType.REJECT);
      expect(badAck.metadata.code).toBe("conflict");

      // Coalesced save freezes prefix S=1; tx-2 after S stays unsaved.
      const saved = await server.saveRoom({
        tenantId: "t1",
        documentId: "book1",
        actorId: "bob",
        throughSeq: 1n,
      });
      expect(saved.savedSeq).toBe(1n);

      const payload2 = new TextEncoder().encode("B2=32");
      bob.send(
        encodeFrame({
          msgType: MessageType.TX,
          metadata: {
            txId: "tx-2",
            generation: "1",
            digest: computeSha256Hex(payload2),
          },
          body: payload2,
        }),
      );
      const ack2 = await bob.nextFrame();
      expect(ack2.msgType).toBe(MessageType.ACK);
      expect(ack2.metadata.serverSeq).toBe("2");
      const aliceBc2 = await alice.nextFrame();
      expect(aliceBc2.msgType).toBe(MessageType.TX);
      expect(aliceBc2.metadata.serverSeq).toBe("2");

      // Compaction creates new snapshot while preserving previous snapshot & separating tombstone GC.
      const cp = await server.checkpoint({
        tenantId: "t1",
        documentId: "book1",
        generation: 1n,
      });
      expect(cp.previousSnapshotId).not.toBeNull();
      expect(cp.tombstoneGc.allowGc).toBe(false);
      expect(
        evaluateTombstoneGc(10n, {
          oldestReconnectableSeq: 15n,
          hasActiveUndoDependencies: false,
          hasPendingDependencies: false,
          hasLiveAnchors: false,
          offlineWindowExpired: true,
        }).allowGc,
      ).toBe(true);

      // Revoke Alice -> immediate disconnect & quarantine.
      allowEditA = false;
      alice.send(
        encodeFrame({
          msgType: MessageType.TX,
          metadata: { txId: "tx-after-revoke", generation: "1" },
          body: new TextEncoder().encode("blocked"),
        }),
      );
      const revFrame = await alice.nextFrame();
      expect(revFrame.msgType).toBe(MessageType.REJECT);
      expect(revFrame.metadata.code).toBe("forbidden");
      await alice.closePromise;

      // Management APIs: listVersions -> previewRestore -> idempotent restoreVersion
      const versions = await server.listVersions({
        tenantId: "t1",
        documentId: "book1",
      });
      expect(versions.versions.length).toBeGreaterThanOrEqual(2);
      const plan = await server.previewRestore({
        tenantId: "t1",
        documentId: "book1",
        versionId: "v0",
      });
      const r1 = await server.restoreVersion({
        planId: plan.id,
        expectedHead: plan.head,
        requestId: "restore-1",
      });
      expect(r1.previousGeneration).toBe(1n);
      expect(r1.newGeneration).toBe(2n);
      expect(r1.alreadyApplied).toBe(false);

      // Bob should receive wrong-generation disconnect.
      const bobGenFrame = await bob.nextFrame();
      expect(bobGenFrame.msgType).toBe(MessageType.REJECT);
      expect(bobGenFrame.metadata.code).toBe("wrong-generation");
      await bob.closePromise;

      // Idempotent retry returns same result.
      const r2 = await server.restoreVersion({
        planId: plan.id,
        expectedHead: plan.head,
        requestId: "restore-1",
      });
      expect(r2.alreadyApplied).toBe(true);
      expect(r2.newGeneration).toBe(2n);

      // Metrics sanitized JSON & Prometheus, plus zero tokens/bodies in logs
      const metricsRes = await fetch(`${httpBase}/metrics`);
      expect(metricsRes.status).toBe(200);
      const metricsJson = (await metricsRes.json()) as Record<string, unknown>;
      expect(metricsJson.totalTransactionsAccepted).toBe(2);
      expect(metricsJson.totalTransactionsDeduped).toBe(1);
      expect(metricsJson.totalRestores).toBe(1);

      const promText = await (
        await fetch(`${httpBase}/metrics?format=prometheus`)
      ).text();
      expect(promText).toContain("wasmoffice_collab_tx_accepted_total 2");
      for (const line of logs) {
        expect(line).not.toContain("secret-token-a");
        expect(line).not.toContain("A2=10");
      }

      // /drain flips /readyz to 503
      expect(
        (await fetch(`${httpBase}/drain`, { method: "POST" })).status,
      ).toBe(200);
      expect((await fetch(`${httpBase}/readyz`)).status).toBe(503);
    } finally {
      const closeReport = await server.close();
      expect(closeReport.drained).toBe(true);
      expect(closeReport.incompleteSaves.length).toBe(0);
    }
  });

  test("relay mode disables authoritative save unless single writer is configured", async () => {
    const storage = createMemoryStorage();
    await storage.seedDocument({
      tenantId: "t1",
      documentId: "d1",
      version: "v0",
      bytes: new TextEncoder().encode("x"),
    });
    const server = createCollaborationServer({
      mode: "relay",
      storage,
      authenticate: () => ({ actorId: "u1", tenantId: "t1" }),
      authorize: () => ({ allowed: true }),
    });
    const bound = await server.listen(0, "127.0.0.1");
    try {
      await expect(
        server.saveRoom({ tenantId: "t1", documentId: "d1", actorId: "u1" }),
      ).rejects.toThrow();

      const client = openWsClient(`${bound.address}/collaboration`);
      await client.open;
      client.send(
        encodeFrame({
          msgType: MessageType.HELLO,
          metadata: {
            token: "relay-tok",
            documentId: "d1",
            replicaId: "r-relay",
          },
        }),
      );
      const welcome = await client.nextFrame();
      expect(welcome.msgType).toBe(MessageType.WELCOME);

      client.send(
        encodeFrame({
          msgType: MessageType.SYNC,
          metadata: {
            documentId: "d1",
            generation: String(welcome.metadata.generation),
            action: "save",
            requestId: "save-relay-1",
            throughSeq: "0",
          },
        }),
      );
      const rej = await client.nextFrame();
      expect(rej.msgType).toBe(MessageType.REJECT);
      expect(rej.metadata.code).toBe("forbidden");
      expect(rej.metadata.documentId).toBe("d1");
      expect(rej.metadata.generation).toBe(String(welcome.metadata.generation));
      expect(rej.metadata.requestId).toBe("save-relay-1");
      await client.close();
    } finally {
      await server.close();
    }
  });

  test("WS SYNC action save returns save-receipt when authorized and REJECT when denied", async () => {
    const storage = createMemoryStorage();
    await storage.seedDocument({
      tenantId: "t1",
      documentId: "doc-save",
      version: "v0",
      bytes: new TextEncoder().encode("seed-doc"),
      format: "docx",
    });

    let allowSaveBob = false;
    const server = createCollaborationServer({
      mode: "authoritative",
      storage,
      authenticate: ({ token }) => {
        if (token === "tok-a") return { actorId: "alice", tenantId: "t1" };
        if (token === "tok-b") return { actorId: "bob", tenantId: "t1" };
        return null;
      },
      authorize: ({ action, principal }) => {
        if (action === "save" && principal.actorId === "bob") {
          return {
            allowed: allowSaveBob,
            reason: allowSaveBob ? undefined : "save denied",
          };
        }
        return { allowed: true };
      },
      exportSave: async ({ baseDocument, throughSeq }) =>
        new TextEncoder().encode(
          `${new TextDecoder().decode(await readAllSource(baseDocument.source))}+saved:${throughSeq}`,
        ),
    });

    const bound = await server.listen(0, "127.0.0.1");
    try {
      const alice = openWsClient(`${bound.address}/collaboration`);
      const bob = openWsClient(`${bound.address}/collaboration`);
      await Promise.all([alice.open, bob.open]);

      alice.send(
        encodeFrame({
          msgType: MessageType.HELLO,
          metadata: {
            token: "tok-a",
            documentId: "doc-save",
            replicaId: "r-a",
          },
        }),
      );
      bob.send(
        encodeFrame({
          msgType: MessageType.HELLO,
          metadata: {
            token: "tok-b",
            documentId: "doc-save",
            replicaId: "r-b",
          },
        }),
      );
      const wA = await alice.nextFrame();
      const wB = await bob.nextFrame();
      expect(wA.msgType).toBe(MessageType.WELCOME);
      expect(wB.msgType).toBe(MessageType.WELCOME);
      const gen = String(wA.metadata.generation);

      // Commit one transaction so savedSeq advances to 1.
      const payload = new TextEncoder().encode("hello");
      alice.send(
        encodeFrame({
          msgType: MessageType.TX,
          metadata: {
            txId: "tx-s1",
            generation: gen,
            digest: computeSha256Hex(payload),
          },
          body: payload,
        }),
      );
      const ack = await alice.nextFrame();
      expect(ack.msgType).toBe(MessageType.ACK);
      expect(ack.metadata.serverSeq).toBe("1");
      const bobBc = await bob.nextFrame();
      expect(bobBc.msgType).toBe(MessageType.TX);

      // Authorized save over WS -> SYNC save-receipt matching room-dispatch.ts fields.
      alice.send(
        encodeFrame({
          msgType: MessageType.SYNC,
          metadata: {
            documentId: "doc-save",
            generation: gen,
            afterSeq: "1",
            action: "save",
            requestId: "save-req-1",
            throughSeq: "1",
          },
        }),
      );
      const receipt = await alice.nextFrame();
      expect(receipt.msgType).toBe(MessageType.SYNC);
      expect(receipt.metadata.action).toBe("save-receipt");
      expect(receipt.metadata.requestId).toBe("save-req-1");
      expect(receipt.metadata.documentId).toBe("doc-save");
      expect(receipt.metadata.generation).toBe(gen);
      expect(receipt.metadata.savedSeq).toBe("1");
      expect(receipt.metadata.serverSeq).toBe("1");
      expect(typeof receipt.metadata.fileVersion).toBe("string");
      expect((receipt.metadata.fileVersion as string).length).toBeGreaterThan(
        0,
      );
      expect(typeof receipt.metadata.digest).toBe("string");
      expect((receipt.metadata.digest as string).length).toBe(64);
      expect(typeof receipt.metadata.savedAtMs).toBe("number");

      // Normal SYNC action 'sync' still works.
      alice.send(
        encodeFrame({
          msgType: MessageType.SYNC,
          metadata: {
            documentId: "doc-save",
            generation: gen,
            afterSeq: "1",
            action: "sync",
          },
        }),
      );
      const syncReply = await alice.nextFrame();
      expect(syncReply.msgType).toBe(MessageType.SYNC);
      expect(syncReply.metadata.action).toBe("sync");
      expect(syncReply.metadata.savedSeq).toBe("1");

      // Unauthorized save over WS -> REJECT forbidden with documentId/generation/requestId.
      bob.send(
        encodeFrame({
          msgType: MessageType.SYNC,
          metadata: {
            documentId: "doc-save",
            generation: gen,
            afterSeq: "1",
            action: "save",
            requestId: "save-req-denied",
            throughSeq: "1",
          },
        }),
      );
      const denied = await bob.nextFrame();
      expect(denied.msgType).toBe(MessageType.REJECT);
      expect(denied.metadata.code).toBe("forbidden");
      expect(denied.metadata.documentId).toBe("doc-save");
      expect(denied.metadata.generation).toBe(gen);
      expect(denied.metadata.requestId).toBe("save-req-denied");
      expect(denied.metadata.retryable).toBe(false);

      // Re-checking authorization allows subsequent save by Bob.
      allowSaveBob = true;
      bob.send(
        encodeFrame({
          msgType: MessageType.SYNC,
          metadata: {
            documentId: "doc-save",
            generation: gen,
            afterSeq: "1",
            action: "save",
            requestId: "save-req-bob-ok",
            throughSeq: "1",
          },
        }),
      );
      const bobReceipt = await bob.nextFrame();
      expect(bobReceipt.msgType).toBe(MessageType.SYNC);
      expect(bobReceipt.metadata.action).toBe("save-receipt");
      expect(bobReceipt.metadata.requestId).toBe("save-req-bob-ok");

      await Promise.all([alice.close(), bob.close()]);
    } finally {
      await server.close();
    }
  });

  test("strict config validator and CLI check reject unknown keys and insecure HTTP auth", async () => {
    expect(() =>
      validateConfig({
        listen: "0.0.0.0:8080",
        auth: { endpoint: "https://auth.example/grants" },
        storage: { kind: "memory" },
        unknownExtra: true,
      }),
    ).toThrow();

    expect(() =>
      validateConfig({
        listen: "0.0.0.0:8080",
        auth: { endpoint: "http://remote.example/grants" },
        storage: { kind: "memory" },
      }),
    ).toThrow();

    const dir = mkdtempSync(join(tmpdir(), "wo-cli-"));
    try {
      const cfgPath = join(dir, "office.json");
      writeFileSync(
        cfgPath,
        JSON.stringify({
          listen: "127.0.0.1:8080",
          mode: "authoritative",
          auth: { endpoint: "https://host.example.com/office/grants" },
          storage: {
            kind: "sqlite",
            path: join(dir, "rooms.db"),
            objects: join(dir, "objects"),
          },
          limits: { maxFrameBytes: 1048576, maxPeers: 100, offlineDays: 30 },
        }),
      );
      const exitCode = await runCli(["check", "--config", cfgPath]);
      expect(exitCode).toBe(0);

      const cliUrl = new URL("../src/cli.ts", import.meta.url).href;
      const cliFile = join(dir, "cli.js");
      writeFileSync(cliFile, "// cli\n", "utf8");
      const binDir = join(dir, "node_modules", ".bin");
      const binLink = join(binDir, "wasmoffice-collaboration");
      const unrelated = join(dir, "other.js");
      writeFileSync(unrelated, "// other\n", "utf8");
      await import("node:fs/promises").then((fs) =>
        fs.mkdir(binDir, { recursive: true }),
      );
      symlinkSync(cliFile, binLink);
      const fakeUrl = new URL(`file://${cliFile}`).href;
      expect(isCliEntrypoint(cliFile, fakeUrl)).toBe(true);
      expect(isCliEntrypoint(binLink, fakeUrl)).toBe(true);
      expect(isCliEntrypoint(unrelated, fakeUrl)).toBe(false);
      expect(isCliEntrypoint(join(dir, "missing.js"), fakeUrl)).toBe(false);
      expect(isCliEntrypoint(undefined, fakeUrl)).toBe(false);
      expect(isCliEntrypoint(undefined, cliUrl)).toBe(false);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("reconnect SYNC replays missed TX frames before SYNC summary", async () => {
    const storage = createMemoryStorage();
    await storage.seedDocument({
      tenantId: "t1",
      documentId: "doc-sync",
      version: "v0",
      bytes: new TextEncoder().encode("seed"),
      format: "xlsx",
    });

    const server = createCollaborationServer({
      mode: "authoritative",
      storage,
      authenticate: ({ token }) => {
        if (token === "tok-a") return { actorId: "alice", tenantId: "t1" };
        if (token === "tok-b") return { actorId: "bob", tenantId: "t1" };
        return null;
      },
      authorize: () => ({ allowed: true }),
    });

    const bound = await server.listen(0, "127.0.0.1");
    try {
      const alice = openWsClient(`${bound.address}/collaboration`);
      const bob1 = openWsClient(`${bound.address}/collaboration`);
      await Promise.all([alice.open, bob1.open]);

      alice.send(
        encodeFrame({
          msgType: MessageType.HELLO,
          metadata: {
            token: "tok-a",
            documentId: "doc-sync",
            replicaId: "r-a",
          },
        }),
      );
      bob1.send(
        encodeFrame({
          msgType: MessageType.HELLO,
          metadata: {
            token: "tok-b",
            documentId: "doc-sync",
            replicaId: "r-b",
          },
        }),
      );
      const wA = await alice.nextFrame();
      const wB1 = await bob1.nextFrame();
      expect(wA.msgType).toBe(MessageType.WELCOME);
      expect(wB1.msgType).toBe(MessageType.WELCOME);
      const gen = String(wA.metadata.generation);

      // Bob disconnects before Alice commits 3 transactions.
      await bob1.close();

      for (const [idx, text] of ["tx-a", "tx-b", "tx-c"].entries()) {
        const body = new TextEncoder().encode(text);
        alice.send(
          encodeFrame({
            msgType: MessageType.TX,
            metadata: {
              txId: `tx-${idx + 1}`,
              generation: gen,
              digest: computeSha256Hex(body),
            },
            body,
          }),
        );
        const ack = await alice.nextFrame();
        expect(ack.msgType).toBe(MessageType.ACK);
        expect(ack.metadata.serverSeq).toBe(String(idx + 1));
      }

      // Bob reconnects and requests catch-up from afterSeq = 0.
      const bob2 = openWsClient(`${bound.address}/collaboration`);
      await bob2.open;
      bob2.send(
        encodeFrame({
          msgType: MessageType.HELLO,
          metadata: {
            token: "tok-b",
            documentId: "doc-sync",
            replicaId: "r-b",
            lastServerSeq: "0",
          },
        }),
      );
      const wB2 = await bob2.nextFrame();
      expect(wB2.msgType).toBe(MessageType.WELCOME);

      bob2.send(
        encodeFrame({
          msgType: MessageType.SYNC,
          metadata: {
            documentId: "doc-sync",
            generation: gen,
            afterSeq: "0",
            action: "sync",
          },
        }),
      );

      const f1 = await bob2.nextFrame();
      const f2 = await bob2.nextFrame();
      const f3 = await bob2.nextFrame();
      const f4 = await bob2.nextFrame();
      expect([f1.msgType, f2.msgType, f3.msgType, f4.msgType]).toEqual([
        MessageType.TX,
        MessageType.TX,
        MessageType.TX,
        MessageType.SYNC,
      ]);
      expect([
        f1.metadata.serverSeq,
        f2.metadata.serverSeq,
        f3.metadata.serverSeq,
      ]).toEqual(["1", "2", "3"]);
      expect([f1.metadata.txId, f2.metadata.txId, f3.metadata.txId]).toEqual([
        "tx-1",
        "tx-2",
        "tx-3",
      ]);
      expect(f4.metadata.action).toBe("sync");
      expect(f4.metadata.afterSeq).toBe("0");
      expect(f4.metadata.headSeq).toBe("3");
      expect(f4.metadata.serverSeq).toBe("3");
      expect(f4.metadata.count).toBe(3);

      // Caught-up SYNC sends only a summary frame with count 0.
      bob2.send(
        encodeFrame({
          msgType: MessageType.SYNC,
          metadata: {
            documentId: "doc-sync",
            generation: gen,
            afterSeq: "3",
            action: "sync",
          },
        }),
      );
      const caughtUp = await bob2.nextFrame();
      expect(caughtUp.msgType).toBe(MessageType.SYNC);
      expect(caughtUp.metadata.headSeq).toBe("3");
      expect(caughtUp.metadata.serverSeq).toBe("3");
      expect(caughtUp.metadata.count).toBe(0);

      await Promise.all([alice.close(), bob2.close()]);
    } finally {
      await server.close();
    }
  });
});

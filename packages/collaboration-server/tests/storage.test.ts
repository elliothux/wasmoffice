import { afterEach, describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { computeSha256Hex } from "../src/protocol.js";
import { createMemoryStorage } from "../src/storage-memory.js";
import { createPostgresS3Storage } from "../src/storage-postgres-s3.js";
import type {
  PgClient,
  PgPool,
  PubSubClient,
  S3ObjectStore,
} from "../src/storage-postgres-s3.js";
import { createSqliteStorage } from "../src/storage-sqlite.js";
import { createMemorySource, readAllSource } from "../src/storage-types.js";
import type { StorageAdapter } from "../src/storage-types.js";

const tempDirs: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = mkdtempSync(join(tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop();
    if (dir) rmSync(dir, { recursive: true, force: true });
  }
});

async function runSharedContractSuite(
  storage: StorageAdapter,
  seed: () => Promise<void>,
) {
  await seed();
  const tenantId = "t1";
  const documentId = "doc1";

  const lease1 = await storage.acquireLease({
    tenantId,
    documentId,
    ownerId: "node-1",
    ttlMs: 10_000,
  });
  expect(lease1.fence).toBeGreaterThan(0n);

  // Another owner cannot steal active lease.
  await expect(
    storage.acquireLease({
      tenantId,
      documentId,
      ownerId: "node-2",
      ttlMs: 10_000,
    }),
  ).rejects.toThrow();

  const scope = { tenantId, documentId, generation: lease1.generation };
  const doc = await storage.loadDocument(scope);
  expect(doc.version).toBe("v0");

  // Single authoritative seed claim: second claim with expectedSnapshotId=null fails.
  const snapBytes = new TextEncoder().encode("snapshot-0");
  const snap1 = await storage.saveSnapshot({
    ...scope,
    source: createMemorySource(snapBytes),
    baseVersion: doc.version,
    throughSeq: 0n,
    expectedSnapshotId: null,
    fence: lease1.fence,
  });
  await expect(
    storage.saveSnapshot({
      ...scope,
      source: createMemorySource(new TextEncoder().encode("loser-seed")),
      baseVersion: doc.version,
      throughSeq: 0n,
      expectedSnapshotId: null,
      fence: lease1.fence,
    }),
  ).rejects.toThrow();

  const loadedSnap = await storage.loadSnapshot(scope);
  expect(loadedSnap?.snapshotId).toBe(snap1.snapshotId);

  // Put asset idempotently and check digest mismatch rejection.
  const assetBytes = new TextEncoder().encode("asset-body");
  const assetDigest = computeSha256Hex(assetBytes);
  const put1 = await storage.putAsset({
    ...scope,
    source: createMemorySource(assetBytes, assetDigest),
    digest: assetDigest,
  });
  expect(put1.length).toBe(assetBytes.byteLength);
  const put2 = await storage.putAsset({
    ...scope,
    source: createMemorySource(assetBytes, assetDigest),
    digest: assetDigest,
  });
  expect(put2.digest).toBe(assetDigest);

  // Load unauthorized asset fails.
  await expect(
    storage.loadAsset({
      ...scope,
      digest: assetDigest,
      authorizedDigests: new Set(),
    }),
  ).rejects.toThrow();
  const assetSrc = await storage.loadAsset({
    ...scope,
    digest: assetDigest,
    authorizedDigests: new Set([assetDigest]),
  });
  expect(new TextDecoder().decode(await readAllSource(assetSrc))).toBe(
    "asset-body",
  );

  // Append updates.
  const p1 = new TextEncoder().encode("tx-1-body");
  const p2 = new TextEncoder().encode("tx-2-body");
  const d1 = computeSha256Hex(p1);
  const d2 = computeSha256Hex(p2);
  const receipts = await storage.appendUpdates({
    ...scope,
    expectedHead: 0n,
    fence: lease1.fence,
    transactions: [
      {
        txId: "tx-1",
        actorId: "u1",
        replicaId: "r1",
        digest: d1,
        payload: p1,
        assetDigests: [assetDigest],
      },
      { txId: "tx-2", actorId: "u1", replicaId: "r1", digest: d2, payload: p2 },
    ],
  });
  expect(receipts.map((r) => r.serverSeq)).toEqual([1n, 2n]);

  // Exact replay deduplicates BEFORE tail check.
  const replay = await storage.appendUpdates({
    ...scope,
    expectedHead: 0n,
    fence: lease1.fence,
    transactions: [
      { txId: "tx-1", actorId: "u1", replicaId: "r1", digest: d1, payload: p1 },
      { txId: "tx-2", actorId: "u1", replicaId: "r1", digest: d2, payload: p2 },
    ],
  });
  expect(replay.map((r) => r.serverSeq)).toEqual([1n, 2n]);

  // Mixed committed + new batch must be rejected.
  const p3 = new TextEncoder().encode("tx-3-body");
  await expect(
    storage.appendUpdates({
      ...scope,
      expectedHead: 2n,
      fence: lease1.fence,
      transactions: [
        {
          txId: "tx-2",
          actorId: "u1",
          replicaId: "r1",
          digest: d2,
          payload: p2,
        },
        {
          txId: "tx-3",
          actorId: "u1",
          replicaId: "r1",
          digest: computeSha256Hex(p3),
          payload: p3,
        },
      ],
    }),
  ).rejects.toThrow();

  // Same txId with different digest must be rejected.
  await expect(
    storage.appendUpdates({
      ...scope,
      expectedHead: 2n,
      fence: lease1.fence,
      transactions: [
        {
          txId: "tx-1",
          actorId: "u1",
          replicaId: "r1",
          digest: computeSha256Hex(p3),
          payload: p3,
        },
      ],
    }),
  ).rejects.toThrow();

  // Left-open right-closed loadUpdates paging.
  const page1 = await storage.loadUpdates({
    ...scope,
    after: 0n,
    through: 2n,
    limit: 1,
  });
  expect(page1.entries.map((e) => e.serverSeq)).toEqual([1n]);
  expect(page1.head).toBe(2n);
  const page2 = await storage.loadUpdates({
    ...scope,
    after: 1n,
    through: 2n,
    limit: 5,
  });
  expect(page2.entries.map((e) => e.serverSeq)).toEqual([2n]);

  // Save document conditionally; stale expectedVersion fails.
  const savedDoc = await storage.saveDocument({
    ...scope,
    source: createMemorySource(new TextEncoder().encode("saved-xlsx-v1")),
    expectedVersion: "v0",
    savedSeq: 2n,
    requestId: "req-1",
    fence: lease1.fence,
  });
  expect(savedDoc.savedSeq).toBe(2n);
  await expect(
    storage.saveDocument({
      ...scope,
      source: createMemorySource(new TextEncoder().encode("stale-save")),
      expectedVersion: "v0",
      savedSeq: 2n,
      requestId: "req-2",
      fence: lease1.fence,
    }),
  ).rejects.toThrow();

  const versions = await storage.listVersions({ tenantId, documentId });
  expect(versions.versions.length).toBeGreaterThanOrEqual(2);

  await storage.releaseLease({
    tenantId,
    documentId,
    ownerId: "node-1",
    fence: lease1.fence,
  });
}

describe("Storage adapters", () => {
  test("memory storage satisfies contract and fires all 8 fault hooks", async () => {
    const fired: string[] = [];
    let currentTime = 1_000;
    const storage = createMemoryStorage({
      now: () => currentTime,
      faults: {
        beforeAppend: () => void fired.push("beforeAppend"),
        afterAppend: () => void fired.push("afterAppend"),
        beforeAck: () => void fired.push("beforeAck"),
        afterAck: () => void fired.push("afterAck"),
        afterAssetUpload: () => void fired.push("afterAssetUpload"),
        beforeSnapshotSwap: () => void fired.push("beforeSnapshotSwap"),
        afterSnapshotSwap: () => void fired.push("afterSnapshotSwap"),
        leaseExpired: () => void fired.push("leaseExpired"),
      },
    });
    await runSharedContractSuite(storage, async () => {
      await storage.seedDocument({
        tenantId: "t1",
        documentId: "doc1",
        version: "v0",
        bytes: new TextEncoder().encode("init"),
      });
    });

    // Trigger leaseExpired fault hook.
    const lease = await storage.acquireLease({
      tenantId: "t1",
      documentId: "doc1",
      ownerId: "exp-node",
      ttlMs: 500,
    });
    currentTime += 1_000;
    await expect(
      storage.renewLease({
        tenantId: "t1",
        documentId: "doc1",
        ownerId: "exp-node",
        fence: lease.fence,
        ttlMs: 500,
      }),
    ).rejects.toThrow();

    expect(fired).toContain("beforeAppend");
    expect(fired).toContain("afterAppend");
    expect(fired).toContain("beforeAck");
    expect(fired).toContain("afterAck");
    expect(fired).toContain("afterAssetUpload");
    expect(fired).toContain("beforeSnapshotSwap");
    expect(fired).toContain("afterSnapshotSwap");
    expect(fired).toContain("leaseExpired");
  });

  test("SQLite WAL adapter satisfies contract, persists across restart, and detects gaps & corruption", async () => {
    const dir = makeTempDir("wo-sqlite-");
    const dbPath = join(dir, "rooms.db");
    const objectsDir = join(dir, "objects");

    const s1 = createSqliteStorage({
      path: dbPath,
      objectsDir,
      synchronous: "FULL",
    });
    await runSharedContractSuite(s1, async () => {
      await s1.seedDocument({
        tenantId: "t1",
        documentId: "doc1",
        version: "v0",
        bytes: new TextEncoder().encode("init"),
      });
    });
    const manifest = await s1.exportBackupManifest();
    expect(manifest.entries.length).toBeGreaterThanOrEqual(4);
    expect(manifest.databaseDigest).toBeDefined();
    expect(
      (
        await s1.verifyIntegrity({
          tenantId: "t1",
          documentId: "doc1",
          generation: 1n,
        })
      ).ok,
    ).toBe(true);
    await s1.close();

    // Reopen across simulated restart.
    const s2 = createSqliteStorage({ path: dbPath, objectsDir });
    const meta = await s2.getRoomMeta({ tenantId: "t1", documentId: "doc1" });
    expect(meta?.headSeq).toBe(2n);
    const updates = await s2.loadUpdates({
      tenantId: "t1",
      documentId: "doc1",
      generation: 1n,
      after: 0n,
      through: 2n,
      limit: 10,
    });
    expect(updates.entries.length).toBe(2);

    // Inject sequence gap directly into SQLite and confirm explicit error.
    const rawDb = new DatabaseSync(dbPath);
    rawDb.exec("DELETE FROM updates WHERE server_seq = 1;");
    rawDb.close();
    await expect(
      s2.loadUpdates({
        tenantId: "t1",
        documentId: "doc1",
        generation: 1n,
        after: 0n,
        through: 2n,
        limit: 10,
      }),
    ).rejects.toThrow();

    // Corrupt an object file and confirm verifyIntegrity reports it.
    const docEntry = manifest.entries.find((e) => e.kind === "document");
    if (docEntry) {
      writeFileSync(join(objectsDir, docEntry.key), "corrupted!");
    }
    const check = await s2.verifyIntegrity();
    expect(check.ok).toBe(false);
    await s2.close();
  }, 60_000);

  test("Postgres+S3 adapter handles conditional writes, failed S3 upload not consuming seq, and PubSub hint loss", async () => {
    interface RoomRow {
      tenant_id: string;
      document_id: string;
      generation: string;
      head_seq: string;
      saved_seq: string;
      current_version: string;
      current_snapshot_id: string | null;
      compacted_through: string;
      fence: string;
      lease_owner: string | null;
      lease_expires_at: number | null;
      format: string | null;
      model_version: string | null;
      source_digest: string | null;
    }

    const rooms = new Map<string, RoomRow>();
    const docs = new Map<string, Record<string, unknown>>();
    const snaps = new Map<string, Record<string, unknown>>();
    const updates: Record<string, unknown>[] = [];
    const receipts = new Map<string, Record<string, unknown>>();
    const assets = new Set<string>();
    const assetRefs = new Set<string>();
    const versions: Record<string, unknown>[] = [];
    const s3 = new Map<string, Uint8Array>();
    const subscribers = new Map<string, Set<(msg: string) => void>>();
    let failNextS3Put = false;
    let dropPubSub = false;

    const sql: PgPool = {
      async connect(): Promise<PgClient> {
        return {
          release() {},
          async query(text: string, params: readonly unknown[] = []) {
            const q = text.replace(/\s+/g, " ").trim();
            if (q === "BEGIN" || q === "COMMIT" || q === "ROLLBACK") {
              return { rows: [], rowCount: 0 };
            }
            if (
              q.startsWith(
                "SELECT *, (lease_expires_at IS NOT NULL AND lease_expires_at > NOW())",
              )
            ) {
              const r = rooms.get(`${String(params[0])}\0${String(params[1])}`);
              return {
                rows: r
                  ? [
                      {
                        ...r,
                        lease_active:
                          r.lease_expires_at !== null &&
                          r.lease_expires_at > Date.now(),
                      },
                    ]
                  : [],
                rowCount: r ? 1 : 0,
              };
            }
            if (
              q.startsWith(
                "SELECT *, (lease_expires_at IS NOT NULL AND lease_expires_at <= NOW())",
              )
            ) {
              const r = rooms.get(`${String(params[0])}\0${String(params[1])}`);
              return {
                rows: r
                  ? [
                      {
                        ...r,
                        lease_expired:
                          r.lease_expires_at !== null &&
                          r.lease_expires_at <= Date.now(),
                      },
                    ]
                  : [],
                rowCount: r ? 1 : 0,
              };
            }
            if (q.startsWith("INSERT INTO collab_rooms")) {
              const row: RoomRow = {
                tenant_id: String(params[0]),
                document_id: String(params[1]),
                generation: "1",
                head_seq: "0",
                saved_seq: "0",
                current_version: "v0",
                current_snapshot_id: null,
                compacted_through: "0",
                fence: "1",
                lease_owner: String(params[2]),
                lease_expires_at: Date.now() + Number(params[3]),
                format: null,
                model_version: null,
                source_digest: null,
              };
              rooms.set(`${row.tenant_id}\0${row.document_id}`, row);
              return { rows: [{ ...row }], rowCount: 1 };
            }
            if (q.startsWith("UPDATE collab_rooms SET fence = $1")) {
              const r = rooms.get(`${String(params[3])}\0${String(params[4])}`);
              if (!r) return { rows: [], rowCount: 0 };
              r.fence = String(params[0]);
              r.lease_owner = String(params[1]);
              r.lease_expires_at = Date.now() + Number(params[2]);
              return { rows: [{ ...r }], rowCount: 1 };
            }
            if (q.startsWith("UPDATE collab_rooms SET lease_owner = NULL")) {
              const r = rooms.get(`${String(params[0])}\0${String(params[1])}`);
              if (
                r &&
                r.lease_owner === String(params[2]) &&
                r.fence === String(params[3])
              ) {
                r.lease_owner = null;
                r.lease_expires_at = null;
              }
              return { rows: [], rowCount: 1 };
            }
            if (
              q.startsWith(
                "UPDATE collab_rooms SET current_version = $1, saved_seq = $2",
              )
            ) {
              const r = rooms.get(`${String(params[3])}\0${String(params[4])}`);
              if (r) {
                r.current_version = String(params[0]);
                r.saved_seq = String(params[1]);
                r.source_digest = String(params[2]);
              }
              return { rows: [], rowCount: 1 };
            }
            if (
              q.startsWith("UPDATE collab_rooms SET current_snapshot_id = $1")
            ) {
              const r = rooms.get(`${String(params[2])}\0${String(params[3])}`);
              if (r) {
                r.current_snapshot_id = String(params[0]);
                r.compacted_through = String(params[1]);
              }
              return { rows: [], rowCount: 1 };
            }
            if (q.startsWith("UPDATE collab_rooms SET head_seq = $1")) {
              const r = rooms.get(`${String(params[1])}\0${String(params[2])}`);
              if (r) r.head_seq = String(params[0]);
              return { rows: [], rowCount: 1 };
            }
            if (q.startsWith("SELECT current_version FROM collab_rooms")) {
              const r = rooms.get(`${String(params[0])}\0${String(params[1])}`);
              return {
                rows: r ? [{ current_version: r.current_version }] : [],
                rowCount: r ? 1 : 0,
              };
            }
            if (
              q.startsWith(
                "SELECT generation, current_snapshot_id FROM collab_rooms",
              )
            ) {
              const r = rooms.get(`${String(params[0])}\0${String(params[1])}`);
              return {
                rows: r
                  ? [
                      {
                        generation: r.generation,
                        current_snapshot_id: r.current_snapshot_id,
                      },
                    ]
                  : [],
                rowCount: r ? 1 : 0,
              };
            }
            if (
              q.startsWith(
                "SELECT generation, head_seq, compacted_through FROM collab_rooms",
              )
            ) {
              const r = rooms.get(`${String(params[0])}\0${String(params[1])}`);
              return {
                rows: r
                  ? [
                      {
                        generation: r.generation,
                        head_seq: r.head_seq,
                        compacted_through: r.compacted_through,
                      },
                    ]
                  : [],
                rowCount: r ? 1 : 0,
              };
            }
            if (q.startsWith("SELECT head_seq FROM collab_rooms")) {
              const r = rooms.get(`${String(params[0])}\0${String(params[1])}`);
              return {
                rows:
                  r && r.generation === String(params[2])
                    ? [{ head_seq: r.head_seq }]
                    : [],
                rowCount: r ? 1 : 0,
              };
            }
            if (q.startsWith("SELECT * FROM collab_documents")) {
              const d = docs.get(
                `${String(params[0])}\0${String(params[1])}\0${String(params[2])}`,
              );
              return { rows: d ? [d] : [], rowCount: d ? 1 : 0 };
            }
            if (q.startsWith("INSERT INTO collab_documents")) {
              const key = `${String(params[0])}\0${String(params[1])}\0${String(params[2])}`;
              docs.set(key, {
                tenant_id: params[0],
                document_id: params[1],
                version: params[2],
                generation: params[3],
                saved_seq: params[4],
                digest: params[5],
                size: params[6],
                object_key: params[7],
              });
              return { rows: [], rowCount: 1 };
            }
            if (q.startsWith("INSERT INTO collab_snapshots")) {
              const key = `${String(params[0])}\0${String(params[1])}\0${String(params[2])}\0${String(params[3])}`;
              snaps.set(key, {
                snapshot_id: params[3],
                base_version: params[4],
                through_seq: params[5],
                digest: params[6],
                size: params[7],
                object_key: params[8],
                previous_snapshot_id: params[9],
              });
              return { rows: [], rowCount: 1 };
            }
            if (q.startsWith("SELECT * FROM collab_snapshots")) {
              const s = snaps.get(
                `${String(params[0])}\0${String(params[1])}\0${String(params[2])}\0${String(params[3])}`,
              );
              return { rows: s ? [s] : [], rowCount: s ? 1 : 0 };
            }
            if (q.startsWith("INSERT INTO collab_assets")) {
              assets.add(`${String(params[0])}\0${String(params[1])}`);
              return { rows: [], rowCount: 1 };
            }
            if (q.startsWith("INSERT INTO collab_asset_refs")) {
              assetRefs.add(
                `${String(params[0])}\0${String(params[1])}\0${String(params[2])}\0${String(params[3])}`,
              );
              return { rows: [], rowCount: 1 };
            }
            if (q.startsWith("SELECT digest FROM collab_assets")) {
              const ok = assets.has(
                `${String(params[0])}\0${String(params[1])}`,
              );
              return {
                rows: ok ? [{ digest: params[1] }] : [],
                rowCount: ok ? 1 : 0,
              };
            }
            if (
              q.startsWith(
                "SELECT a.object_key, a.size, a.digest FROM collab_assets",
              )
            ) {
              const key = `${String(params[0])}\0${String(params[1])}\0${String(params[2])}\0${String(params[3])}`;
              if (!assetRefs.has(key)) return { rows: [], rowCount: 0 };
              const digest = String(params[3]);
              const objKey = `wasmoffice-collab/${encodeURIComponent(String(params[0]))}/assets/${digest.slice(0, 2)}/${digest}`;
              const body = s3.get(objKey);
              return {
                rows: body
                  ? [{ object_key: objKey, size: body.byteLength, digest }]
                  : [],
                rowCount: body ? 1 : 0,
              };
            }
            if (
              q.startsWith(
                "SELECT tx_id, digest, server_seq, actor_id FROM collab_receipts",
              )
            ) {
              const r = receipts.get(
                `${String(params[0])}\0${String(params[1])}\0${String(params[2])}\0${String(params[3])}`,
              );
              return { rows: r ? [r] : [], rowCount: r ? 1 : 0 };
            }
            if (q.startsWith("INSERT INTO collab_receipts")) {
              const key = `${String(params[0])}\0${String(params[1])}\0${String(params[2])}\0${String(params[3])}`;
              receipts.set(key, {
                tx_id: params[3],
                digest: params[4],
                server_seq: params[5],
                actor_id: params[6],
              });
              return { rows: [], rowCount: 1 };
            }
            if (q.startsWith("INSERT INTO collab_updates")) {
              updates.push({
                tenant_id: params[0],
                document_id: params[1],
                generation: params[2],
                server_seq: params[3],
                tx_id: params[4],
                actor_id: params[5],
                replica_id: params[6],
                digest: params[7],
                size: params[8],
                object_key: params[9],
                asset_digests: JSON.parse(String(params[10])),
                metadata: params[11] ? JSON.parse(String(params[11])) : null,
              });
              return { rows: [], rowCount: 1 };
            }
            if (q.startsWith("SELECT * FROM collab_updates")) {
              const after = BigInt(String(params[3]));
              const through = BigInt(String(params[4]));
              const limit = Number(params[5]);
              const matched = updates
                .filter(
                  (u) =>
                    u.tenant_id === params[0] &&
                    u.document_id === params[1] &&
                    u.generation === params[2] &&
                    BigInt(String(u.server_seq)) > after &&
                    BigInt(String(u.server_seq)) <= through,
                )
                .sort((a, b) =>
                  BigInt(String(a.server_seq)) < BigInt(String(b.server_seq))
                    ? -1
                    : 1,
                )
                .slice(0, limit);
              return { rows: matched, rowCount: matched.length };
            }
            if (q.startsWith("INSERT INTO collab_versions")) {
              versions.push({
                tenant_id: params[0],
                document_id: params[1],
                version_id: params[2],
                generation: params[3],
                saved_seq: params[4],
                digest: params[5],
                summary: params[6],
                parent_version_id: params[7],
                created_at: Date.now(),
              });
              return { rows: [], rowCount: 1 };
            }
            if (q.startsWith("SELECT * FROM collab_versions")) {
              return {
                rows: [...versions].reverse(),
                rowCount: versions.length,
              };
            }
            return { rows: [], rowCount: 0 };
          },
        };
      },
    };

    const objects: S3ObjectStore = {
      async putObjectIfAbsent(input) {
        if (failNextS3Put) {
          failNextS3Put = false;
          throw new Error("simulated S3 write failure");
        }
        if (s3.has(input.key)) return { created: false };
        s3.set(input.key, input.body.slice());
        return { created: true, etag: input.digest };
      },
      async getObject(input) {
        const body = s3.get(input.key);
        return body ? { body: body.slice() } : null;
      },
      async getObjectRange(input) {
        const body = s3.get(input.key);
        return body ? body.slice(input.start, input.end) : null;
      },
      async headObject(input) {
        const body = s3.get(input.key);
        return body ? { size: body.byteLength } : null;
      },
    };

    const pubsub: PubSubClient = {
      async publish(channel, message) {
        if (dropPubSub) return;
        for (const fn of subscribers.get(channel) ?? []) fn(message);
      },
      async subscribe(channel, onMessage) {
        let set = subscribers.get(channel);
        if (!set) {
          set = new Set();
          subscribers.set(channel, set);
        }
        set.add(onMessage);
        return async () => {
          set.delete(onMessage);
        };
      },
    };

    const adapter = createPostgresS3Storage({ sql, objects, pubsub });
    const hints: bigint[] = [];
    const unsub = await adapter.subscribeHighWatermark(
      { tenantId: "t1", documentId: "doc1" },
      (h) => hints.push(h.headSeq),
    );

    await runSharedContractSuite(adapter, async () => {
      const initBytes = new TextEncoder().encode("init");
      const initDigest = computeSha256Hex(initBytes);
      const initKey = `wasmoffice-collab/t1/documents/${initDigest.slice(0, 2)}/${initDigest}`;
      s3.set(initKey, initBytes);
      rooms.set("t1\0doc1", {
        tenant_id: "t1",
        document_id: "doc1",
        generation: "1",
        head_seq: "0",
        saved_seq: "0",
        current_version: "v0",
        current_snapshot_id: null,
        compacted_through: "0",
        fence: "0",
        lease_owner: null,
        lease_expires_at: null,
        format: null,
        model_version: null,
        source_digest: initDigest,
      });
      docs.set("t1\0doc1\0v0", {
        tenant_id: "t1",
        document_id: "doc1",
        version: "v0",
        generation: "1",
        saved_seq: "0",
        digest: initDigest,
        size: initBytes.byteLength,
        object_key: initKey,
      });
      versions.push({
        tenant_id: "t1",
        document_id: "doc1",
        version_id: "v0",
        generation: "1",
        saved_seq: "0",
        digest: initDigest,
        summary: "seed",
        parent_version_id: null,
        created_at: Date.now(),
      });
    });

    expect(hints).toContain(2n);

    // Failed S3 upload must NOT consume serverSeq!
    const lease = await adapter.acquireLease({
      tenantId: "t1",
      documentId: "doc1",
      ownerId: "n1",
      ttlMs: 10_000,
    });
    failNextS3Put = true;
    const pFail = new TextEncoder().encode("fail-payload");
    await expect(
      adapter.appendUpdates({
        tenantId: "t1",
        documentId: "doc1",
        generation: 1n,
        expectedHead: 2n,
        fence: lease.fence,
        transactions: [
          {
            txId: "tx-fail",
            actorId: "u1",
            replicaId: "r1",
            digest: computeSha256Hex(pFail),
            payload: pFail,
          },
        ],
      }),
    ).rejects.toThrow();
    expect(
      await adapter.pollHighWatermark({
        tenantId: "t1",
        documentId: "doc1",
        generation: 1n,
      }),
    ).toBe(2n);

    // Dropped pub/sub hint recovers via pollHighWatermark.
    dropPubSub = true;
    const pOk = new TextEncoder().encode("ok-after-drop");
    await adapter.appendUpdates({
      tenantId: "t1",
      documentId: "doc1",
      generation: 1n,
      expectedHead: 2n,
      fence: lease.fence,
      transactions: [
        {
          txId: "tx-ok",
          actorId: "u1",
          replicaId: "r1",
          digest: computeSha256Hex(pOk),
          payload: pOk,
        },
      ],
    });
    expect(
      await adapter.pollHighWatermark({
        tenantId: "t1",
        documentId: "doc1",
        generation: 1n,
      }),
    ).toBe(3n);
    await unsub();
  });
});

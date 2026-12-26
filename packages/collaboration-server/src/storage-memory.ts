import { randomUUID } from "node:crypto";
import { CollaborationError, computeSha256Hex } from "./protocol.js";
import {
  assertValidDigest,
  createMemorySource,
  genKey,
  readAllSource,
  roomKey,
  throwIfAborted,
  verifySourceDigest,
} from "./storage-types.js";
import type {
  AcquireLeaseInput,
  AppendUpdatesInput,
  AssetResult,
  DocumentRecord,
  FaultHookMap,
  FaultHookPoint,
  GetRoomMetaInput,
  ImmutableSource,
  LeaseRecord,
  ListVersionsInput,
  ListVersionsResult,
  LoadAssetInput,
  LoadDocumentInput,
  LoadUpdatesInput,
  LoadUpdatesResult,
  LookupReceiptInput,
  PutAssetInput,
  RecordVersionInput,
  ReleaseLeaseInput,
  RenewLeaseInput,
  RoomMetaRecord,
  SaveDocumentInput,
  SavedDocumentResult,
  SaveSnapshotInput,
  SavedSnapshotResult,
  SetGenerationInput,
  SetGenerationResult,
  SnapshotRecord,
  StorageAdapter,
  StorageScope,
  StoredUpdateEntry,
  UpdateReceipt,
  VersionRecord,
} from "./storage-types.js";

export interface MemoryStorageOptions {
  readonly faults?: FaultHookMap | undefined;
  readonly now?: (() => number) | undefined;
}

export interface MemoryRoomState {
  tenantId: string;
  documentId: string;
  generation: bigint;
  headSeq: bigint;
  savedSeq: bigint;
  currentVersion: string;
  currentSnapshotId: string | null;
  compactedThrough: bigint;
  fence: bigint;
  leaseOwner: string | null;
  leaseExpiresAtMs: number | null;
  format?: string | undefined;
  modelVersion?: string | undefined;
  sourceDigest?: string | undefined;
}

export interface MemoryStorageAdapter extends StorageAdapter {
  seedDocument(input: {
    tenantId: string;
    documentId: string;
    generation?: bigint;
    version: string;
    bytes: Uint8Array;
    savedSeq?: bigint;
    format?: string;
    modelVersion?: string;
  }): Promise<DocumentRecord>;
  setFaults(faults: FaultHookMap): void;
  getRoomSnapshot(tenantId: string, documentId: string): MemoryRoomState | null;
  getStats(): {
    rooms: number;
    documents: number;
    snapshots: number;
    updates: number;
    receipts: number;
    assets: number;
    versions: number;
  };
}

interface StoredDoc {
  version: string;
  generation: bigint;
  savedSeq: bigint;
  bytes: Uint8Array;
  digest: string;
}

interface StoredSnap {
  snapshotId: string;
  baseVersion: string;
  throughSeq: bigint;
  bytes: Uint8Array;
  digest: string;
  previousSnapshotId: string | null;
}

interface StoredAsset {
  digest: string;
  bytes: Uint8Array;
  referencedBy: Set<string>;
}

export function createMemoryStorage(
  options: MemoryStorageOptions = {},
): MemoryStorageAdapter {
  let faults: FaultHookMap = { ...options.faults };
  const now = options.now ?? (() => Date.now());

  const rooms = new Map<string, MemoryRoomState>();
  const documents = new Map<string, Map<string, StoredDoc>>();
  const snapshots = new Map<string, Map<string, StoredSnap>>();
  const updateLogs = new Map<string, StoredUpdateEntry[]>();
  const receipts = new Map<string, Map<string, UpdateReceipt>>();
  const assets = new Map<string, StoredAsset>();
  const versions = new Map<string, VersionRecord[]>();
  const restoreRequests = new Map<string, SetGenerationResult>();

  const runFault = async (
    point: FaultHookPoint,
    tenantId: string,
    documentId: string,
    generation: bigint,
    detail?: Readonly<Record<string, unknown>>,
  ): Promise<void> => {
    const hook = faults[point];
    if (hook) {
      await hook({ point, tenantId, documentId, generation, detail });
    }
  };

  const getOrCreateRoom = (
    tenantId: string,
    documentId: string,
    generation: bigint,
  ): MemoryRoomState => {
    const key = roomKey(tenantId, documentId);
    let room = rooms.get(key);
    if (!room) {
      room = {
        tenantId,
        documentId,
        generation,
        headSeq: 0n,
        savedSeq: 0n,
        currentVersion: "",
        currentSnapshotId: null,
        compactedThrough: 0n,
        fence: 0n,
        leaseOwner: null,
        leaseExpiresAtMs: null,
      };
      rooms.set(key, room);
    }
    return room;
  };

  const assertWritableFence = async (
    tenantId: string,
    documentId: string,
    generation: bigint,
    fence: bigint,
  ): Promise<MemoryRoomState> => {
    const room = rooms.get(roomKey(tenantId, documentId));
    if (!room) {
      throw new CollaborationError("conflict", "Room does not exist");
    }
    if (room.generation !== generation) {
      throw new CollaborationError(
        "wrong-generation",
        `Expected generation ${room.generation.toString(10)}, got ${generation.toString(10)}`,
      );
    }
    if (room.leaseExpiresAtMs !== null && room.leaseExpiresAtMs <= now()) {
      await runFault("leaseExpired", tenantId, documentId, generation, {
        fence: fence.toString(10),
      });
      throw new CollaborationError("conflict", "Room write lease expired", {
        retryable: true,
        recovery: "acquire-lease",
      });
    }
    if (room.fence !== fence || fence <= 0n) {
      throw new CollaborationError(
        "conflict",
        `Stale fence token: current=${room.fence.toString(10)}, provided=${fence.toString(10)}`,
        { retryable: false, recovery: "reacquire-lease" },
      );
    }
    return room;
  };

  const assetKey = (tenantId: string, digest: string): string =>
    `${tenantId}\0${digest}`;

  return {
    async seedDocument(input): Promise<DocumentRecord> {
      const generation = input.generation ?? 1n;
      const savedSeq = input.savedSeq ?? 0n;
      const bytes = input.bytes.slice();
      const digest = computeSha256Hex(bytes);
      const rk = roomKey(input.tenantId, input.documentId);

      let docMap = documents.get(rk);
      if (!docMap) {
        docMap = new Map<string, StoredDoc>();
        documents.set(rk, docMap);
      }
      docMap.set(input.version, {
        version: input.version,
        generation,
        savedSeq,
        bytes,
        digest,
      });

      const room = getOrCreateRoom(
        input.tenantId,
        input.documentId,
        generation,
      );
      room.generation = generation;
      room.currentVersion = input.version;
      room.savedSeq = savedSeq;
      room.sourceDigest = digest;
      if (input.format !== undefined) {
        room.format = input.format;
      }
      if (input.modelVersion !== undefined) {
        room.modelVersion = input.modelVersion;
      }

      let verList = versions.get(rk);
      if (!verList) {
        verList = [];
        versions.set(rk, verList);
      }
      if (!verList.some((v) => v.versionId === input.version)) {
        verList.push({
          versionId: input.version,
          generation,
          savedSeq,
          digest,
          createdAtMs: now(),
          summary: "seed",
          parentVersionId: null,
        });
      }

      return {
        version: input.version,
        generation,
        savedSeq,
        source: createMemorySource(bytes, digest),
      };
    },

    setFaults(nextFaults: FaultHookMap): void {
      faults = { ...nextFaults };
    },

    getRoomSnapshot(
      tenantId: string,
      documentId: string,
    ): MemoryRoomState | null {
      const room = rooms.get(roomKey(tenantId, documentId));
      return room ? { ...room } : null;
    },

    getStats() {
      let docCount = 0;
      for (const m of documents.values()) docCount += m.size;
      let snapCount = 0;
      for (const m of snapshots.values()) snapCount += m.size;
      let updateCount = 0;
      for (const list of updateLogs.values()) updateCount += list.length;
      let receiptCount = 0;
      for (const m of receipts.values()) receiptCount += m.size;
      let versionCount = 0;
      for (const list of versions.values()) versionCount += list.length;
      return {
        rooms: rooms.size,
        documents: docCount,
        snapshots: snapCount,
        updates: updateCount,
        receipts: receiptCount,
        assets: assets.size,
        versions: versionCount,
      };
    },

    async loadDocument(input: LoadDocumentInput): Promise<DocumentRecord> {
      throwIfAborted(input.signal);
      const rk = roomKey(input.tenantId, input.documentId);
      const room = rooms.get(rk);
      const docMap = documents.get(rk);
      if (!room || !docMap) {
        throw new CollaborationError(
          "conflict",
          `Document not found: ${input.documentId}`,
        );
      }
      const targetVersion = input.version ?? room.currentVersion;
      const doc = docMap.get(targetVersion);
      if (!doc) {
        throw new CollaborationError(
          "conflict",
          `Document version not found: ${targetVersion}`,
        );
      }
      return {
        version: doc.version,
        generation: doc.generation,
        savedSeq: doc.savedSeq,
        source: createMemorySource(doc.bytes, doc.digest),
      };
    },

    async saveDocument(input: SaveDocumentInput): Promise<SavedDocumentResult> {
      throwIfAborted(input.signal);
      const room = await assertWritableFence(
        input.tenantId,
        input.documentId,
        input.generation,
        input.fence,
      );
      if (room.currentVersion !== input.expectedVersion) {
        throw new CollaborationError(
          "conflict",
          `Document version conflict: expected ${input.expectedVersion}, current ${room.currentVersion}`,
          { recovery: "reload-document" },
        );
      }
      if (input.savedSeq < room.savedSeq) {
        throw new CollaborationError(
          "conflict",
          `Cannot regress savedSeq from ${room.savedSeq.toString(10)} to ${input.savedSeq.toString(10)}`,
        );
      }
      const bytes = await readAllSource(input.source);
      verifySourceDigest(bytes, input.source.digest, "document");
      const digest = computeSha256Hex(bytes);
      const newVersion = `v-${input.savedSeq.toString(10)}-${input.requestId}`;

      const rk = roomKey(input.tenantId, input.documentId);
      let docMap = documents.get(rk);
      if (!docMap) {
        docMap = new Map<string, StoredDoc>();
        documents.set(rk, docMap);
      }
      const existing = docMap.get(newVersion);
      if (existing) {
        if (existing.digest !== digest) {
          throw new CollaborationError(
            "conflict",
            "Version already exists with different digest",
          );
        }
        return {
          version: existing.version,
          savedSeq: existing.savedSeq,
          digest: existing.digest,
        };
      }

      const parentVersionId = room.currentVersion || null;
      docMap.set(newVersion, {
        version: newVersion,
        generation: input.generation,
        savedSeq: input.savedSeq,
        bytes,
        digest,
      });
      room.currentVersion = newVersion;
      room.savedSeq = input.savedSeq;
      room.sourceDigest = digest;

      let verList = versions.get(rk);
      if (!verList) {
        verList = [];
        versions.set(rk, verList);
      }
      verList.push({
        versionId: newVersion,
        generation: input.generation,
        savedSeq: input.savedSeq,
        digest,
        createdAtMs: now(),
        summary: input.summary,
        parentVersionId,
      });

      return { version: newVersion, savedSeq: input.savedSeq, digest };
    },

    async loadSnapshot(input: StorageScope): Promise<SnapshotRecord | null> {
      throwIfAborted(input.signal);
      const rk = roomKey(input.tenantId, input.documentId);
      const room = rooms.get(rk);
      if (
        !room ||
        room.generation !== input.generation ||
        room.currentSnapshotId === null
      ) {
        return null;
      }
      const snapMap = snapshots.get(
        genKey(input.tenantId, input.documentId, input.generation),
      );
      const snap = snapMap?.get(room.currentSnapshotId);
      if (!snap) {
        return null;
      }
      return {
        snapshotId: snap.snapshotId,
        source: createMemorySource(snap.bytes, snap.digest),
        throughSeq: snap.throughSeq,
        baseVersion: snap.baseVersion,
        previousSnapshotId: snap.previousSnapshotId,
      };
    },

    async saveSnapshot(input: SaveSnapshotInput): Promise<SavedSnapshotResult> {
      throwIfAborted(input.signal);
      const room = await assertWritableFence(
        input.tenantId,
        input.documentId,
        input.generation,
        input.fence,
      );
      if (room.currentSnapshotId !== input.expectedSnapshotId) {
        throw new CollaborationError(
          "conflict",
          `Snapshot conflict: expected ${String(input.expectedSnapshotId)}, current ${String(room.currentSnapshotId)}`,
          { recovery: "reload-snapshot" },
        );
      }
      const bytes = await readAllSource(input.source);
      verifySourceDigest(bytes, input.source.digest, "snapshot");
      const digest = computeSha256Hex(bytes);

      await runFault(
        "beforeSnapshotSwap",
        input.tenantId,
        input.documentId,
        input.generation,
        {
          throughSeq: input.throughSeq.toString(10),
          expectedSnapshotId: input.expectedSnapshotId,
        },
      );

      const gk = genKey(input.tenantId, input.documentId, input.generation);
      let snapMap = snapshots.get(gk);
      if (!snapMap) {
        snapMap = new Map<string, StoredSnap>();
        snapshots.set(gk, snapMap);
      }
      const snapshotId = `snap-${input.throughSeq.toString(10)}-${randomUUID()}`;
      snapMap.set(snapshotId, {
        snapshotId,
        baseVersion: input.baseVersion,
        throughSeq: input.throughSeq,
        bytes,
        digest,
        previousSnapshotId: room.currentSnapshotId,
      });
      room.currentSnapshotId = snapshotId;
      if (input.throughSeq > room.compactedThrough) {
        room.compactedThrough = input.throughSeq;
      }

      await runFault(
        "afterSnapshotSwap",
        input.tenantId,
        input.documentId,
        input.generation,
        {
          snapshotId,
          throughSeq: input.throughSeq.toString(10),
        },
      );

      return {
        snapshotId,
        throughSeq: input.throughSeq,
        baseVersion: input.baseVersion,
        digest,
      };
    },

    async appendUpdates(
      input: AppendUpdatesInput,
    ): Promise<readonly UpdateReceipt[]> {
      throwIfAborted(input.signal);
      const room = await assertWritableFence(
        input.tenantId,
        input.documentId,
        input.generation,
        input.fence,
      );
      if (input.transactions.length === 0) {
        return [];
      }

      const gk = genKey(input.tenantId, input.documentId, input.generation);
      let receiptMap = receipts.get(gk);
      if (!receiptMap) {
        receiptMap = new Map<string, UpdateReceipt>();
        receipts.set(gk, receiptMap);
      }

      // Check deduplication BEFORE tail check, rejecting mixed new+old batches.
      let existingCount = 0;
      const existingReceipts: UpdateReceipt[] = [];
      for (const tx of input.transactions) {
        const found = receiptMap.get(tx.txId);
        if (found) {
          if (found.digest !== tx.digest) {
            throw new CollaborationError(
              "conflict",
              `Transaction ${tx.txId} already committed with a different digest`,
              { txId: tx.txId, retryable: false },
            );
          }
          existingCount += 1;
          existingReceipts.push(found);
        }
      }

      if (existingCount === input.transactions.length) {
        await runFault(
          "beforeAck",
          input.tenantId,
          input.documentId,
          input.generation,
          {
            dedup: true,
          },
        );
        await runFault(
          "afterAck",
          input.tenantId,
          input.documentId,
          input.generation,
          {
            dedup: true,
          },
        );
        return existingReceipts;
      }
      if (existingCount > 0) {
        throw new CollaborationError(
          "conflict",
          "Batch mixes previously committed and new transactions; query receipts and retry remainder",
          { retryable: true, recovery: "lookup-receipts" },
        );
      }

      if (room.headSeq !== input.expectedHead) {
        throw new CollaborationError(
          "conflict",
          `Head sequence mismatch: expected ${input.expectedHead.toString(10)}, current ${room.headSeq.toString(10)}`,
          { retryable: true, recovery: "reload-updates" },
        );
      }

      // Check internal duplicate txIds in the incoming batch.
      const seenBatch = new Map<string, string>();
      for (const tx of input.transactions) {
        const prev = seenBatch.get(tx.txId);
        if (prev !== undefined) {
          throw new CollaborationError(
            "conflict",
            `Duplicate txId inside batch: ${tx.txId}`,
            { txId: tx.txId, retryable: false },
          );
        }
        seenBatch.set(tx.txId, tx.digest);
      }

      await runFault(
        "beforeAppend",
        input.tenantId,
        input.documentId,
        input.generation,
        {
          expectedHead: input.expectedHead.toString(10),
          count: input.transactions.length,
        },
      );

      let log = updateLogs.get(gk);
      if (!log) {
        log = [];
        updateLogs.set(gk, log);
      }

      const out: UpdateReceipt[] = [];
      let nextSeq = room.headSeq;
      for (const tx of input.transactions) {
        nextSeq += 1n;
        const assetDigests = [...(tx.assetDigests ?? [])];
        for (const digest of assetDigests) {
          const asset = assets.get(assetKey(input.tenantId, digest));
          if (!asset) {
            throw new CollaborationError(
              "missing-dependency",
              `Referenced asset ${digest} has not been uploaded`,
              { txId: tx.txId },
            );
          }
          asset.referencedBy.add(gk);
        }
        const entry: StoredUpdateEntry = {
          serverSeq: nextSeq,
          txId: tx.txId,
          actorId: tx.actorId,
          replicaId: tx.replicaId,
          digest: tx.digest,
          payload: tx.payload.slice(),
          assetDigests,
          ...(tx.metadata !== undefined
            ? { metadata: { ...tx.metadata } }
            : {}),
        };
        log.push(entry);
        const receipt: UpdateReceipt = {
          txId: tx.txId,
          digest: tx.digest,
          serverSeq: nextSeq,
          actorId: tx.actorId,
        };
        receiptMap.set(tx.txId, receipt);
        out.push(receipt);
      }
      room.headSeq = nextSeq;

      await runFault(
        "afterAppend",
        input.tenantId,
        input.documentId,
        input.generation,
        {
          headSeq: room.headSeq.toString(10),
          count: out.length,
        },
      );
      await runFault(
        "beforeAck",
        input.tenantId,
        input.documentId,
        input.generation,
        {
          headSeq: room.headSeq.toString(10),
        },
      );
      await runFault(
        "afterAck",
        input.tenantId,
        input.documentId,
        input.generation,
        {
          headSeq: room.headSeq.toString(10),
        },
      );

      return out;
    },

    async loadUpdates(input: LoadUpdatesInput): Promise<LoadUpdatesResult> {
      throwIfAborted(input.signal);
      const rk = roomKey(input.tenantId, input.documentId);
      const room = rooms.get(rk);
      if (!room || room.generation !== input.generation) {
        return { entries: [], head: 0n, compactedThrough: 0n };
      }
      if (input.limit <= 0) {
        throw new CollaborationError(
          "unsupported",
          "loadUpdates limit must be positive",
        );
      }
      if (input.after < room.compactedThrough && room.compactedThrough > 0n) {
        // Check if log entries after input.after are still retained.
        const gk = genKey(input.tenantId, input.documentId, input.generation);
        const log = updateLogs.get(gk) ?? [];
        const firstSeq = log[0]?.serverSeq ?? room.headSeq + 1n;
        if (input.after + 1n < firstSeq) {
          throw new CollaborationError(
            "missing-dependency",
            `Requested updates after ${input.after.toString(10)} were compacted through ${room.compactedThrough.toString(10)}`,
            { recovery: "load-snapshot" },
          );
        }
      }

      const gk = genKey(input.tenantId, input.documentId, input.generation);
      const log = updateLogs.get(gk) ?? [];
      const entries: StoredUpdateEntry[] = [];
      for (const entry of log) {
        if (entry.serverSeq > input.after && entry.serverSeq <= input.through) {
          entries.push({
            ...entry,
            payload: entry.payload.slice(),
            assetDigests: [...entry.assetDigests],
          });
          if (entries.length >= input.limit) {
            break;
          }
        }
      }
      return {
        entries,
        head: room.headSeq,
        compactedThrough: room.compactedThrough,
      };
    },

    async lookupReceipt(
      input: LookupReceiptInput,
    ): Promise<UpdateReceipt | null> {
      throwIfAborted(input.signal);
      const gk = genKey(input.tenantId, input.documentId, input.generation);
      const found = receipts.get(gk)?.get(input.txId);
      return found ? { ...found } : null;
    },

    async putAsset(input: PutAssetInput): Promise<AssetResult> {
      throwIfAborted(input.signal);
      assertValidDigest(input.digest);
      const bytes = await readAllSource(input.source);
      const actualDigest = computeSha256Hex(bytes);
      if (actualDigest !== input.digest) {
        throw new CollaborationError(
          "conflict",
          `Asset digest mismatch: expected ${input.digest}, got ${actualDigest}`,
          { retryable: false },
        );
      }

      const key = assetKey(input.tenantId, input.digest);
      const gk = genKey(input.tenantId, input.documentId, input.generation);
      const existing = assets.get(key);
      if (existing) {
        if (computeSha256Hex(existing.bytes) !== input.digest) {
          throw new CollaborationError(
            "storage-unavailable",
            "Stored asset corruption detected",
          );
        }
        existing.referencedBy.add(gk);
        await runFault(
          "afterAssetUpload",
          input.tenantId,
          input.documentId,
          input.generation,
          {
            digest: input.digest,
            length: existing.bytes.byteLength,
            dedup: true,
          },
        );
        return { digest: input.digest, length: existing.bytes.byteLength };
      }

      assets.set(key, {
        digest: input.digest,
        bytes,
        referencedBy: new Set([gk]),
      });

      await runFault(
        "afterAssetUpload",
        input.tenantId,
        input.documentId,
        input.generation,
        {
          digest: input.digest,
          length: bytes.byteLength,
          dedup: false,
        },
      );
      return { digest: input.digest, length: bytes.byteLength };
    },

    async loadAsset(input: LoadAssetInput): Promise<ImmutableSource> {
      throwIfAborted(input.signal);
      assertValidDigest(input.digest);
      if (
        input.authorizedDigests &&
        !input.authorizedDigests.has(input.digest)
      ) {
        throw new CollaborationError(
          "forbidden",
          `Asset ${input.digest} is not authorized`,
        );
      }
      const key = assetKey(input.tenantId, input.digest);
      const stored = assets.get(key);
      const gk = genKey(input.tenantId, input.documentId, input.generation);
      if (!stored || !stored.referencedBy.has(gk)) {
        throw new CollaborationError(
          "forbidden",
          `Asset ${input.digest} is not referenced in this generation`,
        );
      }
      verifySourceDigest(stored.bytes, input.digest, "asset");
      return createMemorySource(stored.bytes, input.digest);
    },

    async acquireLease(input: AcquireLeaseInput): Promise<LeaseRecord> {
      throwIfAborted(input.signal);
      const currentMs = now();
      const room = getOrCreateRoom(input.tenantId, input.documentId, 1n);
      if (
        room.leaseOwner !== null &&
        room.leaseOwner !== input.ownerId &&
        room.leaseExpiresAtMs !== null &&
        room.leaseExpiresAtMs > currentMs
      ) {
        throw new CollaborationError(
          "conflict",
          `Room lease held by another owner until ${room.leaseExpiresAtMs}`,
          { retryable: true, recovery: "retry-later" },
        );
      }
      if (
        room.leaseOwner !== input.ownerId ||
        (room.leaseExpiresAtMs ?? 0) <= currentMs
      ) {
        room.fence += 1n;
      }
      room.leaseOwner = input.ownerId;
      room.leaseExpiresAtMs = currentMs + input.ttlMs;
      return {
        ownerId: input.ownerId,
        fence: room.fence,
        expiresAtMs: room.leaseExpiresAtMs,
        generation: room.generation,
      };
    },

    async renewLease(input: RenewLeaseInput): Promise<LeaseRecord> {
      throwIfAborted(input.signal);
      const currentMs = now();
      const room = rooms.get(roomKey(input.tenantId, input.documentId));
      if (
        !room ||
        room.leaseOwner !== input.ownerId ||
        room.fence !== input.fence
      ) {
        throw new CollaborationError(
          "conflict",
          "Cannot renew unowned or fenced lease",
          {
            retryable: false,
            recovery: "reacquire-lease",
          },
        );
      }
      if (
        room.leaseExpiresAtMs !== null &&
        room.leaseExpiresAtMs <= currentMs
      ) {
        await runFault(
          "leaseExpired",
          input.tenantId,
          input.documentId,
          room.generation,
          {
            fence: input.fence.toString(10),
          },
        );
        throw new CollaborationError("conflict", "Lease already expired", {
          retryable: true,
          recovery: "reacquire-lease",
        });
      }
      room.leaseExpiresAtMs = currentMs + input.ttlMs;
      return {
        ownerId: input.ownerId,
        fence: room.fence,
        expiresAtMs: room.leaseExpiresAtMs,
        generation: room.generation,
      };
    },

    async releaseLease(input: ReleaseLeaseInput): Promise<void> {
      throwIfAborted(input.signal);
      const room = rooms.get(roomKey(input.tenantId, input.documentId));
      if (!room) {
        return;
      }
      if (room.leaseOwner === input.ownerId && room.fence === input.fence) {
        room.leaseOwner = null;
        room.leaseExpiresAtMs = null;
      }
    },

    async listVersions(input: ListVersionsInput): Promise<ListVersionsResult> {
      throwIfAborted(input.signal);
      const rk = roomKey(input.tenantId, input.documentId);
      const list = versions.get(rk) ?? [];
      const limit = Math.max(1, Math.min(input.limit ?? 50, 200));
      const startIndex =
        input.cursor !== undefined ? Number.parseInt(input.cursor, 10) : 0;
      const safeStart =
        Number.isInteger(startIndex) && startIndex >= 0 ? startIndex : 0;
      const ordered = [...list].reverse();
      const slice = ordered.slice(safeStart, safeStart + limit);
      const nextCursor =
        safeStart + limit < ordered.length ? String(safeStart + limit) : null;
      return { versions: slice, nextCursor };
    },

    async recordVersion(input: RecordVersionInput): Promise<void> {
      throwIfAborted(input.signal);
      const rk = roomKey(input.tenantId, input.documentId);
      const room = rooms.get(rk);
      if (!room || room.fence !== input.fence) {
        throw new CollaborationError(
          "conflict",
          "Stale fence token recording version",
        );
      }
      let list = versions.get(rk);
      if (!list) {
        list = [];
        versions.set(rk, list);
      }
      if (!list.some((v) => v.versionId === input.version.versionId)) {
        list.push({ ...input.version });
      }
    },

    async getRoomMeta(input: GetRoomMetaInput): Promise<RoomMetaRecord | null> {
      throwIfAborted(input.signal);
      const room = rooms.get(roomKey(input.tenantId, input.documentId));
      return room ? { ...room } : null;
    },

    async setGeneration(
      input: SetGenerationInput,
    ): Promise<SetGenerationResult> {
      throwIfAborted(input.signal);
      const reqKey = `${input.tenantId}\0${input.documentId}\0${input.requestId}`;
      const previous = restoreRequests.get(reqKey);
      if (previous) {
        return { ...previous, alreadyApplied: true };
      }
      const room = await assertWritableFence(
        input.tenantId,
        input.documentId,
        input.expectedGeneration,
        input.fence,
      );
      if (input.newGeneration <= input.expectedGeneration) {
        throw new CollaborationError(
          "conflict",
          "New generation must be strictly greater than expected generation",
        );
      }
      room.generation = input.newGeneration;
      room.currentVersion = input.versionId;
      room.sourceDigest = input.sourceDigest;
      room.headSeq = 0n;
      room.savedSeq = 0n;
      room.compactedThrough = 0n;
      room.currentSnapshotId = null;

      const result: SetGenerationResult = {
        generation: input.newGeneration,
        versionId: input.versionId,
        headSeq: 0n,
        alreadyApplied: false,
      };
      restoreRequests.set(reqKey, result);
      return result;
    },
  };
}

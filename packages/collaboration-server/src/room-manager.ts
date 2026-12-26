import { randomUUID } from "node:crypto";
import {
  compactRoom,
  resolveCompactionThresholds,
  shouldCompact,
} from "./compaction.js";
import type { CompactionResult, CompactionThresholds } from "./compaction.js";
import {
  CollaborationError,
  DEFAULT_MAX_FRAME_BYTES,
  computeSha256Hex,
  encodeFrame,
  formatBigIntDecimal,
  isCollaborationError,
  MessageType,
} from "./protocol.js";
import type { SanitizedLogger } from "./management.js";
import { createMemorySource, readAllSource, roomKey } from "./storage-types.js";
import type {
  SnapshotRecord,
  StorageAdapter,
  StorageScope,
  UpdateReceipt,
} from "./storage-types.js";

import type {
  AuthorizeAction,
  AuthorizeDecision,
  RoomManagerOptions,
  RoomPeer,
  SaveRoomResult,
  IncompleteSaveReport,
} from "./room-types.js";
export type {
  AuthorizeAction,
  AuthPrincipal,
  AuthenticateInput,
  AuthorizeInput,
  AuthorizeDecision,
  SeedCandidateInput,
  ValidateUpdateInput,
  ValidateUpdateResult,
  ExportSaveInput,
  BuildSnapshotInput,
  SaveRoomResult,
  IncompleteSaveReport,
  RoomPeer,
  RoomManagerOptions,
} from "./room-types.js";

import {
  broadcastRoomFrame,
  drainActiveRooms,
  sendPeerAck,
  sendPeerReject,
  type ActiveRoom,
} from "./room-lifecycle.js";

export class RoomManager {
  private readonly mode: "authoritative" | "relay";
  private readonly allowRelaySave: boolean;
  private readonly relaySingleWriterActorId: string | undefined;
  private readonly storage: StorageAdapter;
  private readonly authorize: RoomManagerOptions["authorize"];
  private readonly logger: SanitizedLogger;
  private readonly ownerId: string;
  private readonly leaseTtlMs: number;
  private readonly maxPeersPerRoom: number;
  private readonly maxFrameBytes: number;
  private readonly modelVersion: string;
  private readonly compactionThresholds: CompactionThresholds;
  private readonly createSeed: RoomManagerOptions["createSeed"];
  private readonly validateUpdate: RoomManagerOptions["validateUpdate"];
  private readonly exportSave: RoomManagerOptions["exportSave"];
  private readonly buildSnapshot: RoomManagerOptions["buildSnapshot"];
  private readonly verifySnapshot: RoomManagerOptions["verifySnapshot"];
  private readonly getTombstoneProof: RoomManagerOptions["getTombstoneProof"];
  private readonly onMetricsEvent: RoomManagerOptions["onMetricsEvent"];

  private readonly rooms = new Map<string, ActiveRoom>();
  private readonly incompleteSaves: IncompleteSaveReport[] = [];
  private draining = false;

  constructor(options: RoomManagerOptions) {
    this.mode = options.mode;
    this.allowRelaySave = options.allowRelaySave ?? false;
    this.relaySingleWriterActorId = options.relaySingleWriterActorId;
    this.storage = options.storage;
    this.authorize = options.authorize;
    this.logger = options.logger;
    this.ownerId = options.ownerId ?? `srv-${randomUUID()}`;
    this.leaseTtlMs = options.leaseTtlMs ?? 30_000;
    this.maxPeersPerRoom = options.maxPeersPerRoom ?? 100;
    this.maxFrameBytes = options.maxFrameBytes ?? DEFAULT_MAX_FRAME_BYTES;
    this.modelVersion = options.modelVersion ?? "1";
    this.compactionThresholds = resolveCompactionThresholds(options.compaction);
    this.createSeed = options.createSeed;
    this.validateUpdate = options.validateUpdate;
    this.exportSave = options.exportSave;
    this.buildSnapshot = options.buildSnapshot;
    this.verifySnapshot = options.verifySnapshot;
    this.getTombstoneProof = options.getTombstoneProof;
    this.onMetricsEvent = options.onMetricsEvent;
  }

  getActiveRoomCount(): number {
    return this.rooms.size;
  }

  isDraining(): boolean {
    return this.draining;
  }

  startDrain(): void {
    this.draining = true;
  }

  getIncompleteSaves(): readonly IncompleteSaveReport[] {
    return [...this.incompleteSaves];
  }

  private enqueueWrite<T>(
    room: ActiveRoom,
    task: () => Promise<T>,
  ): Promise<T> {
    const next = room.writeQueue.then(task, task);
    room.writeQueue = next.then(
      () => undefined,
      () => undefined,
    );
    return next;
  }

  async ensureRoom(
    tenantId: string,
    documentId: string,
    requestedGeneration?: bigint,
    signal?: AbortSignal,
  ): Promise<ActiveRoom> {
    const key = roomKey(tenantId, documentId);
    let room = this.rooms.get(key);
    if (room) {
      if (
        requestedGeneration !== undefined &&
        requestedGeneration !== room.generation
      ) {
        throw new CollaborationError(
          "wrong-generation",
          `Client generation ${requestedGeneration.toString(10)} does not match active room generation ${room.generation.toString(10)}`,
        );
      }
      if (!room.lease) {
        room.lease = await this.storage.acquireLease({
          tenantId,
          documentId,
          ownerId: this.ownerId,
          ttlMs: this.leaseTtlMs,
          signal,
        });
        this.startLeaseRenewal(room);
      }
      return room;
    }

    const meta = await this.storage.getRoomMeta({
      tenantId,
      documentId,
      signal,
    });
    const lease = await this.storage.acquireLease({
      tenantId,
      documentId,
      ownerId: this.ownerId,
      ttlMs: this.leaseTtlMs,
      signal,
    });
    const generation = meta?.generation ?? lease.generation;
    if (
      requestedGeneration !== undefined &&
      requestedGeneration !== generation
    ) {
      await this.storage.releaseLease({
        tenantId,
        documentId,
        ownerId: this.ownerId,
        fence: lease.fence,
      });
      throw new CollaborationError(
        "wrong-generation",
        `Client generation ${requestedGeneration.toString(10)} does not match room generation ${generation.toString(10)}`,
      );
    }

    room = {
      tenantId,
      documentId,
      generation,
      headSeq: meta?.headSeq ?? 0n,
      savedSeq: meta?.savedSeq ?? 0n,
      currentVersion: meta?.currentVersion ?? "",
      currentSnapshotId: meta?.currentSnapshotId ?? null,
      format: meta?.format,
      modelVersion: meta?.modelVersion ?? this.modelVersion,
      lease,
      tailBatches: 0,
      tailBytes: 0,
      peers: new Map(),
      quarantinedReplicas: new Set(),
      pendingSaves: new Set(),
      inFlightSave: null,
      writeQueue: Promise.resolve(),
      renewTimer: null,
      seedInFlight: new Map(),
    };
    this.rooms.set(key, room);
    this.startLeaseRenewal(room);
    return room;
  }

  private startLeaseRenewal(room: ActiveRoom): void {
    if (room.renewTimer !== null) {
      return;
    }
    const intervalMs = Math.max(1_000, Math.floor(this.leaseTtlMs / 3));
    room.renewTimer = setInterval(() => {
      if (!room.lease) return;
      void this.storage
        .renewLease({
          tenantId: room.tenantId,
          documentId: room.documentId,
          ownerId: this.ownerId,
          fence: room.lease.fence,
          ttlMs: this.leaseTtlMs,
        })
        .then((renewed) => {
          room.lease = renewed;
        })
        .catch(() => {
          this.logger.log({
            level: "warn",
            event: "lease-renewal-failed",
            tenantId: room.tenantId,
            documentId: room.documentId,
            generation: formatBigIntDecimal(room.generation),
          });
          room.lease = null;
        });
    }, intervalMs);
    room.renewTimer.unref();
  }

  async ensureSeedSnapshot(
    room: ActiveRoom,
    signal?: AbortSignal,
  ): Promise<SnapshotRecord> {
    const scope: StorageScope = {
      tenantId: room.tenantId,
      documentId: room.documentId,
      generation: room.generation,
      signal,
    };
    const existing = await this.storage.loadSnapshot(scope);
    if (existing) {
      room.currentSnapshotId = existing.snapshotId;
      return existing;
    }

    const genKeyStr = room.generation.toString(10);
    const inFlight = room.seedInFlight.get(genKeyStr);
    if (inFlight) {
      return inFlight;
    }

    const claim = (async (): Promise<SnapshotRecord> => {
      const doc = await this.storage.loadDocument(scope);
      room.currentVersion = doc.version;
      const seedBytes = this.createSeed
        ? await this.createSeed({ scope, document: doc, signal })
        : doc.source;
      const source =
        seedBytes instanceof Uint8Array
          ? createMemorySource(seedBytes)
          : seedBytes;

      if (!room.lease) {
        room.lease = await this.storage.acquireLease({
          tenantId: room.tenantId,
          documentId: room.documentId,
          ownerId: this.ownerId,
          ttlMs: this.leaseTtlMs,
          signal,
        });
      }

      try {
        // Single authoritative seed claim per generation: expectedSnapshotId MUST be null.
        const saved = await this.storage.saveSnapshot({
          ...scope,
          source,
          baseVersion: doc.version,
          throughSeq: 0n,
          expectedSnapshotId: null,
          fence: room.lease.fence,
        });
        room.currentSnapshotId = saved.snapshotId;
        return {
          snapshotId: saved.snapshotId,
          source,
          throughSeq: saved.throughSeq,
          baseVersion: saved.baseVersion,
          previousSnapshotId: null,
        };
      } catch (err) {
        if (isCollaborationError(err) && err.code === "conflict") {
          // Concurrent loser discards its seed candidate and loads the winner's snapshot.
          const winner = await this.storage.loadSnapshot(scope);
          if (winner) {
            room.currentSnapshotId = winner.snapshotId;
            return winner;
          }
        }
        throw err;
      }
    })();

    room.seedInFlight.set(genKeyStr, claim);
    try {
      return await claim;
    } finally {
      room.seedInFlight.delete(genKeyStr);
    }
  }

  async addPeer(peer: RoomPeer): Promise<ActiveRoom> {
    const room = await this.ensureRoom(
      peer.tenantId,
      peer.documentId,
      peer.generation,
    );
    if (room.peers.size >= this.maxPeersPerRoom) {
      throw new CollaborationError(
        "limit-exceeded",
        `Room peer limit ${this.maxPeersPerRoom} reached`,
      );
    }
    if (room.quarantinedReplicas.has(peer.replicaId)) {
      throw new CollaborationError(
        "forbidden",
        "Replica is quarantined; open a new replicaId",
      );
    }
    room.peers.set(peer.peerId, peer);
    return room;
  }

  removePeer(peer: RoomPeer): void {
    const room = this.rooms.get(roomKey(peer.tenantId, peer.documentId));
    if (!room) return;
    room.peers.delete(peer.peerId);
  }

  getRoom(tenantId: string, documentId: string): ActiveRoom | undefined {
    return this.rooms.get(roomKey(tenantId, documentId));
  }

  async revokePeer(peer: RoomPeer, reason: string): Promise<void> {
    peer.quarantined = true;
    const room = this.rooms.get(roomKey(peer.tenantId, peer.documentId));
    if (room) {
      room.quarantinedReplicas.add(peer.replicaId);
      room.peers.delete(peer.peerId);
    }
    this.onMetricsEvent?.("auth-failure");
    this.logger.log({
      level: "warn",
      event: "peer-revoked-quarantined",
      code: "forbidden",
      tenantId: peer.tenantId,
      documentId: peer.documentId,
      generation: formatBigIntDecimal(peer.generation),
      detail: reason,
    });
    const rejectFrame = encodeFrame({
      msgType: MessageType.REJECT,
      metadata: {
        documentId: peer.documentId,
        code: "forbidden",
        message: reason,
        retryable: false,
        recovery: "reauthenticate",
        generation: formatBigIntDecimal(peer.generation),
      },
      maxFrameBytes: this.maxFrameBytes,
    });
    peer.connection.sendBinary(rejectFrame);
    peer.connection.close(1008, "authorization revoked");
  }

  async checkActionAuthorized(
    peer: RoomPeer,
    action: AuthorizeAction,
    format?: string,
  ): Promise<AuthorizeDecision> {
    let decision: AuthorizeDecision;
    try {
      decision = await this.authorize({
        principal: peer.principal,
        tenantId: peer.tenantId,
        documentId: peer.documentId,
        action,
        format,
      });
    } catch {
      this.onMetricsEvent?.("auth-failure");
      await this.revokePeer(peer, "Authorization endpoint unavailable");
      return { allowed: false, reason: "Authorization unavailable" };
    }
    if (!decision.allowed) {
      if (action === "read" || action === "edit") {
        await this.revokePeer(
          peer,
          decision.reason ?? `Action ${action} forbidden`,
        );
      } else {
        this.onMetricsEvent?.("auth-failure");
      }
    }
    return decision;
  }

  async handleTransaction(
    peer: RoomPeer,
    txId: string,
    payload: Uint8Array,
    metadata: Readonly<Record<string, unknown>>,
    assetDigests?: readonly string[],
  ): Promise<void> {
    const room = await this.ensureRoom(
      peer.tenantId,
      peer.documentId,
      peer.generation,
    );

    if (peer.quarantined || room.quarantinedReplicas.has(peer.replicaId)) {
      this.sendReject(
        peer,
        txId,
        "forbidden",
        "Replica is quarantined",
        false,
        "new-replica",
      );
      return;
    }

    const auth = await this.checkActionAuthorized(peer, "edit", room.format);
    if (!auth.allowed) {
      return;
    }
    if (auth.readOnly || peer.readOnly) {
      this.sendReject(
        peer,
        txId,
        "forbidden",
        "Read-only session cannot submit edits",
        false,
      );
      return;
    }

    const expectedDigest =
      typeof metadata.digest === "string" && metadata.digest.length > 0
        ? metadata.digest
        : computeSha256Hex(payload);

    // Pure relay mode does not emit durable ACK.
    if (this.mode === "relay" && !this.allowRelaySave) {
      const broadcastFrame = encodeFrame({
        msgType: MessageType.TX,
        metadata: {
          ...metadata,
          documentId: room.documentId,
          txId,
          actorId: peer.principal.actorId,
          replicaId: peer.replicaId,
          generation: formatBigIntDecimal(room.generation),
          digest: expectedDigest,
          durable: false,
        },
        body: payload,
        maxFrameBytes: this.maxFrameBytes,
      });
      this.broadcast(room, broadcastFrame, peer.peerId);
      return;
    }

    await this.enqueueWrite(room, async () => {
      const scope: StorageScope = {
        tenantId: room.tenantId,
        documentId: room.documentId,
        generation: room.generation,
      };

      // Check receipt before isolated replica validation for idempotent retries.
      const existing = await this.storage.lookupReceipt({ ...scope, txId });
      if (existing) {
        if (existing.digest !== expectedDigest) {
          this.onMetricsEvent?.("tx-rejected");
          this.sendReject(
            peer,
            txId,
            "conflict",
            "txId already committed with different digest",
            false,
          );
          return;
        }
        this.onMetricsEvent?.("tx-deduped");
        this.sendAck(peer, room.generation, existing);
        return;
      }

      if (this.validateUpdate) {
        const validation = await this.validateUpdate({
          scope,
          principal: peer.principal,
          replicaId: peer.replicaId,
          txId,
          payload,
          metadata,
          currentHeadSeq: room.headSeq,
        });
        if (!validation.accepted) {
          this.onMetricsEvent?.("tx-rejected");
          this.sendReject(
            peer,
            txId,
            validation.code ?? "conflict",
            validation.reason ??
              "Transaction rejected by isolated replica validation",
            false,
            validation.recovery ?? "resync",
          );
          return;
        }
      }

      if (!room.lease) {
        try {
          room.lease = await this.storage.acquireLease({
            tenantId: room.tenantId,
            documentId: room.documentId,
            ownerId: this.ownerId,
            ttlMs: this.leaseTtlMs,
          });
        } catch {
          this.sendReject(
            peer,
            txId,
            "storage-unavailable",
            "Cannot acquire room write lease",
            true,
          );
          return;
        }
      }

      let receipts: readonly UpdateReceipt[];
      try {
        receipts = await this.storage.appendUpdates({
          ...scope,
          expectedHead: room.headSeq,
          fence: room.lease.fence,
          transactions: [
            {
              txId,
              actorId: peer.principal.actorId,
              replicaId: peer.replicaId,
              digest: expectedDigest,
              payload,
              assetDigests,
              metadata,
            },
          ],
        });
      } catch (err) {
        const code = isCollaborationError(err)
          ? err.code
          : "storage-unavailable";
        const retryable = isCollaborationError(err) ? err.retryable : true;
        const msg = err instanceof Error ? err.message : String(err);
        this.onMetricsEvent?.("tx-rejected");
        this.logger.log({
          level: "warn",
          event: "tx-append-failed",
          code,
          tenantId: room.tenantId,
          documentId: room.documentId,
          generation: formatBigIntDecimal(room.generation),
          txId,
          retryable,
        });
        this.sendReject(peer, txId, code, msg, retryable);
        return;
      }

      const receipt = receipts[0];
      if (!receipt) {
        this.sendReject(
          peer,
          txId,
          "storage-unavailable",
          "Missing commit receipt",
          true,
        );
        return;
      }

      if (receipt.serverSeq > room.headSeq) {
        room.headSeq = receipt.serverSeq;
        room.tailBatches += 1;
        room.tailBytes += payload.byteLength;
      }

      this.onMetricsEvent?.("tx-accepted");
      // Emit durable ACK only AFTER storage commit succeeded.
      this.sendAck(peer, room.generation, receipt);

      const broadcastFrame = encodeFrame({
        msgType: MessageType.TX,
        metadata: {
          documentId: room.documentId,
          txId: receipt.txId,
          actorId: peer.principal.actorId,
          replicaId: peer.replicaId,
          generation: formatBigIntDecimal(room.generation),
          serverSeq: formatBigIntDecimal(receipt.serverSeq),
          digest: receipt.digest,
          durable: true,
        },
        body: payload,
        maxFrameBytes: this.maxFrameBytes,
      });
      this.broadcast(room, broadcastFrame, peer.peerId);

      if (
        this.buildSnapshot &&
        shouldCompact(
          room.tailBatches,
          room.tailBytes,
          this.compactionThresholds,
        )
      ) {
        void this.checkpointRoom(
          room.tenantId,
          room.documentId,
          room.generation,
        ).catch(() => {
          // Compaction failure is logged inside checkpointRoom; live writes continue safely.
        });
      }
    });
  }

  broadcastPresence(peer: RoomPeer, frameBytes: Uint8Array): void {
    const room = this.rooms.get(roomKey(peer.tenantId, peer.documentId));
    if (!room || peer.quarantined) {
      return;
    }
    this.broadcast(room, frameBytes, peer.peerId);
  }

  async saveRoom(
    tenantId: string,
    documentId: string,
    requestedByActorId: string,
    throughSeq?: bigint,
    signal?: AbortSignal,
  ): Promise<SaveRoomResult> {
    if (this.mode === "relay") {
      if (
        !this.allowRelaySave ||
        this.relaySingleWriterActorId !== requestedByActorId
      ) {
        throw new CollaborationError(
          "forbidden",
          "Relay mode disables authoritative save unless configured with a single designated writer",
        );
      }
    }

    const room = await this.ensureRoom(tenantId, documentId, undefined, signal);
    const targetSeq =
      throughSeq !== undefined && throughSeq <= room.headSeq
        ? throughSeq
        : room.headSeq;

    // Coalesce concurrent saves targeting <= the currently frozen prefix S.
    if (room.inFlightSave && targetSeq <= room.inFlightSave.frozenSeq) {
      return room.inFlightSave.promise;
    }

    // Freeze prefix S at save start; transactions arriving after S stay unsaved.
    const frozenSeq = targetSeq;
    const savePromise = (async (): Promise<SaveRoomResult> => {
      try {
        const scope: StorageScope = {
          tenantId: room.tenantId,
          documentId: room.documentId,
          generation: room.generation,
          signal,
        };
        const baseDoc = await this.storage.loadDocument(scope);
        const snapshot = await this.storage.loadSnapshot(scope);
        const exported = this.exportSave
          ? await this.exportSave({
              scope,
              baseDocument: baseDoc,
              snapshot,
              throughSeq: frozenSeq,
              signal,
            })
          : await readAllSource(baseDoc.source);
        const saveSource =
          exported instanceof Uint8Array
            ? createMemorySource(exported)
            : exported;

        if (!room.lease) {
          room.lease = await this.storage.acquireLease({
            tenantId: room.tenantId,
            documentId: room.documentId,
            ownerId: this.ownerId,
            ttlMs: this.leaseTtlMs,
            signal,
          });
        }

        const requestId = randomUUID();
        const saved = await this.storage.saveDocument({
          ...scope,
          source: saveSource,
          expectedVersion: baseDoc.version,
          savedSeq: frozenSeq,
          requestId,
          fence: room.lease.fence,
          summary: `save through ${frozenSeq.toString(10)}`,
        });

        room.currentVersion = saved.version;
        room.savedSeq = saved.savedSeq;
        this.onMetricsEvent?.("save-completed");

        return {
          version: saved.version,
          savedSeq: saved.savedSeq,
          digest: saved.digest,
          unsavedAfterSave: room.headSeq > saved.savedSeq,
        };
      } catch (err) {
        this.onMetricsEvent?.("save-failed");
        this.incompleteSaves.push({
          tenantId: room.tenantId,
          documentId: room.documentId,
          generation: room.generation,
          targetSeq: frozenSeq,
          reason: err instanceof Error ? err.message : String(err),
        });
        throw err;
      } finally {
        if (room.inFlightSave?.frozenSeq === frozenSeq) {
          room.inFlightSave = null;
        }
      }
    })();

    const tracked = { targetSeq: frozenSeq, promise: savePromise };
    room.pendingSaves.add(tracked);
    room.inFlightSave = { frozenSeq, promise: savePromise };
    void savePromise.finally(() => {
      room.pendingSaves.delete(tracked);
    });
    return savePromise;
  }

  async checkpointRoom(
    tenantId: string,
    documentId: string,
    generation: bigint,
    signal?: AbortSignal,
  ): Promise<CompactionResult> {
    const room = await this.ensureRoom(
      tenantId,
      documentId,
      generation,
      signal,
    );
    const scope: StorageScope = { tenantId, documentId, generation, signal };
    if (!room.lease) {
      room.lease = await this.storage.acquireLease({
        tenantId,
        documentId,
        ownerId: this.ownerId,
        ttlMs: this.leaseTtlMs,
        signal,
      });
    }
    const throughSeq = room.headSeq;
    const baseVersion =
      room.currentVersion || (await this.storage.loadDocument(scope)).version;
    const buildFn =
      this.buildSnapshot ?? (async () => createMemorySource(new Uint8Array(0)));
    const tombstoneProof = this.getTombstoneProof
      ? await this.getTombstoneProof(scope)
      : undefined;

    try {
      const result = await compactRoom({
        storage: this.storage,
        scope,
        fence: room.lease.fence,
        throughSeq,
        baseVersion,
        expectedSnapshotId: room.currentSnapshotId,
        buildSnapshot: buildFn,
        verifySnapshot: this.verifySnapshot,
        tombstoneProof,
      });
      room.currentSnapshotId = result.snapshotId;
      room.tailBatches = 0;
      room.tailBytes = 0;
      this.onMetricsEvent?.("compaction-completed");
      return result;
    } catch (err) {
      this.logger.log({
        level: "warn",
        event: "compaction-failed",
        code: isCollaborationError(err) ? err.code : "storage-unavailable",
        tenantId,
        documentId,
        generation: formatBigIntDecimal(generation),
      });
      throw err;
    }
  }

  async acquireFenceForRoom(
    tenantId: string,
    documentId: string,
    signal?: AbortSignal,
  ): Promise<bigint> {
    const room = await this.ensureRoom(tenantId, documentId, undefined, signal);
    if (!room.lease) {
      room.lease = await this.storage.acquireLease({
        tenantId,
        documentId,
        ownerId: this.ownerId,
        ttlMs: this.leaseTtlMs,
        signal,
      });
      this.startLeaseRenewal(room);
    }
    return room.lease.fence;
  }

  async invalidateGeneration(
    tenantId: string,
    documentId: string,
    previousGeneration: bigint,
    newGeneration: bigint,
  ): Promise<void> {
    const room = this.rooms.get(roomKey(tenantId, documentId));
    if (!room) {
      return;
    }
    room.generation = newGeneration;
    room.headSeq = 0n;
    room.savedSeq = 0n;
    room.currentSnapshotId = null;
    room.tailBatches = 0;
    room.tailBytes = 0;
    room.quarantinedReplicas.clear();

    const frame = encodeFrame({
      msgType: MessageType.REJECT,
      metadata: {
        documentId,
        code: "wrong-generation",
        message: `Generation advanced from ${previousGeneration.toString(10)} to ${newGeneration.toString(10)}`,
        retryable: true,
        recovery: "reconnect",
        previousGeneration: formatBigIntDecimal(previousGeneration),
        generation: formatBigIntDecimal(newGeneration),
      },
      maxFrameBytes: this.maxFrameBytes,
    });
    for (const peer of Array.from(room.peers.values())) {
      peer.connection.sendBinary(frame);
      peer.connection.close(1012, "wrong-generation");
      room.peers.delete(peer.peerId);
    }
  }

  async drainAndClose(signal?: AbortSignal): Promise<{
    incompleteSaves: readonly IncompleteSaveReport[];
    releasedLeases: number;
  }> {
    this.draining = true;
    return drainActiveRooms(
      this.rooms,
      this.storage,
      this.ownerId,
      this.incompleteSaves,
      signal,
    );
  }

  private broadcast(
    room: ActiveRoom,
    frame: Uint8Array,
    excludePeerId?: string,
  ): void {
    broadcastRoomFrame(room, frame, excludePeerId, () =>
      this.onMetricsEvent?.("slow-consumer"),
    );
  }

  private sendAck(
    peer: RoomPeer,
    generation: bigint,
    receipt: UpdateReceipt,
  ): void {
    sendPeerAck(peer, generation, receipt, this.maxFrameBytes);
  }

  private sendReject(
    peer: RoomPeer,
    txId: string,
    code:
      | "wrong-generation"
      | "missing-dependency"
      | "forbidden"
      | "limit-exceeded"
      | "conflict"
      | "storage-unavailable"
      | "unsupported",
    message: string,
    retryable: boolean,
    recovery?: string,
  ): void {
    sendPeerReject(
      peer,
      txId,
      code,
      message,
      retryable,
      this.maxFrameBytes,
      recovery,
    );
  }
}

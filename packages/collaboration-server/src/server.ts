import { randomUUID } from "node:crypto";
import type { IncomingMessage, Server as HttpServer } from "node:http";
import type {
  CompactionResult,
  CompactionThresholds,
  TombstoneGcProof,
} from "./compaction.js";
import {
  createHttpEndpointHandler,
  createJsonLogger,
  RestoreManager,
} from "./management.js";
import type {
  CheckpointRequest,
  ListVersionsRequest,
  PreviewRestoreRequest,
  RestorePlan,
  RestoreVersionRequest,
  RestoreVersionResult,
  SanitizedLogger,
  ServerMetricsSnapshot,
} from "./management.js";
import {
  CollaborationError,
  decodeFrame,
  DEFAULT_MAX_FRAME_BYTES,
  encodeFrame,
  formatBigIntDecimal,
  isCollaborationError,
  MAX_PRESENCE_FRAME_BYTES,
  MessageType,
  parseBigIntDecimal,
} from "./protocol.js";
import { RoomManager } from "./room-manager.js";
import type {
  AuthenticateInput,
  AuthPrincipal,
  AuthorizeDecision,
  AuthorizeInput,
  BuildSnapshotInput,
  ExportSaveInput,
  IncompleteSaveReport,
  RoomPeer,
  SaveRoomResult,
  SeedCandidateInput,
  ValidateUpdateInput,
  ValidateUpdateResult,
} from "./room-manager.js";
import { createMemorySource, readAllSource } from "./storage-types.js";
import type {
  StorageAdapter,
  StorageScope,
  VersionRecord,
} from "./storage-types.js";
import { createWebSocketServer } from "./ws-server.js";
import type {
  AttachOptions,
  ListenResult,
  WebSocketConnection,
} from "./ws-server.js";

export interface CollaborationServerOptions {
  readonly mode?: "authoritative" | "relay" | undefined;
  readonly allowRelaySave?: boolean | undefined;
  readonly relaySingleWriterActorId?: string | undefined;
  readonly wsPath?: string | undefined;
  readonly authenticate: (
    input: AuthenticateInput,
  ) => AuthPrincipal | null | Promise<AuthPrincipal | null>;
  readonly authorize: (
    input: AuthorizeInput,
  ) => AuthorizeDecision | Promise<AuthorizeDecision>;
  readonly storage: StorageAdapter;
  readonly validateOrigin?:
    | ((
        origin: string | undefined,
        request: IncomingMessage,
      ) => boolean | Promise<boolean>)
    | undefined;
  readonly authorizeManagement?:
    ((request: IncomingMessage) => boolean | Promise<boolean>) | undefined;
  readonly isStorageHealthy?: (() => boolean | Promise<boolean>) | undefined;
  readonly maxFrameBytes?: number | undefined;
  readonly maxSendQueueBytes?: number | undefined;
  readonly maxPeersPerRoom?: number | undefined;
  readonly leaseTtlMs?: number | undefined;
  readonly modelVersion?: string | undefined;
  readonly compaction?: Partial<CompactionThresholds> | undefined;
  readonly logger?: SanitizedLogger | undefined;
  readonly createSeed?:
    ((input: SeedCandidateInput) => Promise<Uint8Array>) | undefined;
  readonly validateUpdate?:
    ((input: ValidateUpdateInput) => Promise<ValidateUpdateResult>) | undefined;
  readonly exportSave?:
    ((input: ExportSaveInput) => Promise<Uint8Array>) | undefined;
  readonly buildSnapshot?:
    ((input: BuildSnapshotInput) => Promise<Uint8Array>) | undefined;
  readonly verifySnapshot?:
    | ((input: {
        readonly scope: StorageScope;
        readonly snapshotSource: ReturnType<typeof createMemorySource>;
        readonly throughSeq: bigint;
        readonly baseVersion: string;
      }) => Promise<void>)
    | undefined;
  readonly getTombstoneProof?:
    | ((scope: StorageScope) => Promise<TombstoneGcProof | undefined>)
    | undefined;
}

export interface ServerCloseResult {
  readonly drained: boolean;
  readonly incompleteSaves: readonly IncompleteSaveReport[];
  readonly releasedLeases: number;
}

export interface CollaborationServer {
  listen(port: number, host?: string): Promise<ListenResult>;
  attach(httpServer: HttpServer, options: AttachOptions): void;
  close(options?: {
    readonly signal?: AbortSignal | undefined;
  }): Promise<ServerCloseResult>;
  drain(): void;
  getMetrics(): ServerMetricsSnapshot;
  listVersions(input: ListVersionsRequest): Promise<{
    readonly versions: readonly VersionRecord[];
    readonly nextCursor: string | null;
  }>;
  previewRestore(input: PreviewRestoreRequest): Promise<RestorePlan>;
  restoreVersion(input: RestoreVersionRequest): Promise<RestoreVersionResult>;
  checkpoint(input: CheckpointRequest): Promise<CompactionResult>;
  saveRoom(input: {
    readonly tenantId: string;
    readonly documentId: string;
    readonly actorId: string;
    readonly throughSeq?: bigint | undefined;
    readonly signal?: AbortSignal | undefined;
  }): Promise<SaveRoomResult>;
}

export function createCollaborationServer(
  options: CollaborationServerOptions,
): CollaborationServer {
  const mode = options.mode ?? "authoritative";
  const maxFrameBytes = options.maxFrameBytes ?? DEFAULT_MAX_FRAME_BYTES;
  const logger = options.logger ?? createJsonLogger();
  const startedAtMs = Date.now();

  const counters = {
    totalTransactionsAccepted: 0,
    totalTransactionsRejected: 0,
    totalTransactionsDeduped: 0,
    totalSavesCompleted: 0,
    totalSavesFailed: 0,
    totalCompactions: 0,
    totalRestores: 0,
    totalAuthFailures: 0,
    totalSlowConsumerDisconnects: 0,
  };

  const roomManager = new RoomManager({
    mode,
    allowRelaySave: options.allowRelaySave,
    relaySingleWriterActorId: options.relaySingleWriterActorId,
    storage: options.storage,
    authorize: options.authorize,
    logger,
    leaseTtlMs: options.leaseTtlMs,
    maxPeersPerRoom: options.maxPeersPerRoom,
    maxFrameBytes,
    modelVersion: options.modelVersion,
    compaction: options.compaction,
    createSeed: options.createSeed,
    validateUpdate: options.validateUpdate,
    exportSave: options.exportSave,
    buildSnapshot: options.buildSnapshot,
    verifySnapshot: options.verifySnapshot
      ? async (input) => {
          const bytes = await readAllSource(input.snapshotSource);
          await options.verifySnapshot?.({
            scope: input.scope,
            snapshotSource: createMemorySource(
              bytes,
              input.snapshotSource.digest,
            ),
            throughSeq: input.throughSeq,
            baseVersion: input.baseVersion,
          });
        }
      : undefined,
    getTombstoneProof: options.getTombstoneProof,
    onMetricsEvent: (event) => {
      switch (event) {
        case "tx-accepted":
          counters.totalTransactionsAccepted += 1;
          break;
        case "tx-rejected":
          counters.totalTransactionsRejected += 1;
          break;
        case "tx-deduped":
          counters.totalTransactionsDeduped += 1;
          break;
        case "save-completed":
          counters.totalSavesCompleted += 1;
          break;
        case "save-failed":
          counters.totalSavesFailed += 1;
          break;
        case "compaction-completed":
          counters.totalCompactions += 1;
          break;
        case "auth-failure":
          counters.totalAuthFailures += 1;
          break;
        case "slow-consumer":
          counters.totalSlowConsumerDisconnects += 1;
          break;
      }
    },
  });

  const restoreManager = new RestoreManager({
    storage: options.storage,
    acquireFence: (tenantId, documentId, signal) =>
      roomManager.acquireFenceForRoom(tenantId, documentId, signal),
    onGenerationChanged: (tenantId, documentId, prevGen, nextGen) =>
      roomManager.invalidateGeneration(tenantId, documentId, prevGen, nextGen),
    onRestoreCompleted: () => {
      counters.totalRestores += 1;
    },
  });

  let wsServer: ReturnType<typeof createWebSocketServer> | null = null;

  const getMetrics = (): ServerMetricsSnapshot => ({
    uptimeSeconds: Math.max(0, (Date.now() - startedAtMs) / 1000),
    draining: roomManager.isDraining(),
    activeRooms: roomManager.getActiveRoomCount(),
    activeConnections: wsServer?.getConnectionCount() ?? 0,
    ...counters,
  });

  const httpHandler = createHttpEndpointHandler({
    isDraining: () => roomManager.isDraining(),
    isReady: async () => {
      if (roomManager.isDraining()) return false;
      if (options.isStorageHealthy) {
        return options.isStorageHealthy();
      }
      return true;
    },
    triggerDrain: () => {
      roomManager.startDrain();
    },
    getMetrics,
    authorizeManagement: options.authorizeManagement,
  });

  const sendProtocolReject = (
    conn: WebSocketConnection,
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
    txId?: string,
    context?: {
      readonly documentId?: string | undefined;
      readonly generation?: string | undefined;
      readonly requestId?: string | undefined;
    },
  ): void => {
    const frame = encodeFrame({
      msgType: MessageType.REJECT,
      metadata: {
        code,
        message,
        retryable,
        ...(context?.documentId !== undefined
          ? { documentId: context.documentId }
          : {}),
        ...(context?.generation !== undefined
          ? { generation: context.generation }
          : {}),
        ...(context?.requestId !== undefined
          ? { requestId: context.requestId }
          : {}),
        ...(txId !== undefined ? { txId } : {}),
      },
      maxFrameBytes,
    });
    conn.sendBinary(frame);
  };

  const handleConnection = (conn: WebSocketConnection): void => {
    let activePeer: RoomPeer | null = null;

    conn.onMessage(async (data, isBinary) => {
      if (!isBinary) {
        sendProtocolReject(
          conn,
          "unsupported",
          "Binary WOCB frames required",
          false,
        );
        conn.close(1003, "binary frames required");
        return;
      }

      let frame: ReturnType<typeof decodeFrame>;
      try {
        frame = decodeFrame(data, { maxFrameBytes });
      } catch (err) {
        const code = isCollaborationError(err) ? err.code : "unsupported";
        const message = err instanceof Error ? err.message : String(err);
        sendProtocolReject(conn, code, message, false);
        conn.close(1002, code);
        return;
      }

      if (frame.msgType === MessageType.HELLO) {
        const token =
          typeof frame.metadata.token === "string" ? frame.metadata.token : "";
        const documentId =
          typeof frame.metadata.documentId === "string"
            ? frame.metadata.documentId
            : "";
        const reqTenantId =
          typeof frame.metadata.tenantId === "string"
            ? frame.metadata.tenantId
            : undefined;
        const replicaId =
          typeof frame.metadata.replicaId === "string" &&
          frame.metadata.replicaId.length > 0
            ? frame.metadata.replicaId
            : randomUUID();
        const requestedGen =
          frame.metadata.generation !== undefined
            ? parseBigIntDecimal(frame.metadata.generation, "generation")
            : undefined;

        if (!token || !documentId) {
          counters.totalAuthFailures += 1;
          sendProtocolReject(
            conn,
            "forbidden",
            "Missing token or documentId",
            false,
          );
          conn.close(1008, "forbidden");
          return;
        }

        // Fail-closed authentication.
        let principal: AuthPrincipal | null = null;
        try {
          principal = await options.authenticate({
            token,
            tenantId: reqTenantId,
            documentId,
            origin: conn.origin,
          });
        } catch {
          principal = null;
        }
        if (!principal) {
          counters.totalAuthFailures += 1;
          sendProtocolReject(conn, "forbidden", "Authentication failed", false);
          conn.close(1008, "forbidden");
          return;
        }
        if (reqTenantId !== undefined && reqTenantId !== principal.tenantId) {
          counters.totalAuthFailures += 1;
          sendProtocolReject(conn, "forbidden", "Tenant mismatch", false);
          conn.close(1008, "forbidden");
          return;
        }

        // Authorize read access on connect/reconnect.
        let decision: AuthorizeDecision;
        try {
          decision = await options.authorize({
            principal,
            tenantId: principal.tenantId,
            documentId,
            action: "read",
          });
        } catch {
          decision = {
            allowed: false,
            reason: "Authorization service unavailable",
          };
        }
        if (!decision.allowed) {
          counters.totalAuthFailures += 1;
          sendProtocolReject(
            conn,
            "forbidden",
            decision.reason ?? "Read forbidden",
            false,
          );
          conn.close(1008, "forbidden");
          return;
        }

        try {
          const room = await roomManager.ensureRoom(
            principal.tenantId,
            documentId,
            requestedGen,
          );
          const peer: RoomPeer = {
            connection: conn,
            peerId: conn.id,
            replicaId,
            principal,
            tenantId: principal.tenantId,
            documentId,
            generation: room.generation,
            token,
            readOnly: decision.readOnly === true,
            capabilities: [
              ...(decision.capabilities ??
                (decision.readOnly ? ["read"] : ["read", "edit"])),
            ],
            quarantined: false,
          };
          await roomManager.addPeer(peer);
          activePeer = peer;

          let snapshotId: string | null = room.currentSnapshotId;
          if (mode === "authoritative") {
            try {
              const snap = await roomManager.ensureSeedSnapshot(room);
              snapshotId = snap.snapshotId;
            } catch {
              // Room may have no seeded document yet in pure frame tests; proceed with null snapshot.
            }
          }

          const welcome = encodeFrame({
            msgType: MessageType.WELCOME,
            metadata: {
              tenantId: room.tenantId,
              documentId: room.documentId,
              generation: formatBigIntDecimal(room.generation),
              serverSeq: formatBigIntDecimal(room.headSeq),
              savedSeq: formatBigIntDecimal(room.savedSeq),
              fileVersion: room.currentVersion || null,
              format: room.format ?? null,
              version: room.modelVersion,
              mode,
              readOnly: peer.readOnly,
              actorId: principal.actorId,
              replicaId: peer.replicaId,
              modelVersion: room.modelVersion,
              capabilities: [...peer.capabilities],
              maxFrameBytes,
              snapshotId,
            },
            maxFrameBytes,
          });
          conn.sendBinary(welcome);
        } catch (err) {
          const code = isCollaborationError(err)
            ? err.code
            : "storage-unavailable";
          const retryable = isCollaborationError(err) ? err.retryable : true;
          sendProtocolReject(
            conn,
            code,
            err instanceof Error ? err.message : String(err),
            retryable,
          );
          conn.close(1008, code);
        }
        return;
      }

      if (!activePeer) {
        sendProtocolReject(
          conn,
          "forbidden",
          "HELLO handshake required before other frames",
          false,
        );
        conn.close(1008, "handshake required");
        return;
      }

      if (frame.msgType === MessageType.SYNC) {
        if (frame.metadata.action === "save") {
          const requestId =
            typeof frame.metadata.requestId === "string" &&
            frame.metadata.requestId.length > 0
              ? frame.metadata.requestId
              : undefined;
          const rejectContext = {
            documentId: activePeer.documentId,
            generation: formatBigIntDecimal(activePeer.generation),
            requestId,
          };
          try {
            if (
              frame.metadata.documentId !== undefined &&
              frame.metadata.documentId !== activePeer.documentId
            ) {
              sendProtocolReject(
                conn,
                "forbidden",
                "SYNC save documentId mismatch",
                false,
                undefined,
                rejectContext,
              );
              return;
            }
            if (frame.metadata.generation !== undefined) {
              const reqGen = parseBigIntDecimal(
                frame.metadata.generation,
                "generation",
              );
              if (reqGen !== activePeer.generation) {
                sendProtocolReject(
                  conn,
                  "wrong-generation",
                  "SYNC save generation mismatch",
                  false,
                  undefined,
                  rejectContext,
                );
                return;
              }
            }
            const rawThrough =
              frame.metadata.throughSeq ??
              frame.metadata.through ??
              frame.metadata.savedSeq;
            const throughSeq =
              rawThrough !== undefined
                ? parseBigIntDecimal(rawThrough, "throughSeq")
                : undefined;

            if (activePeer.quarantined) {
              sendProtocolReject(
                conn,
                "forbidden",
                "Replica is quarantined",
                false,
                undefined,
                rejectContext,
              );
              return;
            }

            const room = await roomManager.ensureRoom(
              activePeer.tenantId,
              activePeer.documentId,
              activePeer.generation,
            );
            const auth = await roomManager.checkActionAuthorized(
              activePeer,
              "save",
              room.format,
            );
            if (!auth.allowed) {
              if (!conn.isClosed) {
                sendProtocolReject(
                  conn,
                  "forbidden",
                  auth.reason ?? "Save forbidden",
                  false,
                  undefined,
                  rejectContext,
                );
              }
              return;
            }
            if (auth.readOnly || activePeer.readOnly) {
              sendProtocolReject(
                conn,
                "forbidden",
                "Read-only session cannot save",
                false,
                undefined,
                rejectContext,
              );
              return;
            }

            const saved = await roomManager.saveRoom(
              activePeer.tenantId,
              activePeer.documentId,
              activePeer.principal.actorId,
              throughSeq,
            );
            const receipt = encodeFrame({
              msgType: MessageType.SYNC,
              metadata: {
                tenantId: activePeer.tenantId,
                documentId: activePeer.documentId,
                generation: formatBigIntDecimal(activePeer.generation),
                action: "save-receipt",
                ...(requestId !== undefined ? { requestId } : {}),
                serverSeq: formatBigIntDecimal(room.headSeq),
                savedSeq: formatBigIntDecimal(saved.savedSeq),
                fileVersion: saved.version,
                digest: saved.digest,
                savedAtMs: Date.now(),
              },
              maxFrameBytes,
            });
            conn.sendBinary(receipt);
          } catch (err) {
            if (!conn.isClosed) {
              const code = isCollaborationError(err)
                ? err.code
                : "storage-unavailable";
              sendProtocolReject(
                conn,
                code,
                err instanceof Error ? err.message : String(err),
                isCollaborationError(err) ? err.retryable : true,
                undefined,
                rejectContext,
              );
            }
          }
          return;
        }

        const afterSeq =
          frame.metadata.afterSeq !== undefined
            ? parseBigIntDecimal(frame.metadata.afterSeq, "afterSeq")
            : 0n;
        const limit =
          typeof frame.metadata.limit === "number" &&
          Number.isInteger(frame.metadata.limit) &&
          frame.metadata.limit > 0
            ? Math.min(frame.metadata.limit, 256)
            : 100;

        try {
          const room = await roomManager.ensureRoom(
            activePeer.tenantId,
            activePeer.documentId,
            activePeer.generation,
          );
          const updates = await options.storage.loadUpdates({
            tenantId: activePeer.tenantId,
            documentId: activePeer.documentId,
            generation: activePeer.generation,
            after: afterSeq,
            through: room.headSeq,
            limit,
          });
          for (const entry of updates.entries) {
            const txFrame = encodeFrame({
              msgType: MessageType.TX,
              metadata: {
                documentId: activePeer.documentId,
                txId: entry.txId,
                actorId: entry.actorId,
                replicaId: entry.replicaId,
                generation: formatBigIntDecimal(activePeer.generation),
                serverSeq: formatBigIntDecimal(entry.serverSeq),
                digest: entry.digest,
                durable: true,
              },
              body: entry.payload,
              maxFrameBytes,
            });
            if (!(await conn.sendBinaryFlushed(txFrame))) return;
          }
          const reply = encodeFrame({
            msgType: MessageType.SYNC,
            metadata: {
              tenantId: activePeer.tenantId,
              documentId: activePeer.documentId,
              generation: formatBigIntDecimal(activePeer.generation),
              action: "sync",
              afterSeq: formatBigIntDecimal(afterSeq),
              headSeq: formatBigIntDecimal(updates.head),
              serverSeq: formatBigIntDecimal(updates.head),
              savedSeq: formatBigIntDecimal(room.savedSeq),
              fileVersion: room.currentVersion || null,
              compactedThrough: formatBigIntDecimal(updates.compactedThrough),
              count: updates.entries.length,
            },
            maxFrameBytes,
          });
          conn.sendBinary(reply);
        } catch (err) {
          const code = isCollaborationError(err)
            ? err.code
            : "storage-unavailable";
          sendProtocolReject(
            conn,
            code,
            err instanceof Error ? err.message : String(err),
            isCollaborationError(err) ? err.retryable : true,
          );
        }
        return;
      }

      if (frame.msgType === MessageType.TX) {
        const txId =
          typeof frame.metadata.txId === "string" ? frame.metadata.txId : "";
        if (!txId) {
          sendProtocolReject(
            conn,
            "unsupported",
            "TX frame requires txId",
            false,
          );
          return;
        }
        if (frame.metadata.generation !== undefined) {
          const txGen = parseBigIntDecimal(
            frame.metadata.generation,
            "generation",
          );
          if (txGen !== activePeer.generation) {
            sendProtocolReject(
              conn,
              "wrong-generation",
              "TX generation mismatch",
              false,
              txId,
            );
            return;
          }
        }
        const assetDigests = Array.isArray(frame.metadata.assetDigests)
          ? frame.metadata.assetDigests.filter(
              (d): d is string => typeof d === "string",
            )
          : undefined;
        await roomManager.handleTransaction(
          activePeer,
          txId,
          frame.body,
          frame.metadata,
          assetDigests,
        );
        return;
      }

      if (frame.msgType === MessageType.PRESENCE) {
        if (data.byteLength > MAX_PRESENCE_FRAME_BYTES) {
          sendProtocolReject(
            conn,
            "limit-exceeded",
            "PRESENCE frame exceeds 4 KiB",
            false,
          );
          return;
        }
        roomManager.broadcastPresence(activePeer, data);
        return;
      }

      if (frame.msgType === MessageType.GAP) {
        const afterSeq =
          frame.metadata.afterSeq !== undefined
            ? parseBigIntDecimal(frame.metadata.afterSeq, "afterSeq")
            : frame.metadata.fromSeq !== undefined
              ? parseBigIntDecimal(frame.metadata.fromSeq, "fromSeq") - 1n
              : 0n;
        const safeAfter = afterSeq < 0n ? 0n : afterSeq;
        const throughSeq =
          frame.metadata.throughSeq !== undefined
            ? parseBigIntDecimal(frame.metadata.throughSeq, "throughSeq")
            : frame.metadata.toSeq !== undefined
              ? parseBigIntDecimal(frame.metadata.toSeq, "toSeq")
              : 0n;
        try {
          const room = await roomManager.ensureRoom(
            activePeer.tenantId,
            activePeer.documentId,
            activePeer.generation,
          );
          const effectiveThrough = throughSeq > 0n ? throughSeq : room.headSeq;
          const updates = await options.storage.loadUpdates({
            tenantId: activePeer.tenantId,
            documentId: activePeer.documentId,
            generation: activePeer.generation,
            after: safeAfter,
            through: effectiveThrough,
            limit: 128,
          });
          for (const entry of updates.entries) {
            conn.sendBinary(
              encodeFrame({
                msgType: MessageType.TX,
                metadata: {
                  documentId: activePeer.documentId,
                  txId: entry.txId,
                  actorId: entry.actorId,
                  replicaId: entry.replicaId,
                  generation: formatBigIntDecimal(activePeer.generation),
                  serverSeq: formatBigIntDecimal(entry.serverSeq),
                  digest: entry.digest,
                  durable: true,
                },
                body: entry.payload,
                maxFrameBytes,
              }),
            );
          }
        } catch (err) {
          const code = isCollaborationError(err)
            ? err.code
            : "storage-unavailable";
          sendProtocolReject(
            conn,
            code,
            err instanceof Error ? err.message : String(err),
            isCollaborationError(err) ? err.retryable : true,
          );
        }
      }
    });

    conn.onClose(() => {
      if (activePeer) {
        roomManager.removePeer(activePeer);
        activePeer = null;
      }
    });
  };

  wsServer = createWebSocketServer({
    maxFrameBytes,
    maxSendQueueBytes: options.maxSendQueueBytes,
    validateOrigin: options.validateOrigin,
    onConnection: handleConnection,
    onHttpRequest: httpHandler,
    onError: (err) => {
      if (isCollaborationError(err) && err.code === "limit-exceeded") {
        counters.totalSlowConsumerDisconnects += 1;
      }
      logger.log({
        level: "warn",
        event: "ws-error",
        code: isCollaborationError(err) ? err.code : "storage-unavailable",
      });
    },
  });

  return {
    listen(port: number, host?: string): Promise<ListenResult> {
      return wsServer!.listen(port, host);
    },

    attach(httpServer: HttpServer, attachOptions: AttachOptions): void {
      wsServer!.attach(httpServer, attachOptions);
    },

    async close(closeOptions?: {
      readonly signal?: AbortSignal | undefined;
    }): Promise<ServerCloseResult> {
      roomManager.startDrain();
      await wsServer!.close({ signal: closeOptions?.signal });
      const drainReport = await roomManager.drainAndClose(closeOptions?.signal);
      return {
        drained: drainReport.incompleteSaves.length === 0,
        incompleteSaves: drainReport.incompleteSaves,
        releasedLeases: drainReport.releasedLeases,
      };
    },

    drain(): void {
      roomManager.startDrain();
    },

    getMetrics,

    listVersions(input: ListVersionsRequest) {
      return restoreManager.listVersions(input);
    },

    previewRestore(input: PreviewRestoreRequest) {
      return restoreManager.previewRestore(input);
    },

    restoreVersion(input: RestoreVersionRequest) {
      return restoreManager.restoreVersion(input);
    },

    checkpoint(input: CheckpointRequest) {
      return roomManager.checkpointRoom(
        input.tenantId,
        input.documentId,
        input.generation,
        input.signal,
      );
    },

    saveRoom(input) {
      return roomManager.saveRoom(
        input.tenantId,
        input.documentId,
        input.actorId,
        input.throughSeq,
        input.signal,
      );
    },
  };
}

export { CollaborationError };

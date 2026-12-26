import { encodeFrame, formatBigIntDecimal, MessageType } from "./protocol.js";
import type {
  LeaseRecord,
  SnapshotRecord,
  StorageAdapter,
  UpdateReceipt,
} from "./storage-types.js";
import type {
  IncompleteSaveReport,
  RoomPeer,
  SaveRoomResult,
} from "./room-types.js";

export interface ActiveRoom {
  readonly tenantId: string;
  readonly documentId: string;
  generation: bigint;
  headSeq: bigint;
  savedSeq: bigint;
  currentVersion: string;
  currentSnapshotId: string | null;
  format: string | undefined;
  modelVersion: string;
  lease: LeaseRecord | null;
  tailBatches: number;
  tailBytes: number;
  readonly peers: Map<string, RoomPeer>;
  readonly quarantinedReplicas: Set<string>;
  readonly pendingSaves: Set<{
    targetSeq: bigint;
    promise: Promise<SaveRoomResult>;
  }>;
  inFlightSave: {
    frozenSeq: bigint;
    promise: Promise<SaveRoomResult>;
  } | null;
  writeQueue: Promise<void>;
  renewTimer: ReturnType<typeof setInterval> | null;
  readonly seedInFlight: Map<string, Promise<SnapshotRecord>>;
}

export function broadcastRoomFrame(
  room: ActiveRoom,
  frame: Uint8Array,
  excludePeerId?: string,
  onSlowConsumer?: () => void,
): void {
  for (const peer of room.peers.values()) {
    if (excludePeerId !== undefined && peer.peerId === excludePeerId) continue;
    if (peer.quarantined || peer.connection.isClosed) continue;
    const ok = peer.connection.sendBinary(frame);
    if (!ok) onSlowConsumer?.();
  }
}

export function sendPeerAck(
  peer: RoomPeer,
  generation: bigint,
  receipt: UpdateReceipt,
  maxFrameBytes: number,
): void {
  const frame = encodeFrame({
    msgType: MessageType.ACK,
    metadata: {
      documentId: peer.documentId,
      txId: receipt.txId,
      digest: receipt.digest,
      serverSeq: formatBigIntDecimal(receipt.serverSeq),
      generation: formatBigIntDecimal(generation),
    },
    maxFrameBytes,
  });
  peer.connection.sendBinary(frame);
}

export function sendPeerReject(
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
  maxFrameBytes: number,
  recovery?: string,
): void {
  const frame = encodeFrame({
    msgType: MessageType.REJECT,
    metadata: {
      documentId: peer.documentId,
      txId,
      code,
      message,
      retryable,
      generation: formatBigIntDecimal(peer.generation),
      ...(recovery !== undefined ? { recovery } : {}),
    },
    maxFrameBytes,
  });
  peer.connection.sendBinary(frame);
}

export async function drainActiveRooms(
  rooms: Map<string, ActiveRoom>,
  storage: StorageAdapter,
  ownerId: string,
  initialReports: readonly IncompleteSaveReport[],
  signal?: AbortSignal,
): Promise<{
  incompleteSaves: readonly IncompleteSaveReport[];
  releasedLeases: number;
}> {
  const reports: IncompleteSaveReport[] = [...initialReports];
  let releasedLeases = 0;
  for (const room of rooms.values()) {
    if (room.renewTimer !== null) {
      clearInterval(room.renewTimer);
      room.renewTimer = null;
    }
    const pending = Array.from(room.pendingSaves);
    if (pending.length > 0) {
      const waitAll = Promise.allSettled(pending.map((p) => p.promise));
      if (signal?.aborted) {
        for (const p of pending) {
          reports.push({
            tenantId: room.tenantId,
            documentId: room.documentId,
            generation: room.generation,
            targetSeq: p.targetSeq,
            reason: "shutdown aborted before save completed",
          });
        }
      } else if (signal) {
        const raceResult = await Promise.race([
          waitAll.then(() => "settled" as const),
          new Promise<"aborted">((resolve) => {
            signal.addEventListener("abort", () => resolve("aborted"), {
              once: true,
            });
          }),
        ]);
        if (raceResult === "aborted") {
          for (const p of pending) {
            reports.push({
              tenantId: room.tenantId,
              documentId: room.documentId,
              generation: room.generation,
              targetSeq: p.targetSeq,
              reason: "shutdown timed out before save completed",
            });
          }
        }
      } else {
        await waitAll;
      }
    }
    if (room.lease) {
      try {
        await storage.releaseLease({
          tenantId: room.tenantId,
          documentId: room.documentId,
          ownerId,
          fence: room.lease.fence,
        });
        releasedLeases += 1;
      } catch {
        // Best-effort lease release during shutdown.
      }
      room.lease = null;
    }
    room.peers.clear();
  }
  rooms.clear();
  return { incompleteSaves: reports, releasedLeases };
}

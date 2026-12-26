import {
  CollaborationError,
  MessageType,
  encodeFrame,
  formatSeq,
  isCollaborationErrorCode,
  parseSeq,
  type CanonicalJsonValue,
  type DecodedFrame,
  type FrameMetadata,
} from "./protocol.js";
import { isRecord } from "./runtime.js";
import type {
  AckReceipt,
  CausalDependency,
  CollaborationBudget,
  CollaborationCapability,
  CollaborationErrorCode,
  CollaborationFormat,
  ConflictCandidate,
  PendingTransaction,
  SaveReceipt,
  TransactionAttachment,
} from "./types.js";

const VALID_FORMATS = new Set<CollaborationFormat>([
  "docx",
  "xlsx",
  "pptx",
  "pdf",
]);
const VALID_CAPABILITIES = new Set<CollaborationCapability>([
  "read",
  "comment",
  "edit",
  "manage",
  "save",
  "export",
]);
const VALID_TX_KINDS = new Set<PendingTransaction["kind"]>([
  "edit",
  "comment",
  "undo",
  "redo",
  "reapply",
]);

function parseFormat(value: unknown): CollaborationFormat | null {
  return typeof value === "string" &&
    VALID_FORMATS.has(value as CollaborationFormat)
    ? (value as CollaborationFormat)
    : null;
}

function parseCapabilities(value: unknown): readonly CollaborationCapability[] {
  if (!Array.isArray(value)) {
    return [];
  }
  const out: CollaborationCapability[] = [];
  for (const item of value) {
    if (
      typeof item === "string" &&
      VALID_CAPABILITIES.has(item as CollaborationCapability)
    ) {
      out.push(item as CollaborationCapability);
    }
  }
  return out;
}

function parseStringArray(value: unknown): readonly string[] {
  if (!Array.isArray(value)) {
    return [];
  }
  const out: string[] = [];
  for (const item of value) {
    if (typeof item === "string") {
      out.push(item);
    }
  }
  return out;
}

function parseDependencies(value: unknown): readonly CausalDependency[] {
  if (!Array.isArray(value)) {
    return [];
  }
  const out: CausalDependency[] = [];
  for (const item of value) {
    if (!isRecord(item) || typeof item["replicaId"] !== "string") {
      continue;
    }
    out.push({
      replicaId: item["replicaId"],
      counter: parseSeq(item["counter"], "dependsOn.counter"),
    });
  }
  return out;
}

function parseAttachments(value: unknown): readonly TransactionAttachment[] {
  if (!Array.isArray(value)) {
    return [];
  }
  const out: TransactionAttachment[] = [];
  for (const item of value) {
    if (
      !isRecord(item) ||
      typeof item["digest"] !== "string" ||
      typeof item["length"] !== "number" ||
      !Number.isInteger(item["length"]) ||
      item["length"] < 0
    ) {
      continue;
    }
    out.push({
      digest: item["digest"],
      length: item["length"],
      mimeType:
        typeof item["mimeType"] === "string" ? item["mimeType"] : undefined,
    });
  }
  return out;
}

function parseCandidates(value: unknown): readonly ConflictCandidate[] {
  if (!Array.isArray(value)) {
    return [];
  }
  const out: ConflictCandidate[] = [];
  for (const item of value) {
    if (
      !isRecord(item) ||
      typeof item["id"] !== "string" ||
      typeof item["actorId"] !== "string" ||
      typeof item["label"] !== "string"
    ) {
      continue;
    }
    out.push({
      id: item["id"],
      actorId: item["actorId"],
      displayName:
        typeof item["displayName"] === "string"
          ? item["displayName"]
          : undefined,
      label: item["label"],
      summary:
        typeof item["summary"] === "string" ? item["summary"] : undefined,
    });
  }
  return out;
}

export function encodeHelloFrame(input: {
  readonly documentId: string;
  readonly replicaId: string;
  readonly token: string;
  readonly generation?: string | null | undefined;
  readonly format?: CollaborationFormat | null | undefined;
  readonly version?: string | null | undefined;
  readonly lastServerSeq: bigint;
  readonly budget: CollaborationBudget;
}): Uint8Array {
  const metadata: FrameMetadata = {
    documentId: input.documentId,
    replicaId: input.replicaId,
    token: input.token,
    generation: input.generation ?? undefined,
    format: input.format ?? undefined,
    version: input.version ?? undefined,
    lastServerSeq: formatSeq(input.lastServerSeq),
    maxFrameBytes: input.budget.maxFrameBytes,
    maxBatchSteps: input.budget.maxBatchSteps,
    maxPresenceBytes: input.budget.maxPresenceBytes,
  };
  return encodeFrame(
    { msgType: MessageType.HELLO, metadata },
    { maxFrameBytes: input.budget.maxFrameBytes },
  );
}

export interface WelcomeMessage {
  readonly documentId: string;
  readonly tenantId: string | null;
  readonly generation: string;
  readonly format: CollaborationFormat | null;
  readonly version: string | null;
  readonly actorId: string | null;
  readonly capabilities: readonly CollaborationCapability[];
  readonly serverSeq: bigint;
  readonly savedSeq: bigint;
  readonly fileVersion: string | null;
  readonly maxFrameBytes?: number | undefined;
  readonly maxBatchSteps?: number | undefined;
}

export function parseWelcomeFrame(frame: DecodedFrame): WelcomeMessage {
  const meta = frame.metadata;
  const documentId = meta["documentId"];
  const generation = meta["generation"];
  if (
    typeof documentId !== "string" ||
    typeof generation !== "string" ||
    generation.length === 0
  ) {
    throw new CollaborationError(
      "unsupported",
      "Malformed WELCOME frame identity fields",
    );
  }
  const serverSeq =
    meta["serverSeq"] !== undefined
      ? parseSeq(meta["serverSeq"], "serverSeq")
      : 0n;
  const savedSeq =
    meta["savedSeq"] !== undefined
      ? parseSeq(meta["savedSeq"], "savedSeq")
      : 0n;
  const maxFrameBytes =
    typeof meta["maxFrameBytes"] === "number" &&
    Number.isInteger(meta["maxFrameBytes"]) &&
    meta["maxFrameBytes"] > 0
      ? meta["maxFrameBytes"]
      : undefined;
  const maxBatchSteps =
    typeof meta["maxBatchSteps"] === "number" &&
    Number.isInteger(meta["maxBatchSteps"]) &&
    meta["maxBatchSteps"] > 0
      ? meta["maxBatchSteps"]
      : undefined;
  return {
    documentId,
    tenantId: typeof meta["tenantId"] === "string" ? meta["tenantId"] : null,
    generation,
    format: parseFormat(meta["format"]),
    version: typeof meta["version"] === "string" ? meta["version"] : null,
    actorId: typeof meta["actorId"] === "string" ? meta["actorId"] : null,
    capabilities: parseCapabilities(meta["capabilities"]),
    serverSeq,
    savedSeq,
    fileVersion:
      typeof meta["fileVersion"] === "string" ? meta["fileVersion"] : null,
    maxFrameBytes,
    maxBatchSteps,
  };
}

export function encodeSyncFrame(input: {
  readonly documentId: string;
  readonly generation: string;
  readonly afterSeq: bigint;
  readonly action?: "sync" | "save" | undefined;
  readonly requestId?: string | undefined;
  readonly throughSeq?: bigint | undefined;
  readonly stateVector?: Uint8Array | undefined;
  readonly maxFrameBytes: number;
}): Uint8Array {
  const metadata: FrameMetadata = {
    documentId: input.documentId,
    generation: input.generation,
    afterSeq: formatSeq(input.afterSeq),
    action: input.action ?? "sync",
    requestId: input.requestId,
    throughSeq:
      input.throughSeq !== undefined ? formatSeq(input.throughSeq) : undefined,
  };
  return encodeFrame(
    { msgType: MessageType.SYNC, metadata, body: input.stateVector },
    { maxFrameBytes: input.maxFrameBytes },
  );
}

export interface SyncMessage {
  readonly documentId: string;
  readonly generation: string;
  readonly serverSeq: bigint;
  readonly savedSeq: bigint;
  readonly fileVersion: string | null;
  readonly requestId: string | null;
  readonly digest: string | null;
  readonly action: string;
  readonly saveReceipt: SaveReceipt | null;
  readonly capabilities: readonly CollaborationCapability[] | null;
  readonly payload: Uint8Array;
}

export function parseSyncFrame(frame: DecodedFrame): SyncMessage {
  const meta = frame.metadata;
  const documentId = meta["documentId"];
  const generation = meta["generation"];
  if (typeof documentId !== "string" || typeof generation !== "string") {
    throw new CollaborationError(
      "unsupported",
      "Malformed SYNC frame identity fields",
    );
  }
  const serverSeq =
    meta["serverSeq"] !== undefined
      ? parseSeq(meta["serverSeq"], "serverSeq")
      : 0n;
  const savedSeq =
    meta["savedSeq"] !== undefined
      ? parseSeq(meta["savedSeq"], "savedSeq")
      : 0n;
  const fileVersion =
    typeof meta["fileVersion"] === "string" ? meta["fileVersion"] : null;
  const requestId =
    typeof meta["requestId"] === "string" ? meta["requestId"] : null;
  const digest = typeof meta["digest"] === "string" ? meta["digest"] : null;
  const action = typeof meta["action"] === "string" ? meta["action"] : "sync";

  let saveReceipt: SaveReceipt | null = null;
  if (action === "save-receipt" && fileVersion !== null && digest !== null) {
    saveReceipt = {
      documentId,
      generation,
      savedSeq,
      fileVersion,
      digest,
      savedAtMs:
        typeof meta["savedAtMs"] === "number" ? meta["savedAtMs"] : undefined,
    };
  }

  return {
    documentId,
    generation,
    serverSeq,
    savedSeq,
    fileVersion,
    requestId,
    digest,
    action,
    saveReceipt,
    capabilities:
      meta["capabilities"] !== undefined
        ? parseCapabilities(meta["capabilities"])
        : null,
    payload: frame.body,
  };
}

export function encodeTxFrame(
  documentId: string,
  tx: PendingTransaction,
  maxFrameBytes: number,
): Uint8Array {
  const deps: CanonicalJsonValue = tx.dependsOn.map((d) => ({
    replicaId: d.replicaId,
    counter: formatSeq(d.counter),
  }));
  const attachments: CanonicalJsonValue = tx.attachments.map((a) => ({
    digest: a.digest,
    length: a.length,
    mimeType: a.mimeType,
  }));
  const metadata: FrameMetadata = {
    documentId,
    generation: tx.generation,
    txId: tx.txId,
    replicaId: tx.replicaId,
    counter: formatSeq(tx.counter),
    baseServerSeq: formatSeq(tx.baseServerSeq),
    digest: tx.digest,
    stepCount: tx.stepCount,
    kind: tx.kind,
    targets: [...tx.targets],
    dependsOn: deps,
    attachments,
  };
  return encodeFrame(
    { msgType: MessageType.TX, metadata, body: tx.payload },
    { maxFrameBytes },
  );
}

export interface TxMessage {
  readonly documentId: string;
  readonly generation: string;
  readonly txId: string;
  readonly actorId: string;
  readonly replicaId: string;
  readonly counter: bigint;
  readonly serverSeq: bigint | null;
  readonly digest: string;
  readonly targets: readonly string[];
  readonly dependsOn: readonly CausalDependency[];
  readonly attachments: readonly TransactionAttachment[];
  readonly kind: PendingTransaction["kind"];
  readonly payload: Uint8Array;
}

export function parseTxFrame(frame: DecodedFrame): TxMessage {
  const meta = frame.metadata;
  const documentId = meta["documentId"];
  const generation = meta["generation"];
  const txId = meta["txId"];
  const replicaId = meta["replicaId"];
  const digest = meta["digest"];
  if (
    typeof documentId !== "string" ||
    typeof generation !== "string" ||
    typeof txId !== "string" ||
    typeof replicaId !== "string" ||
    typeof digest !== "string"
  ) {
    throw new CollaborationError("unsupported", "Malformed TX frame metadata");
  }
  const actorId =
    typeof meta["actorId"] === "string" ? meta["actorId"] : replicaId;
  const counter =
    meta["counter"] !== undefined ? parseSeq(meta["counter"], "counter") : 0n;
  const serverSeq =
    meta["serverSeq"] !== undefined
      ? parseSeq(meta["serverSeq"], "serverSeq")
      : null;
  const kindRaw = meta["kind"];
  const kind: PendingTransaction["kind"] =
    typeof kindRaw === "string" &&
    VALID_TX_KINDS.has(kindRaw as PendingTransaction["kind"])
      ? (kindRaw as PendingTransaction["kind"])
      : "edit";
  return {
    documentId,
    generation,
    txId,
    actorId,
    replicaId,
    counter,
    serverSeq,
    digest,
    targets: parseStringArray(meta["targets"]),
    dependsOn: parseDependencies(meta["dependsOn"]),
    attachments: parseAttachments(meta["attachments"]),
    kind,
    payload: frame.body,
  };
}

export function parseAckFrame(frame: DecodedFrame): AckReceipt {
  const meta = frame.metadata;
  const documentId = meta["documentId"];
  const generation = meta["generation"];
  const txId = meta["txId"];
  const digest = meta["digest"];
  if (
    typeof documentId !== "string" ||
    typeof generation !== "string" ||
    typeof txId !== "string" ||
    typeof digest !== "string"
  ) {
    throw new CollaborationError("unsupported", "Malformed ACK frame metadata");
  }
  const serverSeq = parseSeq(meta["serverSeq"], "serverSeq");
  return {
    documentId,
    generation,
    txId,
    digest,
    serverSeq,
    acceptedAtMs:
      typeof meta["acceptedAtMs"] === "number"
        ? meta["acceptedAtMs"]
        : undefined,
  };
}

export function encodeGapFrame(
  documentId: string,
  generation: string,
  fromSeq: bigint,
  toSeq: bigint,
  maxFrameBytes: number,
): Uint8Array {
  return encodeFrame(
    {
      msgType: MessageType.GAP,
      metadata: {
        documentId,
        generation,
        fromSeq: formatSeq(fromSeq),
        toSeq: formatSeq(toSeq),
      },
    },
    { maxFrameBytes },
  );
}

export interface GapMessage {
  readonly documentId: string;
  readonly generation: string;
  readonly fromSeq: bigint;
  readonly toSeq: bigint;
}

export function parseGapFrame(frame: DecodedFrame): GapMessage {
  const meta = frame.metadata;
  const documentId = meta["documentId"];
  const generation = meta["generation"];
  if (typeof documentId !== "string" || typeof generation !== "string") {
    throw new CollaborationError("unsupported", "Malformed GAP frame metadata");
  }
  return {
    documentId,
    generation,
    fromSeq: parseSeq(meta["fromSeq"], "fromSeq"),
    toSeq: parseSeq(meta["toSeq"], "toSeq"),
  };
}

export interface RejectMessage {
  readonly documentId: string;
  readonly generation: string;
  readonly txId: string | null;
  readonly code: CollaborationErrorCode;
  readonly message: string;
  readonly retryable: boolean;
  readonly branchId: string | null;
  readonly previewId: string | null;
  readonly targets: readonly string[];
  readonly candidates: readonly ConflictCandidate[];
  readonly requestId: string | null;
}

export function parseRejectFrame(frame: DecodedFrame): RejectMessage {
  const meta = frame.metadata;
  const documentId = meta["documentId"];
  const generation = meta["generation"];
  if (typeof documentId !== "string" || typeof generation !== "string") {
    throw new CollaborationError(
      "unsupported",
      "Malformed REJECT frame metadata",
    );
  }
  const rawCode = meta["code"];
  const code: CollaborationErrorCode = isCollaborationErrorCode(rawCode)
    ? rawCode
    : "unsupported";
  return {
    documentId,
    generation,
    txId: typeof meta["txId"] === "string" ? meta["txId"] : null,
    code,
    message:
      typeof meta["message"] === "string"
        ? meta["message"]
        : `Rejected: ${code}`,
    retryable: meta["retryable"] === true,
    branchId: typeof meta["branchId"] === "string" ? meta["branchId"] : null,
    previewId: typeof meta["previewId"] === "string" ? meta["previewId"] : null,
    targets: parseStringArray(meta["targets"]),
    candidates: parseCandidates(meta["candidates"]),
    requestId: typeof meta["requestId"] === "string" ? meta["requestId"] : null,
  };
}

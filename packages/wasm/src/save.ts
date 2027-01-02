import {
  WasmOfficeError,
  expectBoolean,
  expectNullableString,
  expectNumber,
  expectRecord,
  expectString,
  toWireUint64,
} from "./errors.js";
import type {
  CancelSaveResult,
  ConfirmSaveResult,
  SaveAckStatus,
  SaveReceiptInput,
  SaveStatusResult,
  SaveTargetKind,
} from "./protocol.generated.js";

function parseSaveTargetKind(raw: unknown): SaveTargetKind {
  if (raw === "copy" || raw === "primary") {
    return raw;
  }
  throw new WasmOfficeError(
    "Corruption",
    `Expected save target 'copy' or 'primary', got '${String(raw)}'`,
  );
}

function parseSaveAckStatus(raw: unknown): SaveAckStatus {
  if (
    raw === "dirtyCleared" ||
    raw === "stillDirty" ||
    raw === "remainsClean" ||
    raw === "ignored"
  ) {
    return raw;
  }
  throw new WasmOfficeError(
    "Corruption",
    `Expected save ack status, got '${String(raw)}'`,
  );
}

export interface SaveWireMeta {
  readonly outputSlot: number;
  readonly sourceVersion: string;
  readonly versionId: string;
  readonly requestSeq: string;
  readonly receiptId: string;
  readonly requestVersion: string;
  readonly target: SaveTargetKind;
  readonly targetId: string;
  readonly contentHash: string;
  readonly isDirty: boolean;
  readonly savedVersion: string | null;
}

export function buildSaveCommand(options: {
  readonly cancelId: number;
  readonly expectedSourceVersion?: bigint | string | number | undefined;
  readonly target?: SaveTargetKind | undefined;
  readonly targetId?: string | undefined;
  readonly trackReceipt?: boolean | undefined;
  readonly suffixOnly?: boolean | undefined;
}): Record<string, unknown> {
  const req: Record<string, unknown> = {
    command: "save",
    cancelId: options.cancelId,
  };
  if (options.expectedSourceVersion !== undefined) {
    req["expectedSourceVersion"] = toWireUint64(options.expectedSourceVersion);
  }
  if (options.target !== undefined) {
    req["target"] = options.target;
  }
  if (options.targetId !== undefined) {
    req["targetId"] = options.targetId;
  }
  if (options.trackReceipt !== undefined) {
    req["trackReceipt"] = options.trackReceipt;
  }
  if (options.suffixOnly !== undefined) {
    req["suffixOnly"] = options.suffixOnly;
  }
  return req;
}

export function parseSaveWireMeta(raw: unknown, label: string): SaveWireMeta {
  const value = expectRecord(raw, label);
  return {
    outputSlot: expectNumber(value, "outputSlot"),
    sourceVersion: expectString(value, "sourceVersion"),
    versionId: expectString(value, "versionId"),
    requestSeq: expectString(value, "requestSeq"),
    receiptId: expectString(value, "receiptId"),
    requestVersion: expectString(value, "requestVersion"),
    target: parseSaveTargetKind(value["target"]),
    targetId: expectString(value, "targetId"),
    contentHash: expectString(value, "contentHash"),
    isDirty: expectBoolean(value, "isDirty"),
    savedVersion: expectNullableString(value, "savedVersion"),
  };
}

export function buildConfirmSaveCommand(
  receipt: SaveReceiptInput,
): Record<string, unknown> {
  const req: Record<string, unknown> = {
    command: "confirm_save",
    receiptId: toWireUint64(receipt.receiptId),
    outcome: receipt.outcome,
  };
  if (receipt.reason !== undefined) req["reason"] = receipt.reason;
  if (receipt.bytesWritten !== undefined) {
    req["bytesWritten"] = receipt.bytesWritten;
  }
  if (receipt.totalBytes !== undefined) req["totalBytes"] = receipt.totalBytes;
  if (receipt.target !== undefined) req["target"] = receipt.target;
  if (receipt.targetId !== undefined) req["targetId"] = receipt.targetId;
  if (receipt.requestVersion !== undefined) {
    req["requestVersion"] = toWireUint64(receipt.requestVersion);
  }
  if (receipt.contentHash !== undefined) {
    req["contentHash"] = receipt.contentHash;
  }
  if (receipt.docId !== undefined) req["docId"] = toWireUint64(receipt.docId);
  if (receipt.sourceId !== undefined) req["sourceId"] = receipt.sourceId;
  return req;
}

export function parseConfirmSaveResult(
  raw: unknown,
  label: string,
): ConfirmSaveResult {
  const value = expectRecord(raw, label);
  return {
    status: parseSaveAckStatus(value["status"]),
    reason: expectNullableString(value, "reason"),
    isDirty: expectBoolean(value, "isDirty"),
    savedVersion: expectNullableString(value, "savedVersion"),
    pendingCount: expectNumber(value, "pendingCount"),
  };
}

export function parseCancelSaveResult(
  raw: unknown,
  label: string,
): CancelSaveResult {
  const value = expectRecord(raw, label);
  return {
    cancelled: expectBoolean(value, "cancelled"),
    isDirty: expectBoolean(value, "isDirty"),
    savedVersion: expectNullableString(value, "savedVersion"),
    pendingCount: expectNumber(value, "pendingCount"),
  };
}

export function parseSaveStatusResult(
  raw: unknown,
  label: string,
): SaveStatusResult {
  const value = expectRecord(raw, label);
  return {
    isDirty: expectBoolean(value, "isDirty"),
    savedVersion: expectNullableString(value, "savedVersion"),
    pendingCount: expectNumber(value, "pendingCount"),
    versionId: expectString(value, "versionId"),
  };
}

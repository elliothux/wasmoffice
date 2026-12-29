import type {
  FontPendingEnvelope,
  FontPolicyControlRequest,
} from "@wasmoffice/wasm/abi/session";

export type WorkerInitialization = {
  operation: "initialize";
  module?: WebAssembly.Module;
};

export type SetFontCatalogControl = {
  operation: "setFontCatalog";
  sourceKey: string;
  kind: string;
  trust?: string;
  manifestJson: string;
};

export type SetFontPolicyControl = {
  operation: "setFontPolicy";
} & FontPolicyControlRequest;

export type GetFontSnapshotControl = {
  operation: "getFontSnapshot";
};

export type SupplyFontResourceControl = {
  operation: "supplyFontResource";
  operationId: number;
  requestId: number;
  status: "supplied" | "unavailable" | "cancelled";
  bytes?: Uint8Array;
  reason?: string;
};

export type ResumeFontOperationControl = {
  operation: "resumeFontOperation";
  operationId: number;
};

export type CancelFontOperationControl = {
  operation: "cancelFontOperation";
  operationId: number;
};

export type WorkerControl =
  | WorkerInitialization
  | { operation: "recoveryPoint" }
  | { operation: "font"; bytes: Uint8Array; identity: string }
  | SetFontCatalogControl
  | SetFontPolicyControl
  | GetFontSnapshotControl
  | SupplyFontResourceControl
  | ResumeFontOperationControl
  | CancelFontOperationControl;

export type WorkerOperation<Command> = WorkerControl | Command;
export type OfficeCommand<Command> = Command | { operation: "budget" };

export type WorkerLane = "control" | "interactive" | "viewport" | "background";

export function isFontControlOp(operation: string): boolean {
  return (
    operation === "setFontCatalog" ||
    operation === "setFontPolicy" ||
    operation === "getFontSnapshot" ||
    operation === "supplyFontResource" ||
    operation === "resumeFontOperation" ||
    operation === "cancelFontOperation"
  );
}

/** Font control ops that preserve MoonBit output slots and bypass WorkerQueue. */
export function isFontControlBypassOp(operation: string): boolean {
  return (
    operation === "setFontCatalog" ||
    operation === "setFontPolicy" ||
    operation === "getFontSnapshot" ||
    operation === "supplyFontResource" ||
    operation === "cancelFontOperation"
  );
}

export interface RequestOptions {
  readonly lane?: WorkerLane;
  readonly coalesce?: string;
  readonly signal?: AbortSignal;
  /** A committed response wins over cancellation that reaches the Worker too late. */
  readonly awaitCancellation?: boolean;
}

export interface Request<Operation> {
  id: number;
  lane: WorkerLane;
  coalesce?: string;
  command: Operation;
  recovery?: RecoveryRequest;
}

export interface RecoveryPoint {
  revision: number;
  sequence: number;
}

export interface RecoveryRequest {
  before: RecoveryPoint;
  clock: string;
  expected?: RecoveryPoint;
}

export type RecoveryReceipt = RecoveryPoint & {
  targetId: number;
  recovery: "committed";
};

export type WorkerMessage<Operation> =
  | Request<Operation>
  | { operation: "cancel"; targetId: number }
  | { operation: "heartbeat" };

export type WorkerHeartbeat = { operation: "heartbeat" };

export type Response =
  | { id: number; ok: true; value: unknown; reusable?: true }
  | { id: number; ok: false; pending: FontPendingEnvelope }
  | {
      id: number;
      ok: false;
      error: string;
      code?: string;
      part?: string;
      offset?: number;
      cancelled?: true;
    };

export function cancelledResponse(id: number): Response {
  return {
    id,
    ok: false,
    error: "Worker request was cancelled",
    cancelled: true,
  };
}

export function errorResponse(
  id: number,
  error: unknown,
): Extract<Response, { ok: false; error: string }> {
  return {
    id,
    ok: false,
    error: error instanceof Error ? error.message : String(error),
    ...(error instanceof Error &&
    error.name === "DocumentError" &&
    "code" in error &&
    typeof error.code === "string" &&
    "part" in error &&
    typeof error.part === "string" &&
    "offset" in error &&
    typeof error.offset === "number"
      ? { code: error.code, part: error.part, offset: error.offset }
      : {}),
  };
}

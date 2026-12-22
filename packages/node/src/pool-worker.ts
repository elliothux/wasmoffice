import { availableParallelism } from "node:os";
import { Worker } from "node:worker_threads";
import { DocumentError, type DocumentStage } from "@wasmoffice/wasm";
import {
  abortedError,
  staleSessionError,
  type RandomAccessReader,
} from "./io.js";
import { RenderBudgetPool, type RenderBudgetLease } from "./raster/index.js";

export interface RegisteredReader {
  readonly reader: RandomAccessReader;
  readonly contentVersion: string | undefined;
  readonly legacyVersion: string | undefined;
  bytesRead: number;
  rangeRequests: number;
  rangeRequestLimit?: number | undefined;
  rangeRequestUsed?: number | undefined;
  rangeRequestExceeded?: boolean | undefined;
}

export function assertReaderVersionUnchanged(entry: RegisteredReader): void {
  if (
    entry.reader.contentVersion !== entry.contentVersion ||
    entry.reader.version !== entry.legacyVersion
  ) {
    throw staleSessionError(
      "RandomAccessReader contentVersion changed during open session",
    );
  }
}

interface PendingRpc {
  readonly resolve: (value: unknown) => void;
  readonly reject: (reason: unknown) => void;
  readonly abortController: AbortController;
}

export interface WorkerSlot {
  readonly worker: Worker;
  readonly pending: Map<number, PendingRpc>;
  readonly rpcAborts: Map<number, AbortController>;
  readonly readers: Map<number, RegisteredReader>;
  readonly budgetLeases: Map<number, RenderBudgetLease>;
  activeSessions: number;
  terminated: boolean;
  idleTimer: ReturnType<typeof setTimeout> | null;
}

interface WorkerErrorPayload {
  isDocumentError?: boolean;
  code?: string;
  message?: string;
  part?: string;
  offset?: number;
  stage?: DocumentStage;
  resource?: string;
  name?: string;
}

type WorkerMessage =
  | {
      readonly kind: "rangeRequest";
      readonly rpcId?: number;
      readonly rangeId: number;
      readonly sessionId: number;
      readonly offset: number;
      readonly length: number;
    }
  | {
      readonly kind: "budgetAcquire";
      readonly rpcId?: number;
      readonly budgetId: number;
      readonly bytes: number;
      readonly maxPoolBytes?: number;
    }
  | {
      readonly kind: "budgetExpand";
      readonly rpcId?: number;
      readonly expandId: number;
      readonly budgetId: number;
      readonly deltaBytes: number;
      readonly maxPoolBytes?: number;
    }
  | {
      readonly kind: "budgetRelease";
      readonly budgetId: number;
    }
  | {
      readonly kind: "reply";
      readonly id: number;
      readonly result?: unknown;
      readonly error?: WorkerErrorPayload;
    };

const poolSize = Math.min(Math.max(1, availableParallelism() - 1), 4);
const sharedRenderBudgetPool = new RenderBudgetPool();
const workerUrl = new URL("./worker-thread.js", import.meta.url);
const slots: WorkerSlot[] = [];
let nextRpcId = 1;
let nextGlobalSessionId = 1;

export function allocateSessionId(): number {
  return nextGlobalSessionId++;
}

function reviveError(payload: WorkerErrorPayload): Error {
  if (payload.isDocumentError) {
    return new DocumentError(
      payload.code ?? "invalid-operation",
      payload.message ?? "Document operation failed",
      payload.part ?? "",
      payload.offset ?? -1,
      payload.stage,
      payload.resource !== undefined
        ? { resource: payload.resource }
        : undefined,
    );
  }
  const err = new Error(payload.message ?? "Worker operation failed");
  if (payload.name) err.name = payload.name;
  return err;
}

function workerTerminatedError(): DocumentError {
  return new DocumentError(
    "worker-terminated",
    "Worker thread has terminated",
    "",
    -1,
    "engine",
  );
}

export function closedSessionError(): DocumentError {
  return new DocumentError(
    "closed-session",
    "Session is closed",
    "",
    -1,
    "input",
  );
}

function scheduleIdleCleanup(slot: WorkerSlot): void {
  if (slot.idleTimer !== null) {
    clearTimeout(slot.idleTimer);
    slot.idleTimer = null;
  }
  if (
    !slot.terminated &&
    slot.activeSessions === 0 &&
    slot.pending.size === 0
  ) {
    slot.idleTimer = setTimeout(() => {
      slot.idleTimer = null;
      if (
        !slot.terminated &&
        slot.activeSessions === 0 &&
        slot.pending.size === 0
      ) {
        slot.terminated = true;
        const index = slots.indexOf(slot);
        if (index >= 0) slots.splice(index, 1);
        void slot.worker.terminate();
      }
    }, 300);
    slot.idleTimer.unref();
  }
}

function updateWorkerRef(slot: WorkerSlot): void {
  if (slot.pending.size > 0) {
    if (slot.idleTimer !== null) {
      clearTimeout(slot.idleTimer);
      slot.idleTimer = null;
    }
    slot.worker.ref();
  } else {
    slot.worker.unref();
    scheduleIdleCleanup(slot);
  }
}

function isWorkerMessage(value: unknown): value is WorkerMessage {
  return typeof value === "object" && value !== null && "kind" in value;
}

function copyRangeBytes(bytes: unknown, requestedLength: number): Uint8Array {
  if (!(bytes instanceof Uint8Array)) {
    throw new TypeError("Range reader must return a Uint8Array");
  }
  const buffer = bytes.buffer as ArrayBufferLike & { detached?: boolean };
  if (buffer.detached) {
    throw new TypeError("Range reader returned a detached Uint8Array");
  }
  if (bytes.byteLength > requestedLength) {
    throw new RangeError(
      `Range reader returned ${bytes.byteLength} bytes for request of ${requestedLength}`,
    );
  }
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  return copy;
}

function serializeErrorPayload(error: unknown): WorkerErrorPayload {
  if (error instanceof DocumentError) {
    return {
      isDocumentError: true,
      code: error.code,
      message: error.message,
      part: error.part,
      offset: error.offset,
      ...(error.stage !== undefined ? { stage: error.stage } : {}),
      ...(error.resource !== undefined ? { resource: error.resource } : {}),
    };
  }
  if (error instanceof Error) {
    return {
      isDocumentError: false,
      name: error.name,
      message: error.message,
    };
  }
  return {
    isDocumentError: false,
    name: "Error",
    message: safeErrorMessage(error),
  };
}

function safePostRangeReply(
  slot: WorkerSlot,
  payload:
    | {
        readonly kind: "rangeReply";
        readonly rangeId: number;
        readonly bytes: Uint8Array;
      }
    | {
        readonly kind: "rangeReply";
        readonly rangeId: number;
        readonly error: string;
        readonly errorPayload?: WorkerErrorPayload;
      },
): boolean {
  if (slot.terminated) return false;
  try {
    slot.worker.postMessage(payload);
    return true;
  } catch {
    return false;
  }
}

function failSlot(slot: WorkerSlot, err: Error): void {
  if (slot.idleTimer !== null) {
    clearTimeout(slot.idleTimer);
    slot.idleTimer = null;
  }
  slot.terminated = true;
  for (const controller of slot.rpcAborts.values()) {
    controller.abort();
  }
  slot.rpcAborts.clear();
  for (const lease of slot.budgetLeases.values()) {
    lease.release();
  }
  slot.budgetLeases.clear();
  slot.readers.clear();
  for (const pending of slot.pending.values()) {
    pending.reject(err);
  }
  slot.pending.clear();
  const index = slots.indexOf(slot);
  if (index >= 0) slots.splice(index, 1);
}

function safeErrorMessage(error: unknown): string {
  try {
    if (error instanceof Error) {
      return typeof error.message === "string"
        ? error.message
        : "Range request failed";
    }
    return String(error);
  } catch {
    return "Range request failed";
  }
}

function sendRangeErrorOrTerminate(
  slot: WorkerSlot,
  rangeId: number,
  error: unknown,
): void {
  const message = safeErrorMessage(error);
  const posted = safePostRangeReply(slot, {
    kind: "rangeReply",
    rangeId,
    error: message,
    errorPayload: serializeErrorPayload(error),
  });
  if (!posted && !slot.terminated) {
    failSlot(
      slot,
      new DocumentError(
        "worker-terminated",
        `Worker range reply failed: ${message}`,
        "",
        -1,
        "engine",
      ),
    );
    void slot.worker.terminate();
  }
}

async function handleRangeRequest(
  slot: WorkerSlot,
  raw: Extract<WorkerMessage, { kind: "rangeRequest" }>,
): Promise<void> {
  const registered = slot.readers.get(raw.sessionId);
  if (!registered) {
    sendRangeErrorOrTerminate(
      slot,
      raw.rangeId,
      new Error("Range reader is no longer available"),
    );
    return;
  }
  if (
    !Number.isSafeInteger(raw.offset) ||
    raw.offset < 0 ||
    !Number.isSafeInteger(raw.length) ||
    raw.length < 0
  ) {
    sendRangeErrorOrTerminate(
      slot,
      raw.rangeId,
      new RangeError("Invalid range request offset or length"),
    );
    return;
  }
  const rpcSignal =
    raw.rpcId !== undefined ? slot.rpcAborts.get(raw.rpcId)?.signal : undefined;
  try {
    assertReaderVersionUnchanged(registered);
    if (registered.rangeRequestLimit !== undefined) {
      const used = registered.rangeRequestUsed ?? 0;
      if (used >= registered.rangeRequestLimit) {
        registered.rangeRequestExceeded = true;
        throw new DocumentError(
          "probe-budget-exceeded",
          `Quick inspect exceeded maxRangeRequests (${registered.rangeRequestLimit})`,
          "",
          -1,
          "input",
        );
      }
      registered.rangeRequestUsed = used + 1;
    }
    const bytes = await registered.reader.read(
      raw.offset,
      raw.length,
      rpcSignal,
    );
    assertReaderVersionUnchanged(registered);
    const copied = copyRangeBytes(bytes, raw.length);
    registered.rangeRequests += 1;
    registered.bytesRead += copied.byteLength;
    const posted = safePostRangeReply(slot, {
      kind: "rangeReply",
      rangeId: raw.rangeId,
      bytes: copied,
    });
    if (!posted) {
      sendRangeErrorOrTerminate(
        slot,
        raw.rangeId,
        new Error("Failed to post range reply bytes to worker"),
      );
    }
  } catch (error) {
    sendRangeErrorOrTerminate(slot, raw.rangeId, error);
  }
}

function safePostBudgetReply(
  slot: WorkerSlot,
  payload:
    | {
        readonly kind: "budgetReply";
        readonly budgetId: number;
        readonly grantedBytes: number;
        readonly effectiveCap: number;
        readonly availableBytes: number;
      }
    | {
        readonly kind: "budgetReply";
        readonly budgetId: number;
        readonly error: WorkerErrorPayload;
      }
    | {
        readonly kind: "budgetExpandReply";
        readonly expandId: number;
        readonly grantedBytes: number;
        readonly effectiveCap: number;
        readonly availableBytes: number;
      }
    | {
        readonly kind: "budgetExpandReply";
        readonly expandId: number;
        readonly error: WorkerErrorPayload;
      },
): boolean {
  if (slot.terminated) return false;
  try {
    slot.worker.postMessage(payload);
    return true;
  } catch {
    return false;
  }
}

function handleBudgetExpand(
  slot: WorkerSlot,
  raw: Extract<WorkerMessage, { kind: "budgetExpand" }>,
): void {
  const lease = slot.budgetLeases.get(raw.budgetId);
  if (!lease) {
    safePostBudgetReply(slot, {
      kind: "budgetExpandReply",
      expandId: raw.expandId,
      error: serializeErrorPayload(
        new DocumentError(
          "closed-session",
          "Budget lease is no longer active",
          "",
          -1,
          "draw",
        ),
      ),
    });
    return;
  }
  try {
    lease.expand(raw.deltaBytes, raw.maxPoolBytes);
    safePostBudgetReply(slot, {
      kind: "budgetExpandReply",
      expandId: raw.expandId,
      grantedBytes: lease.bytes,
      effectiveCap: lease.effectiveCap,
      availableBytes: sharedRenderBudgetPool.availableBytes(raw.maxPoolBytes),
    });
  } catch (error) {
    safePostBudgetReply(slot, {
      kind: "budgetExpandReply",
      expandId: raw.expandId,
      error: serializeErrorPayload(error),
    });
  }
}

async function handleBudgetAcquire(
  slot: WorkerSlot,
  raw: Extract<WorkerMessage, { kind: "budgetAcquire" }>,
): Promise<void> {
  const rpcSignal =
    raw.rpcId !== undefined ? slot.rpcAborts.get(raw.rpcId)?.signal : undefined;
  try {
    const lease = await sharedRenderBudgetPool.acquire(
      raw.bytes,
      rpcSignal,
      raw.maxPoolBytes,
    );
    if (
      slot.terminated ||
      rpcSignal?.aborted ||
      (raw.rpcId !== undefined && !slot.pending.has(raw.rpcId))
    ) {
      lease.release();
      safePostBudgetReply(slot, {
        kind: "budgetReply",
        budgetId: raw.budgetId,
        error: serializeErrorPayload(abortedError()),
      });
      return;
    }
    slot.budgetLeases.set(raw.budgetId, lease);
    if (
      !safePostBudgetReply(slot, {
        kind: "budgetReply",
        budgetId: raw.budgetId,
        grantedBytes: lease.bytes,
        effectiveCap: lease.effectiveCap,
        availableBytes: sharedRenderBudgetPool.availableBytes(raw.maxPoolBytes),
      })
    ) {
      slot.budgetLeases.delete(raw.budgetId);
      lease.release();
    }
  } catch (error) {
    safePostBudgetReply(slot, {
      kind: "budgetReply",
      budgetId: raw.budgetId,
      error: serializeErrorPayload(error),
    });
  }
}

function createSlot(): WorkerSlot {
  const worker = new Worker(workerUrl);
  const slot: WorkerSlot = {
    worker,
    pending: new Map(),
    rpcAborts: new Map(),
    readers: new Map(),
    budgetLeases: new Map(),
    activeSessions: 0,
    terminated: false,
    idleTimer: null,
  };
  worker.unref();
  worker.on("message", (raw: unknown) => {
    if (!isWorkerMessage(raw)) return;
    if (raw.kind === "rangeRequest") {
      void handleRangeRequest(slot, raw).catch((error) => {
        sendRangeErrorOrTerminate(slot, raw.rangeId, error);
      });
      return;
    }
    if (raw.kind === "budgetAcquire") {
      void handleBudgetAcquire(slot, raw);
      return;
    }
    if (raw.kind === "budgetExpand") {
      handleBudgetExpand(slot, raw);
      return;
    }
    if (raw.kind === "budgetRelease") {
      const lease = slot.budgetLeases.get(raw.budgetId);
      if (lease) {
        slot.budgetLeases.delete(raw.budgetId);
        lease.release();
      }
      return;
    }
    if (raw.kind === "reply") {
      const id = raw.id;
      slot.rpcAborts.delete(id);
      const pending = slot.pending.get(id);
      if (!pending) return;
      slot.pending.delete(id);
      updateWorkerRef(slot);
      if (raw.error) {
        pending.reject(reviveError(raw.error));
      } else {
        pending.resolve(raw.result);
      }
    }
  });
  worker.on("error", (err) => {
    failSlot(slot, err instanceof Error ? err : new Error(String(err)));
  });
  worker.on("exit", (code) => {
    failSlot(slot, new Error(`Worker exited unexpectedly with code ${code}`));
  });
  slots.push(slot);
  return slot;
}

export function pickSlot(): WorkerSlot {
  let best: WorkerSlot | undefined;
  for (const candidate of slots) {
    if (candidate.terminated) continue;
    if (!best || candidate.activeSessions < best.activeSessions) {
      best = candidate;
    }
  }
  if (best && best.activeSessions === 0 && best.pending.size === 0) {
    if (best.idleTimer !== null) {
      clearTimeout(best.idleTimer);
      best.idleTimer = null;
    }
    return best;
  }
  if (slots.length < poolSize) {
    return createSlot();
  }
  return best ?? createSlot();
}

export function extractRevision(result: unknown): number | undefined {
  if (typeof result !== "object" || result === null) return undefined;
  if (
    "revision" in result &&
    typeof (result as { revision?: unknown }).revision === "number"
  ) {
    return (result as { revision: number }).revision;
  }
  if (
    "state" in result &&
    typeof (result as { state?: unknown }).state === "object" &&
    (result as { state: unknown }).state !== null
  ) {
    const state = (result as { state: { revision?: unknown } }).state;
    if (typeof state.revision === "number") return state.revision;
  }
  return undefined;
}

export function rpc<T>(
  slot: WorkerSlot,
  payload: Record<string, unknown>,
  options?: {
    readonly signal?: AbortSignal | undefined;
    readonly withCancelFlag?: boolean | undefined;
  },
): Promise<T> {
  const signal = options?.signal;
  if (signal?.aborted) {
    return Promise.reject(abortedError());
  }
  if (slot.terminated) {
    return Promise.reject(workerTerminatedError());
  }
  let cancelBuffer: SharedArrayBuffer | undefined;
  let cancelFlag: Int32Array | undefined;
  if (
    options?.withCancelFlag &&
    typeof SharedArrayBuffer === "function" &&
    typeof Atomics === "object"
  ) {
    try {
      cancelBuffer = new SharedArrayBuffer(4);
      cancelFlag = new Int32Array(cancelBuffer);
    } catch {
      cancelBuffer = undefined;
      cancelFlag = undefined;
    }
  }
  return new Promise<T>((resolve, reject) => {
    const id = nextRpcId++;
    const abortController = new AbortController();
    // Keep the RPC pending until the worker confirms either cancellation or commit.
    const onAbort = () => {
      if (cancelFlag) Atomics.store(cancelFlag, 0, 1);
      abortController.abort();
      if (!slot.pending.has(id) || slot.terminated) return;
      try {
        slot.worker.postMessage({ kind: "cancelRpc", id });
      } catch {
        // Worker already closed; exit handler will reject pending RPCs.
      }
    };
    if (signal) {
      signal.addEventListener("abort", onAbort, { once: true });
    }
    slot.rpcAborts.set(id, abortController);
    slot.pending.set(id, {
      abortController,
      resolve: (value) => {
        signal?.removeEventListener("abort", onAbort);
        resolve(value as T);
      },
      reject: (reason) => {
        signal?.removeEventListener("abort", onAbort);
        reject(reason);
      },
    });
    updateWorkerRef(slot);
    try {
      slot.worker.postMessage({
        ...payload,
        id,
        ...(cancelBuffer !== undefined ? { cancelBuffer } : {}),
      });
    } catch (error) {
      signal?.removeEventListener("abort", onAbort);
      slot.pending.delete(id);
      slot.rpcAborts.delete(id);
      updateWorkerRef(slot);
      reject(error);
    }
  });
}

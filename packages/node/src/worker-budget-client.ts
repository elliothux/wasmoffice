import { DocumentError, type DocumentStage } from "@wasmoffice/wasm";
import type { WorkerBudgetLease } from "./worker-raster.js";

export interface WorkerErrorPayload {
  readonly isDocumentError?: boolean;
  readonly code?: string;
  readonly message?: string;
  readonly part?: string;
  readonly offset?: number;
  readonly stage?: DocumentStage;
  readonly resource?: string;
  readonly name?: string;
}

export interface BudgetGrantPayload {
  readonly grantedBytes?: number;
  readonly effectiveCap?: number;
  readonly availableBytes?: number;
  readonly error?: WorkerErrorPayload;
}

export interface BudgetReplyMessage extends BudgetGrantPayload {
  readonly kind: "budgetReply";
  readonly budgetId: number;
}

export interface BudgetExpandReplyMessage extends BudgetGrantPayload {
  readonly kind: "budgetExpandReply";
  readonly expandId: number;
}

export interface BudgetGrantValues {
  readonly grantedBytes: number;
  readonly effectiveCap: number;
  readonly availableBytes: number;
}

export function reviveErrorPayload(payload: WorkerErrorPayload): Error {
  if (payload.isDocumentError) {
    return new DocumentError(
      payload.code ?? "invalid-operation",
      payload.message ?? "Operation failed",
      payload.part ?? "",
      payload.offset ?? -1,
      payload.stage,
      payload.resource !== undefined
        ? { resource: payload.resource }
        : undefined,
    );
  }
  const err = new Error(payload.message ?? "Operation failed");
  if (payload.name) err.name = payload.name;
  return err;
}

function parseGrantValues(raw: BudgetGrantPayload): BudgetGrantValues {
  if (
    typeof raw.grantedBytes !== "number" ||
    !Number.isSafeInteger(raw.grantedBytes) ||
    raw.grantedBytes < 0 ||
    typeof raw.effectiveCap !== "number" ||
    !Number.isSafeInteger(raw.effectiveCap) ||
    raw.effectiveCap <= 0 ||
    typeof raw.availableBytes !== "number" ||
    !Number.isSafeInteger(raw.availableBytes) ||
    raw.availableBytes < 0
  ) {
    throw new Error("Invalid budget reply payload");
  }
  return {
    grantedBytes: raw.grantedBytes,
    effectiveCap: raw.effectiveCap,
    availableBytes: raw.availableBytes,
  };
}

interface PendingBudgetEntry {
  readonly rpcId: number;
  resolve(values: BudgetGrantValues): void;
  reject(err: Error): void;
}

export interface WorkerBudgetClient {
  acquire(
    rpcId: number,
    bytes: number,
    maxPoolBytes: number,
    signal: AbortSignal,
  ): Promise<WorkerBudgetLease>;
  handleReply(msg: BudgetReplyMessage): void;
  handleExpandReply(msg: BudgetExpandReplyMessage): void;
  cancelRpc(rpcId: number, reason: Error): void;
}

export function createWorkerBudgetClient(
  postMessage: (message: Record<string, unknown>) => void,
  isCancelled: (rpcId: number) => boolean,
  abortedError: () => DocumentError,
): WorkerBudgetClient {
  const pendingBudgets = new Map<number, PendingBudgetEntry>();
  const pendingExpands = new Map<number, PendingBudgetEntry>();
  let nextBudgetId = 1;
  let nextExpandId = 1;

  const expandLease = (
    rpcId: number,
    budgetId: number,
    deltaBytes: number,
    maxPoolBytes: number,
    signal: AbortSignal,
  ): Promise<BudgetGrantValues> => {
    if (signal.aborted || isCancelled(rpcId)) {
      return Promise.reject(abortedError());
    }
    const expandId = nextExpandId++;
    return new Promise<BudgetGrantValues>((resolve, reject) => {
      pendingExpands.set(expandId, { rpcId, resolve, reject });
      try {
        postMessage({
          kind: "budgetExpand",
          rpcId,
          expandId,
          budgetId,
          deltaBytes,
          maxPoolBytes,
        });
      } catch (error) {
        pendingExpands.delete(expandId);
        reject(error instanceof Error ? error : new Error(String(error)));
      }
    });
  };

  const settle = (
    map: Map<number, PendingBudgetEntry>,
    id: number,
    msg: BudgetGrantPayload,
  ): void => {
    const pending = map.get(id);
    if (!pending) return;
    map.delete(id);
    if (msg.error) {
      pending.reject(reviveErrorPayload(msg.error));
      return;
    }
    try {
      pending.resolve(parseGrantValues(msg));
    } catch (error) {
      pending.reject(error instanceof Error ? error : new Error(String(error)));
    }
  };

  return {
    acquire(rpcId, bytes, maxPoolBytes, signal): Promise<WorkerBudgetLease> {
      if (signal.aborted || isCancelled(rpcId)) {
        return Promise.reject(abortedError());
      }
      const budgetId = nextBudgetId++;
      return new Promise<WorkerBudgetLease>((resolve, reject) => {
        pendingBudgets.set(budgetId, {
          rpcId,
          resolve: (initial) => {
            let currentBytes = initial.grantedBytes;
            let effectiveCap = initial.effectiveCap;
            let availableBytes = initial.availableBytes;
            let released = false;
            resolve({
              get bytes(): number {
                return currentBytes;
              },
              get effectiveCap(): number {
                return effectiveCap;
              },
              get availableBytes(): number {
                return availableBytes;
              },
              async expandTo(targetBytes: number): Promise<void> {
                if (released) {
                  throw new DocumentError(
                    "closed-session",
                    "Budget lease has already been released",
                    "",
                    -1,
                    "draw",
                  );
                }
                if (!Number.isSafeInteger(targetBytes) || targetBytes < 0) {
                  throw new DocumentError(
                    "invalid-budget",
                    `Target working set bytes must be a non-negative safe integer (got ${targetBytes})`,
                    "",
                    -1,
                    "draw",
                  );
                }
                if (targetBytes <= currentBytes) return;
                if (targetBytes > effectiveCap) {
                  throw new DocumentError(
                    "limit-exceeded",
                    `Expanded working set (${targetBytes}) exceeds poolMaxWorkingSetBytes ${effectiveCap}`,
                    "",
                    -1,
                    "draw",
                  );
                }
                const updated = await expandLease(
                  rpcId,
                  budgetId,
                  targetBytes - currentBytes,
                  maxPoolBytes,
                  signal,
                );
                currentBytes = updated.grantedBytes;
                effectiveCap = updated.effectiveCap;
                availableBytes = updated.availableBytes;
              },
              release(): void {
                if (released) return;
                released = true;
                try {
                  postMessage({ kind: "budgetRelease", budgetId });
                } catch {
                  // Parent port closed; parent failSlot releases all leases.
                }
              },
            });
          },
          reject,
        });
        try {
          postMessage({
            kind: "budgetAcquire",
            rpcId,
            budgetId,
            bytes,
            maxPoolBytes,
          });
        } catch (error) {
          pendingBudgets.delete(budgetId);
          reject(error instanceof Error ? error : new Error(String(error)));
        }
      });
    },
    handleReply(msg): void {
      settle(pendingBudgets, msg.budgetId, msg);
    },
    handleExpandReply(msg): void {
      settle(pendingExpands, msg.expandId, msg);
    },
    cancelRpc(rpcId, reason): void {
      for (const [id, pending] of pendingBudgets) {
        if (pending.rpcId === rpcId) {
          pendingBudgets.delete(id);
          pending.reject(reason);
        }
      }
      for (const [id, pending] of pendingExpands) {
        if (pending.rpcId === rpcId) {
          pendingExpands.delete(id);
          pending.reject(reason);
        }
      }
    },
  };
}

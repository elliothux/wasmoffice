import {
  createXlsxUdfHost,
  type UdfBudgets,
  type UdfDriveOptions,
  type UdfDriveResult,
  type UdfPlugin,
  type UdfReplayInput,
  type XlsxUdfHost,
  type XlsxUdfRecalculateRequest,
  type XlsxUdfReplaceRequest,
  type XlsxUdfWireCommand,
} from "@wasmoffice/xlsx/udf-host";
import type { NodeCallOptions } from "./io.js";
import type { NodeSessionHandle } from "./pool.js";

export interface NodeUdfExecutor {
  readonly revision: number;
  executeRaw<T>(command: unknown, options?: NodeCallOptions): Promise<T>;
  setRevision?(revision: number): void;
}

export interface NodeXlsxUdfHostOptions {
  readonly budgets?: Partial<UdfBudgets> | undefined;
  readonly allowPersistentCache?: boolean | undefined;
  readonly modelConfigHash?: string | undefined;
  readonly permissionScope?: string | undefined;
  readonly plugins?: readonly UdfPlugin[] | undefined;
  readonly isReplaying?: (() => boolean) | undefined;
}

export interface NodeXlsxUdfResult<
  TQuery = unknown,
> extends UdfDriveResult<TQuery> {
  readonly revision: number;
}

function readRevision(query: unknown, fallback: number): number {
  if (
    query !== null &&
    typeof query === "object" &&
    "revision" in query &&
    typeof query.revision === "number"
  ) {
    return query.revision;
  }
  return fallback;
}

/** Creates an XLSX UDF host over a Node session executor or transaction context. */
export function createNodeXlsxUdfHost(
  executor: NodeUdfExecutor,
  options?: NodeXlsxUdfHostOptions,
): XlsxUdfHost {
  return createXlsxUdfHost({
    executeRaw: (command: XlsxUdfWireCommand) => executor.executeRaw(command),
    budgets: options?.budgets,
    allowPersistentCache: options?.allowPersistentCache,
    modelConfigHash: options?.modelConfigHash,
    permissionScope: options?.permissionScope,
    isReplaying: options?.isReplaying,
    onQuery: (query) => {
      const next = readRevision(query, executor.revision);
      executor.setRevision?.(next);
    },
  });
}

/** Runs `recalculateXlsx` through the UDF suspend/resume loop on a Node session executor. */
export async function recalculateNodeXlsxWithUdf<TQuery = unknown>(
  executor: NodeUdfExecutor,
  request?: Omit<XlsxUdfRecalculateRequest, "revision"> & {
    readonly revision?: number | undefined;
  },
  options?: NodeXlsxUdfHostOptions & UdfDriveOptions,
): Promise<NodeXlsxUdfResult<TQuery>> {
  const host = createNodeXlsxUdfHost(executor, options);
  try {
    if (options?.plugins) {
      for (const plugin of options.plugins) {
        await host.registerPlugin(
          plugin,
          request?.revision ?? executor.revision,
        );
      }
    }
    const result = await host.recalculate<TQuery>(
      {
        revision: request?.revision ?? executor.revision,
        ...(request?.date !== undefined ? { date: request.date } : {}),
        ...(request?.replayUdfInputs !== undefined
          ? { replayUdfInputs: request.replayUdfInputs }
          : {}),
      },
      {
        ...(options?.signal !== undefined ? { signal: options.signal } : {}),
        ...(options?.replay !== undefined ? { replay: options.replay } : {}),
        ...(options?.maxRounds !== undefined
          ? { maxRounds: options.maxRounds }
          : {}),
      },
    );
    const revision = readRevision(result.query, executor.revision);
    executor.setRevision?.(revision);
    return { ...result, revision };
  } finally {
    host.dispose();
  }
}

/** Runs `replaceXlsx` through the UDF suspend/resume loop on a Node session executor. */
export async function replaceNodeXlsxWithUdf<TQuery = unknown>(
  executor: NodeUdfExecutor,
  request: Omit<XlsxUdfReplaceRequest, "revision"> & {
    readonly revision?: number | undefined;
  },
  options?: NodeXlsxUdfHostOptions & UdfDriveOptions,
): Promise<NodeXlsxUdfResult<TQuery>> {
  const host = createNodeXlsxUdfHost(executor, options);
  try {
    if (options?.plugins) {
      for (const plugin of options.plugins) {
        await host.registerPlugin(
          plugin,
          request.revision ?? executor.revision,
        );
      }
    }
    const result = await host.replace<TQuery>(
      {
        ...request,
        revision: request.revision ?? executor.revision,
      },
      {
        ...(options?.signal !== undefined ? { signal: options.signal } : {}),
        ...(options?.replay !== undefined ? { replay: options.replay } : {}),
        ...(options?.maxRounds !== undefined
          ? { maxRounds: options.maxRounds }
          : {}),
      },
    );
    const revision = readRevision(result.query, executor.revision);
    executor.setRevision?.(revision);
    return { ...result, revision };
  } finally {
    host.dispose();
  }
}

/** Runs an exclusive UDF-enabled calculation callback directly against a `NodeSessionHandle`. */
export function runNodeHandleWithUdf<T>(
  handle: NodeSessionHandle,
  fn: (host: XlsxUdfHost, revision: number) => Promise<T>,
  options?: NodeXlsxUdfHostOptions & NodeCallOptions,
): Promise<T> {
  return handle.runExclusive(async (tx) => {
    const host = createNodeXlsxUdfHost(
      {
        get revision() {
          return tx.revision;
        },
        executeRaw: (command, callOptions) =>
          tx.executeRaw(command, callOptions ?? options),
        setRevision: (rev) => tx.setRevision(rev),
      },
      options,
    );
    try {
      if (options?.plugins) {
        for (const plugin of options.plugins) {
          await host.registerPlugin(plugin, tx.revision);
        }
      }
      return await fn(host, tx.revision);
    } finally {
      host.dispose();
    }
  }, options);
}

export type { UdfDriveOptions, UdfDriveResult, UdfPlugin, UdfReplayInput };

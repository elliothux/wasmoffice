import {
  UdfRuntime,
  type UdfCachePolicyUpdate,
  type UdfCacheState,
  type UdfCallResult,
  type UdfDriveOptions,
  type UdfDriveResult,
  type UdfFunctionSpec,
  type UdfPlugin,
  type UdfReplayInput,
  type UdfRuntimeSnapshot,
  type UdfSessionTransport,
  type UdfBudgets,
} from "@wasmoffice/web-core/udf-runtime";
export type {
  UdfBudgets,
  UdfDriveOptions,
  UdfDriveResult,
  UdfPlugin,
  UdfReplayInput,
};
import type {
  ProtocolCancelXlsxUdfCalculationRequest,
  ProtocolListXlsxFunctionsRequest,
  ProtocolRecalculateXlsxRequest,
  ProtocolRegisterXlsxFunctionsRequest,
  ProtocolReplaceXlsxRequest,
  ProtocolResumeXlsxUdfCalculationRequest,
  ProtocolSetXlsxUdfCachePolicyRequest,
  ProtocolUnregisterXlsxFunctionsRequest,
} from "../core/protocol.generated.js";

export type XlsxUdfWireCommand =
  | ({
      readonly operation: "registerXlsxFunctions";
    } & ProtocolRegisterXlsxFunctionsRequest)
  | ({
      readonly operation: "unregisterXlsxFunctions";
    } & ProtocolUnregisterXlsxFunctionsRequest)
  | ({
      readonly operation: "listXlsxFunctions";
    } & ProtocolListXlsxFunctionsRequest)
  | ({
      readonly operation: "setXlsxUdfCachePolicy";
    } & ProtocolSetXlsxUdfCachePolicyRequest)
  | ({
      readonly operation: "resumeXlsxUdfCalculation";
    } & ProtocolResumeXlsxUdfCalculationRequest)
  | ({
      readonly operation: "cancelXlsxUdfCalculation";
    } & ProtocolCancelXlsxUdfCalculationRequest)
  | ({ readonly operation: "recalculateXlsx" } & ProtocolRecalculateXlsxRequest)
  | ({ readonly operation: "replaceXlsx" } & ProtocolReplaceXlsxRequest);

export type XlsxUdfRawExecutor = (
  command: XlsxUdfWireCommand,
) => Promise<unknown>;

export interface XlsxUdfHostOptions {
  readonly executeRaw: XlsxUdfRawExecutor;
  readonly budgets?: Partial<UdfBudgets> | undefined;
  readonly allowPersistentCache?: boolean | undefined;
  readonly modelConfigHash?: string | undefined;
  readonly permissionScope?: string | undefined;
  readonly isReplaying?: (() => boolean) | undefined;
  readonly onQuery?: ((query: unknown) => void) | undefined;
}

export interface XlsxUdfRecalculateRequest {
  readonly revision: number;
  readonly date?: string | undefined;
  readonly replayUdfInputs?: readonly UdfReplayInput[] | undefined;
}

export interface XlsxUdfReplaceRequest {
  readonly revision: number;
  readonly sheet: string;
  readonly range: string;
  readonly values: readonly (readonly string[])[];
  readonly literal: boolean;
  readonly acceptWarnings: boolean;
  readonly date?: string | undefined;
  readonly replayUdfInputs?: readonly UdfReplayInput[] | undefined;
}

export interface XlsxUdfHost {
  readonly runtime: UdfRuntime;
  readonly recordedInputs: readonly UdfReplayInput[];
  registerPlugin(
    plugin: UdfPlugin,
    revision?: number,
  ): Promise<() => Promise<void>>;
  unregisterNamespace(
    namespace: string,
    pluginId?: string,
    revision?: number,
  ): Promise<boolean>;
  listFunctions(request?: {
    readonly namespace?: string | undefined;
    readonly revision?: number | undefined;
  }): Promise<unknown>;
  setCachePolicy(policy: UdfCachePolicyUpdate): Promise<unknown>;
  recalculate<TQuery = unknown>(
    request: XlsxUdfRecalculateRequest,
    options?: UdfDriveOptions,
  ): Promise<UdfDriveResult<TQuery>>;
  replace<TQuery = unknown>(
    request: XlsxUdfReplaceRequest,
    options?: UdfDriveOptions,
  ): Promise<UdfDriveResult<TQuery>>;
  cancel(reason?: string): Promise<void>;
  onFileSwitch(): Promise<void>;
  onEdit(): Promise<void>;
  onUndo(): Promise<void>;
  setCacheState(state: UdfCacheState): void;
  getSnapshot(): UdfRuntimeSnapshot;
  subscribe(listener: () => void): () => void;
  dispose(): void;
}

function toWireCallResults(
  results: readonly UdfCallResult[],
): ProtocolResumeXlsxUdfCalculationRequest["results"] {
  return results.map((entry) => ({
    callId: entry.callId,
    result:
      entry.result.kind === "scalar"
        ? { kind: "scalar", value: entry.result.value }
        : { kind: "matrix", rows: entry.result.rows },
  }));
}

function toWireReplayInputs(
  inputs: readonly UdfReplayInput[] | undefined,
): ProtocolRecalculateXlsxRequest["replayUdfInputs"] {
  if (!inputs) return undefined;
  return inputs.map((entry) => ({
    ...(entry.callId !== undefined ? { callId: entry.callId } : {}),
    ...(entry.cacheKey !== undefined ? { cacheKey: entry.cacheKey } : {}),
    result:
      entry.result.kind === "scalar"
        ? { kind: "scalar", value: entry.result.value }
        : { kind: "matrix", rows: entry.result.rows },
  }));
}

function toWireFunctionSpecs(
  functions: readonly UdfFunctionSpec[],
): ProtocolRegisterXlsxFunctionsRequest["functions"] {
  return functions.map((spec) => ({
    format: spec.format ?? "xlsx",
    namespace: spec.namespace,
    name: spec.name,
    version: spec.version,
    minArgs: spec.minArgs,
    maxArgs: spec.maxArgs,
    ...(spec.variadic !== undefined ? { variadic: spec.variadic } : {}),
    ...(spec.acceptRanges !== undefined
      ? { acceptRanges: spec.acceptRanges }
      : {}),
    returnKind: spec.returnKind,
    ...(spec.volatile !== undefined ? { volatile: spec.volatile } : {}),
    ...(spec.allowPersistentCache !== undefined
      ? { allowPersistentCache: spec.allowPersistentCache }
      : {}),
    hasImplementation: spec.hasImplementation ?? true,
    ...(spec.description !== undefined
      ? { description: spec.description }
      : {}),
    ...(spec.params !== undefined ? { params: spec.params } : {}),
  }));
}

/** Adapts an XLSX raw command executor to `UdfSessionTransport` using generated protocol commands. */
export function createXlsxUdfTransport(
  executeRaw: XlsxUdfRawExecutor,
): UdfSessionTransport {
  return {
    registerFunctions(functions, revision) {
      return executeRaw({
        operation: "registerXlsxFunctions",
        functions: toWireFunctionSpecs(functions),
        ...(revision !== undefined ? { revision } : {}),
      });
    },
    unregisterFunctions(request) {
      return executeRaw({
        operation: "unregisterXlsxFunctions",
        ...(request.namespace !== undefined
          ? { namespace: request.namespace }
          : {}),
        ...(request.names !== undefined ? { names: request.names } : {}),
        ...(request.all !== undefined ? { all: request.all } : {}),
        ...(request.revision !== undefined
          ? { revision: request.revision }
          : {}),
      });
    },
    listFunctions(request) {
      return executeRaw({
        operation: "listXlsxFunctions",
        ...(request?.namespace !== undefined
          ? { namespace: request.namespace }
          : {}),
        ...(request?.revision !== undefined
          ? { revision: request.revision }
          : {}),
      });
    },
    setCachePolicy(policy) {
      return executeRaw({
        operation: "setXlsxUdfCachePolicy",
        ...(policy.revision !== undefined ? { revision: policy.revision } : {}),
        ...(policy.allowPersistentCache !== undefined
          ? { allowPersistentCache: policy.allowPersistentCache }
          : {}),
        ...(policy.modelConfigHash !== undefined
          ? { modelConfigHash: policy.modelConfigHash }
          : {}),
        ...(policy.permissionScope !== undefined
          ? { permissionScope: policy.permissionScope }
          : {}),
        ...(policy.budgets !== undefined ? { budgets: policy.budgets } : {}),
      });
    },
    resumeCalculation(request) {
      const replayWire = toWireReplayInputs(request.replayUdfInputs);
      return executeRaw({
        operation: "resumeXlsxUdfCalculation",
        revision: request.revision,
        generation: request.generation,
        sessionId: request.sessionId,
        results: toWireCallResults(request.results),
        ...(replayWire !== undefined ? { replayUdfInputs: replayWire } : {}),
      });
    },
    cancelCalculation(request) {
      return executeRaw({
        operation: "cancelXlsxUdfCalculation",
        revision: request.revision,
        generation: request.generation,
        sessionId: request.sessionId,
      });
    },
  };
}

/** Creates an XLSX UDF host that drives suspend/resume loops and enforces deterministic replay. */
export function createXlsxUdfHost(options: XlsxUdfHostOptions): XlsxUdfHost {
  const transport = createXlsxUdfTransport(options.executeRaw);
  const runtime = new UdfRuntime({
    transport,
    budgets: options.budgets,
    allowPersistentCache: options.allowPersistentCache,
    modelConfigHash: options.modelConfigHash,
    permissionScope: options.permissionScope,
    isReplaying: options.isReplaying,
  });

  async function runAndDrive<TQuery>(
    command: XlsxUdfWireCommand,
    hasReplayInputs: boolean,
    driveOptions?: UdfDriveOptions,
  ): Promise<UdfDriveResult<TQuery>> {
    const initial = await options.executeRaw(command);
    const replay =
      hasReplayInputs ||
      driveOptions?.replay === true ||
      options.isReplaying?.() === true;
    const outcome = await runtime.drive<TQuery>(initial, {
      ...driveOptions,
      ...(replay ? { replay: true } : {}),
    });
    options.onQuery?.(outcome.query);
    return outcome;
  }

  return {
    runtime,
    get recordedInputs() {
      return runtime.recordedInputs;
    },
    registerPlugin(plugin, revision) {
      return runtime.registerPlugin(plugin, revision);
    },
    unregisterNamespace(namespace, pluginId, revision) {
      return runtime.unregisterNamespace(namespace, pluginId, revision);
    },
    listFunctions(request) {
      return transport.listFunctions(request);
    },
    setCachePolicy(policy) {
      return runtime.setCachePolicy(policy);
    },
    recalculate<TQuery = unknown>(
      request: XlsxUdfRecalculateRequest,
      driveOptions?: UdfDriveOptions,
    ): Promise<UdfDriveResult<TQuery>> {
      const replayWire = toWireReplayInputs(request.replayUdfInputs);
      return runAndDrive<TQuery>(
        {
          operation: "recalculateXlsx",
          revision: request.revision,
          ...(request.date !== undefined ? { date: request.date } : {}),
          ...(replayWire !== undefined ? { replayUdfInputs: replayWire } : {}),
        },
        replayWire !== undefined && replayWire.length > 0,
        driveOptions,
      );
    },
    replace<TQuery = unknown>(
      request: XlsxUdfReplaceRequest,
      driveOptions?: UdfDriveOptions,
    ): Promise<UdfDriveResult<TQuery>> {
      const replayWire = toWireReplayInputs(request.replayUdfInputs);
      return runAndDrive<TQuery>(
        {
          operation: "replaceXlsx",
          revision: request.revision,
          sheet: request.sheet,
          range: request.range,
          values: request.values,
          literal: request.literal,
          acceptWarnings: request.acceptWarnings,
          ...(request.date !== undefined ? { date: request.date } : {}),
          ...(replayWire !== undefined ? { replayUdfInputs: replayWire } : {}),
        },
        replayWire !== undefined && replayWire.length > 0,
        driveOptions,
      );
    },
    cancel(reason) {
      return runtime.cancel(reason);
    },
    onFileSwitch() {
      return runtime.onFileSwitch();
    },
    onEdit() {
      return runtime.onEdit();
    },
    onUndo() {
      return runtime.onUndo();
    },
    setCacheState(state) {
      runtime.setCacheState(state);
    },
    getSnapshot() {
      return runtime.getSnapshot();
    },
    subscribe(listener) {
      return runtime.subscribe(listener);
    },
    dispose() {
      runtime.dispose();
    },
  };
}

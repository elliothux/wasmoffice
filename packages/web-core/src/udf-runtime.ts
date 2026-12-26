import {
  UDF_LIMITS,
  type UdfCacheState,
  type UdfResult,
  type UdfBudgets,
  type UdfFunctionSpec,
  type UdfPendingCall,
  type UdfCallResult,
  type UdfReplayInput,
  type UdfCalculationSuspend,
  type UdfEvaluationContext,
  type UdfHandler,
  type UdfPlugin,
  type UdfCachePolicyUpdate,
  type UdfSessionTransport,
  type UdfRuntimeOptions,
  type UdfDriveOptions,
  type UdfDriveResult,
  type UdfRuntimeSnapshot,
  qualifiedUdfKey,
  estimateUdfResultBytes,
  validateUdfResult,
  validateUdfFunctionSpec,
  isUdfSuspendedResponse,
  unwrapUdfQuery,
  parseUdfSuspension,
  udfError,
  isValidDottedIdentifier,
  hasControlChar,
  resolveBudgets,
} from "./udf-validate.js";
export {
  UDF_LIMITS,
  UDF_ERROR_CODES,
  type UdfErrorCode,
  type UdfReturnKind,
  type UdfCacheState,
  type UdfRuntimeStatus,
  type UdfCellValue,
  type UdfArg,
  type UdfResult,
  type UdfBudgets,
  type UdfParamSpec,
  type UdfFunctionSpec,
  type UdfPendingCall,
  type UdfCallResult,
  type UdfReplayInput,
  type UdfCalculationSuspend,
  type UdfEvaluationContext,
  type UdfHandler,
  type UdfPlugin,
  type UdfCachePolicyUpdate,
  type UdfSessionTransport,
  type UdfRuntimeOptions,
  type UdfDriveOptions,
  type UdfDriveResult,
  type UdfRuntimeSnapshot,
  defaultUdfBudgets,
  udfBlank,
  udfText,
  udfBoolean,
  udfErrorValue,
  udfScalar,
  udfMatrix,
  udfNumber,
  qualifiedUdfKey,
  estimateUdfValueBytes,
  estimateUdfResultBytes,
  validateUdfCellValue,
  validateUdfResult,
  validateUdfFunctionSpec,
  validateReplayUdfInputs,
  isUdfSuspendedResponse,
  isUdfOkResponse,
  unwrapUdfQuery,
  parseUdfSuspension,
} from "./udf-validate.js";

const createAbortError = (message = "UDF calculation cancelled"): Error =>
  new DOMException(message, "AbortError");
const isAbortError = (error: unknown): boolean =>
  error instanceof Error && error.name === "AbortError";

interface ActiveRun {
  readonly token: number;
  readonly controller: AbortController;
  readonly sessionId: string;
  readonly revision: number;
  readonly generation: number;
  completed: boolean;
  cancelSent: boolean;
}

/** Coordinates suspend/resume rounds, cancellation, stale-run guards, and replay snapshots for XLSX UDFs. */
export class UdfRuntime {
  private readonly transport: UdfSessionTransport;
  private readonly isReplayingFn: (() => boolean) | undefined;
  private readonly handlers = new Map<
    string,
    { readonly pluginId: string; readonly handler: UdfHandler }
  >();
  private readonly namespaceOwners = new Map<string, string>();
  private readonly pluginNamespaces = new Map<string, string>();
  private readonly listeners = new Set<() => void>();
  private budgets: UdfBudgets;
  private allowPersistentCache: boolean;
  private modelConfigHash: string;
  private permissionScope: string;
  private runToken = 0;
  private activeRun: ActiveRun | undefined;
  private lastRecordedInputs: readonly UdfReplayInput[] = [];
  private snapshotState: UdfRuntimeSnapshot;

  constructor(options: UdfRuntimeOptions) {
    this.transport = options.transport;
    this.isReplayingFn = options.isReplaying;
    this.budgets = resolveBudgets(options.budgets);
    this.allowPersistentCache = options.allowPersistentCache ?? false;
    this.modelConfigHash = options.modelConfigHash ?? "";
    this.permissionScope = options.permissionScope ?? "";
    this.snapshotState = {
      status: "idle",
      sessionId: null,
      revision: null,
      generation: null,
      currentRound: 0,
      pendingCallCount: 0,
      completedRounds: 0,
      evaluatedCallCount: 0,
      cacheState: "uncalculated",
      allowPersistentCache: this.allowPersistentCache,
      modelConfigHash: this.modelConfigHash,
      permissionScope: this.permissionScope,
      lastError: null,
    };
  }

  get recordedInputs(): readonly UdfReplayInput[] {
    return this.lastRecordedInputs;
  }
  getSnapshot(): UdfRuntimeSnapshot {
    return this.snapshotState;
  }
  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }
  setCacheState(cacheState: UdfCacheState): void {
    if (this.snapshotState.cacheState !== cacheState)
      this.updateSnapshot({ cacheState });
  }
  listRegisteredSpecs(): readonly UdfFunctionSpec[] {
    return Array.from(this.handlers.values(), (entry) => entry.handler.spec);
  }

  async registerPlugin(
    plugin: UdfPlugin,
    revision?: number,
  ): Promise<() => Promise<void>> {
    if (!plugin.id.length || !isValidDottedIdentifier(plugin.namespace)) {
      throw udfError("invalid-operation", "Invalid UDF plugin id or namespace");
    }
    const nsUpper = plugin.namespace.toUpperCase();
    const owner = this.namespaceOwners.get(nsUpper);
    if (owner !== undefined) {
      throw udfError(
        "invalid-operation",
        owner === plugin.id
          ? `UDF plugin ${plugin.id} already registered namespace ${plugin.namespace}`
          : `UDF namespace ${plugin.namespace} is already owned by ${owner}`,
      );
    }
    const existingPluginNs = this.pluginNamespaces.get(plugin.id);
    if (existingPluginNs !== undefined && existingPluginNs !== nsUpper) {
      throw udfError(
        "invalid-operation",
        `UDF plugin ${plugin.id} cannot claim multiple namespaces`,
      );
    }
    const nextSpecs: UdfFunctionSpec[] = [];
    const seenKeys = new Set<string>();
    for (const handler of plugin.functions) {
      if (!handler.evaluate && !handler.evaluateBatch) {
        throw udfError(
          "invalid-operation",
          `UDF ${handler.spec.namespace}.${handler.spec.name} requires evaluate or evaluateBatch`,
        );
      }
      if (handler.spec.namespace.toUpperCase() !== nsUpper) {
        throw udfError(
          "invalid-operation",
          `UDF ${handler.spec.namespace}.${handler.spec.name} does not match plugin namespace ${plugin.namespace}`,
        );
      }
      const spec: UdfFunctionSpec = {
        ...handler.spec,
        format: "xlsx",
        hasImplementation: true,
        allowPersistentCache:
          plugin.allowPersistentCache === false
            ? false
            : handler.spec.allowPersistentCache,
      };
      validateUdfFunctionSpec(spec);
      const key = qualifiedUdfKey(spec.namespace, spec.name);
      if (seenKeys.has(key) || this.handlers.has(key)) {
        throw udfError(
          "invalid-operation",
          `Duplicate UDF registration for ${spec.namespace}.${spec.name}`,
        );
      }
      seenKeys.add(key);
      nextSpecs.push(spec);
    }
    if (this.handlers.size + nextSpecs.length > this.budgets.maxFunctions) {
      throw udfError(
        "limit-exceeded",
        "UDF registrations exceed maxFunctions budget",
      );
    }
    await this.transport.registerFunctions(nextSpecs, revision);
    this.namespaceOwners.set(nsUpper, plugin.id);
    this.pluginNamespaces.set(plugin.id, nsUpper);
    for (let i = 0; i < plugin.functions.length; i++) {
      const handler = plugin.functions[i]!;
      const spec = nextSpecs[i]!;
      this.handlers.set(qualifiedUdfKey(spec.namespace, spec.name), {
        pluginId: plugin.id,
        handler: { ...handler, spec },
      });
    }
    let removed = false;
    return async () => {
      if (removed) return;
      removed = true;
      await this.unregisterNamespace(plugin.namespace, plugin.id);
    };
  }

  async unregisterNamespace(
    namespace: string,
    pluginId?: string,
    revision?: number,
  ): Promise<boolean> {
    const nsUpper = namespace.toUpperCase();
    const owner = this.namespaceOwners.get(nsUpper);
    if (owner === undefined) return false;
    if (pluginId !== undefined && owner !== pluginId) {
      throw udfError(
        "invalid-operation",
        `Cannot unregister UDF namespace ${namespace} owned by ${owner}`,
      );
    }
    await this.cancel("unregister");
    await this.transport.unregisterFunctions({
      namespace,
      ...(revision !== undefined ? { revision } : {}),
    });
    for (const [key, entry] of this.handlers.entries()) {
      if (entry.pluginId === owner) this.handlers.delete(key);
    }
    this.namespaceOwners.delete(nsUpper);
    this.pluginNamespaces.delete(owner);
    return true;
  }

  async setCachePolicy(policy: UdfCachePolicyUpdate): Promise<unknown> {
    const nextBudgets = policy.budgets
      ? resolveBudgets({ ...this.budgets, ...policy.budgets })
      : this.budgets;
    if (
      policy.modelConfigHash !== undefined &&
      (policy.modelConfigHash.length > UDF_LIMITS.maxScopeUnits ||
        hasControlChar(policy.modelConfigHash))
    ) {
      throw udfError("limit-exceeded", "Invalid UDF modelConfigHash");
    }
    if (
      policy.permissionScope !== undefined &&
      (policy.permissionScope.length > UDF_LIMITS.maxScopeUnits ||
        hasControlChar(policy.permissionScope))
    ) {
      throw udfError("limit-exceeded", "Invalid UDF permissionScope");
    }
    const result = await this.transport.setCachePolicy({
      ...policy,
      ...(policy.budgets ? { budgets: nextBudgets } : {}),
    });
    this.budgets = nextBudgets;
    if (policy.allowPersistentCache !== undefined)
      this.allowPersistentCache = policy.allowPersistentCache;
    if (policy.modelConfigHash !== undefined)
      this.modelConfigHash = policy.modelConfigHash;
    if (policy.permissionScope !== undefined)
      this.permissionScope = policy.permissionScope;
    this.updateSnapshot({
      allowPersistentCache: this.allowPersistentCache,
      modelConfigHash: this.modelConfigHash,
      permissionScope: this.permissionScope,
    });
    return result;
  }

  async cancel(reason = "cancelled"): Promise<void> {
    const active = this.activeRun;
    if (!active) return;
    this.activeRun = undefined;
    this.runToken++;
    if (!active.controller.signal.aborted)
      active.controller.abort(createAbortError(reason));
    this.updateSnapshot({
      status: "cancelled",
      pendingCallCount: 0,
      lastError: null,
    });
    if (!active.completed && !active.cancelSent) {
      active.cancelSent = true;
      await this.sendCancelBestEffort(
        active.revision,
        active.generation,
        active.sessionId,
      );
    }
  }

  onFileSwitch(): Promise<void> {
    this.lastRecordedInputs = [];
    this.updateSnapshot({
      sessionId: null,
      revision: null,
      generation: null,
      currentRound: 0,
      pendingCallCount: 0,
      completedRounds: 0,
      evaluatedCallCount: 0,
      cacheState: "uncalculated",
      lastError: null,
    });
    return this.cancel("file-switch");
  }
  onEdit(): Promise<void> {
    this.updateSnapshot({ cacheState: "stale-cache" });
    return this.cancel("edit");
  }
  onUndo(): Promise<void> {
    this.updateSnapshot({ cacheState: "stale-cache" });
    return this.cancel("undo");
  }
  dispose(): void {
    void this.cancel("close");
    this.listeners.clear();
  }

  async drive<TQuery = unknown>(
    initialResponse: unknown,
    options?: UdfDriveOptions,
  ): Promise<UdfDriveResult<TQuery>> {
    if (!isUdfSuspendedResponse(initialResponse)) {
      this.lastRecordedInputs = [];
      this.updateSnapshot({
        status: "idle",
        currentRound: 0,
        pendingCallCount: 0,
        lastError: null,
      });
      return {
        query: unwrapUdfQuery<TQuery>(initialResponse),
        replayUdfInputs: [],
        rounds: 0,
        evaluatedCalls: 0,
      };
    }
    const first = parseUdfSuspension(initialResponse, this.budgets);
    if (options?.replay === true || this.isReplayingFn?.() === true) {
      await this.sendCancelBestEffort(
        first.revision,
        first.generation,
        first.sessionId,
      );
      const error = udfError(
        "invalid-operation",
        "External UDF evaluation is disabled during deterministic replay",
      );
      this.updateSnapshot({
        status: "error",
        pendingCallCount: 0,
        lastError: error.message,
      });
      throw error;
    }
    await this.cancel("superseded");
    const controller = new AbortController();
    const onExternalAbort = () => {
      if (!controller.signal.aborted)
        controller.abort(
          options?.signal?.reason ?? createAbortError("aborted"),
        );
    };
    if (options?.signal?.aborted) onExternalAbort();
    else
      options?.signal?.addEventListener("abort", onExternalAbort, {
        once: true,
      });

    const run: ActiveRun = {
      token: ++this.runToken,
      controller,
      sessionId: first.sessionId,
      revision: first.revision,
      generation: first.generation,
      completed: false,
      cancelSent: false,
    };
    this.activeRun = run;
    const maxRounds = Math.min(
      options?.maxRounds ?? UDF_LIMITS.maxRounds,
      UDF_LIMITS.maxRounds,
    );
    const recorded: UdfReplayInput[] = [];
    const seenRecorded = new Set<string>();
    let recordedBytes = 0;
    let current: unknown = initialResponse;
    let rounds = 0;
    let evaluatedCalls = 0;
    let sawVolatile = false;
    try {
      while (isUdfSuspendedResponse(current)) {
        const suspension =
          rounds === 0 ? first : parseUdfSuspension(current, this.budgets);
        this.assertActiveRun(run, suspension);
        if (suspension.round > maxRounds) {
          throw udfError(
            "limit-exceeded",
            "UDF calculation exceeded maximum topological rounds",
          );
        }
        this.updateSnapshot({
          status: "evaluating",
          sessionId: suspension.sessionId,
          revision: suspension.revision,
          generation: suspension.generation,
          currentRound: suspension.round,
          pendingCallCount: suspension.calls.length,
          completedRounds: rounds,
          evaluatedCallCount: evaluatedCalls,
          cacheState: "uncalculated",
          lastError: null,
        });
        const orderedResults = await this.evaluateRound(suspension, {
          sessionId: suspension.sessionId,
          revision: suspension.revision,
          generation: suspension.generation,
          round: suspension.round,
          signal: controller.signal,
        });
        this.assertActiveRun(run, suspension);
        const callById = new Map<string, UdfPendingCall>();
        for (const call of suspension.calls) {
          callById.set(call.callId, call);
          if (call.volatile) sawVolatile = true;
        }
        for (const entry of orderedResults) {
          const call = callById.get(entry.callId)!;
          if (seenRecorded.has(call.callId)) continue;
          recordedBytes += estimateUdfResultBytes(entry.result);
          if (
            recorded.length >= UDF_LIMITS.hardMaxReplayInputs ||
            recordedBytes > this.budgets.maxPendingBytes
          ) {
            throw udfError(
              "limit-exceeded",
              "Recorded UDF replay inputs exceed budget",
            );
          }
          seenRecorded.add(call.callId);
          recorded.push({
            callId: call.callId,
            cacheKey: call.cacheKey,
            result: entry.result,
          });
        }
        evaluatedCalls += orderedResults.length;
        rounds++;
        current = await this.transport.resumeCalculation({
          revision: suspension.revision,
          generation: suspension.generation,
          sessionId: suspension.sessionId,
          results: orderedResults,
        });
        if (run.token !== this.runToken || controller.signal.aborted)
          throw createAbortError();
      }
      run.completed = true;
      if (this.activeRun === run) this.activeRun = undefined;
      const frozenInputs = Object.freeze(recorded);
      this.lastRecordedInputs = frozenInputs;
      this.updateSnapshot({
        status: "idle",
        currentRound: 0,
        pendingCallCount: 0,
        completedRounds: rounds,
        evaluatedCallCount: evaluatedCalls,
        cacheState: sawVolatile ? "stale-cache" : "valid-cache",
        lastError: null,
      });
      return {
        query: unwrapUdfQuery<TQuery>(current),
        replayUdfInputs: frozenInputs,
        rounds,
        evaluatedCalls,
      };
    } catch (error) {
      if (!run.completed && !run.cancelSent) {
        run.cancelSent = true;
        await this.sendCancelBestEffort(
          run.revision,
          run.generation,
          run.sessionId,
        );
      }
      if (this.activeRun === run) this.activeRun = undefined;
      const aborted = controller.signal.aborted || isAbortError(error);
      this.updateSnapshot({
        status: aborted ? "cancelled" : "error",
        pendingCallCount: 0,
        lastError: aborted
          ? null
          : error instanceof Error
            ? error.message
            : String(error),
      });
      throw error;
    } finally {
      options?.signal?.removeEventListener("abort", onExternalAbort);
    }
  }

  private assertActiveRun(
    run: ActiveRun,
    suspension: UdfCalculationSuspend,
  ): void {
    if (run.token !== this.runToken || run.controller.signal.aborted)
      throw createAbortError();
    if (
      suspension.sessionId !== run.sessionId ||
      suspension.revision !== run.revision ||
      suspension.generation !== run.generation
    ) {
      throw udfError(
        "revision-conflict",
        "UDF calculation session, revision, or generation changed mid-round",
      );
    }
  }

  private async evaluateRound(
    suspension: UdfCalculationSuspend,
    ctx: UdfEvaluationContext,
  ): Promise<readonly UdfCallResult[]> {
    const groups = new Map<string, UdfPendingCall[]>();
    const expectedIds = new Set<string>();
    for (const call of suspension.calls) {
      const key = qualifiedUdfKey(call.namespace, call.name);
      const entry = this.handlers.get(key);
      if (!entry)
        throw udfError(
          "invalid-operation",
          `No UDF handler registered for ${call.namespace}.${call.name}`,
        );
      if (entry.handler.spec.version !== call.version) {
        throw udfError(
          "revision-conflict",
          `UDF version mismatch for ${call.namespace}.${call.name}: expected ${call.version}, got ${entry.handler.spec.version}`,
        );
      }
      expectedIds.add(call.callId);
      const list = groups.get(key);
      if (list) list.push(call);
      else groups.set(key, [call]);
    }
    const collected = new Map<string, UdfResult>();
    let totalBytes = 0;
    for (const [key, calls] of groups.entries()) {
      ctx.signal.throwIfAborted();
      const { handler } = this.handlers.get(key)!;
      const groupResults = handler.evaluateBatch
        ? await handler.evaluateBatch(calls, ctx)
        : handler.evaluate
          ? await Promise.all(
              calls.map(async (call) => ({
                callId: call.callId,
                result: await handler.evaluate!(call, ctx),
              })),
            )
          : (() => {
              throw udfError(
                "invalid-operation",
                `Missing evaluator for ${handler.spec.namespace}.${handler.spec.name}`,
              );
            })();
      ctx.signal.throwIfAborted();
      const groupExpected = new Set(calls.map((c) => c.callId));
      const groupSeen = new Set<string>();
      for (const item of groupResults) {
        if (!groupExpected.has(item.callId))
          throw udfError(
            "invalid-operation",
            `Unknown UDF callId returned by ${key}: ${item.callId}`,
          );
        if (groupSeen.has(item.callId) || collected.has(item.callId)) {
          throw udfError(
            "invalid-operation",
            `Duplicate UDF callId returned by ${key}: ${item.callId}`,
          );
        }
        const validated = validateUdfResult(
          item.result,
          this.budgets,
          handler.spec.returnKind,
        );
        totalBytes += validated.byteSize;
        if (totalBytes > this.budgets.maxPendingBytes) {
          throw udfError(
            "limit-exceeded",
            "UDF round results exceed maxPendingBytes budget",
          );
        }
        groupSeen.add(item.callId);
        collected.set(item.callId, validated.result);
      }
      for (const callId of groupExpected) {
        if (!groupSeen.has(callId))
          throw udfError(
            "invalid-operation",
            `Missing UDF result for callId: ${callId}`,
          );
      }
    }
    return Array.from(expectedIds)
      .sort()
      .map((callId) => ({ callId, result: collected.get(callId)! }));
  }

  private async sendCancelBestEffort(
    revision: number,
    generation: number,
    sessionId: string,
  ): Promise<void> {
    try {
      await this.transport.cancelCalculation({
        revision,
        generation,
        sessionId,
      });
    } catch {
      /* ignore stale cancel errors */
    }
  }

  private updateSnapshot(patch: Partial<UdfRuntimeSnapshot>): void {
    this.snapshotState = { ...this.snapshotState, ...patch };
    for (const listener of this.listeners) listener();
  }
}

import {
  udfBlank,
  udfBoolean,
  udfErrorValue,
  udfMatrix,
  udfNumber,
  udfScalar,
  udfText,
  type UdfArg,
  type UdfCallResult,
  type UdfCellValue,
  type UdfEvaluationContext,
  type UdfPendingCall,
  type UdfPlugin,
  type UdfResult,
} from "../udf-runtime.js";

export type BatchLookupEntry =
  | {
      readonly kind: "scalar";
      readonly value: string | number | boolean | null;
      readonly label?: string | undefined;
    }
  | {
      readonly kind: "error";
      readonly code:
        | "#REF!"
        | "#DIV/0!"
        | "#VALUE!"
        | "#N/A"
        | "#NAME?"
        | "#NUM!"
        | "#NULL!"
        | "#SPILL!"
        | "#CALC!";
      readonly label?: string | undefined;
    }
  | {
      readonly kind: "matrix";
      readonly rows: readonly (readonly (string | number | boolean | null)[])[];
      readonly label?: string | undefined;
    };

export interface BatchLookupUdfStats {
  readonly rounds: number;
  readonly batchInvocations: number;
  readonly totalCalls: number;
  readonly callsByRound: readonly number[];
  readonly lastSessionId: string | null;
  readonly lastRevision: number | null;
  readonly lastGeneration: number | null;
  readonly abortedCount: number;
}

export interface BatchLookupUdfPluginOptions {
  readonly id?: string | undefined;
  readonly namespace?: string | undefined;
  readonly version?: string | undefined;
  readonly table?: Readonly<Record<string, BatchLookupEntry>> | undefined;
  readonly allowPersistentCache?: boolean | undefined;
  readonly volatile?: boolean | undefined;
}

export interface BatchLookupUdfPluginHandle {
  readonly plugin: UdfPlugin;
  readonly stats: BatchLookupUdfStats;
  resetStats(): void;
}

const defaultLookupTable: Readonly<Record<string, BatchLookupEntry>> = {
  ALPHA: { kind: "scalar", value: 42, label: "Alpha metric" },
  BETA: { kind: "scalar", value: 128.5, label: "Beta metric" },
  GAMMA: { kind: "scalar", value: "active", label: "Gamma status" },
  FLAG: { kind: "scalar", value: true, label: "Enabled flag" },
  EMPTY: { kind: "scalar", value: null, label: "Empty cell" },
  BROKEN: { kind: "error", code: "#DIV/0!", label: "Simulated fault" },
  TABLE_A: {
    kind: "matrix",
    rows: [
      ["key", "value"],
      ["ALPHA", 42],
      ["BETA", 128.5],
    ],
    label: "Matrix table A",
  },
};

function toCellValue(raw: string | number | boolean | null): UdfCellValue {
  if (raw === null) return udfBlank();
  if (typeof raw === "number") return udfNumber(raw);
  if (typeof raw === "boolean") return udfBoolean(raw);
  return udfText(raw);
}

function keyFromArg(arg: UdfArg | undefined): string | null {
  if (!arg || arg.kind !== "scalar") return null;
  const v = arg.value;
  switch (v.kind) {
    case "text":
      return v.value.trim().toUpperCase();
    case "number":
      return String(v.value);
    case "boolean":
      return v.value ? "TRUE" : "FALSE";
    case "blank":
    case "error":
      return null;
  }
}

function lookupScalarResult(
  table: Readonly<Record<string, BatchLookupEntry>>,
  arg: UdfArg | undefined,
): UdfResult {
  if (arg?.kind === "scalar" && arg.value.kind === "error") {
    return udfScalar(arg.value);
  }
  const key = keyFromArg(arg);
  if (key === null) return udfScalar(udfErrorValue("#VALUE!"));
  const entry = table[key];
  if (!entry) return udfScalar(udfErrorValue("#N/A"));
  if (entry.kind === "error") return udfScalar(udfErrorValue(entry.code));
  if (entry.kind === "matrix") {
    const first = entry.rows[0]?.[0] ?? null;
    return udfScalar(toCellValue(first));
  }
  return udfScalar(toCellValue(entry.value));
}

function lookupMatrixResult(
  table: Readonly<Record<string, BatchLookupEntry>>,
  arg: UdfArg | undefined,
): UdfResult {
  if (arg?.kind === "scalar" && arg.value.kind === "error") {
    return udfScalar(arg.value);
  }
  const key = keyFromArg(arg);
  if (key === null) return udfScalar(udfErrorValue("#VALUE!"));
  const entry = table[key];
  if (!entry) return udfScalar(udfErrorValue("#N/A"));
  if (entry.kind === "error") return udfScalar(udfErrorValue(entry.code));
  if (entry.kind === "matrix") {
    return udfMatrix(entry.rows.map((row) => row.map(toCellValue)));
  }
  return udfMatrix([
    [udfText(key), toCellValue(entry.value)],
    [udfText("label"), udfText(entry.label ?? key)],
  ]);
}

/** Deterministic offline XLSX batch-query UDF plugin exercising scalar, matrix, and error results. */
export function createBatchLookupUdfPlugin(
  options?: BatchLookupUdfPluginOptions,
): BatchLookupUdfPluginHandle {
  const id = options?.id ?? "wasmoffice.ref.batch-lookup";
  const namespace = options?.namespace ?? "ref";
  const version = options?.version ?? "1.0.0";
  const allowPersistentCache = options?.allowPersistentCache ?? false;
  const isVolatile = options?.volatile ?? false;
  const table: Record<string, BatchLookupEntry> = {};
  for (const [k, v] of Object.entries(options?.table ?? defaultLookupTable)) {
    table[k.toUpperCase()] = v;
  }

  let batchInvocations = 0;
  let totalCalls = 0;
  let abortedCount = 0;
  let lastSessionId: string | null = null;
  let lastRevision: number | null = null;
  let lastGeneration: number | null = null;
  const callsByRound: number[] = [];
  const seenRoundKeys = new Set<string>();

  function recordBatch(
    calls: readonly UdfPendingCall[],
    ctx: UdfEvaluationContext,
  ): void {
    if (ctx.signal.aborted) {
      abortedCount++;
      ctx.signal.throwIfAborted();
    }
    batchInvocations++;
    totalCalls += calls.length;
    lastSessionId = ctx.sessionId;
    lastRevision = ctx.revision;
    lastGeneration = ctx.generation;
    const roundKey = `${ctx.sessionId}:${ctx.revision}:${ctx.generation}:${ctx.round}`;
    if (!seenRoundKeys.has(roundKey)) {
      seenRoundKeys.add(roundKey);
      callsByRound.push(calls.length);
    } else if (callsByRound.length > 0) {
      callsByRound[callsByRound.length - 1] =
        (callsByRound[callsByRound.length - 1] ?? 0) + calls.length;
    }
  }

  function runBatch(
    calls: readonly UdfPendingCall[],
    ctx: UdfEvaluationContext,
    resolver: (arg: UdfArg | undefined) => UdfResult,
  ): readonly UdfCallResult[] {
    recordBatch(calls, ctx);
    const out: UdfCallResult[] = [];
    for (const call of calls) {
      if (ctx.signal.aborted) {
        abortedCount++;
        ctx.signal.throwIfAborted();
      }
      out.push({
        callId: call.callId,
        result: resolver(call.args[0]),
      });
    }
    return out;
  }

  const plugin: UdfPlugin = {
    id,
    namespace,
    version,
    allowPersistentCache,
    functions: [
      {
        spec: {
          namespace,
          name: "BATCH_LOOKUP",
          version,
          minArgs: 1,
          maxArgs: 1,
          acceptRanges: false,
          returnKind: "any",
          volatile: isVolatile,
          allowPersistentCache,
          description: "Deterministic batch scalar lookup over a local table.",
          params: [{ name: "key", description: "Lookup key." }],
        },
        evaluateBatch: (calls, ctx) =>
          runBatch(calls, ctx, (arg) => lookupScalarResult(table, arg)),
      },
      {
        spec: {
          namespace,
          name: "BATCH_LOOKUP_MATRIX",
          version,
          minArgs: 1,
          maxArgs: 1,
          acceptRanges: false,
          returnKind: "any",
          volatile: isVolatile,
          allowPersistentCache,
          description: "Deterministic batch matrix lookup returning rows.",
          params: [{ name: "key", description: "Lookup key." }],
        },
        evaluateBatch: (calls, ctx) =>
          runBatch(calls, ctx, (arg) => lookupMatrixResult(table, arg)),
      },
    ],
  };

  return {
    plugin,
    get stats(): BatchLookupUdfStats {
      return {
        rounds: seenRoundKeys.size,
        batchInvocations,
        totalCalls,
        callsByRound: [...callsByRound],
        lastSessionId,
        lastRevision,
        lastGeneration,
        abortedCount,
      };
    },
    resetStats(): void {
      batchInvocations = 0;
      totalCalls = 0;
      abortedCount = 0;
      lastSessionId = null;
      lastRevision = null;
      lastGeneration = null;
      callsByRound.length = 0;
      seenRoundKeys.clear();
    },
  };
}

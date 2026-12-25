import { DocumentError } from "@wasmoffice/wasm";
import type { WebPluginContext } from "@wasmoffice/web-core/plugins";
import type { TransactionFormat } from "@wasmoffice/web-core/transaction";
import { wrapUntrustedDocumentData, type AiPolicy } from "./policy.js";
import {
  sanitizeForEgress,
  type EgressSummary,
  type RedactionVault,
} from "./redaction.js";
import type { AiProposalRequest } from "./transport.js";
import { parseDiffItems, stableParamsKey } from "./diff-view.js";

export interface TargetSnapshot {
  readonly documentId: string;
  readonly revision: number;
  readonly selectionGeneration: number;
  readonly selection: string;
}

export interface TargetBoundCache<T> {
  readonly target: TargetSnapshot;
  readonly paramsKey: string;
  readonly value: T;
}

export interface StageGuard {
  readonly requestToken: number;
  readonly target: TargetSnapshot;
  readonly signal: AbortSignal;
}

export function captureTargetSnapshot(ctx: WebPluginContext): TargetSnapshot {
  return Object.freeze({
    documentId: ctx.getDocumentId(),
    revision: ctx.getRevision(),
    selectionGeneration: ctx.getSelectionGeneration(),
    selection: ctx.getSelection(),
  });
}

/** Target-bound cache for outline, scope, and audit results. */
export class TargetCacheStore {
  private lastTarget: TargetSnapshot | undefined;
  private outlineEntry: TargetBoundCache<unknown> | undefined;
  private scopeEntry:
    TargetBoundCache<readonly Record<string, unknown>[]> | undefined;
  private auditEntry: TargetBoundCache<AiAuditReportView> | undefined;

  sync(current: TargetSnapshot): boolean {
    if (!this.lastTarget || !sameTargetSnapshot(this.lastTarget, current)) {
      this.invalidate(current);
      return true;
    }
    return false;
  }

  invalidate(nextTarget?: TargetSnapshot): void {
    this.outlineEntry = undefined;
    this.scopeEntry = undefined;
    this.auditEntry = undefined;
    this.lastTarget = nextTarget;
  }

  getOutline(
    target: TargetSnapshot,
    maxEntries: number,
  ): { hit: boolean; value: unknown } {
    if (
      this.outlineEntry &&
      sameTargetSnapshot(this.outlineEntry.target, target) &&
      this.outlineEntry.paramsKey === stableParamsKey({ maxEntries })
    ) {
      return { hit: true, value: this.outlineEntry.value };
    }
    return { hit: false, value: undefined };
  }

  setOutline(target: TargetSnapshot, maxEntries: number, value: unknown): void {
    this.outlineEntry = {
      target,
      paramsKey: stableParamsKey({ maxEntries }),
      value,
    };
  }

  getScope(
    target: TargetSnapshot,
    params: Readonly<Record<string, unknown>>,
  ): readonly Record<string, unknown>[] | undefined {
    if (
      this.scopeEntry &&
      sameTargetSnapshot(this.scopeEntry.target, target) &&
      this.scopeEntry.paramsKey === stableParamsKey(params)
    ) {
      return this.scopeEntry.value;
    }
    return undefined;
  }

  setScope(
    target: TargetSnapshot,
    params: Readonly<Record<string, unknown>>,
    value: readonly Record<string, unknown>[],
  ): void {
    this.scopeEntry = {
      target,
      paramsKey: stableParamsKey(params),
      value,
    };
  }

  getAudit(
    target: TargetSnapshot,
    params: Readonly<Record<string, unknown>>,
  ): AiAuditReportView | undefined {
    if (
      this.auditEntry &&
      sameTargetSnapshot(this.auditEntry.target, target) &&
      this.auditEntry.paramsKey === stableParamsKey(params)
    ) {
      return this.auditEntry.value;
    }
    return undefined;
  }

  setAudit(
    target: TargetSnapshot,
    params: Readonly<Record<string, unknown>>,
    value: AiAuditReportView,
  ): void {
    this.auditEntry = {
      target,
      paramsKey: stableParamsKey(params),
      value,
    };
  }
}

export function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

export function asFormat(raw: string): TransactionFormat {
  if (raw === "docx" || raw === "xlsx" || raw === "pptx" || raw === "pdf") {
    return raw;
  }
  throw new DocumentError(
    "unsupported-format",
    `Unsupported format "${raw}"`,
    "",
    -1,
  );
}

export function parseAuditReport(raw: unknown): AiAuditReportView {
  if (!isRecord(raw)) {
    throw new DocumentError(
      "invalid-response",
      "Audit returned an invalid payload",
      "",
      -1,
    );
  }
  const findingsRaw = Array.isArray(raw["findings"]) ? raw["findings"] : [];
  const findings: AiFindingView[] = [];
  for (const item of findingsRaw) {
    if (!isRecord(item)) continue;
    const suggested = item["suggestedBatch"];
    findings.push({
      id: typeof item["id"] === "string" ? item["id"] : "",
      code: typeof item["code"] === "string" ? item["code"] : "",
      severity:
        typeof item["severity"] === "string" ? item["severity"] : "info",
      classification:
        typeof item["classification"] === "string"
          ? item["classification"]
          : "error",
      objectId: typeof item["objectId"] === "string" ? item["objectId"] : "",
      location: item["location"],
      unit: typeof item["unit"] === "string" ? item["unit"] : "",
      reason: typeof item["reason"] === "string" ? item["reason"] : "",
      evidence: item["evidence"],
      hiddenTainted: item["hiddenTainted"] === true,
      taintedSources: Array.isArray(item["taintedSources"])
        ? item["taintedSources"].filter(
            (v): v is string => typeof v === "string",
          )
        : [],
      suggestedBatch: Array.isArray(suggested)
        ? suggested.filter((s): s is Record<string, unknown> => isRecord(s))
        : null,
    });
  }
  return {
    revision: typeof raw["revision"] === "number" ? raw["revision"] : 0,
    unit: typeof raw["unit"] === "string" ? raw["unit"] : "",
    findings,
    truncated: raw["truncated"] === true,
    scannedObjects:
      typeof raw["scannedObjects"] === "number" ? raw["scannedObjects"] : 0,
  };
}

export function safeErrorMessage(
  error: unknown,
  vault: RedactionVault,
): string {
  const raw =
    error instanceof Error
      ? error.message
      : typeof error === "string"
        ? error
        : "Operation failed";
  return vault.sanitizeDiagnostic(raw);
}

export async function fetchCandidateDiff(
  format: TransactionFormat,
  ctx: WebPluginContext,
  vault: RedactionVault,
  revision: number,
  candidateId: string,
): Promise<{ diff: AiDiffSummary | null; error: string | null }> {
  if (format !== "docx" && format !== "xlsx" && format !== "pptx") {
    return {
      diff: null,
      error: "Candidate diff is unavailable for PDF format",
    };
  }
  if (!ctx.queryReadOnly) {
    return {
      diff: null,
      error: "Host does not support read-only candidate diff queries",
    };
  }
  const ops = COMPARE_OPS[format];
  try {
    const compared = await ctx.queryReadOnly({
      operation: ops.compare,
      revision,
      candidateId,
      ...(format === "pptx" ? { sameOrigin: true } : {}),
    });
    if (!isRecord(compared) || typeof compared["diffId"] !== "string") {
      return {
        diff: null,
        error: "Candidate diff response did not include a valid diffId",
      };
    }
    const diffId = compared["diffId"];
    const page = await ctx.queryReadOnly({
      operation: ops.page,
      diffId,
      offset: 0,
      limit: 20,
    });
    const rawItems =
      isRecord(page) && Array.isArray(page["items"]) ? page["items"] : [];
    const items = parseDiffItems(rawItems, vault);
    const total =
      typeof compared["total"] === "number" ? compared["total"] : items.length;
    const unrefinedCount = Array.isArray(compared["unrefinedRanges"])
      ? compared["unrefinedRanges"].length
      : 0;
    return {
      error: null,
      diff: {
        diffId,
        total,
        truncated: compared["truncated"] === true || items.length < total,
        unrefinedCount,
        leftRevision:
          typeof compared["leftRevision"] === "number"
            ? compared["leftRevision"]
            : revision,
        rightRevision:
          typeof compared["rightRevision"] === "number"
            ? compared["rightRevision"]
            : revision,
        items,
      },
    };
  } catch (error) {
    return {
      diff: null,
      error: safeErrorMessage(error, vault),
    };
  }
}

import {
  COMPARE_OPS,
  type AiAuditReportView,
  type AiDiffSummary,
  type AiFindingView,
} from "./controller-types.js";

export function buildRedactedProposalRequest(params: {
  readonly format: TransactionFormat;
  readonly target: TargetSnapshot;
  readonly goal: string;
  readonly outline: unknown;
  readonly scopeItems: readonly Record<string, unknown>[];
  readonly audit: AiAuditReportView;
  readonly policy: AiPolicy;
  readonly vault: RedactionVault;
}): { request: AiProposalRequest; summary: EgressSummary } {
  const sanitized = sanitizeForEgress(
    {
      outline: params.outline,
      scopeItems: params.scopeItems,
      findings: params.audit.findings,
    },
    params.policy,
    params.vault,
  );
  const request: AiProposalRequest = {
    format: params.format,
    documentId: params.target.documentId,
    revision: params.target.revision,
    selection: params.target.selection,
    selectionGeneration: params.target.selectionGeneration,
    goal: params.vault.sanitizeDiagnostic(params.goal),
    allowedTools: [...params.policy.allowedTools],
    egressSummary: sanitized.summary,
    outline: wrapUntrustedDocumentData(sanitized.outline),
    scope: wrapUntrustedDocumentData(sanitized.scopeItems),
    findings: wrapUntrustedDocumentData(sanitized.findings),
  };
  return { request, summary: sanitized.summary };
}

export async function closeDiffSession(
  format: TransactionFormat,
  ctx: WebPluginContext,
  diffId: string | undefined,
): Promise<void> {
  if (
    !diffId ||
    (format !== "docx" && format !== "xlsx" && format !== "pptx") ||
    !ctx.queryReadOnly
  ) {
    return;
  }
  try {
    await ctx.queryReadOnly({
      operation: COMPARE_OPS[format].close,
      diffId,
    });
  } catch {
    /* Diff session may already be closed or discarded. */
  }
}

export function sameTargetSnapshot(
  a: TargetSnapshot,
  b: TargetSnapshot,
): boolean {
  return (
    a.documentId === b.documentId &&
    a.revision === b.revision &&
    a.selectionGeneration === b.selectionGeneration &&
    a.selection === b.selection
  );
}

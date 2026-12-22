import {
  DocumentError,
  type DocumentViewPolicy,
  type PptxAnchor,
} from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import type { ProtocolPptxAnchor } from "@wasmoffice/pptx/core";
import { abortedError } from "./io.js";
import type { NodeSessionHandle } from "./pool.js";
import { closedSessionError } from "./pool-worker.js";
import type {
  ExtractBlocksOptions,
  SearchTextOptions,
} from "./extract-types.js";

export const maxExtractBatchSize = 256;
export const maxExtractBytes = 1_048_576;
export const maxSearchLimit = 1000;

export function invalidExtractOp(message: string): DocumentError {
  return new DocumentError("invalid-operation", message, "", -1, "input");
}

export function validateSafeIntRange(
  value: number,
  min: number,
  max: number,
  label: string,
): number {
  if (!Number.isSafeInteger(value) || value < min || value > max) {
    throw invalidExtractOp(
      `${label} must be an integer between ${min} and ${max} (got ${value})`,
    );
  }
  return value;
}

export function definedFields(
  obj: Record<string, unknown>,
): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(obj)) {
    if (v !== undefined) out[k] = v;
  }
  return out;
}

export function buildViewPolicy(
  format: OfficeFormat,
  options?: ExtractBlocksOptions | SearchTextOptions,
): DocumentViewPolicy {
  if (!options) return {};
  const o = options as ExtractBlocksOptions;
  if (format === "docx") {
    return definedFields({
      includeHeadersFooters: o.includeHeadersFooters,
      includeFootnotes: o.includeFootnotes,
      includeComments: o.includeComments,
      includeDeleted: o.includeDeleted,
    }) as DocumentViewPolicy;
  }
  if (format === "xlsx") {
    return definedFields({
      includeHidden: o.allowHidden ?? o.includeHidden,
    }) as DocumentViewPolicy;
  }
  if (format === "pptx") {
    return definedFields({
      includeHidden: o.includeHidden,
      includeNotes: o.includeNotes,
      includeMaster: o.includeMaster,
    }) as DocumentViewPolicy;
  }
  return definedFields({
    includeHidden: o.includeHidden,
  }) as DocumentViewPolicy;
}

export function makeLocationBase(
  handle: NodeSessionHandle,
  revision: number,
  viewPolicy: DocumentViewPolicy,
) {
  const scope =
    handle.contentVersion !== undefined && revision === handle.initialRevision
      ? ("document" as const)
      : ("session" as const);
  return {
    protocolVersion: 1 as const,
    scope,
    ...(scope === "document" && handle.contentVersion !== undefined
      ? { contentVersion: handle.contentVersion }
      : {}),
    sessionId: String(handle.sessionId),
    revision,
    viewPolicy,
  };
}

export function normalizePptxAnchor(raw: ProtocolPptxAnchor): PptxAnchor {
  return {
    kind: raw.kind,
    slidePart: raw.slidePart,
    slideIndex: raw.slideIndex,
    objectPath: raw.objectPath,
    ...(raw.startUtf16 !== undefined ? { startUtf16: raw.startUtf16 } : {}),
    ...(raw.endUtf16 !== undefined ? { endUtf16: raw.endUtf16 } : {}),
  };
}

export interface StreamAbortGuard {
  readonly signal: AbortSignal;
  assertValid(): void;
  dispose(): void;
}

export function openStreamAbortGuard(
  handle: NodeSessionHandle,
  pinnedRevision: number,
  callerSignal?: AbortSignal,
): StreamAbortGuard {
  const controller = new AbortController();
  const onAbort = () => controller.abort(callerSignal?.reason);
  if (callerSignal) {
    if (callerSignal.aborted) controller.abort(callerSignal.reason);
    else callerSignal.addEventListener("abort", onAbort, { once: true });
  }
  return {
    signal: controller.signal,
    assertValid: () => {
      if (handle.isClosed) {
        throw closedSessionError();
      }
      if (callerSignal?.aborted || controller.signal.aborted) {
        throw abortedError();
      }
      handle.assertReaderVersion();
      if (handle.revision !== pinnedRevision) {
        throw new DocumentError(
          "stale-session",
          "Document revision changed during streaming extraction",
          "",
          -1,
          "input",
        );
      }
    },
    dispose: () => {
      controller.abort(abortedError());
      callerSignal?.removeEventListener("abort", onAbort);
    },
  };
}

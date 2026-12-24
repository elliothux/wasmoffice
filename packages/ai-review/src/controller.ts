import { DocumentError } from "@wasmoffice/wasm";
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import type { WebPluginContext } from "@wasmoffice/web-core/plugins";
import type {
  TransactionFormat,
  TransactionResult,
} from "@wasmoffice/web-core/transaction";
import {
  createDefaultAiPolicy,
  validateProposalCommands,
  wrapUntrustedDocumentData,
  type AiPolicy,
} from "./policy.js";
import {
  RedactionVault,
  assertNoForgedOrHiddenMutation,
  sanitizeForEgress,
  type EgressSummary,
} from "./redaction.js";
import type {
  AiProposalRequest,
  AiProposalResponse,
  AiStreamEvent,
  AiTransport,
} from "./transport.js";
import {
  AUDIT_OPS,
  COMPARE_OPS,
  OUTLINE_OPS,
  SCOPE_OPS,
  type AiAuditReportView,
  type AiConfirmationTuple,
  type AiDiffSummary,
  type AiFindingView,
  type AiProposalPreview,
  type AiReceipt,
  type AiReceiptStatus,
  type AiReviewControllerOptions,
  type AiReviewState,
} from "./controller-types.js";

export type {
  AiAuditReportView,
  AiConfirmationTuple,
  AiDiffSummary,
  AiFindingView,
  AiProposalPreview,
  AiReceipt,
  AiReceiptStatus,
  AiReviewControllerOptions,
  AiReviewState,
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function asFormat(raw: string): TransactionFormat {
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

function parseAuditReport(raw: unknown): AiAuditReportView {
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

function safeErrorMessage(error: unknown, vault: RedactionVault): string {
  const raw =
    error instanceof Error
      ? error.message
      : typeof error === "string"
        ? error
        : "Operation failed";
  return vault.sanitizeDiagnostic(raw);
}

/**
 * Decoupled controller orchestrating local outline/scope/audit, redaction,
 * optional host-injected AI proposals, P35 candidate diffing, confirmation,
 * receipt tracking, and single-step undo solely via `WebPluginContext`.
 */
export class AiReviewController {
  readonly format: TransactionFormat;
  readonly policy: AiPolicy;
  readonly vault = new RedactionVault();
  private readonly transport: AiTransport | undefined;
  private readonly defaultTrackingAuthor: string | undefined;
  private readonly defaultTrackingDate: (() => string) | undefined;
  private readonly profile: Readonly<Record<string, string>> | undefined;
  private readonly listeners = new Set<() => void>();
  private readonly unsubscribeHost: (() => void) | undefined;

  private activeAbort: AbortController | undefined;
  private activeDiffId: string | undefined;
  private activeTuple: AiConfirmationTuple | undefined;
  private committing = false;
  private approvedRevision: number | null = null;
  private disposed = false;

  private state: AiReviewState;

  constructor(
    private readonly ctx: WebPluginContext,
    options: AiReviewControllerOptions = {},
  ) {
    this.format = asFormat(ctx.format);
    this.policy = options.policy ?? createDefaultAiPolicy(this.format);
    this.transport = options.transport;
    this.defaultTrackingAuthor = options.defaultTrackingAuthor;
    this.defaultTrackingDate = options.defaultTrackingDate;
    this.profile = options.profile;
    this.state = {
      busy: false,
      streamText: "",
      outline: null,
      scopeItems: [],
      audit: null,
      egressSummary: null,
      pending: null,
      receipt: { status: "idle", summary: "Ready" },
      canUndoApproved: false,
      hasTransport: this.transport !== undefined,
      egressEnabled: this.policy.egress.enabled,
      error: null,
    };
    this.unsubscribeHost = ctx.subscribeState?.(() =>
      this.handleHostStateChange(),
    );
  }

  getState(): AiReviewState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private setState(patch: Partial<AiReviewState>): void {
    this.state = Object.freeze({ ...this.state, ...patch });
    for (const listener of this.listeners) {
      try {
        listener();
      } catch {
        /* Isolate subscriber errors. */
      }
    }
  }

  private requireQuery() {
    if (!this.ctx.queryReadOnly) {
      throw new DocumentError(
        "unavailable",
        "Host does not provide read-only queries",
        "",
        -1,
      );
    }
    return this.ctx.queryReadOnly;
  }

  private handleHostStateChange(): void {
    if (this.disposed) return;

    // Promote "modified" receipt to "saved" once the host reports persistence at or past committedRevision.
    if (
      this.state.receipt.status === "modified" &&
      this.state.receipt.committedRevision !== undefined
    ) {
      const savedRev = this.ctx.getSavedRevision?.() ?? 0;
      const modified = this.ctx.isModified?.() ?? true;
      if (savedRev >= this.state.receipt.committedRevision && !modified) {
        this.setState({
          receipt: {
            ...this.state.receipt,
            status: "saved",
            savedRevision: savedRev,
            summary: `Saved at revision ${savedRev}`,
          },
        });
      }
    }

    // Track whether the last approved AI edit is still at head for single-step undo.
    if (this.approvedRevision !== null && !this.committing) {
      const curRev = this.ctx.getRevision();
      if (curRev !== this.approvedRevision && this.state.canUndoApproved) {
        this.setState({ canUndoApproved: false });
      }
    }

    // Cancel active proposal or pending candidate if document/revision/selection switched.
    if (this.committing) return;
    if (this.activeTuple) {
      const matches =
        this.ctx.getDocumentId() === this.activeTuple.documentId &&
        this.ctx.getRevision() === this.activeTuple.revision &&
        this.ctx.getSelectionGeneration() ===
          this.activeTuple.selectionGeneration;
      if (!matches) {
        this.abortInternal(
          "Target changed; pending proposal was discarded",
          "aborted",
        );
      }
    }
  }

  private async closeActiveDiff(): Promise<void> {
    const diffId = this.activeDiffId;
    this.activeDiffId = undefined;
    if (!diffId || this.format === "pdf" || !this.ctx.queryReadOnly) return;
    try {
      await this.ctx.queryReadOnly({
        operation: COMPARE_OPS[this.format].close,
        diffId,
      });
    } catch {
      /* Diff session may already be closed or discarded. */
    }
  }

  private abortInternal(summary: string, status: AiReceiptStatus): void {
    const abort = this.activeAbort;
    this.activeAbort = undefined;
    if (abort) abort.abort();
    this.activeTuple = undefined;
    void this.closeActiveDiff();
    this.setState({
      busy: false,
      pending: null,
      streamText: "",
      receipt: { status, summary },
    });
  }

  /** Cancels any in-flight transport request and discards any unconfirmed candidate. */
  abortActive(reason = "Aborted by user"): void {
    this.abortInternal(reason, "aborted");
  }

  /** Reads the compact document outline locally (zero network). */
  async readOutline(maxEntries = 128): Promise<unknown> {
    const query = this.requireQuery();
    const outline = await query({
      operation: OUTLINE_OPS[this.format],
      revision: this.ctx.getRevision(),
      maxEntries,
    });
    this.setState({ outline, error: null });
    return outline;
  }

  /** Reads a bounded scope slice locally (zero network). */
  async readScope(
    params: Readonly<Record<string, unknown>> = {},
  ): Promise<readonly Record<string, unknown>[]> {
    const query = this.requireQuery();
    const raw = await query({
      operation: SCOPE_OPS[this.format],
      revision: this.ctx.getRevision(),
      ...(this.profile &&
      (this.format === "xlsx" ||
        this.format === "pptx" ||
        this.format === "pdf")
        ? { profile: { ...this.profile } }
        : {}),
      ...params,
    });
    const items =
      isRecord(raw) && Array.isArray(raw["items"])
        ? raw["items"].filter((i): i is Record<string, unknown> => isRecord(i))
        : [];
    this.setState({ scopeItems: items, error: null });
    return items;
  }

  /** Runs deterministic, model-free, raster-free local audit (zero network). */
  async runAudit(
    params: Readonly<Record<string, unknown>> = {},
  ): Promise<AiAuditReportView> {
    const query = this.requireQuery();
    this.setState({ busy: true, error: null });
    try {
      const raw = await query({
        operation: AUDIT_OPS[this.format],
        revision: this.ctx.getRevision(),
        ...(this.profile &&
        (this.format === "xlsx" ||
          this.format === "pptx" ||
          this.format === "pdf")
          ? { profile: { ...this.profile } }
          : {}),
        ...params,
      });
      const report = parseAuditReport(raw);
      this.setState({
        busy: false,
        audit: report,
        error: null,
        receipt:
          this.state.pending !== null
            ? this.state.receipt
            : {
                status: this.state.receipt.status,
                summary: `Audit found ${report.findings.length} item(s)`,
              },
      });
      return report;
    } catch (error) {
      const message = safeErrorMessage(error, this.vault);
      this.setState({
        busy: false,
        error: message,
        receipt: { status: "failed", summary: message },
      });
      throw error;
    }
  }

  /** Navigates the editor viewport to a versioned `DocumentLocation`. */
  async locate(location: DocumentLocation): Promise<RevealResult> {
    if (!this.ctx.reveal) {
      throw new DocumentError(
        "unavailable",
        "Host does not support reveal",
        "",
        -1,
      );
    }
    return this.ctx.reveal(location);
  }

  /** Computes the redacted egress preview without calling `AiTransport`. */
  async buildEgressPreview(goal: string): Promise<{
    request: AiProposalRequest;
    summary: EgressSummary;
  }> {
    const outline =
      this.state.outline !== null
        ? this.state.outline
        : await this.readOutline();
    const scopeItems =
      this.state.scopeItems.length > 0
        ? this.state.scopeItems
        : await this.readScope(
            this.format === "xlsx"
              ? { selection: true, includeHidden: true }
              : this.format === "pptx"
                ? { includeHidden: true }
                : {},
          );
    const audit = this.state.audit ?? (await this.runAudit());
    const sanitized = sanitizeForEgress(
      {
        outline,
        scopeItems,
        findings: audit.findings,
      },
      this.policy,
      this.vault,
    );
    const request: AiProposalRequest = {
      format: this.format,
      documentId: this.ctx.getDocumentId(),
      revision: this.ctx.getRevision(),
      selection: this.ctx.getSelection(),
      selectionGeneration: this.ctx.getSelectionGeneration(),
      goal: this.vault.sanitizeDiagnostic(goal),
      allowedTools: [...this.policy.allowedTools],
      egressSummary: sanitized.summary,
      outline: wrapUntrustedDocumentData(sanitized.outline),
      scope: wrapUntrustedDocumentData(sanitized.scopeItems),
      findings: wrapUntrustedDocumentData(sanitized.findings),
    };
    this.setState({ egressSummary: sanitized.summary });
    return { request, summary: sanitized.summary };
  }

  /** Requests an AI proposal via host-injected `AiTransport`, then validates and previews it without mutating live state. */
  async requestProposal(
    goal: string,
    options?: {
      readonly trackingAuthor?: string | undefined;
      readonly trackingDate?: string | undefined;
    },
  ): Promise<AiProposalPreview> {
    if (this.ctx.isReplaying()) {
      const err = new DocumentError(
        "replay-blocked",
        "AI transport cannot run during recovery replay",
        "",
        -1,
      );
      this.setState({
        error: err.message,
        receipt: { status: "aborted", summary: err.message },
      });
      throw err;
    }
    if (!this.transport || !this.policy.egress.enabled) {
      const err = new DocumentError(
        "egress-disabled",
        "AI transport or egress policy is disabled",
        "",
        -1,
      );
      this.setState({
        error: err.message,
        receipt: { status: "failed", summary: err.message },
      });
      throw err;
    }
    this.abortInternal("Starting new proposal", "idle");
    const abort = new AbortController();
    this.activeAbort = abort;
    const startTuple = {
      documentId: this.ctx.getDocumentId(),
      revision: this.ctx.getRevision(),
      selectionGeneration: this.ctx.getSelectionGeneration(),
    };
    this.activeTuple = { ...startTuple, candidateId: "" };
    this.setState({ busy: true, error: null, streamText: "" });

    try {
      const { request } = await this.buildEgressPreview(goal);
      if (abort.signal.aborted) {
        throw new DocumentError("aborted", "Proposal request aborted", "", -1);
      }
      if (this.ctx.isReplaying()) {
        throw new DocumentError(
          "replay-blocked",
          "Recovery replay blocked AI transport",
          "",
          -1,
        );
      }
      const response = await this.transport.propose(request, {
        signal: abort.signal,
        onEvent: (event: AiStreamEvent) => {
          if (abort.signal.aborted) return;
          if (event.type === "delta") {
            this.setState({
              streamText: this.vault.sanitizeDiagnostic(
                this.state.streamText + event.text,
              ),
            });
          } else if (event.type === "status") {
            this.setState({
              streamText: this.vault.sanitizeDiagnostic(event.message),
            });
          }
        },
      });
      if (abort.signal.aborted || this.activeAbort !== abort) {
        throw new DocumentError(
          "aborted",
          "Proposal response arrived after abort",
          "",
          -1,
        );
      }
      if (
        this.ctx.getDocumentId() !== startTuple.documentId ||
        this.ctx.getRevision() !== startTuple.revision ||
        this.ctx.getSelectionGeneration() !== startTuple.selectionGeneration
      ) {
        throw new DocumentError(
          "stale-target",
          "Document target changed while waiting for AI proposal",
          "",
          -1,
        );
      }
      const staged = await this.stageProposal(response, options);
      if (this.activeAbort === abort) this.activeAbort = undefined;
      return staged;
    } catch (error) {
      if (this.activeAbort === abort) this.activeAbort = undefined;
      this.activeTuple = undefined;
      const aborted = abort.signal.aborted;
      const message = safeErrorMessage(error, this.vault);
      this.setState({
        busy: false,
        pending: null,
        error: message,
        receipt: { status: aborted ? "aborted" : "failed", summary: message },
      });
      throw error;
    }
  }

  /** Previews a deterministic finding's grounded `suggestedBatch` completely offline (zero transport calls). */
  async previewSuggestedFix(
    finding: AiFindingView,
    options?: {
      readonly trackingAuthor?: string | undefined;
      readonly trackingDate?: string | undefined;
    },
  ): Promise<AiProposalPreview> {
    if (!finding.suggestedBatch || finding.suggestedBatch.length === 0) {
      throw new DocumentError(
        "invalid-operation",
        "Finding has no grounded suggestedBatch",
        finding.id,
        -1,
      );
    }
    return this.stageProposal(
      {
        summary: `Fix: ${finding.code} (${finding.objectId})`,
        rationale: finding.reason,
        commands: finding.suggestedBatch,
      },
      options,
    );
  }

  /** Validates a declarative proposal, dry-runs it in a candidate session, and opens a P35 candidate diff. */
  async stageProposal(
    response: AiProposalResponse,
    options?: {
      readonly trackingAuthor?: string | undefined;
      readonly trackingDate?: string | undefined;
    },
  ): Promise<AiProposalPreview> {
    if (!this.ctx.previewTransaction) {
      throw new DocumentError(
        "unavailable",
        "Host does not provide previewTransaction",
        "",
        -1,
      );
    }
    const commands = validateProposalCommands(
      this.format,
      this.policy,
      response.commands,
    );
    assertNoForgedOrHiddenMutation(this.format, commands, this.vault);

    const trackingAuthor =
      this.format === "docx"
        ? (options?.trackingAuthor ??
          response.trackingAuthor ??
          this.defaultTrackingAuthor)
        : undefined;
    const trackingDate =
      this.format === "docx"
        ? (options?.trackingDate ??
          response.trackingDate ??
          this.defaultTrackingDate?.())
        : undefined;

    await this.closeActiveDiff();
    const label = this.vault
      .sanitizeDiagnostic(response.summary || "AI review proposal")
      .slice(0, 128);
    const txOptions =
      trackingAuthor !== undefined || trackingDate !== undefined
        ? {
            ...(trackingAuthor !== undefined ? { trackingAuthor } : {}),
            ...(trackingDate !== undefined ? { trackingDate } : {}),
          }
        : undefined;

    const preview = await this.ctx.previewTransaction(
      label,
      (tx) => {
        for (const cmd of commands) tx.add(cmd);
      },
      txOptions,
    );
    if (preview.error) {
      const msg = this.vault.sanitizeDiagnostic(preview.error.message);
      this.setState({
        busy: false,
        pending: null,
        error: msg,
        receipt: { status: "failed", summary: msg },
      });
      throw new DocumentError(
        preview.error.code,
        msg,
        preview.error.part,
        preview.error.offset,
      );
    }
    if (!preview.changed || !preview.candidateId) {
      const msg = "Proposal produced no document changes";
      this.setState({
        busy: false,
        pending: null,
        receipt: { status: "discarded", summary: msg },
      });
      throw new DocumentError("no-op", msg, "", -1);
    }

    const diff = await this.loadCandidateDiff(
      preview.revision,
      preview.candidateId,
    );
    const tuple: AiConfirmationTuple = Object.freeze({
      documentId: this.ctx.getDocumentId(),
      revision: preview.revision,
      selectionGeneration: this.ctx.getSelectionGeneration(),
      candidateId: preview.candidateId,
    });
    this.activeTuple = tuple;
    this.activeDiffId = diff?.diffId;
    const pending: AiProposalPreview = Object.freeze({
      summary: label,
      ...(response.rationale !== undefined
        ? { rationale: this.vault.sanitizeDiagnostic(response.rationale) }
        : {}),
      ...(response.model !== undefined ? { model: response.model } : {}),
      preview,
      diff,
      tuple,
      ...(trackingAuthor !== undefined ? { trackingAuthor } : {}),
      ...(trackingDate !== undefined ? { trackingDate } : {}),
    });
    this.setState({
      busy: false,
      pending,
      error: null,
      receipt: {
        status: "suggested",
        summary: `Suggested: ${label}`,
        candidateId: preview.candidateId,
        ...(trackingAuthor !== undefined ? { trackingAuthor } : {}),
        ...(trackingDate !== undefined ? { trackingDate } : {}),
      },
    });
    return pending;
  }

  private async loadCandidateDiff(
    revision: number,
    candidateId: string,
  ): Promise<AiDiffSummary | null> {
    if (this.format === "pdf" || !this.ctx.queryReadOnly) return null;
    const ops = COMPARE_OPS[this.format];
    try {
      const compared = await this.ctx.queryReadOnly({
        operation: ops.compare,
        revision,
        candidateId,
        ...(this.format === "pptx" ? { sameOrigin: true } : {}),
      });
      if (!isRecord(compared) || typeof compared["diffId"] !== "string") {
        return null;
      }
      const diffId = compared["diffId"];
      const page = await this.ctx.queryReadOnly({
        operation: ops.page,
        diffId,
        offset: 0,
        limit: 20,
      });
      const items =
        isRecord(page) && Array.isArray(page["items"]) ? page["items"] : [];
      return {
        diffId,
        total:
          typeof compared["total"] === "number"
            ? compared["total"]
            : items.length,
        truncated: compared["truncated"] === true,
        leftRevision:
          typeof compared["leftRevision"] === "number"
            ? compared["leftRevision"]
            : revision,
        rightRevision:
          typeof compared["rightRevision"] === "number"
            ? compared["rightRevision"]
            : revision,
        items,
      };
    } catch {
      return null;
    }
  }

  /** Commits the pending preview after verifying the 4-tuple and acquiring a one-shot lock. */
  async confirmProposal(): Promise<TransactionResult> {
    if (this.committing) {
      throw new DocumentError(
        "duplicate-confirmation",
        "Confirmation is already in progress",
        "",
        -1,
      );
    }
    const pending = this.state.pending;
    if (!pending) {
      throw new DocumentError(
        "no-pending-proposal",
        "No pending proposal to confirm",
        "",
        -1,
      );
    }
    if (this.ctx.isReplaying()) {
      throw new DocumentError(
        "replay-blocked",
        "Cannot confirm proposal during recovery replay",
        "",
        -1,
      );
    }
    if (!this.ctx.commitPreview) {
      throw new DocumentError(
        "unavailable",
        "Host does not provide commitPreview",
        "",
        -1,
      );
    }
    const { tuple } = pending;
    if (
      this.ctx.getDocumentId() !== tuple.documentId ||
      this.ctx.getRevision() !== tuple.revision ||
      this.ctx.getSelectionGeneration() !== tuple.selectionGeneration ||
      pending.preview.candidateId !== tuple.candidateId
    ) {
      this.abortInternal(
        "Target changed before confirmation; preview discarded",
        "aborted",
      );
      throw new DocumentError(
        "stale-candidate",
        "Document target, revision, selection, or candidateId changed before confirmation",
        "",
        -1,
      );
    }

    this.committing = true;
    // Clear pending immediately under the one-shot lock so double-clicks cannot double-write.
    this.activeTuple = undefined;
    this.setState({ busy: true, pending: null, error: null });
    try {
      const result = await this.ctx.commitPreview(pending.preview);
      await this.closeActiveDiff();
      if (!result.committed || !result.changed) {
        this.setState({
          busy: false,
          canUndoApproved: false,
          receipt: {
            status: "discarded",
            summary: "Commit produced no changes",
          },
        });
        return result;
      }
      this.approvedRevision = result.revision;
      const savedRev = this.ctx.getSavedRevision?.() ?? 0;
      const modified = this.ctx.isModified?.() ?? true;
      const alreadySaved = savedRev >= result.revision && !modified;
      this.setState({
        busy: false,
        canUndoApproved: true,
        receipt: {
          status: alreadySaved ? "saved" : "modified",
          summary: alreadySaved
            ? `Saved at revision ${result.revision}`
            : `Modified at revision ${result.revision} (unsaved)`,
          committedRevision: result.revision,
          candidateId: tuple.candidateId,
          ...(alreadySaved ? { savedRevision: savedRev } : {}),
          ...(pending.trackingAuthor !== undefined
            ? { trackingAuthor: pending.trackingAuthor }
            : {}),
          ...(pending.trackingDate !== undefined
            ? { trackingDate: pending.trackingDate }
            : {}),
        },
      });
      return result;
    } catch (error) {
      await this.closeActiveDiff();
      const message = safeErrorMessage(error, this.vault);
      this.setState({
        busy: false,
        error: message,
        receipt: { status: "failed", summary: message },
      });
      throw error;
    } finally {
      this.committing = false;
    }
  }

  /** Discards the pending preview without mutating the document. */
  async discardProposal(): Promise<void> {
    this.activeTuple = undefined;
    await this.closeActiveDiff();
    this.setState({
      busy: false,
      pending: null,
      streamText: "",
      receipt: { status: "discarded", summary: "Proposal discarded" },
    });
  }

  /** Reverts the last approved AI edit in a single undo step. */
  async undoLastApproved(): Promise<void> {
    if (!this.ctx.undo || this.approvedRevision === null) {
      throw new DocumentError(
        "unavailable",
        "No approved AI edit to undo",
        "",
        -1,
      );
    }
    const targetRev = this.approvedRevision;
    await this.ctx.undo(() => {
      if (this.ctx.getRevision() !== targetRev) {
        throw new DocumentError(
          "stale-revision",
          "Document changed since AI edit",
          "",
          -1,
        );
      }
    });
    this.approvedRevision = null;
    this.abortInternal("Reverted last AI edit", "aborted");
    this.setState({ canUndoApproved: false });
  }

  dispose(): void {
    if (this.disposed) return;
    this.disposed = true;
    this.activeAbort?.abort();
    this.activeAbort = undefined;
    this.activeTuple = undefined;
    void this.closeActiveDiff();
    this.unsubscribeHost?.();
    this.listeners.clear();
  }
}

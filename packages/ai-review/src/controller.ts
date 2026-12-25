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
  type AiPolicy,
} from "./policy.js";
import {
  RedactionVault,
  assertNoForgedOrHiddenMutation,
  type EgressSummary,
} from "./redaction.js";
import type {
  AiProposalRequest,
  AiProposalResponse,
  AiStreamEvent,
  AiTransport,
} from "./transport.js";
import { buildCommandPreviews } from "./diff-view.js";
import {
  TargetCacheStore,
  asFormat,
  buildRedactedProposalRequest,
  captureTargetSnapshot,
  closeDiffSession,
  fetchCandidateDiff,
  isRecord,
  parseAuditReport,
  safeErrorMessage,
  sameTargetSnapshot,
  type StageGuard,
  type TargetSnapshot,
} from "./controller-helpers.js";
import {
  AUDIT_OPS,
  OUTLINE_OPS,
  SCOPE_OPS,
  type AiAuditReportView,
  type AiConfirmationTuple,
  type AiFindingView,
  type AiProposalPreview,
  type AiReceiptStatus,
  type AiReviewControllerOptions,
  type AiReviewState,
} from "./controller-types.js";

export type * from "./controller-types.js";

interface StageOptions {
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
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
  private activeRequestToken = 0;
  private requestSeq = 0;
  private readonly targetCaches = new TargetCacheStore();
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
    this.targetCaches.sync(this.captureTarget());
  }

  private captureTarget(): TargetSnapshot {
    return captureTargetSnapshot(this.ctx);
  }

  private sameTarget(a: TargetSnapshot, b: TargetSnapshot): boolean {
    return sameTargetSnapshot(a, b);
  }

  private matchesTarget(expected: TargetSnapshot): boolean {
    return this.sameTarget(this.captureTarget(), expected);
  }

  private isGuardValid(guard: StageGuard): boolean {
    return (
      !this.disposed &&
      this.activeRequestToken === guard.requestToken &&
      !guard.signal.aborted &&
      this.matchesTarget(guard.target)
    );
  }

  private assertGuardValid(guard: StageGuard, message: string): void {
    if (
      this.disposed ||
      this.activeRequestToken !== guard.requestToken ||
      guard.signal.aborted
    ) {
      throw new DocumentError("aborted", message, "", -1);
    }
    if (!this.matchesTarget(guard.target)) {
      throw new DocumentError("stale-target", message, "", -1);
    }
  }

  private invalidateCaches(nextTarget?: TargetSnapshot): void {
    this.targetCaches.invalidate(nextTarget ?? this.captureTarget());
  }

  private syncTargetCaches(): TargetSnapshot {
    const current = this.captureTarget();
    if (this.targetCaches.sync(current)) {
      this.setState({
        outline: null,
        scopeItems: [],
        audit: null,
        egressSummary: null,
      });
    }
    return current;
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

    // Cancel active proposal or pending candidate and invalidate caches if target switched.
    const currentTarget = this.captureTarget();
    if (this.targetCaches.sync(currentTarget)) {
      if (
        this.state.outline !== null ||
        this.state.scopeItems.length > 0 ||
        this.state.audit !== null ||
        this.state.egressSummary !== null
      ) {
        this.setState({
          outline: null,
          scopeItems: [],
          audit: null,
          egressSummary: null,
        });
      }
    }

    if (this.committing) return;
    if (this.activeTuple) {
      const matches =
        currentTarget.documentId === this.activeTuple.documentId &&
        currentTarget.revision === this.activeTuple.revision &&
        currentTarget.selectionGeneration ===
          this.activeTuple.selectionGeneration;
      if (!matches) {
        this.abortInternal(
          "Target changed; pending proposal was discarded",
          "aborted",
        );
      }
    }
  }

  private async closeDiffById(diffId: string | undefined): Promise<void> {
    await closeDiffSession(this.format, this.ctx, diffId);
  }

  private async closeActiveDiff(): Promise<void> {
    const diffId = this.activeDiffId;
    this.activeDiffId = undefined;
    await this.closeDiffById(diffId);
  }

  private abortInternal(summary: string, status: AiReceiptStatus): void {
    this.activeRequestToken = ++this.requestSeq;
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
    const target = this.syncTargetCaches();
    const outline = await query({
      operation: OUTLINE_OPS[this.format],
      revision: target.revision,
      maxEntries,
    });
    if (this.disposed || !this.matchesTarget(target)) {
      throw new DocumentError(
        "stale-target",
        "Document target changed while reading outline",
        "",
        -1,
      );
    }
    this.targetCaches.setOutline(target, maxEntries, outline);
    this.setState({ outline, error: null });
    return outline;
  }

  /** Reads a bounded scope slice locally (zero network). */
  async readScope(
    params: Readonly<Record<string, unknown>> = {},
  ): Promise<readonly Record<string, unknown>[]> {
    const query = this.requireQuery();
    const target = this.syncTargetCaches();
    const raw = await query({
      operation: SCOPE_OPS[this.format],
      revision: target.revision,
      ...(this.profile &&
      (this.format === "xlsx" ||
        this.format === "pptx" ||
        this.format === "pdf")
        ? { profile: { ...this.profile } }
        : {}),
      ...params,
    });
    if (this.disposed || !this.matchesTarget(target)) {
      throw new DocumentError(
        "stale-target",
        "Document target changed while reading scope",
        "",
        -1,
      );
    }
    const items =
      isRecord(raw) && Array.isArray(raw["items"])
        ? raw["items"].filter((i): i is Record<string, unknown> => isRecord(i))
        : [];
    this.targetCaches.setScope(target, params, items);
    this.setState({ scopeItems: items, error: null });
    return items;
  }

  /** Runs deterministic, model-free, raster-free local audit (zero network). */
  async runAudit(
    params: Readonly<Record<string, unknown>> = {},
    preserveBusy = false,
  ): Promise<AiAuditReportView> {
    const query = this.requireQuery();
    const target = this.syncTargetCaches();
    this.setState({ busy: true, error: null });
    try {
      const raw = await query({
        operation: AUDIT_OPS[this.format],
        revision: target.revision,
        ...(this.profile &&
        (this.format === "xlsx" ||
          this.format === "pptx" ||
          this.format === "pdf")
          ? { profile: { ...this.profile } }
          : {}),
        ...params,
      });
      if (this.disposed || !this.matchesTarget(target)) {
        throw new DocumentError(
          "stale-target",
          "Document target changed while running audit",
          "",
          -1,
        );
      }
      const report = parseAuditReport(raw);
      this.targetCaches.setAudit(target, params, report);
      this.setState({
        busy: preserveBusy ? this.state.busy : false,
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
      if (!this.disposed && this.matchesTarget(target)) {
        this.setState({
          busy: preserveBusy ? this.state.busy : false,
          error: message,
          receipt: { status: "failed", summary: message },
        });
      }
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
  async buildEgressPreview(
    goal: string,
    preserveBusy = false,
    scopeParams?: Readonly<Record<string, unknown>>,
  ): Promise<{
    request: AiProposalRequest;
    summary: EgressSummary;
  }> {
    const startTarget = this.syncTargetCaches();
    const defaultOutlineMaxEntries = 128;
    const cachedOutline = this.targetCaches.getOutline(
      startTarget,
      defaultOutlineMaxEntries,
    );
    const outline = cachedOutline.hit
      ? cachedOutline.value
      : await this.readOutline(defaultOutlineMaxEntries);
    if (!this.matchesTarget(startTarget))
      throw new DocumentError(
        "stale-target",
        "Document target changed while building egress preview",
        "",
        -1,
      );
    const defaultScopeParams =
      scopeParams ??
      (this.format === "xlsx"
        ? { selection: true, includeHidden: true }
        : this.format === "pptx"
          ? { includeHidden: true }
          : {});
    const scopeItems =
      this.targetCaches.getScope(startTarget, defaultScopeParams) ??
      (await this.readScope(defaultScopeParams));
    if (!this.matchesTarget(startTarget))
      throw new DocumentError(
        "stale-target",
        "Document target changed while building egress preview",
        "",
        -1,
      );
    const defaultAuditParams = {};
    const audit =
      this.targetCaches.getAudit(startTarget, defaultAuditParams) ??
      (await this.runAudit(defaultAuditParams, preserveBusy));
    if (!this.matchesTarget(startTarget)) {
      throw new DocumentError(
        "stale-target",
        "Document target changed while building egress preview",
        "",
        -1,
      );
    }
    const { request, summary } = buildRedactedProposalRequest({
      format: this.format,
      target: startTarget,
      goal,
      outline,
      scopeItems,
      audit,
      policy: this.policy,
      vault: this.vault,
    });
    if (!this.matchesTarget(startTarget)) {
      throw new DocumentError(
        "stale-target",
        "Document target changed before egress preview completed",
        "",
        -1,
      );
    }
    this.setState({ egressSummary: summary });
    return { request, summary };
  }

  /** Requests an AI proposal via host-injected `AiTransport`, then validates and previews it without mutating live state. */
  async requestProposal(
    goal: string,
    options?: StageOptions & {
      readonly scopeParams?: Readonly<Record<string, unknown>> | undefined;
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
    const requestToken = ++this.requestSeq;
    this.activeRequestToken = requestToken;
    const abort = new AbortController();
    this.activeAbort = abort;
    const startTarget = this.syncTargetCaches();
    const guard: StageGuard = {
      requestToken,
      target: startTarget,
      signal: abort.signal,
    };
    this.activeTuple = {
      documentId: startTarget.documentId,
      revision: startTarget.revision,
      selectionGeneration: startTarget.selectionGeneration,
      candidateId: "",
    };
    this.setState({ busy: true, error: null, streamText: "" });

    try {
      const { request } = await this.buildEgressPreview(
        goal,
        true,
        options?.scopeParams,
      );
      this.assertGuardValid(
        guard,
        "Proposal request aborted or target changed",
      );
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
          if (!this.isGuardValid(guard)) return;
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
      this.assertGuardValid(
        guard,
        "Proposal response arrived after abort or target change",
      );
      const staged = await this.stageProposalInternal(response, options, guard);
      if (this.activeAbort === abort) this.activeAbort = undefined;
      return staged;
    } catch (error) {
      if (this.activeRequestToken === requestToken) {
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
      }
      throw error;
    }
  }

  /** Previews a deterministic finding's grounded `suggestedBatch` completely offline (zero transport calls). */
  async previewSuggestedFix(
    finding: AiFindingView,
    options?: StageOptions,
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
    options?: StageOptions,
  ): Promise<AiProposalPreview> {
    this.abortInternal("Starting proposal preview", "idle");
    const requestToken = ++this.requestSeq;
    this.activeRequestToken = requestToken;
    const abort = new AbortController();
    this.activeAbort = abort;
    const target = this.syncTargetCaches();
    const guard: StageGuard = {
      requestToken,
      target,
      signal: abort.signal,
    };
    this.activeTuple = {
      documentId: target.documentId,
      revision: target.revision,
      selectionGeneration: target.selectionGeneration,
      candidateId: "",
    };
    try {
      const staged = await this.stageProposalInternal(response, options, guard);
      if (this.activeAbort === abort) this.activeAbort = undefined;
      return staged;
    } catch (error) {
      if (this.activeRequestToken === requestToken) {
        if (this.activeAbort === abort) this.activeAbort = undefined;
        this.activeTuple = undefined;
      }
      throw error;
    }
  }

  private async stageProposalInternal(
    response: AiProposalResponse,
    options:
      | {
          readonly trackingAuthor?: string | undefined;
          readonly trackingDate?: string | undefined;
        }
      | undefined,
    guard: StageGuard,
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
    this.assertGuardValid(
      guard,
      "Proposal cancelled or target changed before preview",
    );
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
    this.assertGuardValid(
      guard,
      "Proposal cancelled or target changed during preview",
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

    const diffResult = await fetchCandidateDiff(
      this.format,
      this.ctx,
      this.vault,
      preview.revision,
      preview.candidateId,
    );
    if (
      !this.isGuardValid(guard) ||
      preview.revision !== guard.target.revision
    ) {
      await this.closeDiffById(diffResult.diff?.diffId);
      throw new DocumentError(
        this.matchesTarget(guard.target) &&
          preview.revision === guard.target.revision
          ? "aborted"
          : "stale-target",
        "Proposal cancelled or target changed while loading candidate diff",
        "",
        -1,
      );
    }
    const {
      items: commandPreview,
      truncated: commandPreviewTruncated,
      uncoveredOperations,
    } = buildCommandPreviews(this.format, preview.commands, this.vault);
    const tuple: AiConfirmationTuple = Object.freeze({
      documentId: guard.target.documentId,
      revision: preview.revision,
      selectionGeneration: guard.target.selectionGeneration,
      candidateId: preview.candidateId,
    });
    this.activeTuple = tuple;
    this.activeDiffId = diffResult.diff?.diffId;
    const pending: AiProposalPreview = Object.freeze({
      summary: label,
      ...(response.rationale !== undefined
        ? { rationale: this.vault.sanitizeDiagnostic(response.rationale) }
        : {}),
      ...(response.model !== undefined ? { model: response.model } : {}),
      preview,
      diff: diffResult.diff,
      diffError: diffResult.error,
      commandPreview,
      commandPreviewTruncated,
      uncoveredOperations,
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
    if (this.format !== "pdf" && !pending.diff) {
      throw new DocumentError(
        "diff-unavailable",
        pending.diffError ??
          "Cannot confirm proposal without a valid candidate diff",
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
    this.activeRequestToken = ++this.requestSeq;
    const abort = this.activeAbort;
    this.activeAbort = undefined;
    if (abort) abort.abort();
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
    this.activeRequestToken = ++this.requestSeq;
    this.activeAbort?.abort();
    this.activeAbort = undefined;
    this.activeTuple = undefined;
    this.invalidateCaches();
    void this.closeActiveDiff();
    this.unsubscribeHost?.();
    this.listeners.clear();
  }
}

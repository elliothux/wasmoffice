import { useEffect, useState, useSyncExternalStore } from "react";
import type { DocumentLocation } from "@wasmoffice/wasm/inspect";
import type {
  ReactEditorPlugin,
  ReactPluginPanelContext,
  ReactPluginWidgetContext,
} from "@wasmoffice/ui/plugin-react";
import type { PluginFormat } from "@wasmoffice/web-core/plugins";
import {
  AiReviewController,
  type AiFindingView,
  type AiReviewControllerOptions,
  type AiReviewState,
} from "./controller.js";

export const AI_REVIEW_PANEL_ID = "ai-review";
export const AI_REVIEW_PLUGIN_ID = "wasmoffice.ai-review";

export interface AiReviewPluginOptions extends AiReviewControllerOptions {
  readonly id?: string | undefined;
  readonly title?: string | undefined;
  readonly buttonLabel?: string | undefined;
  readonly formats?: readonly PluginFormat[] | undefined;
  readonly onController?:
    ((controller: AiReviewController) => void) | undefined;
}

const DEFAULT_FORMATS: readonly PluginFormat[] = Object.freeze([
  "docx",
  "xlsx",
  "pptx",
  "pdf",
]);

function receiptColor(status: AiReviewState["receipt"]["status"]): string {
  switch (status) {
    case "saved":
      return "#0f766e";
    case "modified":
      return "#b45309";
    case "suggested":
      return "#1d4ed8";
    case "failed":
      return "#b91c1c";
    case "aborted":
    case "discarded":
      return "#475569";
    default:
      return "#334155";
  }
}

function asDocumentLocation(raw: unknown): DocumentLocation | undefined {
  if (raw === null || typeof raw !== "object" || Array.isArray(raw)) {
    return undefined;
  }
  return raw as DocumentLocation;
}

function AiReviewPanel({
  ctx,
  options,
}: {
  ctx: ReactPluginPanelContext;
  options: AiReviewPluginOptions;
}) {
  const [controller] = useState(() => new AiReviewController(ctx, options));
  const [goal, setGoal] = useState("");
  const [showEgress, setShowEgress] = useState(false);

  useEffect(() => {
    options.onController?.(controller);
    const onAbort = () => controller.abortActive("Panel closed");
    ctx.signal.addEventListener("abort", onAbort);
    return () => {
      ctx.signal.removeEventListener("abort", onAbort);
      controller.dispose();
    };
  }, [controller, ctx.signal, options]);

  const state = useSyncExternalStore(
    (listener) => controller.subscribe(listener),
    () => controller.getState(),
    () => controller.getState(),
  );

  const canPropose = state.hasTransport && state.egressEnabled && !state.busy;
  const runAudit = () => {
    void controller.runAudit().catch(() => {});
  };
  const runPreviewEgress = () => {
    void controller
      .buildEgressPreview(goal)
      .then(() => setShowEgress(true))
      .catch(() => {});
  };
  const runPropose = () => {
    if (!canPropose) return;
    void controller.requestProposal(goal).catch(() => {});
  };
  const runLocate = (finding: AiFindingView) => {
    const location = asDocumentLocation(finding.location);
    if (location) void controller.locate(location).catch(() => {});
  };
  const runPreviewFix = (finding: AiFindingView) => {
    void controller.previewSuggestedFix(finding).catch(() => {});
  };

  return (
    <div
      data-ai-review-panel="true"
      style={{
        display: "flex",
        flexDirection: "column",
        gap: "10px",
        padding: "8px",
        fontSize: "12px",
        color: "#0f172a",
      }}
    >
      <div
        role="status"
        data-ai-review-receipt={state.receipt.status}
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
          gap: "8px",
          padding: "6px 8px",
          borderRadius: "6px",
          border: `1px solid ${receiptColor(state.receipt.status)}33`,
          background: `${receiptColor(state.receipt.status)}12`,
          color: receiptColor(state.receipt.status),
        }}
      >
        <strong data-ai-review-receipt-status={state.receipt.status}>
          {state.receipt.status}
        </strong>
        <span style={{ flex: 1, textAlign: "right" }}>
          {state.receipt.summary}
        </span>
      </div>

      <div style={{ display: "flex", gap: "6px", flexWrap: "wrap" }}>
        <button
          type="button"
          className="wasmoffice-command"
          data-ai-review-action="audit"
          disabled={state.busy}
          onClick={runAudit}
        >
          Audit
        </button>
        <button
          type="button"
          className="wasmoffice-command"
          data-ai-review-action="preview-egress"
          disabled={state.busy}
          onClick={runPreviewEgress}
        >
          Egress scope
        </button>
        {state.busy && (
          <button
            type="button"
            className="wasmoffice-command"
            data-ai-review-action="abort"
            onClick={() => controller.abortActive()}
          >
            Abort
          </button>
        )}
        {state.canUndoApproved && (
          <button
            type="button"
            className="wasmoffice-command"
            data-ai-review-action="undo"
            disabled={state.busy}
            onClick={() => void controller.undoLastApproved().catch(() => {})}
          >
            Undo edit
          </button>
        )}
      </div>

      <div style={{ display: "flex", flexDirection: "column", gap: "4px" }}>
        <label htmlFor="wo-ai-review-goal">Proposal goal</label>
        <input
          id="wo-ai-review-goal"
          data-ai-review-input="goal"
          type="text"
          value={goal}
          onChange={(e) => setGoal(e.target.value)}
          placeholder="Describe requested edit..."
          style={{
            padding: "4px 6px",
            border: "1px solid #cbd5e1",
            borderRadius: "4px",
          }}
        />
        <button
          type="button"
          className="wasmoffice-command"
          data-ai-review-action="propose"
          disabled={!canPropose}
          title={
            !state.hasTransport
              ? "No AI transport configured (offline mode)"
              : !state.egressEnabled
                ? "Egress policy is disabled"
                : "Request AI proposal"
          }
          onClick={runPropose}
        >
          {state.hasTransport && state.egressEnabled
            ? "Request proposal"
            : "Offline (no transport)"}
        </button>
      </div>

      {showEgress && state.egressSummary && (
        <div
          data-ai-review-egress="true"
          style={{
            padding: "6px",
            border: "1px solid #cbd5e1",
            borderRadius: "6px",
            background: "#f8fafc",
          }}
        >
          <div>Items: {state.egressSummary.itemCount}</div>
          <div>Bytes: {state.egressSummary.bytes}</div>
          <div>Redacted: {state.egressSummary.redactedCount}</div>
          <div>Disabled media: {state.egressSummary.disabledMediaCount}</div>
          <div>Tainted: {state.egressSummary.taintedCount}</div>
        </div>
      )}

      {state.streamText && (
        <div
          data-ai-review-stream="true"
          style={{ fontStyle: "italic", color: "#475569" }}
        >
          {state.streamText}
        </div>
      )}

      {state.error && (
        <div
          role="alert"
          data-ai-review-error="true"
          style={{
            padding: "6px",
            borderRadius: "6px",
            background: "#fef2f2",
            color: "#b91c1c",
            border: "1px solid #fecaca",
          }}
        >
          {state.error}
        </div>
      )}

      {state.pending && (
        <div
          data-ai-review-pending="true"
          style={{
            display: "flex",
            flexDirection: "column",
            gap: "6px",
            padding: "8px",
            borderRadius: "6px",
            border: "1px solid #93c5fd",
            background: "#eff6ff",
          }}
        >
          <strong>{state.pending.summary}</strong>
          {state.pending.rationale && <div>{state.pending.rationale}</div>}
          {state.pending.trackingAuthor && (
            <div data-ai-review-author={state.pending.trackingAuthor}>
              Author: {state.pending.trackingAuthor}
              {state.pending.trackingDate
                ? ` (${state.pending.trackingDate})`
                : ""}
            </div>
          )}
          <div data-ai-review-diff-count={state.pending.diff?.total ?? 0}>
            Steps: {state.pending.preview.appliedSteps}
            {state.pending.diff
              ? ` · Diffs: ${state.pending.diff.total}`
              : " · Diff unavailable"}
          </div>
          {state.pending.uncoveredOperations.length > 0 && (
            <div
              role="note"
              data-ai-review-diff-uncovered="true"
              style={{
                padding: "4px 6px",
                borderRadius: "4px",
                background: "#fffbeb",
                border: "1px solid #fcd34d",
                color: "#92400e",
              }}
            >
              Not covered by diff:{" "}
              {state.pending.uncoveredOperations.join(", ")}
            </div>
          )}
          {state.pending.diff ? (
            <div
              data-ai-review-diff-list="true"
              style={{
                display: "flex",
                flexDirection: "column",
                gap: "4px",
                maxHeight: "180px",
                overflowY: "auto",
              }}
            >
              {state.pending.diff.items.map((item, idx) => (
                <div
                  key={item.id || `${item.kind}:${idx}`}
                  data-ai-review-diff-item={item.kind}
                  style={{
                    padding: "4px 6px",
                    borderRadius: "4px",
                    border: "1px solid #bfdbfe",
                    background: "#ffffff",
                  }}
                >
                  <div>
                    <strong>{item.location}</strong> · {item.kind}
                  </div>
                  {item.before !== undefined || item.after !== undefined ? (
                    <div data-ai-review-diff-values="true">
                      <span data-ai-review-diff-before="true">
                        {item.before ?? "∅"}
                      </span>
                      {" → "}
                      <span data-ai-review-diff-after="true">
                        {item.after ?? "∅"}
                      </span>
                    </div>
                  ) : (
                    <div>{item.summary}</div>
                  )}
                </div>
              ))}
              {state.pending.diff.truncated && (
                <div
                  data-ai-review-diff-truncated="true"
                  style={{ fontStyle: "italic", color: "#475569" }}
                >
                  Showing {state.pending.diff.items.length} of{" "}
                  {state.pending.diff.total} diff items (truncated).
                </div>
              )}
              {state.pending.diff.unrefinedCount > 0 && (
                <div
                  data-ai-review-diff-unrefined="true"
                  style={{ fontStyle: "italic", color: "#92400e" }}
                >
                  {state.pending.diff.unrefinedCount} unrefined range(s) were
                  not expanded.
                </div>
              )}
            </div>
          ) : (
            <div
              role="alert"
              data-ai-review-diff-error="true"
              style={{
                display: "flex",
                flexDirection: "column",
                gap: "4px",
                padding: "6px",
                borderRadius: "4px",
                background: "#fef2f2",
                border: "1px solid #fecaca",
                color: "#991b1b",
              }}
            >
              <strong>
                Diff unavailable:{" "}
                {state.pending.diffError ??
                  "Unable to inspect candidate changes"}
              </strong>
              <div data-ai-review-command-preview="true">
                {state.pending.commandPreview.map((cmd, idx) => (
                  <div
                    key={`${cmd.operation}:${idx}`}
                    style={{ wordBreak: "break-word" }}
                  >
                    <strong>{cmd.operation}</strong>: {cmd.detail}
                  </div>
                ))}
                {state.pending.commandPreviewTruncated && (
                  <div>Command preview truncated.</div>
                )}
              </div>
            </div>
          )}
          <div style={{ display: "flex", gap: "6px" }}>
            <button
              type="button"
              className="wasmoffice-command"
              data-ai-review-action="accept"
              disabled={state.busy || state.pending.diff === null}
              onClick={() => void controller.confirmProposal().catch(() => {})}
            >
              Accept
            </button>
            <button
              type="button"
              className="wasmoffice-command"
              data-ai-review-action="discard"
              disabled={state.busy}
              onClick={() => void controller.discardProposal().catch(() => {})}
            >
              Discard
            </button>
          </div>
        </div>
      )}

      {state.audit && (
        <div
          data-ai-review-findings="true"
          style={{ display: "flex", flexDirection: "column", gap: "6px" }}
        >
          <div>
            Findings ({state.audit.findings.length}) · scanned{" "}
            {state.audit.scannedObjects}
          </div>
          {state.audit.findings.map((finding) => (
            <div
              key={finding.id || `${finding.code}:${finding.objectId}`}
              data-ai-review-finding={finding.code}
              data-ai-review-classification={finding.classification}
              style={{
                padding: "6px",
                border: "1px solid #e2e8f0",
                borderRadius: "6px",
                display: "flex",
                flexDirection: "column",
                gap: "4px",
              }}
            >
              <div style={{ display: "flex", justifyContent: "space-between" }}>
                <strong>{finding.code}</strong>
                <span>{finding.classification}</span>
              </div>
              <div>{finding.objectId}</div>
              <div>{finding.reason}</div>
              <div style={{ display: "flex", gap: "6px" }}>
                <button
                  type="button"
                  className="wasmoffice-command"
                  data-ai-review-action="locate"
                  onClick={() => runLocate(finding)}
                >
                  Locate
                </button>
                {finding.suggestedBatch &&
                  finding.suggestedBatch.length > 0 &&
                  finding.classification !== "intentional-overlap" && (
                    <button
                      type="button"
                      className="wasmoffice-command"
                      data-ai-review-action="preview-fix"
                      disabled={state.busy}
                      onClick={() => runPreviewFix(finding)}
                    >
                      Preview fix
                    </button>
                  )}
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

/**
 * Creates a fully decoupled Layer-3 React editor plugin for local audit,
 * privacy redaction, and reviewable AI edits. Uses only public SDK APIs.
 */
export function createAiReviewPlugin(
  options: AiReviewPluginOptions = {},
): ReactEditorPlugin {
  const id = options.id ?? AI_REVIEW_PLUGIN_ID;
  const title = options.title ?? "AI Review";
  const buttonLabel = options.buttonLabel ?? "AI Review";
  const formats = options.formats ?? DEFAULT_FORMATS;

  return {
    id,
    apiVersion: 1,
    formats,
    capabilities: ["query", "reveal", "panels", "ribbonWidgets"],
    react: {
      ribbonWidgets: {
        [AI_REVIEW_PANEL_ID]: (ctx: ReactPluginWidgetContext) => (
          <button
            type="button"
            className="wasmoffice-command"
            data-ai-review-open="true"
            disabled={ctx.disabled}
            onClick={() => ctx.showTask(AI_REVIEW_PANEL_ID)}
          >
            {buttonLabel}
          </button>
        ),
      },
      panels: [
        {
          id: AI_REVIEW_PANEL_ID,
          title,
          icon: "sparkles",
          render: (ctx: ReactPluginPanelContext) => (
            <AiReviewPanel ctx={ctx} options={options} />
          ),
        },
      ],
    },
  };
}

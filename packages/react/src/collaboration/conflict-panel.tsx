import { useId, useState, type KeyboardEvent } from "react";
import type {
  CollaborationBranchItem,
  CollaborationConflictAction,
  CollaborationConflictItem,
  CollaborationConflictKind,
} from "./types.js";

const KIND_LABELS: Readonly<Record<CollaborationConflictKind, string>> = {
  "cell-mv-register": "Cell conflict (MV-Register)",
  "docx-review": "Review decision conflict",
  "pptx-move": "Move conflict",
  "rejected-branch": "Rejected branch",
};

export interface CollaborationConflictPanelProps {
  readonly conflicts: readonly CollaborationConflictItem[];
  readonly branches?: readonly CollaborationBranchItem[] | undefined;
  readonly busyBranchIds?: ReadonlySet<string> | undefined;
  readonly onResolveConflict?:
    | ((action: CollaborationConflictAction) => void | Promise<unknown>)
    | undefined;
  readonly onPreviewReapply?:
    | ((
        branchId: string,
        candidateIds?: readonly string[],
      ) => void | Promise<unknown>)
    | undefined;
  readonly onRefreshPreview?:
    ((branchId: string) => void | Promise<unknown>) | undefined;
  readonly onExportLocalCopy?:
    ((branchId: string) => void | Promise<unknown>) | undefined;
  readonly onLocate?: ((branchId: string) => void) | undefined;
  readonly label?: string | undefined;
  readonly className?: string | undefined;
}

function normalizeItems(
  conflicts: readonly CollaborationConflictItem[],
  branches: readonly CollaborationBranchItem[] | undefined,
): readonly CollaborationConflictItem[] {
  const seen = new Set(conflicts.map((item) => item.branchId));
  const merged: CollaborationConflictItem[] = [...conflicts];
  for (const branch of branches ?? []) {
    if (seen.has(branch.branchId)) continue;
    seen.add(branch.branchId);
    merged.push({
      branchId: branch.branchId,
      kind: "rejected-branch",
      targetLabel: branch.targetLabel ?? branch.branchId,
      candidates: [],
      reason: branch.reason,
      ...(branch.originalValue !== undefined
        ? { originalValue: branch.originalValue }
        : {}),
      ...(branch.code !== undefined ? { code: branch.code } : {}),
      ...(branch.diffSummary !== undefined
        ? { diffSummary: branch.diffSummary }
        : branch.draftSummary !== undefined
          ? { diffSummary: branch.draftSummary }
          : {}),
      ...(branch.authorName !== undefined
        ? { authorName: branch.authorName }
        : {}),
      ...(branch.txId !== undefined ? { txId: branch.txId } : {}),
      ...(branch.previewId !== undefined
        ? { previewId: branch.previewId }
        : {}),
      ...(branch.previewExpiresAt !== undefined
        ? { previewExpiresAt: branch.previewExpiresAt }
        : {}),
      ...(branch.stale !== undefined ? { stale: branch.stale } : {}),
    });
  }
  return merged;
}

/**
 * Keyboard-accessible conflict and rejected-branch panel displaying
 * MV-Register cell candidates, opposite DOCX review decisions, PPTX move
 * conflicts, and rejected branches with exportLocalCopy, keep draft,
 * two-step confirmed discard, and previewed reapply (`previewId` binding).
 */
export function CollaborationConflictPanel({
  conflicts,
  branches,
  busyBranchIds,
  onResolveConflict,
  onPreviewReapply,
  onRefreshPreview,
  onExportLocalCopy,
  onLocate,
  label = "Collaboration conflicts",
  className,
}: CollaborationConflictPanelProps) {
  const headingId = useId();
  const items = normalizeItems(conflicts, branches);
  const [selectedByBranch, setSelectedByBranch] = useState<
    Readonly<Record<string, string>>
  >({});
  const [confirmDiscardBranchId, setConfirmDiscardBranchId] = useState<
    string | null
  >(null);

  if (items.length === 0) {
    return null;
  }

  const handleConfirmKeyDown = (
    event: KeyboardEvent<HTMLDivElement>,
    branchId: string,
  ): void => {
    if (event.key === "Escape" && confirmDiscardBranchId === branchId) {
      event.preventDefault();
      setConfirmDiscardBranchId(null);
    }
  };

  const classes = className
    ? `wasmoffice-collab-conflict-panel ${className}`
    : "wasmoffice-collab-conflict-panel";

  return (
    <section
      role="region"
      aria-labelledby={headingId}
      className={classes}
      data-collab-conflict-count={items.length}
    >
      <h2 id={headingId} className="wasmoffice-collab-conflict-heading">
        {label} ({items.length})
      </h2>

      <ul className="wasmoffice-collab-conflict-list">
        {items.map((item) => {
          const isBusy = busyBranchIds?.has(item.branchId) === true;
          const isConfirmingDiscard = confirmDiscardBranchId === item.branchId;
          const hasCandidates = item.candidates.length > 0;
          const selectedCandidateId = selectedByBranch[item.branchId] ?? "";
          const canApplyPreview =
            Boolean(item.previewId) &&
            item.stale !== true &&
            !isBusy &&
            (!hasCandidates || selectedCandidateId.length > 0);
          const itemLabelId = `${headingId}-${item.branchId}`;

          return (
            <li
              key={item.branchId}
              className="wasmoffice-collab-conflict-item"
              data-branch-id={item.branchId}
              data-conflict-kind={item.kind}
              data-conflict-stale={item.stale ? "true" : "false"}
              aria-busy={isBusy}
              aria-labelledby={itemLabelId}
            >
              <div className="wasmoffice-collab-conflict-header">
                <span className="wasmoffice-collab-conflict-kind">
                  {KIND_LABELS[item.kind]}
                </span>
                <strong
                  id={itemLabelId}
                  className="wasmoffice-collab-conflict-target"
                >
                  {item.targetLabel}
                </strong>
                {item.code ? (
                  <span className="wasmoffice-collab-conflict-code">
                    {item.code}
                  </span>
                ) : null}
                {onLocate ? (
                  <button
                    type="button"
                    className="wasmoffice-collab-conflict-locate"
                    onClick={() => onLocate(item.branchId)}
                  >
                    Locate
                  </button>
                ) : null}
              </div>

              {item.reason ? (
                <p className="wasmoffice-collab-conflict-reason">
                  {item.reason}
                </p>
              ) : null}

              {item.originalValue !== undefined ? (
                <div className="wasmoffice-collab-conflict-original">
                  <span className="wasmoffice-collab-conflict-label">
                    Original:
                  </span>{" "}
                  <span>{item.originalValue}</span>
                </div>
              ) : null}

              {item.diffSummary ? (
                <div className="wasmoffice-collab-conflict-diff">
                  <span className="wasmoffice-collab-conflict-label">
                    Changes:
                  </span>{" "}
                  <span>{item.diffSummary}</span>
                </div>
              ) : null}

              {item.previewId ? (
                <div
                  className="wasmoffice-collab-conflict-preview"
                  data-preview-id={item.previewId}
                >
                  <span>Preview ID: {item.previewId}</span>
                  {item.stale ? (
                    <span className="wasmoffice-collab-conflict-stale">
                      {" "}
                      (stale — refresh required)
                    </span>
                  ) : null}
                </div>
              ) : null}

              {hasCandidates ? (
                <fieldset className="wasmoffice-collab-conflict-candidates">
                  <legend>Choose a candidate result</legend>
                  {item.candidates.map((candidate) => {
                    const checked =
                      selectedCandidateId === candidate.candidateId;
                    return (
                      <label
                        key={candidate.candidateId}
                        className="wasmoffice-collab-conflict-candidate"
                      >
                        <input
                          type="radio"
                          name={`conflict-${headingId}-${item.branchId}`}
                          value={candidate.candidateId}
                          checked={checked}
                          disabled={isBusy}
                          onChange={() =>
                            setSelectedByBranch((prev) => ({
                              ...prev,
                              [item.branchId]: candidate.candidateId,
                            }))
                          }
                        />
                        <span className="wasmoffice-collab-candidate-author">
                          {candidate.authorName}
                        </span>
                        <span className="wasmoffice-collab-candidate-label">
                          {candidate.label}
                        </span>
                        <span className="wasmoffice-collab-candidate-value">
                          {candidate.value}
                        </span>
                      </label>
                    );
                  })}
                </fieldset>
              ) : null}

              <div className="wasmoffice-collab-conflict-actions">
                {onExportLocalCopy ? (
                  <button
                    type="button"
                    disabled={isBusy}
                    data-collab-action="export-local-copy"
                    onClick={() => void onExportLocalCopy(item.branchId)}
                  >
                    Export local copy
                  </button>
                ) : null}

                {onResolveConflict ? (
                  <button
                    type="button"
                    disabled={isBusy}
                    data-collab-action="keep-draft"
                    onClick={() =>
                      void onResolveConflict({
                        branchId: item.branchId,
                        action: "keep-draft",
                      })
                    }
                  >
                    Keep draft
                  </button>
                ) : null}

                {item.stale && onRefreshPreview ? (
                  <button
                    type="button"
                    disabled={isBusy}
                    data-collab-action="refresh-preview"
                    onClick={() => void onRefreshPreview(item.branchId)}
                  >
                    Refresh preview
                  </button>
                ) : onPreviewReapply && (!item.previewId || item.stale) ? (
                  <button
                    type="button"
                    disabled={isBusy}
                    data-collab-action="preview-reapply"
                    onClick={() =>
                      void onPreviewReapply(
                        item.branchId,
                        selectedCandidateId ? [selectedCandidateId] : undefined,
                      )
                    }
                  >
                    Preview reapply
                  </button>
                ) : null}

                {onResolveConflict && item.previewId ? (
                  <button
                    type="button"
                    disabled={!canApplyPreview}
                    data-collab-action="apply-preview"
                    data-preview-id={item.previewId}
                    onClick={() => {
                      const previewId = item.previewId;
                      if (!previewId || item.stale) return;
                      void onResolveConflict({
                        branchId: item.branchId,
                        action: "reapply",
                        previewId,
                        ...(selectedCandidateId
                          ? { candidateIds: [selectedCandidateId] }
                          : {}),
                      });
                    }}
                  >
                    Apply preview
                  </button>
                ) : null}

                {onResolveConflict && !isConfirmingDiscard ? (
                  <button
                    type="button"
                    disabled={isBusy}
                    data-collab-action="request-discard"
                    onClick={() => setConfirmDiscardBranchId(item.branchId)}
                  >
                    Discard
                  </button>
                ) : null}
              </div>

              {onResolveConflict && isConfirmingDiscard ? (
                <div
                  role="alertdialog"
                  aria-label={`Confirm discard ${item.targetLabel}`}
                  className="wasmoffice-collab-discard-confirm"
                  onKeyDown={(event) =>
                    handleConfirmKeyDown(event, item.branchId)
                  }
                >
                  <span>
                    Discard this local branch? This action cannot be undone.
                  </span>
                  <button
                    type="button"
                    disabled={isBusy}
                    data-collab-action="confirm-discard"
                    onClick={() => {
                      setConfirmDiscardBranchId(null);
                      void onResolveConflict({
                        branchId: item.branchId,
                        action: "discard",
                        confirmed: true,
                      });
                    }}
                  >
                    Confirm discard
                  </button>
                  <button
                    type="button"
                    data-collab-action="cancel-discard"
                    onClick={() => setConfirmDiscardBranchId(null)}
                  >
                    Cancel
                  </button>
                </div>
              ) : null}
            </li>
          );
        })}
      </ul>
    </section>
  );
}

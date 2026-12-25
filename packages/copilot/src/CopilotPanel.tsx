import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import {
  SELECTION_ACTIONS,
  isImeComposingEvent,
  matchSlashCommands,
  type SlashCommandDef,
} from "./commands.js";
import type { CopilotController } from "./controller.js";
import type { CopilotStatus } from "./controller-types.js";
import { CopilotMemoryDrawer, CopilotSettingsDrawer } from "./drawers.js";
import { CopilotMessageItem } from "./message-view.js";
import {
  activeIconBtnStyle,
  cardStyle,
  composerWrapStyle,
  dangerButtonStyle,
  headerStyle,
  iconBtnStyle,
  inputStyle,
  kbdStyle,
  palette,
  panelRootStyle,
  pillButtonStyle,
  primaryButtonStyle,
  streamAreaStyle,
} from "./styles.js";

export interface CopilotPanelProps {
  readonly controller: CopilotController;
  readonly onClose?: (() => void) | undefined;
  readonly onFocusEditor?: (() => void) | undefined;
}

const STARTER_PROMPTS: readonly string[] = Object.freeze([
  "Design a 5-slide product pitch deck",
  "Audit this document for issues",
  "Summarize key takeaways",
]);

function statusTone(status: CopilotStatus): {
  color: string;
  bg: string;
  border: string;
} {
  switch (status) {
    case "saved":
      return {
        color: palette.success,
        bg: palette.successSoft,
        border: palette.successBorder,
      };
    case "applied":
      return {
        color: palette.warn,
        bg: palette.warnSoft,
        border: palette.warnBorder,
      };
    case "waiting_approval":
    case "streaming":
      return {
        color: palette.accent,
        bg: palette.accentSoft,
        border: palette.accentBorder,
      };
    case "failed":
    case "offline":
      return {
        color: palette.danger,
        bg: palette.dangerSoft,
        border: palette.dangerBorder,
      };
    default:
      return {
        color: palette.inkMuted,
        bg: palette.surfaceSubtle,
        border: palette.border,
      };
  }
}

function formatReceiptLabel(
  status: CopilotStatus,
  receiptId: string | undefined,
  committed: boolean,
): string {
  const shortId = receiptId ? receiptId.slice(0, 8) : "";
  if (status === "saved" && committed && shortId) {
    return `Saved (receipt #${shortId})`;
  }
  if (status === "applied" && committed && shortId) {
    return `Edited (receipt #${shortId})`;
  }
  switch (status) {
    case "waiting_approval":
      return "Preview pending";
    case "streaming":
      return "Generating...";
    case "offline":
      return committed && shortId
        ? `Offline (last receipt #${shortId})`
        : "Offline — no changes applied";
    case "cancelled":
      return committed && shortId
        ? `Cancelled (last receipt #${shortId})`
        : "Cancelled — no changes applied";
    case "failed":
      return committed && shortId
        ? `Failed (last receipt #${shortId})`
        : "Failed — no changes applied";
    case "undone":
      return "Undone";
    default:
      return committed && shortId
        ? `Edited (receipt #${shortId})`
        : "No changes applied";
  }
}

export function CopilotPanel({
  controller,
  onClose,
  onFocusEditor,
}: CopilotPanelProps) {
  const state = useSyncExternalStore(
    (listener) => controller.subscribe(listener),
    () => controller.getState(),
    () => controller.getState(),
  );
  const [draft, setDraft] = useState("");
  const [activeDrawer, setActiveDrawer] = useState<
    "none" | "settings" | "memory"
  >("none");
  const streamRef = useRef<HTMLDivElement | null>(null);
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);

  useEffect(() => {
    const el = streamRef.current;
    if (el) {
      el.scrollTop = el.scrollHeight;
    }
  }, [state.messages.length, state.status, state.pendingCandidate]);

  const slashMatches = matchSlashCommands(draft);
  const committedReceipt =
    state.lastReceipt?.committed === true ? state.lastReceipt : undefined;
  const effectiveStatus: CopilotStatus =
    (state.status === "applied" || state.status === "saved") &&
    !committedReceipt
      ? "idle"
      : state.status;
  const tone = statusTone(effectiveStatus);
  const receiptLabel = formatReceiptLabel(
    effectiveStatus,
    committedReceipt?.receiptId,
    committedReceipt !== undefined,
  );

  const submitDraft = (overrideText?: string) => {
    const text = (overrideText ?? draft).trim();
    if (!text || state.busy) return;
    if (overrideText === undefined) setDraft("");
    void controller.send(text).catch(() => {});
  };

  const applySlashCompletion = (command: SlashCommandDef) => {
    const next = command.argHint ? `${command.id} ` : command.id;
    setDraft(next);
    textareaRef.current?.focus();
  };

  return (
    <div data-copilot-panel="true" style={panelRootStyle}>
      <div style={headerStyle}>
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: "6px",
            minWidth: 0,
          }}
        >
          <strong style={{ fontSize: "13px", whiteSpace: "nowrap" }}>
            Copilot
          </strong>
          <button
            type="button"
            data-copilot-model-chip="true"
            title={`${state.settings.provider} / ${state.activeModel}`}
            onClick={() =>
              setActiveDrawer((prev) =>
                prev === "settings" ? "none" : "settings",
              )
            }
            style={pillButtonStyle}
          >
            {state.activeModel || state.settings.provider}
          </button>
        </div>

        <div style={{ display: "flex", alignItems: "center", gap: "4px" }}>
          <button
            type="button"
            data-copilot-action="toggle-settings"
            aria-label="Provider settings"
            aria-expanded={activeDrawer === "settings"}
            onClick={() =>
              setActiveDrawer((prev) =>
                prev === "settings" ? "none" : "settings",
              )
            }
            style={
              activeDrawer === "settings" ? activeIconBtnStyle : iconBtnStyle
            }
          >
            ⚙
          </button>
          <button
            type="button"
            data-copilot-action="toggle-memory"
            aria-label="Memory inspector"
            aria-expanded={activeDrawer === "memory"}
            onClick={() =>
              setActiveDrawer((prev) => (prev === "memory" ? "none" : "memory"))
            }
            style={
              activeDrawer === "memory" ? activeIconBtnStyle : iconBtnStyle
            }
          >
            Mem{state.memory.length > 0 ? ` (${state.memory.length})` : ""}
          </button>
          <button
            type="button"
            data-copilot-action="new-chat"
            aria-label="New chat"
            onClick={() => {
              controller.newChat();
              setDraft("");
            }}
            style={iconBtnStyle}
          >
            +
          </button>
          {onClose && (
            <button
              type="button"
              data-copilot-action="close"
              aria-label="Close Copilot panel"
              onClick={() => {
                controller.abortActive("Panel closed");
                onClose();
              }}
              style={iconBtnStyle}
            >
              ×
            </button>
          )}
        </div>
      </div>

      {activeDrawer === "settings" && (
        <CopilotSettingsDrawer
          settings={state.settings}
          onUpdate={(patch) => controller.updateSettings(patch)}
          onReset={() => controller.resetSettings()}
          onClearPersisted={() => controller.clearPersistedSettings()}
        />
      )}

      {activeDrawer === "memory" && (
        <CopilotMemoryDrawer
          entries={state.memory}
          onRevoke={(id) => controller.revokeMemory(id)}
          onClearAll={() => controller.clearMemory()}
        />
      )}

      <div
        role="status"
        data-copilot-receipt-status={effectiveStatus}
        data-copilot-receipt-id={committedReceipt?.receiptId ?? ""}
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
          gap: "8px",
          padding: "5px 10px",
          borderBottom: `1px solid ${tone.border}`,
          background: tone.bg,
          color: tone.color,
          fontSize: "11px",
          fontWeight: 500,
          flexShrink: 0,
        }}
      >
        <span>{receiptLabel}</span>
        {state.canUndo && (
          <button
            type="button"
            data-copilot-action="undo"
            disabled={state.busy}
            onClick={() => void controller.undoLast().catch(() => {})}
            style={{
              ...iconBtnStyle,
              padding: "1px 6px",
              fontSize: "10px",
            }}
          >
            Undo
          </button>
        )}
      </div>

      {(state.modelSwitchNotice || state.warning || state.error) && (
        <div
          style={{
            display: "flex",
            flexDirection: "column",
            gap: "4px",
            padding: "6px 10px",
            borderBottom: `1px solid ${palette.border}`,
            background: palette.surface,
            flexShrink: 0,
          }}
        >
          {state.modelSwitchNotice && (
            <div
              data-copilot-model-notice="true"
              style={{ fontSize: "10px", color: palette.accent }}
            >
              {state.modelSwitchNotice}
            </div>
          )}
          {state.warning && (
            <div
              role="alert"
              data-copilot-warning="true"
              style={{ fontSize: "11px", color: palette.warn }}
            >
              {state.warning}
            </div>
          )}
          {state.error && (
            <div
              role="alert"
              data-copilot-error="true"
              style={{ fontSize: "11px", color: palette.danger }}
            >
              {state.error}
            </div>
          )}
        </div>
      )}

      <div ref={streamRef} data-copilot-stream="true" style={streamAreaStyle}>
        {state.messages.length === 0 && (
          <div
            data-copilot-empty-state="true"
            style={{
              display: "flex",
              flexDirection: "column",
              gap: "8px",
              padding: "12px 4px",
            }}
          >
            <div style={{ fontWeight: 600, fontSize: "12px" }}>
              How can I help with this {state.format.toUpperCase()} document?
            </div>
            <div style={{ fontSize: "11px", color: palette.inkSubtle }}>
              Try a starter prompt or type <code>/</code> for commands.
            </div>
            <div
              style={{ display: "flex", flexDirection: "column", gap: "6px" }}
            >
              {STARTER_PROMPTS.map((prompt) => (
                <button
                  key={prompt}
                  type="button"
                  data-copilot-starter="true"
                  disabled={state.busy}
                  onClick={() => {
                    if (prompt.toLowerCase().includes("deck")) {
                      submitDraft(`/deck ${prompt}`);
                    } else if (prompt.toLowerCase().includes("audit")) {
                      submitDraft("/audit");
                    } else {
                      submitDraft("/summarize");
                    }
                  }}
                  style={{
                    ...iconBtnStyle,
                    justifyContent: "flex-start",
                    textAlign: "left",
                    padding: "7px 9px",
                    color: palette.ink,
                  }}
                >
                  {prompt}
                </button>
              ))}
            </div>
          </div>
        )}

        {state.messages.map((message) => (
          <CopilotMessageItem
            key={message.id}
            message={message}
            currentRevision={state.revision}
            currentContentRevision={state.contentRevision}
            onCitationClick={(citation) => {
              void controller.jumpToCitation(citation).catch(() => {});
            }}
          />
        ))}

        {state.pendingCandidate &&
          state.pendingCandidate.status === "pending" && (
            <div data-copilot-candidate="true" style={cardStyle}>
              <div
                style={{
                  display: "flex",
                  justifyContent: "space-between",
                  alignItems: "center",
                  gap: "6px",
                }}
              >
                <strong style={{ fontSize: "11px" }}>
                  {state.pendingCandidate.label}
                </strong>
                <span
                  data-copilot-candidate-mode={state.pendingCandidate.mode}
                  style={{
                    fontSize: "10px",
                    padding: "1px 6px",
                    borderRadius: "999px",
                    background: palette.surface,
                    border: `1px solid ${palette.accentBorder}`,
                    color: palette.accent,
                    whiteSpace: "nowrap",
                  }}
                >
                  {state.pendingCandidate.mode === "tracked-revision"
                    ? "Tracked Revision"
                    : "Candidate Diff"}
                </span>
              </div>
              {state.pendingCandidate.diffSummary && (
                <div style={{ fontSize: "11px", color: palette.inkMuted }}>
                  {state.pendingCandidate.diffSummary}
                </div>
              )}
              <div
                data-copilot-candidate-diff="true"
                data-copilot-diff-source={state.pendingCandidate.diffSource}
                style={{
                  display: "flex",
                  flexDirection: "column",
                  gap: "3px",
                  padding: "6px 7px",
                  borderRadius: "6px",
                  background: palette.surface,
                  border: `1px solid ${palette.border}`,
                  fontSize: "10px",
                  color: palette.ink,
                }}
              >
                <div
                  style={{
                    display: "flex",
                    justifyContent: "space-between",
                    color: palette.inkMuted,
                    fontWeight: 500,
                  }}
                >
                  <span>
                    {state.pendingCandidate.diffSource === "engine-diff"
                      ? "Engine diff"
                      : state.pendingCandidate.diffSource === "command-preview"
                        ? "Command preview"
                        : "Unverified preview"}
                  </span>
                  <span>
                    {state.pendingCandidate.preview.appliedSteps} step(s)
                  </span>
                </div>
                {state.pendingCandidate.diffEntries.length === 0 ? (
                  <div style={{ color: palette.warn }}>
                    No structured change items returned by preview.
                  </div>
                ) : (
                  state.pendingCandidate.diffEntries.map((entry, idx) => (
                    <div
                      key={`${entry.operation}_${idx}`}
                      data-copilot-diff-entry="true"
                      style={{
                        display: "flex",
                        flexDirection: "column",
                        gap: "1px",
                        paddingTop: idx > 0 ? "3px" : 0,
                        borderTop:
                          idx > 0 ? `1px solid ${palette.border}` : "none",
                        wordBreak: "break-word",
                      }}
                    >
                      <span>{entry.detail}</span>
                      {(entry.target ||
                        entry.before !== undefined ||
                        entry.after !== undefined) && (
                        <span style={{ color: palette.inkMuted }}>
                          {entry.target ? `${entry.target} · ` : ""}
                          {entry.before !== undefined
                            ? `"${entry.before}" → `
                            : ""}
                          {entry.after !== undefined ? `"${entry.after}"` : ""}
                        </span>
                      )}
                    </div>
                  ))
                )}
                {state.pendingCandidate.diffTruncated && (
                  <div style={{ color: palette.inkSubtle }}>
                    Preview list truncated; review full document before
                    approving.
                  </div>
                )}
              </div>
              {state.pendingCandidate.trackingAuthor && (
                <div style={{ fontSize: "10px", color: palette.inkMuted }}>
                  Author: {state.pendingCandidate.trackingAuthor}
                </div>
              )}
              <div style={{ display: "flex", gap: "6px" }}>
                <button
                  type="button"
                  data-copilot-action="approve-candidate"
                  disabled={state.busy}
                  onClick={() =>
                    void controller.approveCandidate().catch(() => {})
                  }
                  style={primaryButtonStyle}
                >
                  Approve
                </button>
                <button
                  type="button"
                  data-copilot-action="reject-candidate"
                  disabled={state.busy}
                  onClick={() => controller.rejectCandidate()}
                  style={dangerButtonStyle}
                >
                  Reject
                </button>
              </div>
            </div>
          )}
      </div>

      {state.inlineSuggestion.visible && (
        <div
          data-copilot-inline-suggestion="true"
          style={{
            padding: "6px 10px",
            borderTop: `1px solid ${palette.accentBorder}`,
            background: palette.accentSoft,
            display: "flex",
            flexDirection: "column",
            gap: "4px",
            flexShrink: 0,
          }}
        >
          <div
            style={{
              fontSize: "11px",
              color: palette.inkMuted,
              fontStyle: "italic",
              wordBreak: "break-word",
            }}
          >
            {state.inlineSuggestion.text}
          </div>
          <div style={{ display: "flex", gap: "6px", alignItems: "center" }}>
            <button
              type="button"
              data-copilot-action="accept-suggestion"
              onClick={() => {
                const accepted = controller.acceptInlineSuggestion();
                if (accepted) {
                  setDraft((prev) => (prev ? `${prev} ${accepted}` : accepted));
                  textareaRef.current?.focus();
                }
              }}
              style={{ ...iconBtnStyle, color: palette.accent }}
            >
              Accept <span style={kbdStyle}>Tab</span>
            </button>
            <button
              type="button"
              data-copilot-action="dismiss-suggestion"
              onClick={() => {
                controller.dismissInlineSuggestion();
                onFocusEditor?.();
              }}
              style={iconBtnStyle}
            >
              Dismiss <span style={kbdStyle}>Esc</span>
            </button>
          </div>
        </div>
      )}

      {state.selection.trim().length > 0 && (
        <div
          data-copilot-selection-actions="true"
          style={{
            padding: "5px 10px 0",
            display: "flex",
            gap: "4px",
            flexWrap: "wrap",
            borderTop: `1px solid ${palette.border}`,
            flexShrink: 0,
          }}
        >
          {SELECTION_ACTIONS.map((action) => (
            <button
              key={action.id}
              type="button"
              data-copilot-selection-action={action.id}
              disabled={state.busy}
              onClick={() =>
                void controller.runSelectionAction(action.id).catch(() => {})
              }
              style={{
                ...iconBtnStyle,
                borderRadius: "999px",
                fontSize: "10px",
                padding: "2px 7px",
              }}
            >
              {action.label}
            </button>
          ))}
        </div>
      )}

      <div style={composerWrapStyle}>
        {slashMatches.length > 0 && (
          <div
            data-copilot-slash-menu="true"
            role="listbox"
            aria-label="Slash commands"
            style={{
              position: "absolute",
              left: "10px",
              right: "10px",
              bottom: "calc(100% + 4px)",
              background: palette.surface,
              border: `1px solid ${palette.borderStrong}`,
              borderRadius: "8px",
              boxShadow: "0 4px 12px rgba(15, 23, 42, 0.08)",
              overflow: "hidden",
              zIndex: 10,
            }}
          >
            {slashMatches.map((cmd) => (
              <button
                key={cmd.id}
                type="button"
                role="option"
                aria-selected="false"
                data-copilot-slash-option={cmd.id}
                onClick={() => applySlashCompletion(cmd)}
                style={{
                  appearance: "none",
                  width: "100%",
                  border: "none",
                  borderBottom: `1px solid ${palette.border}`,
                  background: palette.surface,
                  padding: "6px 8px",
                  display: "flex",
                  justifyContent: "space-between",
                  alignItems: "center",
                  gap: "8px",
                  textAlign: "left",
                  cursor: "pointer",
                  fontSize: "11px",
                  color: palette.ink,
                }}
              >
                <span>
                  <strong>{cmd.id}</strong>
                  {cmd.argHint ? ` ${cmd.argHint}` : ""}
                </span>
                <span style={{ color: palette.inkSubtle, fontSize: "10px" }}>
                  {cmd.description}
                </span>
              </button>
            ))}
          </div>
        )}

        <textarea
          ref={textareaRef}
          data-copilot-input="composer"
          rows={2}
          value={draft}
          placeholder="Ask Copilot or type / for commands..."
          onChange={(e) => setDraft(e.target.value)}
          onKeyDown={(e) => {
            const imeEvent = {
              key: e.key,
              keyCode: e.keyCode,
              isComposing: e.nativeEvent.isComposing,
              ctrlKey: e.ctrlKey,
              metaKey: e.metaKey,
              altKey: e.altKey,
              shiftKey: e.shiftKey,
              preventDefault: () => e.preventDefault(),
            };
            if (isImeComposingEvent(imeEvent)) {
              return;
            }
            const suggestionResult =
              controller.handleInlineSuggestionKeyDown(imeEvent);
            if (suggestionResult.handled) {
              if (suggestionResult.action === "accept") {
                setDraft((prev) =>
                  prev
                    ? `${prev} ${suggestionResult.text}`
                    : suggestionResult.text,
                );
              }
              return;
            }
            if (e.key === "Enter" && !e.shiftKey) {
              e.preventDefault();
              submitDraft();
            }
          }}
          style={{
            ...inputStyle,
            resize: "vertical",
            minHeight: "48px",
            fontFamily: "inherit",
          }}
        />

        <div
          style={{
            display: "flex",
            justifyContent: "space-between",
            alignItems: "center",
          }}
        >
          <span style={{ fontSize: "10px", color: palette.inkSubtle }}>
            {state.settings.toolMode} · max {state.settings.maxTurns} turns
          </span>
          <div style={{ display: "flex", gap: "6px" }}>
            {state.busy ? (
              <button
                type="button"
                data-copilot-action="stop"
                onClick={() => controller.abortActive("Stopped by user")}
                style={dangerButtonStyle}
              >
                Stop
              </button>
            ) : (
              <button
                type="button"
                data-copilot-action="send"
                disabled={!draft.trim()}
                onClick={() => submitDraft()}
                style={primaryButtonStyle}
              >
                Send
              </button>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}

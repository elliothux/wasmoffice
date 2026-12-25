import type {
  CopilotCitation,
  CopilotMessage,
  CopilotToolActivity,
} from "./controller-types.js";
import { CopilotDeckProgressCard } from "./deck-view.js";
import { assistantBubbleStyle, palette, userBubbleStyle } from "./styles.js";

function toolChipColors(state: CopilotToolActivity["state"]): {
  color: string;
  bg: string;
  border: string;
} {
  switch (state) {
    case "pending":
      return {
        color: palette.inkMuted,
        bg: palette.surfaceSubtle,
        border: palette.borderStrong,
      };
    case "running":
      return {
        color: palette.accent,
        bg: palette.accentSoft,
        border: palette.accentBorder,
      };
    case "error":
      return {
        color: palette.danger,
        bg: palette.dangerSoft,
        border: palette.dangerBorder,
      };
    default:
      return {
        color: palette.success,
        bg: palette.successSoft,
        border: palette.successBorder,
      };
  }
}

export function isCitationStale(
  citation: CopilotCitation,
  currentRevision: number,
  currentContentRevision?: string | undefined,
): boolean {
  if (citation.revision !== currentRevision) return true;
  if (
    citation.contentRevision !== undefined &&
    currentContentRevision !== undefined &&
    citation.contentRevision !== currentContentRevision
  ) {
    return true;
  }
  return false;
}

export interface CopilotMessageItemProps {
  readonly message: CopilotMessage;
  readonly currentRevision: number;
  readonly currentContentRevision?: string | undefined;
  readonly onCitationClick: (citation: CopilotCitation) => void;
}

export function CopilotMessageItem({
  message,
  currentRevision,
  currentContentRevision,
  onCitationClick,
}: CopilotMessageItemProps) {
  if (message.role === "user") {
    return (
      <div data-copilot-message="user" style={userBubbleStyle}>
        {message.scopeQuote && (
          <div
            data-copilot-scope-quote="true"
            style={{
              fontSize: "10px",
              color: palette.inkMuted,
              padding: "3px 6px",
              borderLeft: `2px solid ${palette.accent}`,
              background: palette.surface,
              borderRadius: "3px",
              overflow: "hidden",
              textOverflow: "ellipsis",
              whiteSpace: "nowrap",
            }}
            title={message.scopeQuote}
          >
            {message.scopeQuote}
          </div>
        )}
        <div style={{ whiteSpace: "pre-wrap" }}>{message.text}</div>
      </div>
    );
  }

  return (
    <div data-copilot-message="assistant" style={assistantBubbleStyle}>
      {message.tools.length > 0 && (
        <div style={{ display: "flex", gap: "4px", flexWrap: "wrap" }}>
          {message.tools.map((tool) => {
            const colors = toolChipColors(tool.state);
            return (
              <span
                key={tool.id}
                data-copilot-tool={tool.name}
                data-copilot-tool-state={tool.state}
                title={tool.error ?? tool.summary}
                style={{
                  fontSize: "10px",
                  padding: "1px 6px",
                  borderRadius: "999px",
                  color: colors.color,
                  background: colors.bg,
                  border: `1px solid ${colors.border}`,
                  fontWeight: 500,
                }}
              >
                {tool.state === "pending"
                  ? "○"
                  : tool.state === "running"
                    ? "…"
                    : tool.state === "error"
                      ? "!"
                      : "✓"}{" "}
                {tool.name}
              </span>
            );
          })}
        </div>
      )}

      {message.deckProgress && (
        <CopilotDeckProgressCard progress={message.deckProgress} />
      )}

      {(message.text.length > 0 || message.streaming) && (
        <div style={{ whiteSpace: "pre-wrap" }}>
          {message.text}
          {message.streaming && (
            <span
              aria-hidden="true"
              style={{
                display: "inline-block",
                marginLeft: "2px",
                width: "6px",
                height: "12px",
                background: palette.accent,
                verticalAlign: "text-bottom",
              }}
            />
          )}
        </div>
      )}

      {message.citations.length > 0 && (
        <div style={{ display: "flex", gap: "4px", flexWrap: "wrap" }}>
          {message.citations.map((citation) => {
            const stale = isCitationStale(
              citation,
              currentRevision,
              currentContentRevision,
            );
            return (
              <button
                key={citation.id}
                type="button"
                data-copilot-citation={citation.id}
                data-copilot-citation-stale={stale ? "true" : "false"}
                aria-disabled={stale}
                title={
                  stale
                    ? `Stale citation (rev ${citation.revision}, current rev ${currentRevision})`
                    : (citation.snippet ?? citation.label)
                }
                onClick={() => onCitationClick(citation)}
                style={{
                  appearance: "none",
                  fontSize: "10px",
                  padding: "2px 6px",
                  borderRadius: "999px",
                  border: `1px solid ${
                    stale ? palette.borderStrong : palette.accentBorder
                  }`,
                  background: stale ? palette.surfaceSubtle : palette.surface,
                  color: stale ? palette.inkSubtle : palette.accent,
                  textDecoration: stale ? "line-through" : "none",
                  cursor: stale ? "not-allowed" : "pointer",
                  opacity: stale ? 0.72 : 1,
                }}
              >
                {citation.label} · r{citation.revision}
              </button>
            );
          })}
        </div>
      )}

      {message.receipt?.committed === true && (
        <div
          data-copilot-message-receipt={message.receipt.receiptId}
          style={{
            fontSize: "10px",
            color: palette.success,
            display: "inline-flex",
            alignItems: "center",
            gap: "4px",
          }}
        >
          <span>receipt #{message.receipt.receiptId.slice(0, 8)}</span>
          <span>· rev {message.receipt.revision}</span>
        </div>
      )}

      {message.error && (
        <div
          role="alert"
          data-copilot-message-error="true"
          style={{
            padding: "5px 7px",
            borderRadius: "6px",
            fontSize: "11px",
            color: palette.danger,
            background: palette.dangerSoft,
            border: `1px solid ${palette.dangerBorder}`,
          }}
        >
          {message.error}
        </div>
      )}
    </div>
  );
}

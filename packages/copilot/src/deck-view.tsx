import type {
  CopilotDeckProgress,
  CopilotDeckStageStatus,
} from "./controller-types.js";
import { palette } from "./styles.js";

function stepColor(status: CopilotDeckStageStatus): string {
  switch (status) {
    case "done":
      return palette.success;
    case "running":
      return palette.accent;
    case "failed":
      return palette.danger;
    default:
      return palette.inkSubtle;
  }
}

function stepBg(status: CopilotDeckStageStatus): string {
  switch (status) {
    case "done":
      return palette.successSoft;
    case "running":
      return palette.accentSoft;
    case "failed":
      return palette.dangerSoft;
    default:
      return palette.surface;
  }
}

export function CopilotDeckProgressCard({
  progress,
}: {
  readonly progress: CopilotDeckProgress;
}) {
  return (
    <div
      data-copilot-deck-progress="true"
      style={{
        padding: "8px",
        borderRadius: "8px",
        border: `1px solid ${palette.border}`,
        background: palette.surface,
        display: "flex",
        flexDirection: "column",
        gap: "8px",
      }}
    >
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
          gap: "6px",
        }}
      >
        <strong style={{ fontSize: "11px" }}>Deck Progress</strong>
        <span
          style={{
            fontSize: "10px",
            color: palette.inkSubtle,
            overflow: "hidden",
            textOverflow: "ellipsis",
            whiteSpace: "nowrap",
            maxWidth: "160px",
          }}
        >
          {progress.topic}
        </span>
      </div>

      <div
        style={{
          display: "flex",
          gap: "4px",
          flexWrap: "wrap",
        }}
      >
        {progress.steps.map((step, index) => (
          <div
            key={step.id}
            data-copilot-deck-step={step.id}
            data-copilot-deck-step-status={step.status}
            title={step.detail ?? step.label}
            style={{
              flex: "1 1 0",
              minWidth: "44px",
              textAlign: "center",
              padding: "3px 4px",
              borderRadius: "5px",
              fontSize: "10px",
              fontWeight: step.status === "running" ? 700 : 500,
              color: stepColor(step.status),
              background: stepBg(step.status),
              border: `1px solid ${stepColor(step.status)}33`,
            }}
          >
            {index + 1}. {step.label}
          </div>
        ))}
      </div>

      {progress.thumbnails.length > 0 && (
        <div
          data-copilot-deck-thumbnails="true"
          style={{
            display: "grid",
            gridTemplateColumns: "repeat(auto-fill, minmax(76px, 1fr))",
            gap: "6px",
          }}
        >
          {progress.thumbnails.map((thumb) => {
            const borderColor =
              thumb.status === "ready"
                ? palette.successBorder
                : thumb.status === "warning"
                  ? palette.warnBorder
                  : thumb.status === "failed"
                    ? palette.dangerBorder
                    : palette.border;
            return (
              <div
                key={thumb.pageNumber}
                data-copilot-slide-thumb={thumb.pageNumber}
                data-copilot-slide-status={thumb.status}
                style={{
                  border: `1px solid ${borderColor}`,
                  borderRadius: "6px",
                  overflow: "hidden",
                  background: palette.surfaceMuted,
                  display: "flex",
                  flexDirection: "column",
                }}
              >
                <div
                  style={{
                    height: "44px",
                    display: "flex",
                    alignItems: "center",
                    justifyContent: "center",
                    background: palette.surface,
                    position: "relative",
                    padding: "4px",
                  }}
                >
                  {thumb.previewDataUrl ? (
                    <img
                      src={thumb.previewDataUrl}
                      alt={`Slide #${thumb.pageNumber}: ${thumb.title}`}
                      style={{
                        maxWidth: "100%",
                        maxHeight: "100%",
                        objectFit: "contain",
                      }}
                    />
                  ) : (
                    <span
                      style={{
                        fontSize: "10px",
                        fontWeight: 700,
                        color: palette.inkSubtle,
                      }}
                    >
                      #{thumb.pageNumber}
                    </span>
                  )}
                  <span
                    style={{
                      position: "absolute",
                      top: "2px",
                      left: "3px",
                      fontSize: "9px",
                      fontWeight: 700,
                      padding: "0 3px",
                      borderRadius: "3px",
                      background: `${palette.ink}cc`,
                      color: "#ffffff",
                    }}
                  >
                    #{thumb.pageNumber}
                  </span>
                </div>
                <div
                  style={{
                    padding: "2px 4px",
                    fontSize: "9px",
                    color: palette.inkMuted,
                    overflow: "hidden",
                    textOverflow: "ellipsis",
                    whiteSpace: "nowrap",
                  }}
                  title={thumb.title}
                >
                  {thumb.title}
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

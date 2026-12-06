import { pptxReason } from "../web/presentation-messages.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { PptxDash } from "../web/pptx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { Icon } from "@open-document/ui/icons";

export function PptxDashFields({
  controller,
  state,
  editor,
  value,
  reason = "",
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  value: PptxDash | "custom" | "mixed" | null;
  reason?: string;
}) {
  const t = messages(state.locale);
  const dash = value ?? "mixed";
  const busy = state.saving || editor.pendingDocumentCommands > 0;
  const commit = (next: PptxDash | null) => {
    if (reason || state.saving || editor.pendingDocumentCommands > 0) return;
    controller.run(() =>
      editor.editObjects({ action: "strokeDash", dash: next }),
    );
  };
  const dashes = [
    ["solid", t.dashSolid],
    ["dash", t.dashRegular],
    ["dashDot", t.dashDot],
    ["dot", t.dashDotted],
    ["lgDash", t.dashLong],
    ["lgDashDot", t.dashLongDot],
    ["lgDashDotDot", t.dashLongDotDot],
    ["sysDash", t.dashSystem],
    ["sysDashDot", t.dashSystemDot],
    ["sysDashDotDot", t.dashSystemDotDot],
    ["sysDot", t.dashSystemDotted],
  ] as const;
  return (
    <fieldset disabled={!!reason}>
      <legend>
        <Icon name="pen" />
        {t.shapeLineDash}
      </legend>
      <div>
        <label>
          {t.shapeLineDash}
          <select
            aria-label={t.shapeLineDash}
            aria-disabled={busy || undefined}
            value={dash}
            onChange={(event) => {
              const option = dashes.find(
                ([value]) => value === event.currentTarget.value,
              );
              if (option) commit(option[0]);
            }}
          >
            {dash === "custom" && (
              <option value="custom" disabled>
                {t.dashCustom}
              </option>
            )}
            {dash === "mixed" && (
              <option value="mixed" disabled>
                {t.mixed}
              </option>
            )}
            {dashes.map(([value, label]) => (
              <option key={value} value={value}>
                {label}
              </option>
            ))}
          </select>
        </label>
        <button
          type="button"
          aria-disabled={busy || undefined}
          onClick={() => commit(null)}
        >
          <Icon name="undo" />
          {t.resetLineDash}
        </button>
      </div>
      {reason && <p>{pptxReason(state.locale, reason)}</p>}
    </fieldset>
  );
}

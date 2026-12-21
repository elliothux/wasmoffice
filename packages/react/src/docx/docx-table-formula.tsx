import { useEffect, useState } from "react";
import { messages } from "@wasmoffice/ui/messages";
import type { DocxPanelProps } from "./docx-format.js";

export function DocxTableFormula({
  controller,
  state,
  editor,
  disabled,
}: DocxPanelProps) {
  const t = messages(state.locale);
  const { documentId, revision, data, composition } = editor.getSnapshot();
  const selection = data.selection;
  const target = JSON.stringify([documentId, revision, selection]);
  const [draft, setDraft] = useState<{
    target: string;
    value: string;
    existing: boolean;
    reason: string;
  }>();
  useEffect(() => {
    if (!selection || composition || disabled) return;
    let active = true;
    void editor.tables.tableFormula().then(
      ({ instruction, reason }) => {
        if (active)
          setDraft({
            target,
            value: instruction ?? "=SUM(ABOVE)",
            existing: instruction !== null,
            reason,
          });
      },
      (error: unknown) => {
        if (active)
          setDraft({
            target,
            value: "",
            existing: false,
            reason: String(error),
          });
      },
    );
    return () => {
      active = false;
    };
  }, [editor, target, selection, composition, disabled]);
  if (!draft || draft.target !== target || disabled) return null;
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        const commandTarget = controller.commands.captureTarget();
        if (!commandTarget) return;
        controller.run(() =>
          editor.tables.setTableFormula(draft.value, () =>
            controller.commands.assertTarget(commandTarget),
          ),
        );
      }}
    >
      <fieldset disabled={!!composition || !!draft.reason}>
        <label>
          {t.docxTableFormula}
          <input
            required
            maxLength={256}
            value={draft.value}
            onChange={(event) =>
              setDraft({ ...draft, value: event.currentTarget.value })
            }
          />
        </label>
        <button type="submit" disabled={!draft.value.trim().startsWith("=")}>
          {draft.existing ? t.docxTableFormulaUpdate : t.docxTableFormulaInsert}
        </button>
      </fieldset>
      {draft.reason && <p>{draft.reason}</p>}
    </form>
  );
}

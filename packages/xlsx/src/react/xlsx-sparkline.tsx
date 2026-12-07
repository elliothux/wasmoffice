import { useTargetDraftState } from "@open-document/ui/target-draft";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import type { XlsxSparklineKind } from "../web/xlsx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { xlsxSparklineSourceUnits } from "@open-document/wasm/engine-source";
import { Icon } from "@open-document/ui/icons";
import { xlsxMessage } from "./xlsx-message.js";

export function XlsxSparkline({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: SpreadsheetEditor;
  disabled: boolean;
}) {
  const t = messages(state.locale);
  const query = editor.currentState;
  const cell = query.selection.address;
  const current = query.sparklines.items.find((item) => item.cell === cell);
  const [source, setSource] = useTargetDraftState("", current?.source ?? "");
  const [kind, setKind] = useTargetDraftState<XlsxSparklineKind>(
    "",
    current?.kind ?? "line",
  );
  const blocked =
    disabled || !!query.sparklines.readOnlyReason || cell.includes(":");
  const apply = (source: string | null) =>
    controller.run(() =>
      editor.objects.editSheet({ action: "sparkline", cell, source, kind }),
    );
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        apply(source);
      }}
    >
      <fieldset disabled={blocked}>
        <legend>
          <Icon name="chart" />
          {t.sparklines}
        </legend>
        <p>{t.sparklineHint}</p>
        <label>
          {t.sparklineSource}
          <input
            aria-label={t.sparklineSource}
            value={source}
            maxLength={xlsxSparklineSourceUnits}
            onChange={(event) => setSource(event.currentTarget.value)}
          />
        </label>
        <label>
          {t.sparklineType}
          <select
            aria-label={t.sparklineType}
            value={kind}
            onChange={(event) => {
              const value = event.currentTarget.value;
              if (value === "line" || value === "column" || value === "winLoss")
                setKind(value);
            }}
          >
            <option value="line">{t.sparklineLine}</option>
            <option value="column">{t.sparklineColumn}</option>
            <option value="winLoss">{t.sparklineWinLoss}</option>
          </select>
        </label>
        <button type="submit" disabled={!source}>
          <Icon name="check" />
          {t.sparklineApply}
        </button>
        <button type="button" disabled={!current} onClick={() => apply(null)}>
          <Icon name="trash" />
          {t.sparklineRemove}
        </button>
      </fieldset>
      {query.sparklines.readOnlyReason && (
        <p>{xlsxMessage(state.locale, query.sparklines.readOnlyReason)}</p>
      )}
    </form>
  );
}

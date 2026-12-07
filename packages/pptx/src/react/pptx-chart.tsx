import { useTargetDraftState } from "@open-document/ui/target-draft";
import { pptxReason } from "../web/presentation-messages.js";
import { ChartFields, initialChart } from "@open-document/ui/chart-fields";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { PptxChart } from "../web/pptx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { Icon } from "@open-document/ui/icons";

export function PptxCharts({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
}) {
  const t = messages(state.locale),
    query = editor.query;
  const selected =
    query.selection.objects.length === 1
      ? query.objects.find((object) => object.id === query.selection.object)
      : undefined;
  const chart = selected?.chart;
  const fill = !chart && selected?.chartFillReason === "";
  const [draft, setDraft] = useTargetDraftState<PptxChart>(
    `${query.slide}:${selected?.id ?? ""}`,
    chart ?? initialChart,
  );
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        controller.run(() =>
          editor.editObjects(
            chart
              ? { action: "chartData", ...draft }
              : fill
                ? { action: "fillChart", ...draft }
                : {
                    action: "insertChart",
                    ...draft,
                    x: 72,
                    y: 72,
                    width: 480,
                    height: 300,
                  },
          ),
        );
      }}
    >
      <fieldset
        disabled={
          disabled ||
          !!query.readOnlyReason ||
          (!!chart && !!selected?.chartDataReason)
        }
      >
        <legend>
          <Icon name="chart" />
          {t.chart}
        </legend>
        <ChartFields draft={draft} setDraft={setDraft} t={t} />
        <button type="submit" disabled={!draft.data}>
          {chart ? t.chartApply : fill ? t.chartFill : t.chartInsert}
        </button>
        {chart && selected?.chartDataReason && (
          <p>{pptxReason(state.locale, selected.chartDataReason)}</p>
        )}
      </fieldset>
    </form>
  );
}

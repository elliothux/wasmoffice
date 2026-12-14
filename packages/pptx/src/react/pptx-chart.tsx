import { useTargetDraftState } from "@wasmoffice/ui/target-draft";
import { pptxReason } from "../web/presentation-messages.js";
import { ChartFields, initialChart } from "@wasmoffice/ui/chart-fields";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { PptxChart } from "../web/pptx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";
import { useState } from "react";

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
    <>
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
      {chart && selected?.chartWorkbookReason === "" && (
        <PptxChartWorkbook
          key={selected.id}
          controller={controller}
          state={state}
          editor={editor}
          disabled={disabled || !!query.readOnlyReason}
        />
      )}
    </>
  );
}

function PptxChartWorkbook({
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
  const zh = state.locale === "zh-CN";
  const [sheet, setSheet] = useState("Sheet1");
  const [cell, setCell] = useState("");
  const [value, setValue] = useState("");
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        controller.run(() =>
          editor.editObjects({
            action: "chartWorkbook",
            sheet,
            range: cell.trim().toUpperCase(),
            values: [[value]],
          }),
        );
      }}
    >
      <fieldset disabled={disabled}>
        <legend>
          {zh ? "\u5185\u5D4C\u5DE5\u4F5C\u7C3F" : "Embedded workbook"}
        </legend>
        <label>
          {zh ? "\u5DE5\u4F5C\u8868\u540D\u79F0" : "Worksheet name"}
          <input
            required
            maxLength={31}
            value={sheet}
            onChange={(event) => setSheet(event.currentTarget.value)}
          />
        </label>
        <label>
          {zh ? "\u5355\u5143\u683C" : "Cell"}
          <input
            required
            maxLength={10}
            placeholder="B2"
            value={cell}
            onChange={(event) => setCell(event.currentTarget.value)}
          />
        </label>
        <label>
          {zh ? "\u65B0\u503C\u6216\u516C\u5F0F" : "New value or formula"}
          <input
            value={value}
            onChange={(event) => setValue(event.currentTarget.value)}
          />
        </label>
        <button type="submit">
          {zh ? "\u66F4\u65B0\u5DE5\u4F5C\u7C3F" : "Update workbook"}
        </button>
      </fieldset>
    </form>
  );
}

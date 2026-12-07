import type { ChartSettings } from "@open-document/wasm/abi/chart";
import { useId, type ReactNode } from "react";
import type { messages } from "./messages.js";
export const initialChart: ChartSettings = {
  kind: "column",
  title: "Chart",
  data: "Category\tSeries 1\tSeries 2\nA\t10\t20\nB\t15\t5",
};
export function ChartFields({
  draft,
  setDraft,
  t,
  children,
}: {
  draft: ChartSettings;
  setDraft(value: ChartSettings): void;
  t: ReturnType<typeof messages>;
  children?: ReactNode;
}) {
  const id = useId();
  const holeSize = draft.holeSize ?? 75;
  return (
    <>
      <label>
        <span id={`${id}-legend`}>{t.chartLegend}</span>
        <select
          aria-labelledby={`${id}-legend`}
          value={
            draft.legend ??
            (["pie", "doughnut"].includes(draft.kind) ? "right" : "bottom")
          }
          onChange={(event) => {
            const legend = event.currentTarget.value;
            if (
              legend === "none" ||
              legend === "top" ||
              legend === "bottom" ||
              legend === "left" ||
              legend === "right"
            )
              setDraft({ ...draft, legend });
          }}
        >
          <option value="none">{t.chartLegendNone}</option>
          <option value="top">{t.chartLegendTop}</option>
          <option value="bottom">{t.chartLegendBottom}</option>
          <option value="left">{t.chartLegendLeft}</option>
          <option value="right">{t.chartLegendRight}</option>
        </select>
      </label>
      <label>
        <span id={`${id}-kind`}>{t.chartKind}</span>
        <select
          aria-labelledby={`${id}-kind`}
          value={draft.kind}
          onChange={(event) => {
            const kind = event.currentTarget.value;
            if (
              kind === "column" ||
              kind === "bar" ||
              kind === "stackedColumn" ||
              kind === "stackedBar" ||
              kind === "percentStackedColumn" ||
              kind === "percentStackedBar" ||
              kind === "line" ||
              kind === "stackedLine" ||
              kind === "percentStackedLine" ||
              kind === "area" ||
              kind === "stackedArea" ||
              kind === "percentStackedArea" ||
              kind === "scatter" ||
              kind === "radar" ||
              kind === "doughnut" ||
              kind === "pie"
            ) {
              const { holeSize: _holeSize, ...settings } = draft;
              setDraft(
                kind === "doughnut"
                  ? { ...settings, kind, holeSize: draft.holeSize ?? 75 }
                  : { ...settings, kind },
              );
            }
          }}
        >
          <option value="column">{t.chartColumn}</option>
          <option value="bar">{t.chartBar}</option>
          <option value="stackedColumn">{t.chartStackedColumn}</option>
          <option value="stackedBar">{t.chartStackedBar}</option>
          <option value="percentStackedColumn">
            {t.chartPercentStackedColumn}
          </option>
          <option value="percentStackedBar">{t.chartPercentStackedBar}</option>
          <option value="line">{t.chartLine}</option>
          <option value="stackedLine">{t.chartStackedLine}</option>
          <option value="percentStackedLine">
            {t.chartPercentStackedLine}
          </option>
          <option value="pie">{t.chartPie}</option>
          <option value="doughnut">{t.chartDoughnut}</option>
          <option value="area">{t.chartArea}</option>
          <option value="stackedArea">{t.chartStackedArea}</option>
          <option value="percentStackedArea">
            {t.chartPercentStackedArea}
          </option>
          <option value="scatter">{t.chartScatter}</option>
          <option value="radar">{t.chartRadar}</option>
        </select>
      </label>
      {draft.kind === "doughnut" && (
        <label>
          {t.chartHoleSize}
          <input
            type="number"
            min={10}
            max={90}
            step={1}
            required
            value={Number.isFinite(holeSize) ? holeSize : ""}
            onChange={(event) =>
              setDraft({
                ...draft,
                holeSize: event.currentTarget.valueAsNumber,
              })
            }
          />
        </label>
      )}
      <label>
        {t.chartTitle}
        <input
          maxLength={256}
          value={draft.title}
          onChange={(event) =>
            setDraft({ ...draft, title: event.currentTarget.value })
          }
        />
      </label>
      {children ?? (
        <>
          <label>
            <span id={`${id}-data`}>{t.chartData}</span>
            <textarea
              aria-labelledby={`${id}-data`}
              maxLength={65536}
              rows={6}
              value={draft.data}
              onChange={(event) =>
                setDraft({ ...draft, data: event.currentTarget.value })
              }
            />
          </label>
          <p>{t.chartDataHint}</p>
        </>
      )}
      {draft.kind === "pie" && <p>{t.chartPieHint}</p>}
      {draft.kind === "doughnut" && <p>{t.chartDoughnutHint}</p>}
      {draft.kind === "scatter" && <p>{t.chartScatterHint}</p>}
    </>
  );
}

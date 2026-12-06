import {
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  type RefObject,
} from "react";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import {
  xlsxChartKinds,
  type XlsxChart,
  type XlsxCharts as Catalog,
  type XlsxChartSettings,
} from "../web/xlsx.js";
import type { ChartSettings } from "@open-document/wasm/abi/chart";
import type { EditorController, UiSnapshot } from "./context.js";
import { ChartFields } from "@open-document/ui/chart-fields";
import { EditorColorPalette } from "@open-document/ui/color-palette";
import {
  CommandUnavailable,
  type CommandTarget,
} from "@open-document/ui/commands";
import { xlsxMessage } from "./xlsx-message.js";
import { messages } from "@open-document/ui/messages";
import {
  xlsxChartReferenceUnits,
  xlsxDrawingDescriptionUnits,
  xlsxDrawingNameUnits,
} from "@open-document/wasm/engine-source";
import { Icon } from "@open-document/ui/icons";

const pointColorKinds: readonly XlsxChart["kind"][] = [
  "column",
  "bar",
  "stackedColumn",
  "stackedBar",
  "percentStackedColumn",
  "percentStackedBar",
];

function XlsxChartColors({
  chart,
  sheet,
  revision,
  disabled,
  stale,
  t,
  portal,
  editor,
  controller,
  seriesSelection,
  handledSelection,
}: {
  chart: XlsxChart;
  sheet: string;
  revision: number;
  disabled: boolean;
  stale: boolean;
  t: ReturnType<typeof messages>;
  portal: HTMLElement;
  editor: SpreadsheetEditor;
  controller: EditorController;
  seriesSelection: Promise<unknown> | undefined;
  handledSelection: RefObject<Promise<unknown> | undefined>;
}) {
  const [selectedSeries, setSeries] = useState(0);
  const [selectedPoint, setPoint] = useState<number | null>(null);
  const circular = chart.kind === "pie" || chart.kind === "doughnut";
  const seriesCount = chart.seriesLabels.length;
  const series = circular || selectedSeries >= seriesCount ? 0 : selectedSeries;
  useLayoutEffect(() => {
    if (!seriesSelection || circular) return;
    let current = true;
    void seriesSelection.then((index) => {
      if (!current || handledSelection.current === seriesSelection) return;
      handledSelection.current = seriesSelection;
      if (
        typeof index !== "number" ||
        !Number.isInteger(index) ||
        index < 0 ||
        index >= seriesCount ||
        index === series
      )
        return;
      setSeries(index);
      setPoint(null);
    });
    return () => {
      current = false;
    };
  }, [circular, handledSelection, series, seriesCount, seriesSelection]);
  const supportsPoints = circular || pointColorKinds.includes(chart.kind);
  const count = circular
    ? Math.max(0, ...chart.pointCounts)
    : (chart.pointCounts[series] ?? 0);
  const point =
    supportsPoints && selectedPoint !== null && selectedPoint < count
      ? selectedPoint
      : circular
        ? 0
        : null;
  const color =
    (point === null
      ? undefined
      : chart.pointColors.find(
          (item) => item.series === series && item.point === point,
        )?.color) ?? chart.seriesColors[series];
  const label = circular
    ? t.chartColorSliceValue
    : point === null
      ? t.chartColorSeriesValue
      : t.chartColorPointValue;
  const scope = JSON.stringify([chart.id, series, point]);
  const liveScope = useRef<string>(undefined);
  useLayoutEffect(() => {
    liveScope.current = scope;
    return () => {
      liveScope.current = undefined;
    };
  }, [scope]);
  const isCurrent = () =>
    liveScope.current === scope &&
    controller.getUiSnapshot().mode === "edit" &&
    controller.getUiSnapshot().file?.editor === editor &&
    editor.currentState.sheet === sheet &&
    editor.currentState.revision === revision;
  const captureTarget = () =>
    !disabled && !stale && isCurrent()
      ? controller.commands.captureTarget()
      : undefined;
  const commit = (color: string | null, target: CommandTarget) =>
    controller.run(() =>
      editor.objects.setChartColor(chart.id, series, point, color, () => {
        controller.commands.assertTarget(target);
        if (!isCurrent())
          throw new CommandUnavailable("target-changed", t.targetChanged);
      }),
    );
  return (
    <fieldset disabled={disabled}>
      <legend>{t.chartColors}</legend>
      {!circular && (
        <label>
          {t.chartColorSeries}
          <select
            value={series}
            onChange={(event) => {
              handledSelection.current = seriesSelection;
              setSeries(Number(event.currentTarget.value));
              setPoint(null);
            }}
          >
            {chart.seriesLabels.map((name, index) => (
              <option key={index} value={index}>
                {name || index + 1}
              </option>
            ))}
          </select>
        </label>
      )}
      {supportsPoints && (
        <label>
          {circular ? t.chartColorSlice : t.chartColorPoint}
          <select
            value={point ?? ""}
            disabled={!count}
            onChange={(event) => {
              handledSelection.current = seriesSelection;
              const value = event.currentTarget.value;
              setPoint(value === "" ? null : Number(value));
            }}
          >
            {!circular && <option value="">{t.chartColorEntireSeries}</option>}
            {Array.from({ length: count }, (_, index) => (
              <option key={index} value={index}>
                {chart.pointLabels[index] || index + 1}
              </option>
            ))}
          </select>
        </label>
      )}
      {color !== undefined && (
        <>
          <EditorColorPalette
            key={scope}
            commands={{ captureTarget }}
            label={label}
            custom={t.customColor}
            mixed={t.mixed}
            value={color}
            disabled={disabled}
            portal={portal}
            apply={commit}
          />
          <button
            type="button"
            aria-disabled={stale || undefined}
            onClick={() => {
              const target = captureTarget();
              if (target) commit(null, target);
            }}
          >
            {t.chartColorDefault}
          </button>
        </>
      )}
    </fieldset>
  );
}

function chartDraftSource(chart: XlsxChart | undefined): string | undefined {
  if (chart)
    return JSON.stringify({
      ...chart,
      seriesColors: undefined,
      pointColors: undefined,
    });
}

function settings(value: XlsxChart): XlsxChartSettings {
  if (value.kind === "bubble" || value.kind === "surface")
    throw new Error("Native chart source rewriting requires support");
  return {
    kind: value.kind,
    title: value.title,
    label: value.label,
    legend: value.legend,
    holeSize: value.holeSize,
    categories: value.categories,
    names: value.names,
    values: value.values,
  };
}

export function XlsxCharts({
  controller,
  state,
  editor,
  disabled,
  targetId,
  portal,
  seriesSelection,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: SpreadsheetEditor;
  disabled: boolean;
  targetId?: string;
  portal?: HTMLElement | undefined;
  seriesSelection?: Promise<unknown> | undefined;
}) {
  const handledSelection = useRef<Promise<unknown>>(undefined);
  const t = messages(state.locale);
  const [range, setRange] = useState("");
  const [kind, setKind] = useState<XlsxChartSettings["kind"]>("column");
  const [title, setTitle] = useState(t.chart);
  const [size, setSize] = useState({ width: 480, height: 300 });
  const [{ catalog, draft }, setView] = useState<{
    catalog: Catalog | undefined;
    draft: XlsxChart | undefined;
  }>({ catalog: undefined, draft: undefined });
  const setDraft = (draft: XlsxChart | undefined) =>
    setView((current) => ({ ...current, draft }));
  const revision = state.document?.revision;
  const sheet = editor.currentState.sheet;
  const loaded = catalog !== undefined;
  const stale = catalog?.revision !== revision || catalog?.sheet !== sheet;
  useEffect(() => {
    if ((!targetId && !loaded) || !stale) return;
    let current = true;
    controller.run(async () => {
      const value = await editor.objects.charts();
      if (!current || value.sheet !== sheet || value.revision !== revision)
        return;
      setView(({ catalog, draft }) => {
        const id = targetId ?? draft?.id;
        const chart =
          value.items.find((item) => item.id === id) ??
          (targetId ? undefined : value.items[0]);
        const previous = catalog?.items.find((item) => item.id === chart?.id);
        return {
          catalog: value,
          draft:
            catalog?.sheet === value.sheet &&
            draft?.id === chart?.id &&
            chartDraftSource(previous) === chartDraftSource(chart)
              ? draft
              : chart,
        };
      });
    });
    return () => {
      current = false;
    };
  }, [controller, editor, loaded, revision, sheet, stale, targetId]);
  const load = async (last = false) => {
    if (targetId) return;
    const value = await editor.objects.charts();
    if (
      value.sheet !== editor.currentState.sheet ||
      value.revision !== editor.currentState.revision
    )
      return;
    setView(({ draft }) => ({
      catalog: value,
      draft:
        (last
          ? value.items.at(-1)
          : value.items.find((item) => item.id === draft?.id)) ??
        value.items[0],
    }));
  };
  const colorTarget = catalog?.items.find((item) => item.id === draft?.id);
  const names = {
    column: t.chartColumn,
    bar: t.chartBar,
    stackedColumn: t.chartStackedColumn,
    stackedBar: t.chartStackedBar,
    percentStackedColumn: t.chartPercentStackedColumn,
    percentStackedBar: t.chartPercentStackedBar,
    line: t.chartLine,
    stackedLine: t.chartStackedLine,
    percentStackedLine: t.chartPercentStackedLine,
    pie: t.chartPie,
    area: t.chartArea,
    stackedArea: t.chartStackedArea,
    percentStackedArea: t.chartPercentStackedArea,
    scatter: t.chartScatter,
    radar: t.chartRadar,
    doughnut: t.chartDoughnut,
  };
  const appearance: ChartSettings | undefined =
    draft && draft.kind !== "bubble" && draft.kind !== "surface"
      ? {
          kind: draft.kind,
          title: draft.title,
          data: draft.data,
          legend: draft.legend,
          ...(draft.holeSize === null ? {} : { holeSize: draft.holeSize }),
        }
      : undefined;
  return (
    <section aria-label={t.worksheetCharts}>
      <h3>
        <Icon name="chart" />
        {t.worksheetCharts}
      </h3>
      {!targetId && (
        <>
          <p>{t.chartRangeHint}</p>
          <form
            onSubmit={(event) => {
              event.preventDefault();
              controller.run(async () => {
                await editor.objects.insertChartRange(
                  range || editor.currentState.selection.address,
                  kind,
                  title,
                  size.width,
                  size.height,
                );
                await load(true);
              });
            }}
          >
            <fieldset disabled={disabled}>
              <legend>
                <Icon name="chart" />
                {t.chartInsert}
              </legend>
              <label>
                {t.cellRange}
                <input
                  aria-label={t.cellRange}
                  value={range}
                  placeholder={editor.currentState.selection.address}
                  maxLength={256}
                  onChange={(event) => setRange(event.currentTarget.value)}
                />
              </label>
              <button
                type="button"
                onClick={() => setRange(editor.currentState.selection.address)}
              >
                <Icon name="plus" />
                {t.nameFromSelection}
              </button>
              <label>
                {t.chartKind}
                <select
                  aria-label={t.chartKind}
                  value={kind}
                  onChange={(event) => {
                    const next = xlsxChartKinds.find(
                      (kind) => kind === event.currentTarget.value,
                    );
                    if (next) setKind(next);
                  }}
                >
                  {xlsxChartKinds.map((kind) => (
                    <option key={kind} value={kind}>
                      {names[kind]}
                    </option>
                  ))}
                </select>
              </label>
              <label>
                {t.chartTitle}
                <input
                  value={title}
                  maxLength={256}
                  onChange={(event) => setTitle(event.currentTarget.value)}
                />
              </label>
              {(
                [
                  ["width", t.objectWidth],
                  ["height", t.objectHeight],
                ] as const
              ).map(([key, label]) => (
                <label key={key}>
                  {label}
                  <input
                    type="number"
                    min={key === "width" ? 180 : 150}
                    max={14400}
                    required
                    value={Number.isFinite(size[key]) ? size[key] : ""}
                    onChange={(event) =>
                      setSize({
                        ...size,
                        [key]: event.currentTarget.valueAsNumber,
                      })
                    }
                  />
                </label>
              ))}
              <button type="submit">
                <Icon name="plus" />
                {t.chartInsert}
              </button>
            </fieldset>
          </form>
          <button
            type="button"
            disabled={disabled}
            onClick={() => controller.run(() => load())}
          >
            <Icon name="refresh" />
            {t.chartLoad}
          </button>
        </>
      )}
      {catalog?.reason && <p>{xlsxMessage(state.locale, catalog.reason)}</p>}
      {targetId && catalog && !draft && !catalog.reason && (
        <p>{t.worksheetChartMissing}</p>
      )}
      {!targetId && !!catalog?.items.length && (
        <label>
          {t.chartChoose}
          <select
            aria-label={t.chartChoose}
            value={draft?.id ?? ""}
            onChange={(event) =>
              setDraft(
                catalog.items.find(
                  (item) => item.id === event.currentTarget.value,
                ),
              )
            }
          >
            {catalog.items.map((item) => (
              <option key={item.id} value={item.id}>
                {item.name}
              </option>
            ))}
          </select>
        </label>
      )}
      {draft && (
        <>
          {draft.nativeFormat && <p>{t.chartNativeData}</p>}
          {!draft.nativeFormat && draft.bindingReason && (
            <p>{t.chartCachedSource}</p>
          )}
          {portal &&
            catalog &&
            colorTarget &&
            !colorTarget.nativeFormat &&
            colorTarget.kind !== "bubble" &&
            colorTarget.kind !== "surface" && (
              <XlsxChartColors
                key={JSON.stringify([
                  catalog.sheet,
                  colorTarget.id,
                  colorTarget.kind,
                ])}
                chart={colorTarget}
                sheet={catalog.sheet}
                revision={catalog.revision}
                disabled={disabled || !!catalog.reason}
                stale={stale}
                t={t}
                portal={portal}
                editor={editor}
                controller={controller}
                seriesSelection={seriesSelection}
                handledSelection={handledSelection}
              />
            )}
          {appearance && (
            <form
              onSubmit={(event) => {
                event.preventDefault();
                controller.run(async () => {
                  await editor.objects.setChart(draft.id, settings(draft));
                  await load();
                });
              }}
            >
              <fieldset
                disabled={
                  disabled || stale || !!catalog?.reason || draft.nativeFormat
                }
              >
                <legend>
                  <Icon name="chart" />
                  {t.chartApply}
                </legend>
                <ChartFields
                  draft={appearance}
                  t={t}
                  setDraft={(value) =>
                    setDraft({
                      ...draft,
                      kind: value.kind,
                      title: value.title,
                      legend: value.legend ?? "bottom",
                      holeSize: value.holeSize ?? null,
                    })
                  }
                >
                  <label>
                    {t.chartAxisLabel}
                    <input
                      maxLength={256}
                      value={draft.label}
                      onChange={(event) =>
                        setDraft({ ...draft, label: event.currentTarget.value })
                      }
                    />
                  </label>
                  <label>
                    {t.chartCategorySource}
                    <input
                      required
                      maxLength={xlsxChartReferenceUnits}
                      value={draft.categories}
                      onChange={(event) =>
                        setDraft({
                          ...draft,
                          categories: event.currentTarget.value,
                        })
                      }
                    />
                  </label>
                  {(
                    [
                      ["names", t.chartNameSources],
                      ["values", t.chartValueSources],
                    ] as const
                  ).map(([key, label]) => (
                    <label key={key}>
                      {label}
                      <textarea
                        aria-label={label}
                        required
                        rows={3}
                        maxLength={8199}
                        value={draft[key].join("\n")}
                        onChange={(event) =>
                          setDraft({
                            ...draft,
                            [key]: event.currentTarget.value.split("\n"),
                          })
                        }
                      />
                    </label>
                  ))}
                  <label>
                    {t.chartData}
                    <textarea
                      aria-label={t.chartData}
                      rows={4}
                      readOnly
                      value={draft.data}
                    />
                  </label>
                </ChartFields>
                <button type="submit">
                  <Icon name="check" />
                  {t.chartApply}
                </button>
              </fieldset>
            </form>
          )}
          <form
            onSubmit={(event) => {
              event.preventDefault();
              controller.run(async () => {
                await editor.objects.setChartFrame(draft.id, draft);
                await load();
              });
            }}
          >
            <fieldset disabled={disabled || stale || !!catalog?.reason}>
              <legend>
                <Icon name="chart" />
                {t.chartResize}
              </legend>
              <label>
                {t.xlsxShapeName}
                <input
                  required
                  maxLength={xlsxDrawingNameUnits}
                  value={draft.name}
                  onChange={(event) =>
                    setDraft({ ...draft, name: event.currentTarget.value })
                  }
                />
              </label>
              <label>
                {t.xlsxPictureAlt}
                <input
                  maxLength={xlsxDrawingDescriptionUnits}
                  value={draft.description}
                  onChange={(event) =>
                    setDraft({
                      ...draft,
                      description: event.currentTarget.value,
                    })
                  }
                />
              </label>
              <label>
                {t.xlsxShapeAnchor}
                <select
                  aria-label={t.xlsxShapeAnchor}
                  value={draft.anchor}
                  onChange={(event) => {
                    const anchor = event.currentTarget.value;
                    if (
                      anchor === "fixed" ||
                      anchor === "move" ||
                      anchor === "size"
                    )
                      setDraft({ ...draft, anchor });
                  }}
                >
                  <option value="fixed">{t.xlsxPictureFixed}</option>
                  <option value="move">{t.xlsxPictureMove}</option>
                  <option value="size">{t.xlsxPictureSize}</option>
                </select>
              </label>
              {(
                [
                  ["x", t.objectX],
                  ["y", t.objectY],
                  ["width", t.objectWidth],
                  ["height", t.objectHeight],
                ] as const
              ).map(([key, label]) => (
                <label key={key}>
                  {label}
                  <input
                    required
                    type="number"
                    step="any"
                    min={
                      key === "x" || key === "y"
                        ? 0
                        : key === "width"
                          ? 180
                          : 150
                    }
                    max={key === "x" || key === "y" ? 1e9 : 14400}
                    value={Number.isFinite(draft[key]) ? draft[key] : ""}
                    onChange={(event) =>
                      setDraft({
                        ...draft,
                        [key]: event.currentTarget.valueAsNumber,
                      })
                    }
                  />
                </label>
              ))}
              <button type="submit">
                <Icon name="ruler" />
                {t.chartResize}
              </button>
              <button
                type="button"
                onClick={() =>
                  controller.run(async () => {
                    await editor.objects.deleteChart(draft.id);
                    await load();
                  })
                }
              >
                <Icon name="trash" />
                {t.chartDelete}
              </button>
              <button
                type="button"
                onClick={() =>
                  controller.run(async () => {
                    await editor.objects.editSheet({
                      action: "duplicateDrawing",
                      objectId: draft.id,
                    });
                    await load(true);
                  })
                }
              >
                <Icon name="copy" />
                {t.duplicateObject}
              </button>
              <button
                type="button"
                onClick={() =>
                  controller.run(() => editor.clipboard.copyDrawing(draft.id))
                }
              >
                <Icon name="copy" />
                {t.copyDrawing}
              </button>
              <button
                type="button"
                onClick={() =>
                  controller.run(() => editor.clipboard.cutDrawing(draft.id))
                }
              >
                <Icon name="cut" />
                {t.cutDrawing}
              </button>
            </fieldset>
          </form>
        </>
      )}
    </section>
  );
}

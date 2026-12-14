import { EditorPanelHeading } from "@wasmoffice/ui/panel-heading";
import {
  columnLabel,
  hasMultipleAreas,
  singleRangeHelp,
} from "./xlsx-selection.js";
import { useState } from "react";
import type { RibbonAction } from "@wasmoffice/ui/ribbon";
export { XlsxSheetStrip } from "./xlsx-sheet-strip.js";
import { xlsxMessage } from "./xlsx-message.js";
import { xlsxBounds } from "../core/xlsx-geometry.js";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import {
  preserveGridDraft,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";
import {
  xlsxDateSeriesStepMax,
  xlsxWorksheetCount,
} from "@wasmoffice/wasm/engine-source";

interface SheetProps {
  controller: EditorController;
  state: UiSnapshot;
  editor: SpreadsheetEditor;
  disabled: boolean;
}

export function XlsxSheets({
  controller,
  state,
  editor,
  disabled,
  task,
}: SheetProps & { task: "sheets" | "dimensions" }) {
  const t = messages(state.locale),
    query = editor.currentState;
  const multi = hasMultipleAreas(query.selection);
  const [chosen, setChosen] = useState("");
  const [name, setName] = useState("");
  const [height, setHeight] = useState("");
  const [width, setWidth] = useState("");
  const [series, setSeries] = useState(false);
  const [seriesMode, setSeriesMode] = useState<
    "linear" | "growth" | "date" | "text" | "auto"
  >("linear");
  const [dateUnit, setDateUnit] = useState<
    "day" | "weekday" | "month" | "year"
  >("day");
  const [dateStep, setDateStep] = useState("1");
  const [seed, setSeed] = useState({ sheet: "", range: "" });
  const source = seed.sheet === query.sheet ? seed.range : "";
  const position = query.sheets.findIndex((sheet) => sheet.id === query.sheet);
  const visible = query.sheets.filter((sheet) => sheet.state === "visible");
  const hidden = query.sheets.filter((sheet) => sheet.state === "hidden");
  const target =
    hidden.find((sheet) => sheet.id === chosen)?.id ?? hidden[0]?.id ?? "";
  return (
    <div onMouseDown={preserveGridDraft}>
      {task === "sheets" ? (
        <>
          <fieldset disabled={disabled}>
            <EditorPanelHeading as="legend">
              <Icon name="file-spreadsheet" />
              {t.manageSheets}
            </EditorPanelHeading>
            <button
              type="button"
              disabled={
                query.sheets.length >= xlsxWorksheetCount ||
                !!query.sheetCopyReason
              }
              onClick={() =>
                controller.run(() =>
                  editor.objects.editSheet({ action: "copy" }),
                )
              }
            >
              <Icon name="copy" />
              {t.copySheet}
            </button>
            <button
              type="button"
              disabled={visible.length <= 1 || !!query.sheetDeleteReason}
              onClick={() =>
                controller.run(() =>
                  editor.objects.editSheet({ action: "delete" }),
                )
              }
            >
              <Icon name="trash" />
              {t.deleteSheet}
            </button>
            <form
              onSubmit={(event) => {
                event.preventDefault();
                controller.run(async () => {
                  await editor.objects.editSheet({ action: "rename", name });
                  setName("");
                });
              }}
            >
              <label>
                {t.sheetName}
                <input
                  value={name}
                  maxLength={31}
                  required
                  disabled={!!query.sheetRenameReason}
                  onChange={(event) => setName(event.currentTarget.value)}
                />
              </label>
              <button
                type="submit"
                disabled={!!query.sheetRenameReason || !name}
              >
                <Icon name="pen" />
                {t.renameSheet}
              </button>
            </form>
            {query.sheetRenameReason &&
              query.sheetRenameReason !== query.sheetEditReason && (
                <p>{xlsxMessage(state.locale, query.sheetRenameReason)}</p>
              )}
            <button
              type="button"
              disabled={position <= 0 || !!query.sheetEditReason}
              onClick={() =>
                controller.run(() =>
                  editor.objects.editSheet({
                    action: "move",
                    index: position - 1,
                  }),
                )
              }
            >
              <Icon name="chevron-up" />
              {t.sheetEarlier}
            </button>
            <button
              type="button"
              disabled={
                position >= query.sheets.length - 1 || !!query.sheetEditReason
              }
              onClick={() =>
                controller.run(() =>
                  editor.objects.editSheet({
                    action: "move",
                    index: position + 1,
                  }),
                )
              }
            >
              <Icon name="chevron-down" />
              {t.sheetLater}
            </button>
            <button
              type="button"
              disabled={visible.length <= 1 || !!query.sheetEditReason}
              onClick={() =>
                controller.run(() =>
                  editor.objects.editSheet({
                    action: "visibility",
                    state: "hidden",
                  }),
                )
              }
            >
              <Icon name="eye-off" />
              {t.hideSheet}
            </button>
            <label>
              {t.hiddenSheet}
              <select
                value={target}
                disabled={!hidden.length || !!query.sheetEditReason}
                onChange={(event) => setChosen(event.currentTarget.value)}
              >
                {!hidden.length && <option value="">{t.choose}</option>}
                {hidden.map((sheet) => (
                  <option key={sheet.id} value={sheet.id}>
                    {sheet.name}
                  </option>
                ))}
              </select>
            </label>
            <button
              type="button"
              disabled={!target || !!query.sheetEditReason}
              onClick={() =>
                controller.run(() =>
                  editor.objects.editSheet(
                    { action: "visibility", state: "visible" },
                    target,
                  ),
                )
              }
            >
              <Icon name="eye" />
              {t.showSheet}
            </button>
          </fieldset>
          {query.sheetEditReason && (
            <p>{xlsxMessage(state.locale, query.sheetEditReason)}</p>
          )}
        </>
      ) : (
        <fieldset disabled={disabled || !!query.dimensions.readOnlyReason}>
          <EditorPanelHeading as="legend">
            <Icon name="ruler" />
            {t.dimensions}
          </EditorPanelHeading>
          {multi && <p>{singleRangeHelp(state.locale)}</p>}
          <label>
            <input
              type="checkbox"
              checked={series}
              onChange={(event) => setSeries(event.currentTarget.checked)}
            />
            {t.numericSeries}
          </label>
          {series && (
            <>
              <label>
                {t.seriesMode}
                <select
                  value={seriesMode}
                  onChange={(event) => {
                    const mode = event.currentTarget.value;
                    if (
                      mode === "linear" ||
                      mode === "growth" ||
                      mode === "date" ||
                      mode === "text" ||
                      mode === "auto"
                    )
                      setSeriesMode(mode);
                  }}
                >
                  <option value="linear">{t.linearTrend}</option>
                  <option value="growth">{t.growthTrend}</option>
                  <option value="date">{t.dateSeries}</option>
                  <option value="text">{t.textSeries}</option>
                  <option value="auto">{t.automaticSeries}</option>
                </select>
              </label>
              {seriesMode === "date" && (
                <>
                  <label>
                    {t.seriesDateUnit}
                    <select
                      value={dateUnit}
                      onChange={(event) => {
                        const unit = event.currentTarget.value;
                        if (
                          unit === "day" ||
                          unit === "weekday" ||
                          unit === "month" ||
                          unit === "year"
                        )
                          setDateUnit(unit);
                      }}
                    >
                      <option value="day">{t.seriesDay}</option>
                      <option value="weekday">{t.seriesWeekday}</option>
                      <option value="month">{t.seriesMonth}</option>
                      <option value="year">{t.seriesYear}</option>
                    </select>
                  </label>
                  <label>
                    {t.seriesStep}
                    <input
                      type="number"
                      step={dateUnit === "day" ? "any" : "1"}
                      min={-xlsxDateSeriesStepMax}
                      max={xlsxDateSeriesStepMax}
                      value={dateStep}
                      onChange={(event) =>
                        setDateStep(event.currentTarget.value)
                      }
                    />
                  </label>
                </>
              )}
              <label>
                {t.seriesSource}
                <input
                  value={source}
                  maxLength={64}
                  onChange={(event) =>
                    setSeed({
                      sheet: query.sheet,
                      range: event.currentTarget.value,
                    })
                  }
                />
              </label>
              <button
                type="button"
                disabled={multi}
                onClick={() =>
                  setSeed({
                    sheet: query.sheet,
                    range: editor.currentState.selection.address,
                  })
                }
              >
                <Icon name="selection" />
                {t.seriesUseSelection}
              </button>
            </>
          )}
          {(
            [
              ["down", t.fillDown],
              ["up", t.fillUp],
              ["right", t.fillRight],
              ["left", t.fillLeft],
            ] as const
          ).map(([direction, label]) => (
            <button
              type="button"
              key={direction}
              disabled={
                multi ||
                (series &&
                  (!source.trim() ||
                    (seriesMode === "date" && !dateStep.trim())))
              }
              onClick={() =>
                controller.run(() =>
                  editor.objects.editSheet(
                    series
                      ? {
                          action: "series",
                          ...(seriesMode === "date"
                            ? ({
                                mode: "date",
                                unit: dateUnit,
                                step: Number(dateStep),
                              } as const)
                            : { mode: seriesMode }),
                          source,
                          direction,
                          range: editor.currentState.selection.address,
                        }
                      : {
                          action: "fill",
                          direction,
                          range: editor.currentState.selection.address,
                        },
                  ),
                )
              }
            >
              {label}
            </button>
          ))}
          {(
            [
              [{ action: "insertCells", direction: "down" }, t.insertCellsDown],
              [
                { action: "insertCells", direction: "right" },
                t.insertCellsRight,
              ],
              [{ action: "deleteCells", direction: "up" }, t.deleteCellsUp],
              [{ action: "deleteCells", direction: "left" }, t.deleteCellsLeft],
            ] as const
          ).map(([change, label]) => (
            <button
              key={label}
              type="button"
              disabled={multi}
              onClick={() =>
                controller.run(() =>
                  editor.objects.editSheet({
                    ...change,
                    range: editor.currentState.selection.address,
                  }),
                )
              }
            >
              {label}
            </button>
          ))}
          {(
            [
              ["insertRows", t.insertRows],
              ["deleteRows", t.deleteRows],
              ["insertColumns", t.insertColumns],
              ["deleteColumns", t.deleteColumns],
            ] as const
          ).map(([action, label]) => (
            <button
              type="button"
              key={action}
              disabled={multi}
              onClick={() =>
                controller.run(() => {
                  const range = editor.currentState.selection.range,
                    rows = action.endsWith("Rows");
                  return editor.objects.editSheet({
                    action,
                    first: rows ? range.top : range.left,
                    count: rows
                      ? range.bottom - range.top + 1
                      : range.right - range.left + 1,
                  });
                })
              }
            >
              {label}
            </button>
          ))}
          <button
            type="button"
            disabled={multi}
            onClick={() => controller.run(() => editor.autoFit("rows"))}
          >
            <Icon name="ruler" />
            {t.autoFitRows}
          </button>
          <button
            type="button"
            disabled={multi}
            onClick={() => controller.run(() => editor.autoFit("columns"))}
          >
            <Icon name="ruler" />
            {t.autoFitColumns}
          </button>
          <form
            onSubmit={(event) => {
              event.preventDefault();
              if (hasMultipleAreas(editor.currentState.selection)) return;
              controller.run(async () => {
                const range = editor.currentState.selection.range;
                await editor.objects.editSheet({
                  action: "rowHeight",
                  first: range.top,
                  last: range.bottom,
                  size: Number(height),
                });
                setHeight("");
              });
            }}
          >
            <label>
              {t.rowHeight}
              <input
                type="number"
                min={0}
                max={409.5}
                step="any"
                required
                value={height}
                placeholder={
                  query.dimensions.rowHeight === null
                    ? t.mixed
                    : String(query.dimensions.rowHeight)
                }
                onChange={(event) => setHeight(event.currentTarget.value)}
              />
            </label>
            <button type="submit" disabled={multi || !height}>
              <Icon name="ruler" />
              {t.setRowHeight}
            </button>
          </form>
          <form
            onSubmit={(event) => {
              event.preventDefault();
              if (hasMultipleAreas(editor.currentState.selection)) return;
              controller.run(async () => {
                const range = editor.currentState.selection.range;
                await editor.objects.editSheet({
                  action: "columnWidth",
                  first: range.left,
                  last: range.right,
                  size: Number(width),
                });
                setWidth("");
              });
            }}
          >
            <label>
              {t.columnWidth}
              <input
                type="number"
                min={0}
                max={255}
                step="any"
                required
                value={width}
                placeholder={
                  query.dimensions.columnWidth === null
                    ? t.mixed
                    : String(query.dimensions.columnWidth)
                }
                onChange={(event) => setWidth(event.currentTarget.value)}
              />
            </label>
            <button type="submit" disabled={multi || !width}>
              <Icon name="ruler" />
              {t.setColumnWidth}
            </button>
          </form>
          {query.dimensions.readOnlyReason && (
            <p>{xlsxMessage(state.locale, query.dimensions.readOnlyReason)}</p>
          )}
        </fieldset>
      )}
    </div>
  );
}

export function XlsxView({ controller, state, editor, disabled }: SheetProps) {
  const t = messages(state.locale),
    query = editor.currentState;
  return (
    <fieldset disabled={disabled || !!query.view.readOnlyReason}>
      <EditorPanelHeading as="legend">
        <Icon name="eye" />
        {t.worksheetView}
      </EditorPanelHeading>
      {(["gridLines", "headings", "rtl", "formulas"] as const).map((key) => (
        <label key={key} onMouseDown={(event) => event.preventDefault()}>
          <input
            type="checkbox"
            checked={query.view[key]}
            onChange={(event) =>
              controller.run(() =>
                editor.objects.editSheet({
                  action: "view",
                  gridLines: query.view.gridLines,
                  headings: query.view.headings,
                  rtl: query.view.rtl,
                  formulas: query.view.formulas,
                  [key]: event.target.checked,
                }),
              )
            }
          />
          {t[key]}
        </label>
      ))}
      {query.view.readOnlyReason && (
        <p>{xlsxMessage(state.locale, query.view.readOnlyReason)}</p>
      )}
    </fieldset>
  );
}

export function freezeActions({
  controller,
  state,
  editor,
  disabled,
}: SheetProps): RibbonAction[] {
  const t = messages(state.locale);
  const { selection, sheet, frozen, split } = editor.currentState;
  const blocked =
    disabled ||
    state.mode !== "edit" ||
    !!state.document?.recoveryNeeded ||
    !!frozen.readOnlyReason;
  const command = (
    label: string,
    rows: number,
    columns: number,
    unavailable = false,
  ): RibbonAction => ({
    label,
    icon: "grid",
    disabled:
      blocked ||
      unavailable ||
      (rows === frozen.rows && columns === frozen.columns),
    run: () =>
      controller.run(() =>
        editor.objects.editSheet({ action: "freeze", rows, columns }, sheet),
      ),
  });
  const { top, left } = xlsxBounds(selection.anchor);
  const multiple = hasMultipleAreas(selection);
  const actions = [
    command(
      t.freezeSelection,
      top - 1,
      left - 1,
      multiple || (top === 1 && left === 1),
    ),
    command(t.freezeTopRow, 1, 0),
    command(t.freezeFirstColumn, 0, 1),
  ];
  if (top > 2)
    actions.push(
      command(
        t.freezeToRow.replace("{row}", String(top - 1)),
        top - 1,
        0,
        multiple,
      ),
    );
  if (left > 2)
    actions.push(
      command(
        t.freezeToColumn.replace("{column}", columnLabel(left - 1)),
        0,
        left - 1,
        multiple,
      ),
    );
  actions.push(command(t.unfreezePanes, 0, 0));
  const splitLabel =
    state.locale === "zh-CN"
      ? split
        ? "取消拆分"
        : "拆分窗格"
      : split
        ? "Remove split"
        : "Split panes";
  actions.push({
    label: splitLabel,
    icon: "grid",
    disabled:
      disabled ||
      state.mode !== "edit" ||
      !!state.document?.recoveryNeeded ||
      !!editor.currentState.splitEditReason,
    run: () =>
      controller.run(() => {
        const layout = editor.currentLayout;
        const cell = layout?.cells.find(
          (item) => item.cell.address === selection.anchor,
        );
        const x = cell ? cell.rect.x - (layout?.headerWidth ?? 0) : 0;
        const y = cell ? cell.rect.y - (layout?.headerHeight ?? 0) : 0;
        return editor.objects.editSheet(
          {
            action: "splitPanes",
            xSplit: split ? 0 : Math.round(Math.max(0, x) * 20),
            ySplit: split ? 0 : Math.round((y > 0 ? y : x > 0 ? 0 : 120) * 20),
            ...(split ? {} : { topLeftCell: selection.anchor }),
          },
          sheet,
        );
      }),
  });
  return actions;
}

export function XlsxFrozen(props: SheetProps) {
  const { state, editor } = props;
  const t = messages(state.locale);
  const { selection, frozen } = editor.currentState;
  return (
    <fieldset disabled={props.disabled}>
      <legend>
        <Icon name="grid" />
        {t.freezePanes}
      </legend>
      {hasMultipleAreas(selection) && <p>{singleRangeHelp(state.locale)}</p>}
      {freezeActions(props).map((action) => (
        <button
          key={action.label}
          type="button"
          disabled={action.disabled}
          onClick={action.run}
        >
          <Icon name={action.icon} />
          {action.label}
        </button>
      ))}
      {frozen.readOnlyReason && (
        <p>{xlsxMessage(state.locale, frozen.readOnlyReason)}</p>
      )}
    </fieldset>
  );
}

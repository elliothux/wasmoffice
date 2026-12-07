import { useTargetDraftState } from "@open-document/ui/target-draft";
import { usePendingFields } from "@open-document/ui/use-pending-fields";
import type { TableStyleField } from "../web/presentation-object-edit.js";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";
import type { PptxTable } from "../core/pptx-objects.js";
import { pptxReason } from "../web/presentation-messages.js";
import { useState } from "react";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import {
  pptxTableCellCount,
  pptxTableColumnCount,
  pptxTableRowCount,
} from "@open-document/wasm/engine-source";
import { PptxDashFields } from "./pptx-dash.js";
import { Icon } from "@open-document/ui/icons";

// Match the catalog GUID and canonical name so a document's rename wins.
const tableStyleNames = new Map<string, readonly [string, string]>([
  [
    "{2D5ABB26-0587-4C30-8999-92F81FD0307C}",
    ["No Style, No Grid", "无样式，无网格"],
  ],
  [
    "{5940675A-B579-460E-94D1-54222C63F5DA}",
    ["No Style, Table Grid", "无样式，表格网格"],
  ],
]);

for (const [family, translated, ids] of [
  [
    "Themed Style 1",
    "主题样式 1",
    [
      "{3C2FFA5D-87B4-456A-9821-1D502468CF0F}",
      "{284E427A-3D55-4303-BF80-6455036E1DE7}",
      "{69C7853C-536D-4A76-A0AE-DD22124D55A5}",
      "{775DCB02-9BB8-47FD-8907-85C794F793BA}",
      "{35758FB7-9AC5-4552-8A53-C91805E547FA}",
      "{08FB837D-C827-4EFA-A057-4D05807E0F7C}",
    ],
  ],
  [
    "Medium Style 2",
    "中等样式 2",
    [
      "{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}",
      "{21E4AEA4-8DFA-4A89-87EB-49C32662AFE0}",
      "{F5AB1C69-6EDB-4FF4-983F-18BD219EF322}",
      "{00A15C55-8517-42AA-B614-E9B94910E393}",
      "{7DF18680-E054-41AD-8BC1-D1AEF772440D}",
      "{93296810-A885-4BE3-A3E7-6D5BEEA58F35}",
    ],
  ],
] as const) {
  ids.forEach((id, index) => {
    const accent = index + 1;
    tableStyleNames.set(id, [
      `${family} - Accent ${accent}`,
      `${translated} - 强调色 ${accent}`,
    ]);
  });
}

function tableStyleLabel(id: string, name: string): string {
  const labels = tableStyleNames.get(id);
  return labels?.[0] === name ? labels[1] : name;
}

export function PptxTableStyle({
  controller,
  state,
  editor,
  disabled,
  query,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
  query: PptxTable["style"];
}) {
  const t = messages(state.locale);
  const [style, track] = usePendingFields(query.settings);
  function commit(field: TableStyleField) {
    controller.run(() =>
      track(
        { [field.key]: field.value },
        editor.editObjects({ action: "tableStyleField", ...field }),
      ),
    );
  }
  return (
    <fieldset disabled={disabled || !!query.reason}>
      <legend>
        <Icon name="table-cells" />
        {t.tableStyle}
      </legend>
      <label>
        {t.tableStyleName}
        <select
          aria-label={t.tableStyleName}
          value={style.id}
          onChange={(event) =>
            commit({ key: "id", value: event.currentTarget.value })
          }
        >
          {!style.id && (
            <option value="" disabled>
              {t.tableStyleNone}
            </option>
          )}
          {query.choices.map((choice) => (
            <option key={choice.id} value={choice.id}>
              {state.locale === "zh-CN"
                ? tableStyleLabel(choice.id, choice.name)
                : choice.name}
            </option>
          ))}
        </select>
      </label>
      {(
        [
          ["firstRow", t.tableRegion_headerRow],
          ["lastRow", t.tableRegion_totalRow],
          ["firstColumn", t.tableFirstColumn],
          ["lastColumn", t.tableLastColumn],
          ["bandRows", t.tableRowStripes],
          ["bandColumns", t.tableColumnStripes],
        ] as const
      ).map(([key, label]) => (
        <label key={key}>
          <input
            type="checkbox"
            disabled={!style.id}
            checked={style[key]}
            onChange={(event) =>
              commit({ key, value: event.currentTarget.checked })
            }
          />
          {label}
        </label>
      ))}
      {query.reason && <p>{pptxReason(state.locale, query.reason)}</p>}
    </fieldset>
  );
}

export function PptxTableSize({
  controller,
  state,
  editor,
  table,
  revision,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  table: PptxTable;
  revision: number;
}) {
  const t = messages(state.locale);
  return (
    <>
      <label>
        <input
          type="checkbox"
          checked={table.rtl}
          disabled={!!table.sizeReason}
          onChange={(event) => {
            const rtl = event.currentTarget.checked;
            controller.run(() =>
              editor.editObjects({ action: "tableDirection", rtl }),
            );
          }}
        />
        {t.tableRtl}
      </label>
      {(
        [
          ["tableRowHeight", "rowHeight", t.tableRowHeight],
          ["tableColumnWidth", "columnWidth", t.tableColumnWidth],
        ] as const
      ).map(([action, key, label]) => (
        <label key={key}>
          {label}
          <CommitNumberInput
            label={label}
            min={0.1}
            max={14400}
            step="any"
            disabled={!!table.sizeReason}
            value={table[key]}
            placeholder={table[key] === null ? t.mixed : ""}
            revision={revision}
            pendingCommands={state.document?.busy}
            apply={(value) => {
              const write = editor.editObjects({ action, value });
              controller.run(() => write);
              return write;
            }}
          />
        </label>
      ))}
    </>
  );
}

export function PptxSplitCell({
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
    table = editor.query.table!;
  const [rows, setRows] = useState("2"),
    [columns, setColumns] = useState("2");
  const valid =
    Number.isInteger(Number(rows)) &&
    Number(rows) >= 1 &&
    Number(rows) <= pptxTableRowCount &&
    Number.isInteger(Number(columns)) &&
    Number(columns) >= 1 &&
    Number(columns) <= pptxTableColumnCount &&
    Number(rows) * Number(columns) <= pptxTableCellCount;
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        controller.run(() =>
          editor.editObjects({
            action: "splitTableCell",
            rows: Number(rows),
            columns: Number(columns),
          }),
        );
      }}
    >
      <fieldset disabled={disabled || !!table.splitReason}>
        <legend>
          <Icon name="grid" />
          {t.splitCell}
        </legend>
        <label>
          {t.splitCellRows}
          <input
            type="number"
            min={1}
            max={pptxTableRowCount}
            step={1}
            required
            value={rows}
            onChange={(event) => setRows(event.currentTarget.value)}
          />
        </label>
        <label>
          {t.splitCellColumns}
          <input
            type="number"
            min={1}
            max={pptxTableColumnCount}
            step={1}
            required
            value={columns}
            onChange={(event) => setColumns(event.currentTarget.value)}
          />
        </label>
        <button type="submit" disabled={!valid}>
          <Icon name="table-cells" />
          {t.splitCell}
        </button>
        {table.splitReason && (
          <p>{pptxReason(state.locale, table.splitReason)}</p>
        )}
      </fieldset>
    </form>
  );
}

export function PptxCells({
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
    table = editor.query.table!,
    format = table.format;
  const [fill, setFill] = useTargetDraftState("", format.fill || "ffffff");
  const [border, setBorder] = useTargetDraftState(
    "",
    format.borderColor || "000000",
  );
  const [width, setWidth] = useTargetDraftState(
    "",
    String(format.borderWidth || 1),
  );
  const [fillOpacity, setFillOpacity] = useTargetDraftState(
    "",
    String((format.fillOpacity ?? 1) * 100),
  );
  const [opacity, setOpacity] = useTargetDraftState(
    "",
    String((format.borderOpacity ?? 1) * 100),
  );
  const [margins, setMargins] = useTargetDraftState("", {
    left: String(format.left ?? ""),
    top: String(format.top ?? ""),
    right: String(format.right ?? ""),
    bottom: String(format.bottom ?? ""),
  });
  return (
    <fieldset
      disabled={disabled || !!format.reason || !!editor.query.readOnlyReason}
    >
      <legend>
        <Icon name="format-painter" />
        {t.cellFormat}
      </legend>
      <p>
        {editor.query.selection.mode === "object"
          ? t.wholeTable
          : `${t.cellRange}: ${table.firstRow + 1}, ${table.firstColumn + 1} – ${table.lastRow + 1}, ${table.lastColumn + 1}`}
      </p>
      {Object.values(format).some((value) => value === null) && (
        <p>{t.mixed}</p>
      )}
      <label>
        {t.cellFill}
        <input
          type="color"
          value={`#${fill}`}
          onChange={(event) => setFill(event.currentTarget.value.slice(1))}
        />
      </label>
      <button
        type="button"
        onClick={() =>
          controller.run(() =>
            editor.editObjects({ action: "fill", color: fill }),
          )
        }
      >
        {t.apply} {t.cellFill}
      </button>
      <button
        type="button"
        onClick={() =>
          controller.run(() =>
            editor.editObjects({ action: "fill", color: null }),
          )
        }
      >
        <Icon name="eraser" />
        {t.noCellFill}
      </button>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          controller.run(() =>
            editor.editObjects({
              action: "fillOpacity",
              opacity: Number(fillOpacity) / 100,
            }),
          );
        }}
      >
        <label>
          {t.fillOpacity}
          <input
            type="number"
            min={0}
            max={100}
            step="any"
            required
            disabled={format.fill === ""}
            value={fillOpacity}
            placeholder={format.fillOpacity === null ? t.mixed : undefined}
            onChange={(event) => setFillOpacity(event.currentTarget.value)}
          />
        </label>
        <button type="submit" disabled={format.fill === ""}>
          {t.apply} {t.fillOpacity}
        </button>
      </form>
      <fieldset disabled={!!format.borderReason}>
        <legend>
          <Icon name="border-all" />
          {t.cellBorders}
        </legend>
        <form
          onSubmit={(event) => {
            event.preventDefault();
            controller.run(() =>
              editor.editObjects({
                action: "stroke",
                color: border,
                width: Number(width),
              }),
            );
          }}
        >
          <label>
            {t.cellBorders}
            <input
              type="color"
              value={`#${border}`}
              onChange={(event) =>
                setBorder(event.currentTarget.value.slice(1))
              }
            />
          </label>
          <label>
            {t.shapeLineWidth}
            <input
              type="number"
              min={0.1}
              max={1000}
              step="any"
              required
              value={width}
              onChange={(event) => setWidth(event.currentTarget.value)}
            />
          </label>
          <button type="submit">
            {t.apply} {t.cellBorders}
          </button>
          <button
            type="button"
            onClick={() =>
              controller.run(() =>
                editor.editObjects({ action: "stroke", color: null, width: 1 }),
              )
            }
          >
            <Icon name="eraser" />
            {t.noTableBorder}
          </button>
        </form>
        <PptxDashFields
          controller={controller}
          state={state}
          editor={editor}
          value={format.borderDash}
        />
        <form
          onSubmit={(event) => {
            event.preventDefault();
            controller.run(() =>
              editor.editObjects({
                action: "strokeOpacity",
                opacity: Number(opacity) / 100,
              }),
            );
          }}
        >
          <label>
            {t.strokeOpacity}
            <input
              type="number"
              min={0}
              max={100}
              step="any"
              required
              disabled={format.borderColor === ""}
              value={opacity}
              placeholder={format.borderOpacity === null ? t.mixed : undefined}
              onChange={(event) => setOpacity(event.currentTarget.value)}
            />
          </label>
          <button type="submit" disabled={format.borderColor === ""}>
            {t.apply} {t.strokeOpacity}
          </button>
        </form>
        {format.borderReason && (
          <p>{pptxReason(state.locale, format.borderReason)}</p>
        )}
      </fieldset>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          controller.run(() =>
            editor.editObjects({
              action: "textInsets",
              left: Number(margins.left),
              top: Number(margins.top),
              right: Number(margins.right),
              bottom: Number(margins.bottom),
            }),
          );
        }}
      >
        <fieldset>
          <legend>
            <Icon name="ruler" />
            {t.cellMargins}
          </legend>
          {(
            [
              ["left", t.textInsetLeft],
              ["top", t.textInsetTop],
              ["right", t.textInsetRight],
              ["bottom", t.textInsetBottom],
            ] as const
          ).map(([key, label]) => (
            <label key={key}>
              {label}
              <input
                type="number"
                min={0}
                max={14400}
                step="any"
                required
                placeholder={t.mixed}
                value={margins[key]}
                onChange={(event) =>
                  setMargins({ ...margins, [key]: event.currentTarget.value })
                }
              />
            </label>
          ))}
          <button type="submit">
            {t.apply} {t.cellMargins}
          </button>
        </fieldset>
      </form>
      <label>
        {t.cellVerticalAlign}
        <select
          aria-label={t.cellVerticalAlign}
          value={format.anchor ?? ""}
          onChange={(event) => {
            const anchor = event.currentTarget.value;
            if (anchor === "t" || anchor === "ctr" || anchor === "b")
              controller.run(() =>
                editor.editObjects({ action: "textAnchor", anchor }),
              );
          }}
        >
          <option value="" disabled>
            {t.mixed}
          </option>
          <option value="t">{t.alignTop}</option>
          <option value="ctr">{t.alignMiddle}</option>
          <option value="b">{t.alignBottom}</option>
        </select>
      </label>
      {format.reason && <p>{pptxReason(state.locale, format.reason)}</p>}
      <label>
        {t.textDirection}
        <select
          aria-label={t.textDirection}
          value={format.direction ?? ""}
          onChange={(event) => {
            const direction = event.currentTarget.value;
            if (
              direction === "horz" ||
              direction === "vert" ||
              direction === "vert270"
            )
              controller.run(() =>
                editor.editObjects({ action: "textDirection", direction }),
              );
          }}
        >
          <option value="" disabled>
            {t.mixed}
          </option>
          <option value="horz">{t.textHorizontal}</option>
          <option value="vert">{t.textClockwise}</option>
          <option value="vert270">{t.textCounterclockwise}</option>
        </select>
      </label>
    </fieldset>
  );
}

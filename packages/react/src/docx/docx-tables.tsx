import { useTargetDraftState } from "@wasmoffice/ui/target-draft";
import { useState } from "react";
import { pasteDocxCells } from "@wasmoffice/docx/web";
import type { DocumentEditor } from "@wasmoffice/docx/web";
import type { DocxTableEdit, DocxCellMargins } from "@wasmoffice/docx/web";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import {
  docxTableGridCells,
  docxTableGridColumns,
  docxTableGridRows,
} from "@wasmoffice/wasm/engine-source";
import { DocxMargins } from "./docx-margins.js";
import { DocxBorders } from "./docx-borders.js";
import { DocxCellFill } from "./docx-cell-fill.js";
import { DocxCellSelection, DocxRowHeight } from "./docx-cell-selection.js";
import { Icon } from "@wasmoffice/ui/icons";
import { DocxTableFormula } from "./docx-table-formula.js";

export function DocxTables({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: DocumentEditor;
  disabled: boolean;
}) {
  const t = messages(state.locale);
  const [rows, setRows] = useState("2");
  const [columns, setColumns] = useState("2");
  const [mergeRows, setMergeRows] = useState("1");
  const [mergeColumns, setMergeColumns] = useState("2");
  const [splitRows, setSplitRows] = useState("2");
  const [splitColumns, setSplitColumns] = useState("2");
  const rowCount = Number(rows),
    columnCount = Number(columns);
  const snapshot = editor.getSnapshot();
  const paragraph = snapshot.data.selection?.focus.paragraph;
  const protectedRange =
    !snapshot.data.formatting || !!snapshot.data.formatting.reason;
  const body =
    !protectedRange &&
    editor.layout.semantics[snapshot.page]?.lines.some(
      (line) => line.paragraph === paragraph && line.container === 0,
    );
  const cell =
    editor.layout.semantics[snapshot.page]?.lines.some(
      (line) => line.paragraph === paragraph && line.container > 0,
    ) &&
    !protectedRange &&
    !snapshot.data.formatting?.cellSelection.value;
  const size = snapshot.data.formatting?.table;
  const selected = snapshot.data.formatting?.cellSelection.value;
  const mergeRowCount = selected
      ? selected.bottom - selected.top
      : Number(mergeRows),
    mergeColumnCount = selected
      ? selected.right - selected.left
      : Number(mergeColumns);
  return (
    <section aria-label={t.insertTable}>
      <h3>
        <Icon name="table-plus" />
        {t.insertTable}
      </h3>
      {selected && (
        <DocxCellSelection
          key={`${snapshot.documentId}:${size?.id ?? ""}:${paragraph}`}
          controller={controller}
          state={state}
          editor={editor}
          selected={selected}
          disabled={disabled}
        />
      )}
      {size && (
        <DocxTableFormula
          controller={controller}
          state={state}
          editor={editor}
          disabled={disabled || !cell}
        />
      )}
      {size && (
        <fieldset disabled={disabled || !!snapshot.data.formatting?.reason}>
          <legend>
            <Icon name="table-cells" />
            {t.tableAutoFit}
          </legend>
          {size.autoFit && <p>{t.tableAutomaticWidths}</p>}
          {(
            [
              ["content", t.tableFitContent],
              ["page", t.tableFitPage],
              ["fixed", t.tableFitFixed],
            ] as const
          ).map(([mode, label]) => (
            <button
              type="button"
              key={mode}
              onClick={() =>
                controller.run(() =>
                  editor.tables.editTable({ action: "autoFit", mode }),
                )
              }
            >
              {label}
            </button>
          ))}
        </fieldset>
      )}
      {size && (
        <DocxBorders
          key={`borders:${snapshot.documentId}:${size.id}:${paragraph}`}
          controller={controller}
          state={state}
          editor={editor}
          cell={size.cellBorders}
          table={size.tableBorders}
          disabled={disabled || !!snapshot.data.formatting?.reason}
        />
      )}
      {size && (
        <TableProperties
          key={`${snapshot.documentId}:${size.id}:${paragraph}`}
          controller={controller}
          state={state}
          editor={editor}
          disabled={disabled || !!snapshot.data.formatting?.reason}
          width={size.width}
          autoFit={size.autoFit}
          height={size.rowHeight}
          heightRule={size.rowHeightRule}
          columns={size.columns}
          column={size.column}
          columnWidths={size.columnWidths}
          maxWidth={size.maxWidth}
          maxHeight={size.maxRowHeight}
          fill={size.cellFill}
          verticalAlign={size.cellVerticalAlign}
          margins={size.cellMargins}
          tableMargins={size.tableMargins}
          align={size.align}
          rows={size.rows}
          headerRows={size.headerRows}
          rowSplit={size.rowSplit}
        />
      )}
      <form
        onSubmit={(event) => {
          event.preventDefault();
          controller.run(() =>
            editor.tables.insertTable(rowCount, columnCount),
          );
        }}
      >
        <fieldset disabled={disabled || !body}>
          <label>
            {t.tableRows}
            <input
              type="number"
              min={1}
              max={docxTableGridRows}
              required
              value={rows}
              onChange={(event) => setRows(event.currentTarget.value)}
            />
          </label>
          <label>
            {t.tableColumns}
            <input
              type="number"
              min={1}
              max={docxTableGridColumns}
              required
              value={columns}
              onChange={(event) => setColumns(event.currentTarget.value)}
            />
          </label>
          <button
            type="submit"
            disabled={
              !Number.isInteger(rowCount) ||
              !Number.isInteger(columnCount) ||
              rowCount * columnCount > docxTableGridCells
            }
          >
            <Icon name="plus" />
            {t.insertTable}
          </button>
        </fieldset>
      </form>
      <fieldset disabled={disabled || (!cell && !selected)}>
        <legend>
          <Icon name="table-cells" />
          {t.tableRows} / {t.tableColumns}
        </legend>
        {([false, true] as const).map((cut) => (
          <button
            key={String(cut)}
            type="button"
            onMouseDown={(event) => event.preventDefault()}
            onClick={() => controller.run(() => editor.copy(cut, "cells"))}
          >
            {cut ? t.cutCells : t.copyCells}
          </button>
        ))}
        <button
          type="button"
          onMouseDown={(event) => event.preventDefault()}
          onClick={() => controller.run(() => pasteDocxCells(editor))}
        >
          <Icon name="paste" />
          {t.pasteCells}
        </button>
        {(
          [
            "rowBefore",
            "rowAfter",
            "deleteRow",
            "columnBefore",
            "columnAfter",
            "deleteColumn",
            "unmerge",
            "splitTable",
          ] satisfies DocxTableEdit["action"][]
        ).map((change) => (
          <button
            key={change}
            type="button"
            disabled={!!selected && change === "splitTable"}
            onMouseDown={(event) => event.preventDefault()}
            onClick={() =>
              controller.run(() => editor.tables.editTable({ action: change }))
            }
          >
            {t[change]}
          </button>
        ))}
      </fieldset>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          controller.run(() =>
            editor.tables.editTable({
              action: "merge",
              rows: mergeRowCount,
              columns: mergeColumnCount,
            }),
          );
        }}
      >
        <fieldset disabled={disabled || (!cell && !selected)}>
          <legend>
            <Icon name="grid" />
            {t.mergeCells}
          </legend>
          <label>
            {t.mergeRows}
            <input
              type="number"
              min={1}
              max={docxTableGridRows}
              required
              value={selected ? mergeRowCount : mergeRows}
              readOnly={!!selected}
              onChange={(event) => setMergeRows(event.currentTarget.value)}
            />
          </label>
          <label>
            {t.mergeColumns}
            <input
              type="number"
              min={1}
              max={docxTableGridColumns}
              required
              value={selected ? mergeColumnCount : mergeColumns}
              readOnly={!!selected}
              onChange={(event) => setMergeColumns(event.currentTarget.value)}
            />
          </label>
          <button
            type="submit"
            disabled={
              mergeRowCount * mergeColumnCount <= 1 ||
              mergeRowCount * mergeColumnCount > docxTableGridCells
            }
          >
            <Icon name="table-cells" />
            {t.mergeCells}
          </button>
        </fieldset>
      </form>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          controller.run(() =>
            editor.tables.editTable({
              action: "splitCell",
              rows: Number(splitRows),
              columns: Number(splitColumns),
            }),
          );
        }}
      >
        <fieldset disabled={disabled || (!cell && !selected)}>
          <legend>
            <Icon name="grid" />
            {t.splitCell}
          </legend>
          <label>
            {t.splitCellRows}
            <input
              type="number"
              min={1}
              max={docxTableGridRows}
              required
              value={splitRows}
              onChange={(event) => setSplitRows(event.currentTarget.value)}
            />
          </label>
          <label>
            {t.splitCellColumns}
            <input
              type="number"
              min={1}
              max={docxTableGridColumns}
              required
              value={splitColumns}
              onChange={(event) => setSplitColumns(event.currentTarget.value)}
            />
          </label>
          <button
            type="submit"
            disabled={
              Number(splitRows) * Number(splitColumns) <= 1 ||
              Number(splitRows) * Number(splitColumns) > docxTableGridCells
            }
          >
            <Icon name="table-cells" />
            {t.splitCell}
          </button>
        </fieldset>
      </form>
    </section>
  );
}

function TableProperties({
  controller,
  state,
  editor,
  disabled,
  autoFit,
  width,
  height,
  heightRule,
  columns,
  column,
  columnWidths,
  maxWidth,
  maxHeight,
  fill,
  verticalAlign,
  margins,
  tableMargins,
  align,
  rows,
  headerRows,
  rowSplit,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: DocumentEditor;
  disabled: boolean;
  autoFit: boolean;
  width: number;
  height: number;
  heightRule: "atLeast" | "exact";
  columns: number;
  column: number;
  columnWidths: number[];
  maxWidth: number;
  maxHeight: number;
  fill: string | null;
  verticalAlign: "top" | "center" | "bottom";
  margins: DocxCellMargins;
  tableMargins: DocxCellMargins;
  align: "left" | "center" | "right";
  rows: number;
  headerRows: number;
  rowSplit: boolean;
}) {
  const t = messages(state.locale);
  const [tableWidth, setWidth] = useTargetDraftState("", String(width)),
    [headers, setHeaders] = useTargetDraftState("", String(headerRows));
  const [columnIndex, setColumnIndex] = useTargetDraftState("", column),
    [columnWidth, setColumnWidth] = useTargetDraftState(
      "",
      String(columnWidths[column]),
    );
  const maximumColumnWidth = maxWidth - width + columnWidths[columnIndex]!;
  return (
    <fieldset disabled={disabled}>
      <legend>
        <Icon name="table-cells" />
        {t.tableProperties}
      </legend>
      <label>
        <input
          type="checkbox"
          checked={rowSplit}
          onChange={(event) => {
            const value = event.currentTarget.checked;
            controller.run(() =>
              editor.tables.editTable({ action: "rowSplit", value }),
            );
          }}
        />
        {t.tableRowSplit}
      </label>
      {!autoFit && (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            controller.run(() =>
              editor.tables.editTable({
                action: "columnWidth",
                column: columnIndex,
                value: Number(columnWidth),
              }),
            );
          }}
        >
          <label>
            {t.tableColumn}
            <select
              aria-label={t.tableColumn}
              value={columnIndex}
              onChange={(event) => {
                const index = Number(event.currentTarget.value);
                if (Number.isInteger(index) && index >= 0 && index < columns) {
                  setColumnIndex(index);
                  setColumnWidth(String(columnWidths[index]));
                }
              }}
            >
              {columnWidths.map((_, index) => (
                <option key={index} value={index}>
                  {index + 1}
                </option>
              ))}
            </select>
          </label>
          <label>
            {t.tableColumnWidth}
            <input
              type="number"
              min={12}
              max={maximumColumnWidth}
              step={0.05}
              required
              value={columnWidth}
              onChange={(event) => setColumnWidth(event.currentTarget.value)}
            />
          </label>
          <button type="submit" aria-label={`${t.apply} ${t.tableColumnWidth}`}>
            <Icon name="check" />
            {t.apply}
          </button>
        </form>
      )}
      <form
        onSubmit={(event) => {
          event.preventDefault();
          controller.run(() =>
            editor.tables.editTable({
              action: "headerRows",
              value: Number(headers),
            }),
          );
        }}
      >
        <label>
          {t.tableHeaderRows}
          <input
            type="number"
            required
            min={0}
            max={Math.min(rows, docxTableGridRows)}
            step={1}
            value={headers}
            onChange={(event) => setHeaders(event.currentTarget.value)}
          />
        </label>
        <button type="submit" aria-label={`${t.apply} ${t.tableHeaderRows}`}>
          <Icon name="check" />
          {t.apply}
        </button>
      </form>
      <fieldset>
        <legend>
          <Icon name="table-cells" />
          {t.tableAlignment}
        </legend>
        {(
          [
            ["left", t.alignLeft],
            ["center", t.alignCenter],
            ["right", t.alignRight],
          ] as const
        ).map(([value, label]) => (
          <button
            key={value}
            type="button"
            aria-label={`${t.tableAlignment}: ${label}`}
            aria-pressed={align === value}
            onMouseDown={(event) => event.preventDefault()}
            onClick={() =>
              controller.run(() =>
                editor.tables.editTable({ action: "tableAlign", value }),
              )
            }
          >
            {label}
          </button>
        ))}
      </fieldset>
      {(
        [
          ["tableMargins", tableMargins, t.tableMargins],
          ["cellMargins", margins, t.cellMargins],
        ] as const
      ).map(([action, value, label]) => (
        <DocxMargins
          key={action}
          controller={controller}
          state={state}
          editor={editor}
          action={action}
          value={value}
          label={label}
        />
      ))}
      <fieldset>
        <legend>
          <Icon name="align-objects-center" />
          {t.cellVerticalAlign}
        </legend>
        {(
          [
            ["top", t.alignTop],
            ["center", t.alignMiddle],
            ["bottom", t.alignBottom],
          ] as const
        ).map(([value, label]) => (
          <button
            key={value}
            type="button"
            aria-pressed={verticalAlign === value}
            onMouseDown={(event) => event.preventDefault()}
            onClick={() =>
              controller.run(() =>
                editor.tables.editTable({ action: "cellVerticalAlign", value }),
              )
            }
          >
            {label}
          </button>
        ))}
      </fieldset>
      <DocxCellFill
        controller={controller}
        state={state}
        editor={editor}
        fill={fill}
      />
      <DocxRowHeight
        controller={controller}
        state={state}
        editor={editor}
        disabled={disabled}
        height={height}
        rule={heightRule}
        maxHeight={maxHeight}
      />
      {!autoFit && (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            if (tableWidth !== "")
              controller.run(() =>
                editor.tables.editTable({
                  action: "tableWidth",
                  value: Number(tableWidth),
                }),
              );
          }}
        >
          <label>
            {t.tableWidth}
            <input
              type="number"
              required
              step={0.05}
              min={columns * 12}
              max={maxWidth}
              value={tableWidth}
              onChange={(event) => setWidth(event.currentTarget.value)}
            />
          </label>
          <button
            type="submit"
            aria-label={`${t.apply} ${t.tableWidth}`}
            disabled={
              tableWidth === "" ||
              Number(tableWidth) < columns * 12 ||
              Number(tableWidth) > maxWidth
            }
          >
            <Icon name="check" />
            {t.apply}
          </button>
        </form>
      )}
    </fieldset>
  );
}

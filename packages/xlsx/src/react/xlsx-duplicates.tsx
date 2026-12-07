import { hasMultipleAreas, singleRangeHelp } from "./xlsx-selection.js";
import { useState } from "react";
import { xlsxDuplicateCells } from "@open-document/wasm/engine-source";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import type { XlsxDuplicates } from "../web/xlsx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { selectedXlsxTable } from "./xlsx-tables.js";
import { Icon } from "@open-document/ui/icons";

export function XlsxDuplicates({
  editor,
  controller,
  state,
  disabled,
}: {
  editor: SpreadsheetEditor;
  controller: EditorController;
  state: UiSnapshot;
  disabled: boolean;
}) {
  const t = messages(state.locale),
    query = editor.currentState,
    snapshot = editor.getSnapshot(),
    native = selectedXlsxTable(query),
    range = native?.range ?? query.selection.range,
    address = native?.table.range ?? query.selection.address;
  const bounded =
    (range.bottom - range.top + 1) * (range.right - range.left + 1) <=
    xlsxDuplicateCells;
  const [header, setHeader] = useState(native?.table.headerRow ?? false);
  const [columns, setColumns] = useState(() =>
    bounded
      ? Array.from(
          { length: range.right - range.left + 1 },
          (_, i) => range.left + i,
        )
      : [],
  );
  const [preview, setPreview] = useState<XlsxDuplicates>();
  const multi = hasMultipleAreas(query.selection);
  const blocked =
    multi ||
    disabled ||
    snapshot.composition ||
    snapshot.dragging ||
    snapshot.paused ||
    snapshot.recoveryNeeded ||
    !!query.readOnlyReason ||
    !!query.sheets.find((s) => s.id === query.sheet)?.protected;
  const ready =
    preview &&
    preview.revision === query.revision &&
    preview.sheet === query.sheet &&
    preview.range === address &&
    preview.header === header &&
    preview.columns.length === columns.length &&
    preview.columns.every((column, i) => column === columns[i]);
  return (
    <fieldset disabled={blocked}>
      <legend>
        <Icon name="copy" />
        {t.removeDuplicates}
      </legend>
      {multi && <p>{singleRangeHelp(state.locale)}</p>}
      <p>{address}</p>
      <p>{t.duplicateNotice}</p>
      {!bounded && <p>{t.duplicateLimit}</p>}
      <label>
        <input
          type="checkbox"
          checked={header}
          disabled={!!native}
          onChange={(event) => {
            setHeader(event.currentTarget.checked);
            setPreview(undefined);
          }}
        />
        {t.duplicateHeader}
      </label>
      {bounded &&
        Array.from(
          { length: range.right - range.left + 1 },
          (_, i) => range.left + i,
        ).map((column) => (
          <label key={column}>
            <input
              type="checkbox"
              checked={columns.includes(column)}
              onChange={(event) => {
                const checked = event.currentTarget.checked;
                setColumns((values) =>
                  checked
                    ? [...values, column].sort((a, b) => a - b)
                    : values.filter((value) => value !== column),
                );
                setPreview(undefined);
              }}
            />
            {t.duplicateColumn} {column}
          </label>
        ))}
      <button
        type="button"
        disabled={!bounded || !columns.length}
        onClick={() =>
          controller.run(async () =>
            setPreview(
              await editor.data.duplicates({
                range: address,
                header,
                columns,
              }),
            ),
          )
        }
      >
        <Icon name="eye" />
        {t.previewDuplicates}
      </button>
      {preview && (
        <>
          <p>
            {t.duplicateKept}: {preview.keptRows.length} ({preview.resultRange})
          </p>
          <p>
            {t.duplicateRemoved}: {preview.removedRows.length} (
            {preview.removedRows.slice(0, 20).join(", ")}
            {preview.removedRows.length > 20 ? "…" : ""})
          </p>
          <div style={{ overflow: "auto", maxHeight: "16rem" }}>
            <table aria-label={t.previewDuplicates}>
              <tbody>
                {preview.preview.map((row, index) => (
                  <tr key={index}>
                    <th scope="row">{preview.keptRows[index]}</th>
                    {row.map((value, column) => (
                      <td key={column} style={{ whiteSpace: "pre-wrap" }}>
                        {value}
                      </td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <button
            type="button"
            disabled={!ready || !preview.removedRows.length}
            onClick={() =>
              controller.run(() =>
                editor.objects.editSheet(
                  {
                    action: "removeDuplicates",
                    settings: {
                      range: preview.range,
                      header: preview.header,
                      columns: preview.columns,
                    },
                    sourceRevision: preview.revision,
                  },
                  preview.sheet,
                ),
              )
            }
          >
            <Icon name="trash" />
            {t.removeDuplicates}
          </button>
        </>
      )}
    </fieldset>
  );
}

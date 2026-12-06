import { usePendingFields } from "@open-document/ui/use-pending-fields";
import { tableStyleSettings } from "../core/xlsx-tables.js";
import { worksheetMessage } from "../web/spreadsheet-messages.js";
import { tableStyleLabel } from "./xlsx-table-style-label.js";
import type { XlsxTable, XlsxTableStyle } from "../web/xlsx.js";
import type { PanelProps } from "./panels.js";
import { messages } from "@open-document/ui/messages";
import { Icon } from "@open-document/ui/icons";
export const tableStyleNames = ["Medium", "Light", "Dark"].flatMap((family) =>
  Array.from(
    { length: family === "Medium" ? 28 : family === "Light" ? 21 : 11 },
    (_, index) => `TableStyle${family}${index + 1}`,
  ),
);

export function XlsxTableStyleForm({
  table,
  ...props
}: PanelProps & { table: XlsxTable }) {
  const [style, track] = usePendingFields(tableStyleSettings(table));
  if (props.file.format !== "xlsx") return null;
  const editor = props.file.editor,
    t = messages(props.state.locale);
  const custom = editor.currentState.tableStyles;
  const choices = tableStyleNames;
  function commit(patch: Partial<XlsxTableStyle>) {
    props.controller.run(() =>
      track(patch, editor.objects.setTableStyle(table.id, patch)),
    );
  }
  return (
    <fieldset disabled={!!table.readOnlyReason}>
      <legend>
        <Icon name="table-cells" />
        {t.tableStyle}
      </legend>
      <label>
        {t.tableStyleName}
        <select
          aria-label={t.tableStyleName}
          value={style.name ?? ""}
          onChange={(event) =>
            commit({ name: event.currentTarget.value || null })
          }
        >
          <option value="">{t.tableStyleNone}</option>
          {style.name &&
            !choices.includes(style.name) &&
            !custom.some((entry) => entry.name === style.name) && (
              <option value={style.name}>{style.name}</option>
            )}
          {custom.map((entry) => (
            <option
              key={entry.name}
              value={entry.name}
              disabled={!!entry.readOnlyReason}
            >
              {entry.name}
              {entry.readOnlyReason
                ? ` (${worksheetMessage(props.state.locale, entry.readOnlyReason)})`
                : ""}
            </option>
          ))}
          {choices
            .filter(
              (name) =>
                !custom.some(
                  (entry) => entry.name.toUpperCase() === name.toUpperCase(),
                ),
            )
            .map((name) => (
              <option key={name} value={name}>
                {tableStyleLabel(name, props.state.locale)}
              </option>
            ))}
        </select>
      </label>
      {(
        ["firstColumn", "lastColumn", "rowStripes", "columnStripes"] as const
      ).map((key) => (
        <label key={key}>
          <input
            type="checkbox"
            checked={style[key]}
            onChange={(event) => commit({ [key]: event.currentTarget.checked })}
          />
          {
            t[
              key === "firstColumn"
                ? "tableFirstColumn"
                : key === "lastColumn"
                  ? "tableLastColumn"
                  : key === "rowStripes"
                    ? "tableRowStripes"
                    : "tableColumnStripes"
            ]
          }
        </label>
      ))}
    </fieldset>
  );
}

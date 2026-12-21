import { useTargetDraftState } from "@wasmoffice/ui/target-draft";
import type { DocumentEditor } from "@wasmoffice/docx/web";
import type { DocxFormatting } from "@wasmoffice/docx/web";
import type { DocxCellMargins, DocxCellBorders } from "@wasmoffice/docx/web";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { DocxMargins } from "./docx-margins.js";
import { DocxBorders } from "./docx-borders.js";
import { DocxCellFill } from "./docx-cell-fill.js";
import { Icon } from "@wasmoffice/ui/icons";

export function DocxCellSelection({
  controller,
  state,
  editor,
  selected,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: DocumentEditor;
  selected: NonNullable<DocxFormatting["cellSelection"]["value"]>;
  disabled: boolean;
}) {
  const t = messages(state.locale);
  const margins: Partial<DocxCellMargins> = {};
  const borders: DocxCellBorders = {
    top: null,
    right: null,
    bottom: null,
    left: null,
    tl2br: null,
    tr2bl: null,
  };
  for (const side of ["top", "right", "bottom", "left"] as const) {
    const value = selected.margins[side];
    if (value.kind === "value") margins[side] = value.value;
  }
  for (const side of [
    "top",
    "right",
    "bottom",
    "left",
    "tl2br",
    "tr2bl",
  ] as const) {
    const border = selected.borders[side];
    if (border.kind === "value") borders[side] = border.value;
  }
  return (
    <section aria-label={t.selectedCells}>
      <h3>
        <Icon name="grid" />
        {t.selectedCells}: {selected.count}
      </h3>
      <p>{t.cellSelectionText}</p>
      <fieldset disabled={disabled}>
        <legend>
          <Icon name="paint-bucket" />
          {t.cellFill}
        </legend>
        {selected.fill.kind === "mixed" && <p>{t.mixed}</p>}
        <DocxCellFill
          controller={controller}
          state={state}
          editor={editor}
          fill={selected.fill.kind === "value" ? selected.fill.value : null}
        />
      </fieldset>
      <fieldset disabled={disabled}>
        <legend>
          <Icon name="align-objects-center" />
          {t.cellVerticalAlign}
        </legend>
        {selected.verticalAlign.kind === "mixed" && <p>{t.mixed}</p>}
        {(
          [
            ["top", t.alignTop],
            ["center", t.alignMiddle],
            ["bottom", t.alignBottom],
          ] as const
        ).map(([value, label]) => (
          <button
            type="button"
            key={value}
            aria-pressed={
              selected.verticalAlign.kind === "value" &&
              selected.verticalAlign.value === value
            }
            onClick={() =>
              controller.run(() =>
                editor.tables.editTable({ action: "cellVerticalAlign", value }),
              )
            }
          >
            {label}
          </button>
        ))}
        <button
          type="button"
          onClick={() =>
            controller.run(() =>
              editor.tables.editTable({
                action: "cellVerticalAlign",
                value: null,
              }),
            )
          }
        >
          <Icon name="format-painter" />
          {t.inheritStyleProperty}
        </button>
      </fieldset>
      <DocxMargins
        controller={controller}
        state={state}
        editor={editor}
        action="cellMargins"
        value={margins}
        label={t.cellMargins}
        disabled={disabled}
      />
      <DocxBorders
        controller={controller}
        state={state}
        editor={editor}
        cell={borders}
        disabled={disabled}
      />
      <label>
        <input
          type="checkbox"
          disabled={disabled}
          checked={
            selected.rowSplit.kind === "value" && selected.rowSplit.value
          }
          ref={(input) => {
            if (input) input.indeterminate = selected.rowSplit.kind === "mixed";
          }}
          onChange={(event) => {
            const value = event.currentTarget.checked;
            controller.run(() =>
              editor.tables.editTable({ action: "rowSplit", value }),
            );
          }}
        />
        {t.tableRowSplit}
      </label>
      <DocxRowHeight
        controller={controller}
        state={state}
        editor={editor}
        disabled={disabled}
        height={
          selected.rowHeight.kind === "value" ? selected.rowHeight.value : null
        }
        rule={
          selected.rowHeightRule.kind === "value"
            ? selected.rowHeightRule.value
            : null
        }
        maxHeight={selected.maxRowHeight}
      />
    </section>
  );
}

export function DocxRowHeight({
  controller,
  state,
  editor,
  disabled,
  height,
  rule,
  maxHeight,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: DocumentEditor;
  disabled: boolean;
  height: number | null;
  rule: "atLeast" | "exact" | null;
  maxHeight: number;
}) {
  const t = messages(state.locale);
  const [value, setValue] = useTargetDraftState(
    "",
    height === null ? "" : String(height),
  );
  const [mode, setMode] = useTargetDraftState<"atLeast" | "exact" | "">(
    "",
    rule ?? "",
  );
  const label =
    mode === "exact"
      ? t.rowHeightExactValue
      : mode === "atLeast"
        ? t.rowHeightMinimum
        : t.tableRowHeight;
  const valid =
    value !== "" &&
    mode !== "" &&
    Number.isFinite(Number(value)) &&
    Number(value) >= 0 &&
    Number(value) <= maxHeight &&
    Number.isInteger(Number(value) * 20);
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        if (valid)
          controller.run(() =>
            editor.tables.editTable({
              action: "rowHeight",
              value: Number(value),
              rule: mode,
            }),
          );
      }}
    >
      <fieldset disabled={disabled}>
        <legend>
          <Icon name="ruler" />
          {t.tableRowHeight}
        </legend>
        <label>
          {t.rowHeightRule}
          <select
            aria-label={t.rowHeightRule}
            value={mode}
            required
            onChange={(event) => {
              const value = event.currentTarget.value;
              if (value === "atLeast" || value === "exact") setMode(value);
            }}
          >
            {rule === null && (
              <option value="" disabled>
                {t.mixed}
              </option>
            )}
            <option value="atLeast">{t.rowHeightAtLeast}</option>
            <option value="exact">{t.rowHeightExact}</option>
          </select>
        </label>
        <label>
          {label}
          <input
            type="number"
            min={0}
            max={maxHeight}
            step={0.05}
            required
            value={value}
            placeholder={height === null ? t.mixed : undefined}
            onChange={(event) => setValue(event.currentTarget.value)}
          />
        </label>
        <button
          type="submit"
          aria-label={`${t.apply} ${label}`}
          disabled={!valid}
        >
          <Icon name="check" />
          {t.apply}
        </button>
      </fieldset>
    </form>
  );
}

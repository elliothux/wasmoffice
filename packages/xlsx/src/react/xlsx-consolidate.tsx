import { hasMultipleAreas } from "./xlsx-selection.js";
import { useState } from "react";
import { xlsxConsolidationSources } from "@open-document/wasm/engine-source";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import {
  consolidateFunctions,
  type XlsxConsolidateSettings,
  type XlsxConsolidation,
} from "../web/xlsx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { Icon } from "@open-document/ui/icons";

export function XlsxConsolidate({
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
    query = editor.currentState;
  const [sourceSheet, setSourceSheet] = useState(query.sheet);
  const multi = hasMultipleAreas(query.selection);
  const [initialSource] = useState(query.selection.address);
  const [sourceInput, setSourceInput] = useState<string>();
  const sourceRange = sourceInput ?? (multi ? "" : initialSource);
  const [targetEntered, setTargetEntered] = useState(false);
  const [settings, setSettings] = useState<XlsxConsolidateSettings>({
    sources: [],
    target: query.selection.address.split(":")[0]!,
    operation: "sum",
    leftLabels: false,
  });
  const [preview, setPreview] = useState<XlsxConsolidation>();
  const [overwrite, setOverwrite] = useState(false);
  const snapshot = editor.getSnapshot(),
    blocked =
      disabled ||
      snapshot.composition ||
      snapshot.dragging ||
      snapshot.paused ||
      snapshot.recoveryNeeded ||
      !!query.readOnlyReason;
  const target = multi && !targetEntered ? "" : settings.target;
  const ready =
    target.trim() &&
    preview &&
    preview.revision === query.revision &&
    preview.sheet === query.sheet &&
    preview.target === settings.target &&
    preview.operation === settings.operation &&
    preview.leftLabels === settings.leftLabels &&
    JSON.stringify(preview.sources) === JSON.stringify(settings.sources);
  const update = (value: XlsxConsolidateSettings) => {
    setSettings(value);
    setPreview(undefined);
    setOverwrite(false);
  };
  return (
    <fieldset disabled={blocked}>
      <legend>
        <Icon name="layers" />
        {t.consolidate}
      </legend>
      <p>{t.consolidateNotice}</p>
      {multi && (sourceInput === undefined || !targetEntered) && (
        <p>
          {state.locale === "zh-CN"
            ? "多选时，请手动输入源范围和目标单元格。"
            : "With multiple selections, enter the source range and target cell explicitly."}
        </p>
      )}
      <label>
        {t.consolidateSourceSheet}
        <select
          aria-label={t.consolidateSourceSheet}
          value={sourceSheet}
          onChange={(event) => setSourceSheet(event.currentTarget.value)}
        >
          {query.sheets.map((sheet) => (
            <option key={sheet.id} value={sheet.id}>
              {sheet.name}
            </option>
          ))}
        </select>
      </label>
      <label>
        {t.consolidateSourceRange}
        <input
          value={sourceRange}
          maxLength={64}
          onChange={(event) => setSourceInput(event.currentTarget.value)}
        />
      </label>
      <button
        type="button"
        disabled={
          !sourceRange || settings.sources.length >= xlsxConsolidationSources
        }
        onClick={() =>
          update({
            ...settings,
            sources: [
              ...settings.sources,
              { sheet: sourceSheet, range: sourceRange },
            ],
          })
        }
      >
        <Icon name="plus" />
        {t.consolidateAddSource}
      </button>
      <ol>
        {settings.sources.map((source, index) => (
          <li key={index}>
            {query.sheets.find((sheet) => sheet.id === source.sheet)?.name}:{" "}
            {source.range}
            <button
              type="button"
              aria-label={`${t.consolidateRemoveSource} ${index + 1}`}
              onClick={() =>
                update({
                  ...settings,
                  sources: settings.sources.filter((_, at) => at !== index),
                })
              }
            >
              <Icon name="trash" />
              {t.consolidateRemoveSource}
            </button>
          </li>
        ))}
      </ol>
      <label>
        {t.consolidateTarget}
        <input
          value={target}
          maxLength={64}
          onChange={(event) => {
            setTargetEntered(true);
            update({ ...settings, target: event.currentTarget.value });
          }}
        />
      </label>
      <label>
        {t.consolidateFunction}
        <select
          aria-label={t.consolidateFunction}
          value={settings.operation}
          onChange={(event) => {
            const operation = consolidateFunctions.find(
              (value) => value === event.currentTarget.value,
            );
            if (operation) update({ ...settings, operation });
          }}
        >
          {consolidateFunctions.map((operation) => (
            <option key={operation} value={operation}>
              {t[`consolidate_${operation}`]}
            </option>
          ))}
        </select>
      </label>
      <label>
        <input
          type="checkbox"
          checked={settings.leftLabels}
          onChange={(event) =>
            update({ ...settings, leftLabels: event.currentTarget.checked })
          }
        />
        {t.consolidateLabels}
      </label>
      <button
        type="button"
        disabled={!settings.sources.length || !target.trim()}
        onClick={() =>
          controller.run(async () => {
            setPreview(await editor.data.consolidation(settings));
            setOverwrite(false);
          })
        }
      >
        <Icon name="eye" />
        {t.consolidatePreview}
      </button>
      {preview && (
        <>
          <p>{preview.resultRange}</p>
          <p>
            {t.consolidateOccupied}: {preview.overwrittenCells}
          </p>
          <div style={{ overflow: "auto", maxHeight: "16rem" }}>
            <table aria-label={t.consolidatePreview}>
              <tbody>
                {preview.preview.map((row, index) => (
                  <tr key={index}>
                    {row.map((text, column) => (
                      <td key={column} style={{ whiteSpace: "pre-wrap" }}>
                        {text}
                      </td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {preview.overwrittenCells > 0 && (
            <label>
              <input
                type="checkbox"
                checked={overwrite}
                onChange={(event) => setOverwrite(event.currentTarget.checked)}
              />
              {t.consolidateOverwrite}
            </label>
          )}
          <button
            type="button"
            disabled={!ready || (preview.overwrittenCells > 0 && !overwrite)}
            onClick={() =>
              controller.run(() =>
                editor.objects.editSheet(
                  {
                    action: "consolidate",
                    settings,
                    sourceRevision: preview.revision,
                    overwrite,
                  },
                  preview.sheet,
                ),
              )
            }
          >
            <Icon name="layers" />
            {t.consolidate}
          </button>
        </>
      )}
    </fieldset>
  );
}

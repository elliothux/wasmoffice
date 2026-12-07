import { useLayoutEffect, useRef, useState } from "react";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { NativeSlot } from "@wasmoffice/ui/controls";
import { Icon } from "@wasmoffice/ui/icons";
import { messages } from "@wasmoffice/ui/messages";

export function XlsxStatistics({
  state,
  editor,
}: {
  state: UiSnapshot;
  editor: SpreadsheetEditor;
}) {
  const t = messages(state.locale),
    statistics = editor.currentState.statistics;
  const rows: [string, number | null][] = [
    [t.statisticsCount, statistics.count],
    [t.statisticsNumbers, statistics.countNumbers],
    [t.statisticsSum, statistics.sum],
    [t.statisticsAverage, statistics.average],
    [t.statisticsMin, statistics.min],
    [t.statisticsMax, statistics.max],
  ];
  return (
    <span
      role="group"
      className="wasmoffice-xlsx-statistics"
      aria-label={t.selectionStatistics}
      title={statistics.reason || undefined}
    >
      {rows.map(([label, value]) => (
        <span
          key={label}
          aria-label={label}
          data-empty={value === null || value === 0 || undefined}
        >
          {label}: {value ?? "—"}{" "}
        </span>
      ))}
      {statistics.reason && <span>{statistics.reason}</span>}
    </span>
  );
}

export function XlsxFormula({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: SpreadsheetEditor;
  disabled: boolean;
}) {
  const t = messages(state.locale),
    field = useRef<HTMLInputElement>(null),
    selection = editor.currentState.selection,
    calculationReason = editor.currentState.cells[0]?.calculationReason;
  const documentId = state.document?.documentId;
  const [expanded, setExpanded] = useState(false);
  const toggleLabel = expanded ? t.collapseFormulaBar : t.expandFormulaBar;
  const [draft, setDraft] = useState<{
    documentId: typeof documentId;
    value: string;
  }>();
  const surface = state.file?.surface;
  const sheet = selection.sheet;
  useLayoutEffect(() => {
    setDraft(undefined);
    const pick = (event: MouseEvent) => {
      if (
        event.target instanceof Element &&
        event.target.closest('[role="grid"]')
      )
        setDraft(undefined);
    };
    surface?.addEventListener("click", pick);
    return () => surface?.removeEventListener("click", pick);
  }, [surface, sheet]);
  const snapshot = editor.getSnapshot();
  useLayoutEffect(() => {
    editor.setFormulaLocale(state.locale, t.formulaInput);
  }, [editor, state.locale, t.formulaInput]);
  // A protected cell still permits navigation to another cell.
  const navigationDisabled =
    state.loading ||
    snapshot.paused ||
    snapshot.closed ||
    snapshot.composition ||
    snapshot.dragging ||
    snapshot.recoveryNeeded;
  return (
    <div className="wasmoffice-formula" data-expanded={expanded || undefined}>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          const range = field.current?.value.trim() ?? "";
          const submitted = draft;
          controller.run(async () => {
            await editor.objects.select(range);
            setDraft((current) =>
              current === submitted ? undefined : current,
            );
          });
        }}
      >
        <input
          key={documentId}
          ref={field}
          aria-label={t.cellRange}
          value={
            draft && draft.documentId === documentId
              ? draft.value
              : selection.address
          }
          onChange={(event) =>
            setDraft({ documentId, value: event.currentTarget.value })
          }
          onKeyDown={(event) => {
            if (event.key === "Escape" && !event.nativeEvent.isComposing) {
              event.preventDefault();
              event.stopPropagation();
              setDraft(undefined);
            }
          }}
          maxLength={32}
          required
          disabled={navigationDisabled}
        />
        <button type="submit" title={t.goToRange} disabled={navigationDisabled}>
          <Icon name="arrow-right" />
          <span className="wasmoffice-sr-only">{t.goToRange}</span>
        </button>
      </form>
      <label className="wasmoffice-formula-entry">
        <Icon name="function-fx" />
        <span className="wasmoffice-sr-only">{t.formulaInput}</span>
        <NativeSlot node={editor.formulaBar} />
      </label>
      <button
        type="button"
        className="wasmoffice-icon-command"
        aria-expanded={expanded}
        aria-label={toggleLabel}
        title={toggleLabel}
        onMouseDown={(event) => {
          if (event.button === 0) event.preventDefault();
        }}
        onClick={() => setExpanded((value) => !value)}
      >
        <Icon name={expanded ? "chevron-up" : "chevron-down"} />
      </button>
      {calculationReason && <span role="status">{calculationReason}</span>}
      <button
        type="button"
        className="wasmoffice-icon-command"
        title={t.calculateNow}
        disabled={disabled}
        onClick={() => controller.run(() => editor.data.recalculate())}
      >
        <Icon name="calculator" />
        <span className="wasmoffice-sr-only">{t.calculateNow}</span>
      </button>
      <label
        className="wasmoffice-formula-option"
        onMouseDown={(event) => {
          if (event.button === 0) event.preventDefault();
        }}
      >
        <input
          key={state.document?.documentId}
          type="checkbox"
          disabled={disabled}
          defaultChecked={editor.acceptValidationWarnings}
          onChange={(event) => {
            editor.acceptValidationWarnings = event.currentTarget.checked;
          }}
        />
        {t.acceptValidationWarnings}
      </label>
    </div>
  );
}

import { useEffect, useId, useState } from "react";
import { messages } from "@wasmoffice/ui/messages";
import type { DocxContentControl } from "../core/docx-content-controls.js";
import type { DocumentContentControls } from "../web/document-review.js";
import type { DocxPanelProps } from "./docx-format.js";

export function DocxContentControlsPanel({
  controller,
  state,
  editor,
  disabled,
}: DocxPanelProps) {
  const t = messages(state.locale);
  const { documentId, revision, composition } = editor.getSnapshot();
  const [result, setResult] = useState<DocumentContentControls>();
  const [error, setError] = useState("");
  useEffect(() => {
    if (composition) return;
    let active = true;
    async function loadControls() {
      try {
        const next = await editor.review.contentControls();
        if (!active) return;
        setResult(next);
        setError("");
      } catch (reason) {
        if (active) setError(String(reason));
      }
    }
    void loadControls();
    return () => {
      active = false;
    };
  }, [editor, documentId, revision, composition]);
  const stale =
    result?.documentId !== documentId || result.revision !== revision;
  return (
    <section aria-label={t.docxContentControls}>
      {error && <p role="alert">{error}</p>}
      {result?.items.length === 0 && <p>{t.docxContentControlsEmpty}</p>}
      {result?.items.map((control) => (
        <ControlValueForm
          key={result.documentId + ":" + result.revision + ":" + control.id}
          control={control}
          labels={t}
          disabled={disabled || stale || !!composition}
          apply={(value) =>
            controller.run(() =>
              editor.review.setContentControl(result, control.id, value),
            )
          }
          remove={() =>
            controller.run(() =>
              editor.review.removeContentControl(result, control.id),
            )
          }
        />
      ))}
    </section>
  );
}

function ControlValueForm({
  control,
  labels,
  disabled,
  apply,
  remove,
}: {
  control: DocxContentControl;
  labels: ReturnType<typeof messages>;
  disabled: boolean;
  apply(value: string): void;
  remove(): void;
}) {
  const listId = useId();
  const displayText = control.placeholder
    ? ""
    : control.text.replaceAll("\u2028", "\n");
  const [value, setValue] = useState(
    control.kind === "checkbox"
      ? String(control.checked)
      : control.kind === "date"
        ? control.date.slice(0, 10)
        : control.kind === "dropDownList"
          ? control.selectedValue ||
            control.choices.find((choice) => choice.label === displayText)
              ?.value ||
            ""
          : displayText,
  );
  const locked = !control.canFill;
  const label = control.title || control.tag || labels.docxContentControlValue;
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        apply(value);
      }}
    >
      <label>
        {label}
        {control.kind === "checkbox" ? (
          <input
            type="checkbox"
            checked={value === "true"}
            disabled={disabled || locked}
            onChange={(event) => setValue(String(event.currentTarget.checked))}
          />
        ) : control.kind === "dropDownList" ? (
          <select
            required
            value={value}
            disabled={disabled || locked}
            onChange={(event) => setValue(event.currentTarget.value)}
          >
            <option value="" disabled />
            {control.choices.map((choice) => (
              <option key={choice.value} value={choice.value}>
                {choice.label}
              </option>
            ))}
          </select>
        ) : control.multiline ? (
          <textarea
            value={value}
            disabled={disabled || locked}
            onChange={(event) => setValue(event.currentTarget.value)}
          />
        ) : (
          <input
            type={control.kind === "date" ? "date" : "text"}
            required={control.kind === "date"}
            list={control.kind === "comboBox" ? listId : undefined}
            value={value}
            disabled={disabled || locked}
            onChange={(event) => setValue(event.currentTarget.value)}
          />
        )}
      </label>
      {control.kind === "comboBox" && (
        <datalist id={listId}>
          {control.choices.map((choice) => (
            <option
              key={choice.value}
              value={choice.value}
              label={choice.label}
            />
          ))}
        </datalist>
      )}
      {locked && <p>{labels.docxContentControlLocked}</p>}
      <button type="submit" disabled={disabled || locked}>
        {labels.docxContentControlApply}
      </button>
      <button
        type="button"
        disabled={disabled || !control.canRemove}
        onClick={remove}
      >
        {labels.docxContentControlRemove}
      </button>
    </form>
  );
}

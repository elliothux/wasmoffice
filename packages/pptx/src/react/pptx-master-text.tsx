import { pptxReason } from "../web/presentation-messages.js";
import { useState } from "react";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type {
  PptxMasterTextStyle,
  PptxSlideEdit,
  PptxTextFormat,
} from "../web/pptx.js";
import {
  panelEditingUnavailable,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import { messages } from "@open-document/ui/messages";
import { TextField } from "./pptx-text-field.js";
import { PptxMasterParagraph } from "./pptx-master-paragraph.js";
import { Icon } from "@open-document/ui/icons";

export function PptxMasterText({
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
    { slide, editView } = editor.getSnapshot().data,
    styles = editView.textStyles;
  const [kind, setKind] = useState<PptxMasterTextStyle["kind"]>("title"),
    [level, setLevel] = useState(0);
  if (editView.kind !== "master") return null;
  const selected = styles.items.find(
    (item) => item.kind === kind && item.level === level,
  );
  const edit = (change: PptxSlideEdit) => {
    if (editor.getSnapshot().data.slide !== slide) return;
    const write = editor.editSlides(change, slide);
    controller.run(() => write);
    return write;
  };
  const apply = (format: PptxTextFormat | null) =>
    edit({ action: "masterTextStyle", kind, level, format });
  return (
    <fieldset disabled={panelEditingUnavailable(state) || !!styles.reason}>
      <legend>
        <Icon name="presentation" />
        {t.pptxMasterText}
      </legend>
      <label>
        {t.pptxMasterTextKind}
        <select
          disabled={disabled}
          aria-label={t.pptxMasterTextKind}
          value={kind}
          onChange={(event) => {
            const value = event.currentTarget.value;
            if (value === "title" || value === "body" || value === "other")
              setKind(value);
          }}
        >
          <option value="title">{t.pptxPlaceholder_title}</option>
          <option value="body">{t.pptxPlaceholder_body}</option>
          <option value="other">{t.pptxMasterTextOther}</option>
        </select>
      </label>
      <label>
        {t.pptxMasterTextLevel}
        <select
          disabled={disabled}
          aria-label={t.pptxMasterTextLevel}
          value={level}
          onChange={(event) => setLevel(Number(event.currentTarget.value))}
        >
          {Array.from({ length: 9 }, (_, index) => (
            <option key={index} value={index}>
              {index + 1}
            </option>
          ))}
        </select>
      </label>
      {selected?.format && (
        <>
          {(
            [
              ["font", t.fontFamily],
              ["size", t.fontSize],
              ["spacing", t.characterSpacing],
              ["color", t.textColor],
              ["highlight", t.highlightColor],
            ] as const
          ).map(([property, label]) => (
            <TextField
              key={JSON.stringify([
                kind,
                level,
                property,
                property === "size" || property === "spacing"
                  ? null
                  : selected.format?.[property],
              ])}
              property={property}
              label={label}
              value={selected.format?.[property] ?? null}
              mixed={t.mixed}
              apply={t.apply}
              disabled={!!selected.reason}
              busy={!!state.document?.blocking}
              pendingCommands={editor.pendingDocumentCommands}
              revision={state.document?.revision}
              onApply={apply}
            />
          ))}
          {(
            [
              ["bold", t.bold],
              ["italic", t.italic],
              ["underline", t.underline],
              ["strike", t.strike],
            ] as const
          ).map(([property, label]) => (
            <button
              key={property}
              type="button"
              aria-pressed={!!selected.format?.[property]}
              disabled={disabled || !!selected.reason}
              onClick={() =>
                apply({ [property]: !selected.format?.[property] })
              }
            >
              {label}
            </button>
          ))}
          {(["superscript", "subscript"] as const).map((script) => (
            <button
              key={script}
              type="button"
              aria-pressed={selected.format?.script === script}
              disabled={disabled || !!selected.reason}
              onClick={() =>
                apply({
                  script:
                    selected.format?.script === script ? "baseline" : script,
                })
              }
            >
              {t[script]}
            </button>
          ))}
          <button
            type="button"
            disabled={
              disabled || !!selected.reason || !selected.format.highlight
            }
            onClick={() => apply({ highlight: "" })}
          >
            <Icon name="eraser" />
            {t.highlight_none}
          </button>
        </>
      )}
      <button
        type="button"
        disabled={disabled || !selected || !!selected.reason}
        onClick={() => apply(null)}
      >
        <Icon name="undo" />
        {t.pptxResetMasterText}
      </button>
      {(styles.reason || selected?.reason) && (
        <p>{pptxReason(state.locale, styles.reason || selected?.reason)}</p>
      )}
      {selected && (
        <PptxMasterParagraph
          key={`${kind}:${level}`}
          state={state}
          paragraph={selected.paragraph}
          disabled={disabled || !!styles.reason}
          apply={(format) =>
            edit({ action: "masterParagraphStyle", kind, level, format })
          }
        />
      )}
    </fieldset>
  );
}

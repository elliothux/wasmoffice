import type { DocumentEditor } from "../web/editor.js";
import type { TabStop } from "../web/foundation.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";

import { DocxTabFields } from "./docx-tab-fields.js";
import { Icon } from "@open-document/ui/icons";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";

interface Props {
  controller: EditorController;
  state: UiSnapshot;
  editor: DocumentEditor;
  disabled: boolean;
}

export function DocxTabs({ controller, state, editor, disabled }: Props) {
  const t = messages(state.locale);
  const snapshot = editor.getSnapshot();
  const current = snapshot.data.formatting?.paragraph.tabs;
  const selection = snapshot.data.selection;
  const scope = paragraphScope(selection);
  const apply = (
    edit: (current: TabStop[] | undefined) => TabStop[] | null | undefined,
  ) => {
    if (!scope) return;
    controller.run(() =>
      editor.formatting.setParagraphFormat((latest) => {
        if (
          controller.getUiSnapshot().file?.editor !== editor ||
          paragraphScope(latest.selection) !== scope ||
          !latest.formatting ||
          latest.formatting.paragraphReason
        )
          return;
        const value = latest.formatting.paragraph.tabs;
        const stops = value.kind === "value" ? value.value : undefined;
        const tabs = edit(stops);
        if (tabs === undefined || tabs === stops) return;
        return {
          tabs: tabs && [...tabs].sort((a, b) => a.position - b.position),
        };
      }),
    );
  };
  return (
    <fieldset disabled={disabled || !selection}>
      <legend>
        <Icon name="key-tab" />
        {t.tabStops}
      </legend>
      {current?.kind === "mixed" && <p>{t.mixed}</p>}
      <DocxTabFields
        key={`${snapshot.documentId}:${scope}`}
        draft={current?.kind === "value" ? current.value : []}
        editStops={(edit) => apply((stops) => stops && edit(stops))}
        locale={state.locale}
        commitPositions
        allowAdd={current?.kind === "value"}
      />
      <button type="button" onClick={() => apply(() => [])}>
        <Icon name="eraser" />
        {t.clearTabStops}
      </button>
      <button type="button" onClick={() => apply(() => null)}>
        <Icon name="undo" />
        {t.restoreTabStops}
      </button>
    </fieldset>
  );
}

function paragraphScope(
  selection: ReturnType<DocumentEditor["getSnapshot"]>["data"]["selection"],
): string {
  if (!selection) return "";
  const { anchor, focus } = selection;
  return anchor.paragraph === focus.paragraph
    ? String(anchor.paragraph)
    : JSON.stringify(selection);
}

export function DocxDefaultTab({ controller, state, editor, disabled }: Props) {
  const t = messages(state.locale);
  const snapshot = editor.getSnapshot();
  const apply = (interval: number | null) =>
    controller.run(() => editor.formatting.setDefaultTabStop(interval, false));
  return (
    <fieldset disabled={disabled}>
      <legend>
        <Icon name="key-tab" />
        {t.defaultTabStop}
      </legend>
      <label>
        {t.defaultTabInterval}
        <CommitNumberInput
          key={snapshot.documentId}
          label={t.defaultTabInterval}
          min={0}
          max={1584}
          step={0.05}
          value={snapshot.data.defaultTabStop}
          accept={(interval) => Number.isInteger(interval * 20)}
          apply={apply}
        />
      </label>
      <button type="button" onClick={() => apply(null)}>
        <Icon name="undo" />
        {t.restoreDefaultTab}
      </button>
    </fieldset>
  );
}

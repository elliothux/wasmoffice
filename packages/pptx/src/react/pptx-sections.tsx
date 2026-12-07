import { EditorPanelHeading } from "@open-document/ui/panel-heading";
import { useTargetDraftState } from "@open-document/ui/target-draft";
import { pptxReason } from "../web/presentation-messages.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { PptxSlideEdit } from "../web/pptx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { Icon } from "@open-document/ui/icons";

export function PptxSections({
  editor,
  controller,
  state,
  disabled,
}: {
  editor: PresentationEditor;
  controller: EditorController;
  state: UiSnapshot;
  disabled: boolean;
}) {
  const t = messages(state.locale),
    query = editor.query,
    sections = query.sections;
  const current = sections.items.find((s) => s.slides.includes(query.slide));
  const [id, setId] = useTargetDraftState(query.slide, current?.id ?? "");
  const selected = sections.items.find((s) => s.id === id);
  const [name, setName] = useTargetDraftState(
    id,
    selected?.name ?? t.defaultSection,
  );
  const position = sections.items.findIndex((s) => s.id === id);
  const edit = (change: PptxSlideEdit) =>
    controller.run(() => editor.editSlides(change));
  return (
    <fieldset disabled={disabled || !!sections.reason}>
      <EditorPanelHeading as="legend">
        <Icon name="list-nested" />
        {t.sections}
      </EditorPanelHeading>
      <label>
        {t.section}
        <select
          aria-label={t.section}
          value={id}
          onChange={(e) => {
            const value = e.currentTarget.value;
            setId(value);
            setName(
              sections.items.find((s) => s.id === value)?.name ??
                t.defaultSection,
            );
          }}
        >
          <option value="">{t.newSection}</option>
          {sections.items.map((s) => (
            <option key={s.id} value={s.id}>
              {s.name || t.defaultSection} ({s.slides.length})
            </option>
          ))}
        </select>
      </label>
      <label>
        {t.sectionName}
        <input
          aria-label={t.sectionName}
          value={name}
          maxLength={255}
          onChange={(e) => setName(e.currentTarget.value)}
        />
      </label>
      <button
        type="button"
        disabled={sections.items.length >= 256 || !name.trim()}
        onClick={() => edit({ action: "sectionAdd", name })}
      >
        <Icon name="plus" />
        {t.addSection}
      </button>
      <button
        type="button"
        disabled={!selected || !name.trim()}
        onClick={() => edit({ action: "sectionRename", id, name })}
      >
        <Icon name="pen" />
        {t.renameSection}
      </button>
      <button
        type="button"
        disabled={!selected}
        onClick={() => edit({ action: "sectionRemove", id })}
      >
        <Icon name="trash" />
        {t.removeSection}
      </button>
      <button
        type="button"
        disabled={sections.items.length === 0}
        onClick={() => edit({ action: "sectionRemoveAll" })}
      >
        <Icon name="trash" />
        {t.removeAllSections}
      </button>
      <button
        type="button"
        disabled={
          !selected ||
          selected.slides.length >= query.slides.length ||
          !!query.slideOrderReason
        }
        onClick={() => edit({ action: "sectionDelete", id })}
      >
        <Icon name="trash" />
        {t.deleteSectionSlides}
      </button>
      <button
        type="button"
        disabled={!selected || position <= 0 || !!query.slideOrderReason}
        onClick={() => edit({ action: "sectionMove", id, index: position - 1 })}
      >
        <Icon name="chevron-up" />
        {t.sectionEarlier}
      </button>
      <button
        type="button"
        disabled={
          !selected ||
          position + 1 >= sections.items.length ||
          !!query.slideOrderReason
        }
        onClick={() => edit({ action: "sectionMove", id, index: position + 1 })}
      >
        <Icon name="chevron-down" />
        {t.sectionLater}
      </button>
      {sections.reason && <p>{pptxReason(state.locale, sections.reason)}</p>}
    </fieldset>
  );
}

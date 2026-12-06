import { pptxReason } from "../web/presentation-messages.js";
import { useLayoutEffect, useRef, useState } from "react";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";
import type { PptxGuide, PptxSnapSettings } from "../web/pptx.js";
import type { PanelProps } from "./panels.js";
import { messages } from "@open-document/ui/messages";
import {
  pptxGridSpacingMaxPoints,
  pptxGridUnitsPerPoint,
  pptxGuideCount,
} from "@open-document/wasm/engine-source";
import { Icon } from "@open-document/ui/icons";

export function PptxGuides({ controller, state, file, disabled }: PanelProps) {
  const group = useRef<HTMLFieldSetElement>(null);
  const [focusAfterReturn, setFocusAfterReturn] = useState(false);
  const query =
      file.format === "pptx" ? file.editor.getSnapshot().data : undefined,
    t = messages(state.locale);
  useLayoutEffect(() => {
    if (!focusAfterReturn || disabled || query?.editView.kind !== "slide")
      return;
    setFocusAfterReturn(false);
    const root = group.current?.getRootNode();
    if (
      (root instanceof Document || root instanceof ShadowRoot) &&
      (!root.activeElement || root.activeElement === document.body)
    )
      group.current
        ?.querySelector<HTMLInputElement>('input[type="checkbox"]:enabled')
        ?.focus();
  }, [disabled, focusAfterReturn, query?.editView.kind]);
  if (file.format !== "pptx" || !query) return null;
  const editor = file.editor,
    { visible, items } = query.guides,
    edit = (visible: boolean, items: PptxGuide[]) =>
      editor.editSlides(
        { action: "guides", visible, items },
        query.slide,
        query.revision,
      ),
    apply = (visible: boolean, items: PptxGuide[]) =>
      controller.run(() => edit(visible, items)),
    add = (orientation: PptxGuide["orientation"]) => {
      const previous = items.filter((item) => item.orientation === orientation),
        size = orientation === "horz" ? query.height : query.width,
        position = previous.length
          ? Math.min(
              size,
              Math.max(...previous.map((item) => item.position)) + 12.5,
            )
          : size / 2;
      apply(true, [...items, { orientation, position }]);
    };
  const returnToEdit =
    query.editView.kind !== "slide" &&
    query.guides.reason === "Return to slide view for page settings";
  return (
    <div>
      {returnToEdit && (
        <button
          type="button"
          disabled={disabled || !!query.editView.reason}
          onClick={() =>
            controller.run(async () => {
              await editor.showSlide(query.editView.slide, {
                focusCanvas: false,
              });
              setFocusAfterReturn(true);
            })
          }
        >
          <Icon name="undo" />
          {t.pptxReturnToEditGuides.replace(
            "{page}",
            String(editor.getSnapshot().page + 1),
          )}
        </button>
      )}
      <fieldset
        key={query.slide}
        ref={group}
        disabled={disabled || !!query.guides.reason}
      >
        <legend>
          <Icon name="ruler" />
          {t.pptxGuides}
        </legend>
        <label>
          <SettingCheckbox
            controller={controller}
            checked={visible}
            edit={(next) => edit(next, items)}
          />
          {t.pptxShowGuides}
        </label>
        <p>{t.pptxGuidesHint}</p>
        <button
          type="button"
          disabled={items.length >= pptxGuideCount}
          onClick={() => add("horz")}
        >
          <Icon name="plus" />
          {t.pptxAddHorizontalGuide}
        </button>
        <button
          type="button"
          disabled={items.length >= pptxGuideCount}
          onClick={() => add("vert")}
        >
          <Icon name="plus" />
          {t.pptxAddVerticalGuide}
        </button>
        <ol>
          {items.map((item, index) => (
            <li key={index}>
              <label>
                {item.orientation === "horz"
                  ? t.pptxHorizontalGuide
                  : t.pptxVerticalGuide}{" "}
                {index + 1}
                <CommitNumberInput
                  key={item.position}
                  step={0.125}
                  min={-268435456}
                  max={268435455.875}
                  label={`${t.pptxGuidePosition} ${index + 1}`}
                  value={item.position}
                  apply={(position) =>
                    apply(
                      visible,
                      items.map((guide, i) =>
                        i === index ? { ...guide, position } : guide,
                      ),
                    )
                  }
                />
              </label>
              <button
                type="button"
                aria-label={`${t.pptxRemoveGuide} ${index + 1}`}
                onClick={() =>
                  apply(
                    visible,
                    items.filter((_, i) => i !== index),
                  )
                }
              >
                <Icon name="trash" />
                {t.pptxRemoveGuide}
              </button>
            </li>
          ))}
        </ol>
        <button
          type="button"
          disabled={!items.length}
          onClick={() => apply(visible, [])}
        >
          <Icon name="eraser" />
          {t.pptxClearGuides}
        </button>
      </fieldset>
      {query.guides.reason && !returnToEdit && (
        <p>{pptxReason(state.locale, query.guides.reason)}</p>
      )}
    </div>
  );
}

export function PptxSnapping({
  controller,
  state,
  file,
  disabled,
}: PanelProps) {
  const query =
      file.format === "pptx" ? file.editor.getSnapshot().data : undefined,
    t = messages(state.locale);
  const actualVisible = file.format === "pptx" && file.editor.gridVisible;
  if (file.format !== "pptx" || !query) return null;
  const editor = file.editor,
    value = query.snapping,
    { grid, objects, spacing } = value;
  const edit = (change: Partial<PptxSnapSettings>) =>
    editor.editSlides(
      { action: "snapping", grid, objects, spacing, ...change },
      query.slide,
      query.revision,
    );
  return (
    <div>
      <label>
        <SettingCheckbox
          controller={controller}
          disabled={disabled || !!value.reason}
          checked={actualVisible}
          edit={(next) => editor.setGridVisible(next)}
        />
        {t.pptxShowGrid}
      </label>
      <fieldset disabled={disabled || !!value.reason}>
        <legend>
          <Icon name="grid" />
          {t.pptxSnapping}
        </legend>
        <label>
          <SettingCheckbox
            controller={controller}
            checked={grid}
            edit={(grid) => edit({ grid })}
          />
          {t.pptxSnapToGrid}
        </label>
        <label>
          <SettingCheckbox
            controller={controller}
            checked={objects}
            edit={(objects) => edit({ objects })}
          />
          {t.pptxSnapToObjects}
        </label>
        <label>
          {t.pptxGridSpacing}
          <CommitNumberInput
            key={spacing}
            min={1 / pptxGridUnitsPerPoint}
            max={pptxGridSpacingMaxPoints}
            step="any"
            value={spacing}
            apply={(spacing) => controller.run(() => edit({ spacing }))}
          />
        </label>
        <p>{t.pptxSnappingHint}</p>
      </fieldset>
      {value.reason && value.reason !== query.guides.reason && (
        <p>{pptxReason(state.locale, value.reason)}</p>
      )}
    </div>
  );
}

function SettingCheckbox({
  controller,
  checked,
  edit,
  disabled,
}: {
  controller: PanelProps["controller"];
  checked: boolean;
  edit(checked: boolean): Promise<void>;
  disabled?: boolean;
}) {
  const [pending, setPending] = useState<boolean>();
  return (
    <input
      type="checkbox"
      checked={pending ?? checked}
      disabled={disabled || pending !== undefined}
      onChange={(event) => {
        const next = event.currentTarget.checked;
        setPending(next);
        controller.run(() => edit(next).finally(() => setPending(undefined)));
      }}
    />
  );
}

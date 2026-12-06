import { pptxReason } from "../web/presentation-messages.js";
import { useLayoutEffect, useRef } from "react";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";
import type { PptxObjectEdit } from "../core/pptx-object-edit.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import { PresentationInputError } from "../web/presentation-input-error.js";
import { assertPresentationSelection } from "../web/presentation-selection.js";
import {
  panelEditingUnavailable,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import type { Messages } from "@open-document/ui/messages-en";
import { messages } from "@open-document/ui/messages";
import { Icon } from "@open-document/ui/icons";

function adjustmentLabel(preset: string, name: string): keyof Messages {
  switch (preset) {
    case "mathPlus":
      return "mathSymbolThickness";
    case "mathEqual":
      return name === "adj1" ? "mathSymbolThickness" : "mathEqualGap";
    case "round2SameRect":
    case "round2DiagRect":
      return name === "adj1"
        ? "shapeFirstCornerRadius"
        : "shapeSecondCornerRadius";
    case "snipRoundRect":
      return name === "adj1" ? "cornerRadius" : "shapeCornerCut";
    case "snip2SameRect":
    case "snip2DiagRect":
      return name === "adj1" ? "shapeFirstCornerCut" : "shapeSecondCornerCut";
    case "bentConnector5":
    case "curvedConnector5":
      if (name === "adj1") return "connectorFirstHorizontalBend";
      return name === "adj2"
        ? "connectorVerticalBend"
        : "connectorSecondHorizontalBend";
    case "bentConnector4":
    case "curvedConnector4":
      return name === "adj1"
        ? "connectorHorizontalBend"
        : "connectorVerticalBend";
    case "bentConnector3":
    case "curvedConnector3":
      return "connectorBend";
    case "roundRect":
    case "round1Rect":
      return "cornerRadius";
    case "donut":
      return "shapeRingThickness";
    case "triangle":
      return "triangleApex";
    case "chevron":
    case "homePlate":
      return "arrowHead";
    case "hexagon":
      return "shapeSideInset";
    case "octagon":
    case "snip1Rect":
      return "shapeCornerCut";
    case "plus":
      return "shapeArmInset";
  }
  if (name === "adj")
    return preset.startsWith("star") ? "shapeInnerRadius" : "shapeSlant";
  if (name === "adj1") return "arrowShaft";
  if (
    name === "adj2" &&
    [
      "quadArrow",
      "leftRightUpArrow",
      "leftUpArrow",
      "bentUpArrow",
      "curvedRightArrow",
    ].includes(preset)
  )
    return "arrowHeadWidth";
  return "arrowHead";
}

export function PptxShapeAdjustments({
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
  const t = messages(state.locale);
  const { data: query, revision } = editor.getSnapshot();
  const { selection } = query;
  const objects = query.objects.filter((object) =>
    selection.objects.includes(object.id),
  );
  const first = objects[0]?.shapeAdjustments;
  const reason = objects.find((object) => object.shapeAdjustments.reason)
    ?.shapeAdjustments.reason;
  const compatible =
    first &&
    objects.every(
      ({ shapeAdjustments }) =>
        (shapeAdjustments.preset === first.preset ||
          first.values.every(
            (guide) =>
              guide.name !== "adj" &&
              adjustmentLabel(first.preset, guide.name) ===
                adjustmentLabel(shapeAdjustments.preset, guide.name),
          )) &&
        shapeAdjustments.values.map((guide) => guide.name).join() ===
          first.values.map((guide) => guide.name).join(),
    );
  const unavailable =
    panelEditingUnavailable(state, { keepFocusDuringSave: true }) ||
    selection.mode !== "object" ||
    !!reason ||
    !compatible;
  const pending = editor.pendingDocumentCommands;
  const readOnly = disabled || state.saving || pending > 0;
  const owner = useRef(Symbol()).current;
  const resetting = useRef<HTMLButtonElement>(null);
  useLayoutEffect(
    () => () => editor.appearancePreview.finish(owner),
    [editor, owner, revision, unavailable],
  );
  function apply(
    name: Extract<PptxObjectEdit, { action: "shapeAdjustment" }>["name"],
    value: number | null,
  ) {
    const write = editor.editObjects(
      { action: "shapeAdjustment", name, value },
      () => {
        const current = editor.getSnapshot().data;
        assertPresentationSelection(selection, current.selection);
        if (current === query) return;
        if (current.readOnlyReason)
          throw new PresentationInputError(current.readOnlyReason);
        for (const original of objects) {
          const adjustments = current.objects.find(
            (object) => object.id === original.id,
          )?.shapeAdjustments;
          const guide = adjustments?.values.find(
            (guide) => guide.name === name,
          );
          if (
            !guide ||
            adjustments?.preset !== original.shapeAdjustments.preset
          )
            throw new PresentationInputError(
              "The selected objects have changed",
            );
          if (adjustments.reason)
            throw new PresentationInputError(adjustments.reason);
          if (value !== null && value > guide.maximum)
            throw new PresentationInputError(
              "Shape adjustment exceeds its geometric limit",
            );
        }
      },
    );
    editor.appearancePreview.finish(owner, write);
    controller.run(() => write);
    return write;
  }
  if (!first?.values.length) return null;
  return (
    <fieldset disabled={unavailable}>
      <legend>
        <Icon name="adjust" />
        {t.shapeAdjustments}
      </legend>
      {first.values.map((guide) => {
        const label = t[adjustmentLabel(first.preset, guide.name)];
        const mixed = objects.some(
          (o) =>
            o.shapeAdjustments.values.find((v) => v.name === guide.name)
              ?.value !== guide.value,
        );
        const maximum = Math.min(
          ...objects.map(
            (o) =>
              o.shapeAdjustments.values.find((v) => v.name === guide.name)
                ?.maximum ?? 0,
          ),
        );
        const adjustment = (percent: number) =>
          Math.min(percent / 100, maximum);
        return (
          <div
            key={guide.name}
            onBlurCapture={({ currentTarget, relatedTarget, target }) => {
              if (
                resetting.current &&
                relatedTarget === resetting.current &&
                currentTarget.contains(relatedTarget) &&
                target instanceof HTMLInputElement
              )
                target.value = "";
            }}
          >
            <label>
              {label}
              <CommitNumberInput
                label={label}
                value={mixed ? null : guide.value * 100}
                placeholder={t.mixed}
                min={0}
                max={maximum * 100}
                step="any"
                revision={revision}
                commitUnchanged
                readOnly={readOnly}
                pendingCommands={state.saving ? undefined : pending}
                onDraftChange={(percent) => {
                  if (percent === null) editor.appearancePreview.finish(owner);
                  else
                    editor.appearancePreview.update(
                      owner,
                      selection,
                      {
                        operation: "previewShapeAdjustmentPptx",
                        name: guide.name,
                        value: adjustment(percent),
                      },
                      (error) => controller.report(error),
                    );
                }}
                apply={(percent) => apply(guide.name, adjustment(percent))}
              />
            </label>
            <button
              type="button"
              aria-label={`${t.resetShapeAdjustment}: ${label}`}
              aria-disabled={readOnly || undefined}
              onPointerDown={(event) => event.preventDefault()}
              onClick={(event) => {
                if (readOnly) return;
                // Move focus only once the click can discard the pending input.
                resetting.current = event.currentTarget;
                event.currentTarget.focus();
                resetting.current = null;
                void apply(guide.name, null);
              }}
            >
              <Icon name="undo" />
              {t.resetShapeAdjustment}
            </button>
          </div>
        );
      })}
      {reason && <p>{pptxReason(state.locale, reason)}</p>}
    </fieldset>
  );
}

import { useLayoutEffect, useRef, useSyncExternalStore } from "react";
import { preventImeLineBreak } from "@open-document/web-core/text-input";
import type { PdfDraftPatch, PdfEditor } from "../web/index.js";
import {
  pdfDraftControls,
  pdfInkPadLabel,
  type PdfDraftControl,
} from "../web/pdf-draft-controls.js";
import { PdfInkPad } from "../web/pdf-ink-pad.js";
import { pdfDraftPlacement } from "../web/pdf-property-draft.js";

export function PdfDraftForm({
  editor,
  disabled,
  locale,
}: {
  editor: PdfEditor;
  disabled: boolean;
  locale: string;
}) {
  const draft = useSyncExternalStore(
    editor.subscribe,
    () => editor.getSnapshot().data.propertyDraft,
  );
  const root = useRef<HTMLDivElement>(null);
  const composing = useRef<EventTarget | null>(null);
  const first = useRef<HTMLElement>(null);
  const padCanvas = useRef<HTMLCanvasElement>(null);
  const pad = useRef<PdfInkPad>(null);
  const hasInk = !!draft?.values.ink;

  useLayoutEffect(() => {
    const element = root.current;
    if (!element) return;
    const beforeInput = (event: InputEvent) =>
      preventImeLineBreak(event, composing.current === event.target);
    element.addEventListener("beforeinput", beforeInput);
    return () => {
      element.removeEventListener("beforeinput", beforeInput);
      if (composing.current) editor.setDraftComposition(false);
    };
  }, [editor]);
  useLayoutEffect(() => {
    const canvas = padCanvas.current;
    if (!hasInk || !canvas) return;
    const bound = new PdfInkPad(
      canvas,
      editor.inputLimits,
      (strokes) => editor.updateDraft({ ink: { strokes } }),
      editor.setDraftInking,
    );
    pad.current = bound;
    return () => {
      pad.current = null;
      bound.dispose();
    };
  }, [editor, hasInk]);
  useLayoutEffect(() => {
    if (draft?.values.ink)
      pad.current?.sync({
        disabled,
        strokes: draft.values.ink.strokes,
        placement: pdfDraftPlacement(draft.values.object),
      });
  }, [draft, disabled]);
  useLayoutEffect(() => {
    if (draft?.focus === "ink-pad") padCanvas.current?.focus();
    else if (draft?.focus) first.current?.focus();
  }, [draft?.target, draft?.focus]);

  const groups = draft
    ? pdfDraftControls(
        draft,
        editor.snapshot,
        editor.inputLimits.textUnits,
        locale,
      )
    : [];
  return (
    <div
      ref={root}
      onCompositionStart={(event) => {
        composing.current = event.target;
        editor.setDraftComposition(true);
      }}
      onCompositionEnd={() => {
        composing.current = null;
        editor.setDraftComposition(false);
      }}
    >
      {groups.map(({ key, legend, controls }) => {
        const fields = controls.map((control) => (
          <DraftField
            key={control.key}
            control={control}
            disabled={disabled || !!control.disabled}
            change={editor.updateDraft}
            focus={draft?.focus === control.key ? first : undefined}
          />
        ));
        if (legend)
          return (
            <fieldset key={key}>
              <legend>{legend}</legend>
              {fields}
            </fieldset>
          );
        return (
          <div key={key}>
            {key === "ink" && (
              <div data-pdf-control="ink-pad" style={{ position: "relative" }}>
                <span>{pdfInkPadLabel(locale, false)}</span>
                <canvas
                  ref={padCanvas}
                  width={400}
                  height={160}
                  tabIndex={0}
                  style={{ touchAction: "none", maxWidth: "100%" }}
                  aria-label={pdfInkPadLabel(locale, false)}
                  aria-disabled={disabled}
                />
              </div>
            )}
            {fields}
          </div>
        );
      })}
    </div>
  );
}

function DraftField({
  control,
  disabled,
  change,
  focus,
}: {
  control: PdfDraftControl;
  disabled: boolean;
  change(patch: PdfDraftPatch): void;
  focus: React.RefObject<HTMLElement | null> | undefined;
}) {
  const props = {
    "aria-label": control.label,
    disabled,
    ref: (element: HTMLElement | null) => {
      if (focus) focus.current = element;
    },
  };
  let field: React.ReactNode;
  switch (control.kind) {
    case "select":
      field = (
        <select
          {...props}
          value={control.value}
          size={control.size}
          multiple={control.multiple}
          onChange={(event) =>
            change(
              control.change(
                event.currentTarget.value,
                Array.from(
                  event.currentTarget.selectedOptions,
                  (option) => option.value,
                ),
              ),
            )
          }
        >
          {control.options.map(({ value, label }) => (
            <option key={value} value={value}>
              {label}
            </option>
          ))}
        </select>
      );
      break;
    case "checkbox":
      field = (
        <input
          {...props}
          type="checkbox"
          checked={control.value}
          onChange={(event) =>
            change(control.change(event.currentTarget.checked))
          }
        />
      );
      break;
    case "textarea":
      field = (
        <textarea
          {...props}
          rows={control.rows}
          maxLength={control.maxLength}
          value={control.value}
          onChange={(event) =>
            change(control.change(event.currentTarget.value))
          }
        />
      );
      break;
    default:
      field = (
        <input
          {...props}
          type={control.kind}
          value={control.value}
          min={control.min}
          max={control.max}
          step={control.step}
          maxLength={control.maxLength}
          onChange={(event) =>
            change(control.change(event.currentTarget.value))
          }
        />
      );
  }
  return (
    <label data-pdf-control={control.key}>
      <span>{control.caption ?? control.label}</span>
      {field}
    </label>
  );
}

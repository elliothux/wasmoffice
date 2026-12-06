import { useState } from "react";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";
import { Icon } from "@open-document/ui/icons";
import { messages } from "@open-document/ui/messages";
import type { PptxObject, PptxObjectEdit } from "../core/pptx.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import { pptxReason } from "../web/presentation-messages.js";
import type { EditorController, UiSnapshot } from "./context.js";

type TextFrame = PptxObject["textFrame"];

function TextFrameCheckbox({
  label,
  confirmed,
  apply,
}: {
  label: string;
  confirmed: boolean | null;
  apply(checked: boolean): Promise<void>;
}) {
  const [pending, setPending] = useState<{ checked: boolean }>();
  const value = pending?.checked ?? confirmed;
  return (
    <label>
      <input
        type="checkbox"
        checked={value ?? false}
        ref={(input) => {
          if (input) input.indeterminate = value === null;
        }}
        onChange={(event) => {
          const next = { checked: event.currentTarget.checked };
          setPending(next);
          const settled = () =>
            setPending((current) => (current === next ? undefined : current));
          void apply(next.checked).then(settled, settled);
        }}
      />
      {label}
    </label>
  );
}

export function PptxTextFrame({
  controller,
  state,
  editor,
  selectedObjects,
  revision,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  selectedObjects: readonly PptxObject[];
  revision: number;
  disabled: boolean;
}) {
  const t = messages(state.locale);
  const frames = selectedObjects.map((object) => object.textFrame);
  const first = frames[0];
  const reason = frames.find((frame) => frame.reason)?.reason;
  const value = <K extends keyof TextFrame>(key: K): TextFrame[K] | null =>
    first && frames.every((frame) => frame[key] === first[key])
      ? first[key]
      : null;
  const submit = (change: PptxObjectEdit) => {
    const write = editor.editObjects(change);
    controller.run(() => write);
    return write;
  };
  const number = (
    label: string,
    current: number | null,
    min: number,
    max: number,
    change: (next: number) => PptxObjectEdit,
    step: number | "any" = "any",
  ) => (
    <label key={label}>
      {label}
      <CommitNumberInput
        label={label}
        value={current}
        placeholder={current === null ? t.mixed : ""}
        min={min}
        max={max}
        step={step}
        revision={revision}
        pendingCommands={state.document?.busy}
        preserveFocusedDraft
        apply={(next) => submit(change(next))}
      />
    </label>
  );
  const choice = <T extends string>(
    label: string,
    current: string | null,
    options: readonly (readonly [T, string])[],
    change: (next: T) => PptxObjectEdit,
  ) => (
    <label>
      {label}
      <select
        aria-label={label}
        value={current ?? ""}
        onChange={(event) => {
          const next = options.find(
            ([key]) => key === event.currentTarget.value,
          );
          if (next) void submit(change(next[0]));
        }}
      >
        {current === null && (
          <option value="" disabled>
            {t.mixed}
          </option>
        )}
        {options.map(([key, title]) => (
          <option key={key} value={key}>
            {title}
          </option>
        ))}
      </select>
    </label>
  );
  return (
    <fieldset disabled={disabled || !first || !!reason}>
      <legend>
        <Icon name="text-box" />
        {t.textFrame}
      </legend>
      {choice(
        t.textDirection,
        value("direction"),
        [
          ["horz", t.textHorizontal],
          ["vert", t.textClockwise],
          ["vert270", t.textCounterclockwise],
        ],
        (direction) => ({ action: "textDirection", direction }),
      )}
      <TextFrameCheckbox
        label={t.textUpright}
        confirmed={value("upright")}
        apply={(upright) => submit({ action: "textUpright", upright })}
      />
      {number(t.textRotation, value("rotation"), -360, 360, (angle) => ({
        action: "textRotation",
        angle,
      }))}
      {number(t.textInsetLeft, value("left"), 0, 14400, (left) => ({
        action: "textInsets",
        left,
      }))}
      {number(t.textInsetTop, value("top"), 0, 14400, (top) => ({
        action: "textInsets",
        top,
      }))}
      {number(t.textInsetRight, value("right"), 0, 14400, (right) => ({
        action: "textInsets",
        right,
      }))}
      {number(t.textInsetBottom, value("bottom"), 0, 14400, (bottom) => ({
        action: "textInsets",
        bottom,
      }))}
      {number(
        t.textColumnCount,
        value("columns"),
        1,
        16,
        (columns) => ({
          action: "textColumns",
          columns,
        }),
        1,
      )}
      {number(t.textColumnGap, value("columnGap"), 0, 14400, (gap) => ({
        action: "textColumns",
        gap,
      }))}
      <TextFrameCheckbox
        label={t.textColumnRtl}
        confirmed={value("rtlColumns")}
        apply={(rtl) => submit({ action: "textColumns", rtl })}
      />
      {choice(
        t.textAnchor,
        value("anchor"),
        [
          ["t", t.alignTop],
          ["ctr", t.alignMiddle],
          ["b", t.alignBottom],
        ],
        (anchor) => ({ action: "textAnchor", anchor }),
      )}
      <TextFrameCheckbox
        label={t.wrapFrameText}
        confirmed={value("wrap")}
        apply={(wrap) => submit({ action: "textWrap", wrap })}
      />
      {choice(
        t.textFit,
        value("fit"),
        [
          ["none", t.noTextFit],
          ["shrink", t.shrinkFrameText],
          ["resize", t.resizeFrameText],
        ],
        (fit) => ({ action: "textFit", fit }),
      )}
      {reason && <p>{pptxReason(state.locale, reason)}</p>}
    </fieldset>
  );
}

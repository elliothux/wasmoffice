import { memo, useDeferredValue, useId, useMemo, useRef } from "react";
import type { CommandTarget, EditorCommandApi } from "./commands.js";
import { messages } from "./messages.js";
import type { Locale } from "./types.js";
import { useTargetDraft } from "./target-draft.js";

export type EditorFontChange = { family: string } | { size: number };

export interface EditorFontControlsProps {
  readonly commands: Pick<EditorCommandApi, "captureTarget">;
  readonly locale: Locale;
  readonly profile: Readonly<Record<string, string>>;
  readonly family: string | null;
  readonly size: number | null | undefined;
  readonly minSize: number;
  readonly maxSize: number;
  readonly sizeStep: number | "any";
  readonly namedSizes?: readonly (readonly [label: string, points: number])[];
  readonly disabled: boolean;
  apply(
    change: EditorFontChange,
    target: CommandTarget,
  ): void | Promise<unknown>;
}

const FontOptions = memo(function FontOptions({
  names,
}: {
  names: readonly string[];
}) {
  return names.map((name) => <option key={name}>{name}</option>);
});

/** Native font controls. The host applies the change through its format transaction. */
export function EditorFontControls(props: EditorFontControlsProps) {
  const { commands, locale, family, profile, disabled, apply } = props;
  const t = messages(locale);
  const families = useMemo(
    () =>
      Object.keys(profile).filter(
        (key) => key && key !== "*" && !key.includes("|"),
      ),
    [profile],
  );
  const deferred = useDeferredValue(families);
  const target = commands.captureTarget();
  const scope = JSON.stringify([target?.documentId, target?.selection]);
  return (
    <>
      <select
        className="wasmoffice-font-family"
        aria-label={t.fontFamily}
        title={family ?? t.mixed}
        value={family ?? ""}
        disabled={disabled || !target || (!deferred.length && !family)}
        onChange={(event) => {
          const current = commands.captureTarget();
          if (current) apply({ family: event.currentTarget.value }, current);
        }}
      >
        <option value="" disabled>
          {t.mixed}
        </option>
        <FontOptions names={deferred} />
        {family && !deferred.includes(family) && <option>{family}</option>}
      </select>
      <FontSizeField {...props} scope={scope} disabled={disabled || !target} />
    </>
  );
}

function FontSizeField({
  commands,
  locale,
  size,
  minSize,
  maxSize,
  sizeStep,
  namedSizes,
  disabled,
  apply,
  scope,
}: EditorFontControlsProps & { readonly scope: string }) {
  const t = messages(locale);
  const listId = useId();
  const displaySize = (points: number) =>
    namedSizes?.find(([, value]) => value === points)?.[0] ?? String(points);
  const current = size == null ? "" : displaySize(size);
  const draft = useTargetDraft(scope, current);
  const edit = useRef<
    { scope: string; target: CommandTarget; size: typeof size } | undefined
  >(undefined);

  const commit = (input: HTMLInputElement) => {
    const pending = edit.current;
    edit.current = undefined;
    if (pending?.scope !== scope) return;
    const value = input.value.trim();
    const next = namedSizes
      ? (namedSizes.find(([name]) => name === value)?.[1] ??
        (/^(?:\d+(?:\.\d*)?|\.\d+)$/.test(value) ? Number(value) : NaN))
      : input.valueAsNumber;
    if (
      !input.validity.valid ||
      !Number.isFinite(next) ||
      next < minSize ||
      next > maxSize ||
      (namedSizes &&
        sizeStep !== "any" &&
        !Number.isInteger((next - minSize) / sizeStep)) ||
      next === pending.size
    ) {
      draft.reset();
      return;
    }
    draft.commit(displaySize(next), () =>
      apply({ size: next }, pending.target),
    );
  };

  return (
    <>
      <input
        className="wasmoffice-font-size"
        aria-label={t.fontSize}
        title={t.fontSize}
        type={namedSizes ? "text" : "number"}
        list={namedSizes ? listId : undefined}
        required
        min={minSize}
        max={maxSize}
        step={sizeStep}
        disabled={disabled}
        value={draft.value}
        placeholder={size === null ? t.mixed : ""}
        onFocus={draft.onFocus}
        onChange={(event) => {
          if (edit.current?.scope !== scope) {
            const target = commands.captureTarget();
            if (target) edit.current = { scope, target, size };
          }
          draft.setValue(event.currentTarget.value);
        }}
        onBlur={(event) => {
          commit(event.currentTarget);
          draft.onBlur(event);
        }}
        onKeyDown={(event) => {
          if (event.key !== "Enter" && event.key !== "Escape") return;
          event.preventDefault();
          event.stopPropagation();
          if (event.key === "Enter") {
            commit(event.currentTarget);
          } else {
            edit.current = undefined;
            draft.reset();
          }
        }}
      />
      {namedSizes && (
        <datalist id={listId}>
          {namedSizes.map(([name, points]) => (
            <option key={name} value={name} label={`${points} pt`} />
          ))}
        </datalist>
      )}
    </>
  );
}

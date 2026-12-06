import { useEffect, useRef, useState } from "react";
import type { CommandTarget, EditorCommandApi } from "./commands.js";
import { messages } from "./messages.js";
import type { Locale } from "./types.js";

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
  readonly disabled: boolean;
  apply(change: EditorFontChange, target: CommandTarget): void;
}

/** Native font controls. The host applies the change through its format transaction. */
export function EditorFontControls(props: EditorFontControlsProps) {
  const { commands, locale, family, profile, disabled, apply } = props;
  const t = messages(locale);
  const families = new Set(
    Object.keys(profile).filter(
      (key) => key && key !== "*" && !key.includes("|"),
    ),
  );
  if (family) families.add(family);
  const target = commands.captureTarget();
  const scope = JSON.stringify([target?.documentId, target?.selection]);
  return (
    <>
      <select
        className="od-font-family"
        aria-label={t.fontFamily}
        title={family ?? t.mixed}
        value={family ?? ""}
        disabled={disabled || !target || !families.size}
        onChange={(event) => {
          if (target) apply({ family: event.currentTarget.value }, target);
        }}
      >
        <option value="" disabled>
          {t.mixed}
        </option>
        {[...families].map((name) => (
          <option key={name}>{name}</option>
        ))}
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
  disabled,
  apply,
  scope,
}: EditorFontControlsProps & { readonly scope: string }) {
  const t = messages(locale);
  const current = size == null ? "" : String(size);
  const [draft, setDraft] = useState(current);
  const target = useRef<CommandTarget | undefined>(undefined);
  const initialSize = useRef<number | null | undefined>(size);
  const focused = useRef(false);
  useEffect(() => {
    if (focused.current && target.current) return;
    target.current = undefined;
    initialSize.current = size;
    setDraft(current);
  }, [current, scope, size]);

  const commit = (input: HTMLInputElement) => {
    const pending = target.current;
    const previousSize = initialSize.current;
    target.current = undefined;
    if (!pending) return;
    const next = input.valueAsNumber;
    if (
      !input.validity.valid ||
      Number.isNaN(next) ||
      next < minSize ||
      next > maxSize ||
      next === previousSize
    ) {
      setDraft(current);
      return;
    }
    apply({ size: next }, pending);
    setDraft(current);
  };

  return (
    <input
      className="od-font-size"
      aria-label={t.fontSize}
      title={t.fontSize}
      type="number"
      required
      min={minSize}
      max={maxSize}
      step={sizeStep}
      disabled={disabled}
      value={draft}
      placeholder={size === null ? t.mixed : ""}
      onFocus={() => {
        focused.current = true;
      }}
      onChange={(event) => {
        if (!target.current) {
          target.current = commands.captureTarget();
          initialSize.current = size;
        }
        setDraft(event.currentTarget.value);
      }}
      onBlur={(event) => {
        focused.current = false;
        commit(event.currentTarget);
      }}
      onKeyDown={(event) => {
        if (event.key !== "Enter" && event.key !== "Escape") return;
        event.preventDefault();
        event.stopPropagation();
        if (event.key === "Enter") {
          commit(event.currentTarget);
        } else {
          target.current = undefined;
          setDraft(current);
        }
      }}
    />
  );
}

import { useTargetDraft } from "@open-document/ui/target-draft";
import type { PptxTextFormat } from "../web/pptx.js";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";

export function TextField({
  property,
  label,
  value,
  mixed,
  apply,
  disabled,
  busy = false,
  targetIdentity = "",
  pendingCommands,
  revision,
  onApply,
}: {
  property: "font" | "size" | "spacing" | "color" | "highlight";
  label: string;
  value: string | number | null;
  mixed: string;
  apply: string;
  disabled: boolean;
  busy?: boolean;
  targetIdentity?: string;
  pendingCommands?: number | undefined;
  revision?: number | undefined;
  onApply: (format: PptxTextFormat) => void | Promise<void>;
}) {
  const field = useTargetDraft(
    targetIdentity,
    value === null ? "" : String(value),
  );
  const draft = field.value;
  if (property === "size" || property === "spacing")
    return (
      <label>
        {label}
        <CommitNumberInput
          targetIdentity={targetIdentity}
          label={label}
          value={typeof value === "number" ? value : null}
          placeholder={value === null ? mixed : ""}
          min={property === "size" ? 1 : -1584}
          max={property === "size" ? 1024 : 1584}
          step={0.01}
          disabled={disabled}
          readOnly={busy}
          pendingCommands={pendingCommands}
          revision={revision}
          apply={(next) => onApply({ [property]: next })}
        />
      </label>
    );
  return (
    <form
      onFocus={field.onFocus}
      onBlur={field.onBlur}
      onSubmit={(event) => {
        event.preventDefault();
        if (!disabled && !busy)
          field.commit(draft, () => onApply({ [property]: draft }));
      }}
    >
      <label>
        {label}
        <input
          aria-label={label}
          required
          value={draft}
          type="text"
          readOnly={busy}
          maxLength={property === "font" ? 200 : 6}
          pattern={property === "font" ? undefined : "[0-9a-fA-F]{6}"}
          placeholder={value === null ? mixed : ""}
          onChange={(event) => field.setValue(event.currentTarget.value)}
        />
      </label>
      <button
        type="submit"
        disabled={disabled || !draft}
        aria-disabled={busy || undefined}
      >
        {apply} {label}
      </button>
    </form>
  );
}

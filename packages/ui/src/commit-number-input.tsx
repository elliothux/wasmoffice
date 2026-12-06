import { useLayoutEffect, useRef, useState } from "react";

export function CommitNumberInput({
  value,
  min,
  max,
  disabled,
  readOnly,
  revision,
  pendingCommands,
  preserveFocusedDraft,
  commitUnchanged,
  label,
  describedBy,
  step,
  placeholder,
  accept,
  onDraftChange,
  apply,
}: {
  value: number | null;
  min: number;
  max: number;
  disabled?: boolean;
  readOnly?: boolean;
  revision?: number | undefined;
  pendingCommands?: number | undefined;
  preserveFocusedDraft?: boolean;
  commitUnchanged?: boolean;
  label?: string;
  describedBy?: string | undefined;
  step?: number | "any";
  placeholder?: string;
  accept?(value: number): boolean;
  onDraftChange?(value: number | null): void;
  apply(value: number): void | Promise<void>;
}) {
  const current = value === null ? "" : String(value);
  const field = useRef<HTMLInputElement>(null);
  const [writes, setWrites] = useState(0);
  const submitted = useRef<number | undefined>(undefined);
  const editedWhileWriting = useRef(false);
  const dirty = useRef(false);
  useLayoutEffect(() => {
    if (!field.current || writes) return;
    if (
      preserveFocusedDraft &&
      dirty.current &&
      field.current.matches(":focus")
    )
      return;
    if (!editedWhileWriting.current || submitted.current !== value) {
      field.current.value = current;
      if (commitUnchanged) dirty.current = false;
    }
    editedWhileWriting.current = false;
    submitted.current = undefined;
  }, [current, revision, value, writes, preserveFocusedDraft, commitUnchanged]);
  const valid = (input: HTMLInputElement) =>
    !input.readOnly &&
    !input.matches(":disabled") &&
    input.validity.valid &&
    (accept?.(input.valueAsNumber) ?? true);
  const commit = (input: HTMLInputElement, explicit = false) => {
    const confirmed = explicit || dirty.current;
    dirty.current = false;
    const next = input.valueAsNumber;
    const validDraft = valid(input);
    const previous = submitted.current ?? value;
    input.value = previous === null ? "" : String(previous);
    editedWhileWriting.current = false;
    if (
      !validDraft ||
      next === submitted.current ||
      (commitUnchanged ? !confirmed : next === previous)
    ) {
      onDraftChange?.(null);
      return;
    }
    const write = apply(next);
    if (pendingCommands === undefined || !write) return;
    // Only an explicitly scoped writer may accept the next draft before acknowledgment.
    submitted.current = next;
    input.value = String(next);
    setWrites((count) => count + 1);
    const settled = () => setWrites((count) => count - 1);
    void write.then(settled, settled);
  };
  return (
    <input
      ref={field}
      type="number"
      aria-label={label}
      aria-describedby={describedBy}
      step={step}
      required
      min={min}
      max={max}
      disabled={disabled}
      readOnly={readOnly && !(writes > 0 && writes === pendingCommands)}
      defaultValue={current}
      placeholder={placeholder}
      onChange={({ currentTarget }) => {
        dirty.current = true;
        onDraftChange?.(
          valid(currentTarget) &&
            currentTarget.valueAsNumber !== (submitted.current ?? value)
            ? currentTarget.valueAsNumber
            : null,
        );
        editedWhileWriting.current = writes > 0;
      }}
      onBlur={(event) => commit(event.currentTarget)}
      onKeyDown={(event) => {
        if (event.key !== "Enter" && event.key !== "Escape") return;
        event.preventDefault();
        event.stopPropagation();
        if (event.key === "Escape") {
          dirty.current = false;
          onDraftChange?.(null);
          editedWhileWriting.current = false;
          event.currentTarget.value =
            submitted.current === undefined
              ? current
              : String(submitted.current);
        } else commit(event.currentTarget, true);
      }}
    />
  );
}

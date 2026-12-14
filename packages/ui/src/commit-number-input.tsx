import { useRef, useState } from "react";
import { useTargetDraft } from "./target-draft.js";

export function CommitNumberInput({
  value,
  min,
  max,
  disabled,
  readOnly,
  targetIdentity = "",
  pendingCommands,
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
  targetIdentity?: string | undefined;
  revision?: number | undefined;
  pendingCommands?: number | undefined;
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
  const draft = useTargetDraft(targetIdentity, current);
  const [writes, setWrites] = useState<
    readonly { target: string; value: number }[]
  >([]);
  const submitted = useRef<(typeof writes)[number] | undefined>(undefined);
  const dirty = useRef<string | undefined>(undefined);
  const activeSubmission =
    submitted.current?.target === targetIdentity
      ? submitted.current.value
      : undefined;
  const activeWrites = writes.filter(
    (write) => write.target === targetIdentity,
  ).length;
  const valid = (input: HTMLInputElement) =>
    !input.readOnly &&
    !input.matches(":disabled") &&
    input.validity.valid &&
    (accept?.(input.valueAsNumber) ?? true);
  const commit = (input: HTMLInputElement, explicit = false) => {
    const confirmed = explicit || dirty.current === targetIdentity;
    dirty.current = undefined;
    const next = input.valueAsNumber;
    const validDraft = valid(input);
    const previous = activeSubmission ?? value;
    if (
      !validDraft ||
      next === activeSubmission ||
      (commitUnchanged ? !confirmed : next === previous)
    ) {
      draft.reset();
      onDraftChange?.(null);
      return;
    }
    const command: { pending?: Promise<void> } = {};
    draft.commit(String(next), () => {
      const pending = apply(next);
      if (pending) command.pending = pending;
      return pending;
    });
    // React can defer transition state until the Worker reply settles.
    if (pendingCommands !== undefined && command.pending) {
      const submission = { target: targetIdentity, value: next };
      submitted.current = submission;
      setWrites((pending) => [...pending, submission]);
      const settled = () => {
        if (submitted.current === submission) submitted.current = undefined;
        setWrites((pending) => pending.filter((item) => item !== submission));
      };
      void command.pending.then(settled, settled);
    }
  };
  return (
    <input
      type="number"
      aria-label={label}
      aria-describedby={describedBy}
      step={step}
      required
      min={min}
      max={max}
      disabled={disabled}
      readOnly={
        readOnly && !(activeWrites > 0 && activeWrites === pendingCommands)
      }
      value={draft.value}
      onFocus={draft.onFocus}
      placeholder={placeholder}
      onChange={({ currentTarget }) => {
        dirty.current = targetIdentity;
        onDraftChange?.(
          valid(currentTarget) &&
            currentTarget.valueAsNumber !== (activeSubmission ?? value)
            ? currentTarget.valueAsNumber
            : null,
        );
        draft.setValue(currentTarget.value);
      }}
      onBlur={(event) => {
        commit(event.currentTarget);
        draft.onBlur(event);
      }}
      onKeyDown={(event) => {
        if (event.key !== "Enter" && event.key !== "Escape") return;
        event.preventDefault();
        event.stopPropagation();
        if (event.key === "Escape") {
          dirty.current = undefined;
          onDraftChange?.(null);
          draft.reset();
        } else commit(event.currentTarget, true);
      }}
    />
  );
}

import {
  startTransition,
  useOptimistic,
  useState,
  type FocusEvent,
  type SetStateAction,
} from "react";
import { equalProjection } from "./editor-slices.js";

interface Draft<T> {
  readonly target: string;
  readonly base: T;
  readonly value: T;
}

export function useTargetDraft<T>(target: string, committed: T) {
  const [focused, setFocused] = useState(false);
  const [draft, setDraft] = useState<Draft<T>>();
  const [optimistic, setOptimistic] = useOptimistic(
    { target, value: committed },
    (base, next: { target: string; value: T }) =>
      base.target === next.target ? next : base,
  );
  const active =
    draft &&
    draft.target === target &&
    (focused || equalProjection(draft.base, committed));
  if (draft && !active) setDraft(undefined);
  const value = active ? draft.value : optimistic.value;
  const setValue = (update: SetStateAction<T>) => {
    setDraft((previous) => {
      const previousValue =
        previous?.target === target ? previous.value : optimistic.value;
      const value =
        typeof update === "function"
          ? applyUpdate(update, previousValue)
          : update;
      return { target, base: committed, value };
    });
  };
  const reset = () => setDraft(undefined);
  const commit = (next: T, write: () => void | Promise<unknown>) => {
    reset();
    startTransition(async () => {
      setOptimistic({ target, value: next });
      try {
        await write();
      } catch {
        // The caller owns command feedback. React restores the committed value.
      }
    });
  };
  return {
    value,
    setValue,
    reset,
    commit,
    onFocus: () => setFocused(true),
    onBlur: (event: FocusEvent<HTMLElement>) => {
      if (
        !(event.relatedTarget instanceof Node) ||
        !event.currentTarget.contains(event.relatedTarget)
      )
        setFocused(false);
    },
  };
}

function applyUpdate<T>(update: SetStateAction<T>, previous: T): T {
  return typeof update === "function"
    ? (update as (value: T) => T)(previous)
    : update;
}

/** Use for explicit Apply forms whose input fields share one committed value. */
export function useTargetDraftState<T>(target: string, committed: T) {
  const { value, setValue } = useTargetDraft(target, committed);
  return [value, setValue] as const;
}

import { useState } from "react";

/** Overlay each pending input until its own document command settles. */
export function usePendingFields<T extends object>(confirmed: T) {
  const [pending, setPending] = useState<readonly Partial<T>[]>([]);
  const value = pending.reduce<T>(
    (state, patch) => ({ ...state, ...patch }),
    confirmed,
  );
  function track(patch: Partial<T>, write: Promise<void>) {
    setPending((fields) => [...fields, patch]);
    const settled = () =>
      setPending((fields) => fields.filter((field) => field !== patch));
    void write.then(settled, settled);
    return write;
  }
  return [value, track] as const;
}

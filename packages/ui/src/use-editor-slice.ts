import { useEffect, useMemo, useRef, useSyncExternalStore } from "react";
import type { EditorStore } from "@open-document/web-core/editor-store";

export function useEditorSlice<S extends object, K extends keyof S, T>(
  store: EditorStore<S>,
  key: K,
  select: (slice: S[K]) => T,
  isEqual: (before: T, after: T) => boolean = Object.is,
): T {
  const committed = useRef<{ value: T } | undefined>(undefined);
  const subscribe = useMemo(
    () => (listener: () => void) => store.subscribe(key, listener),
    [store, key],
  );
  const getSnapshot = useMemo(() => {
    let current: { source: S[K]; value: T } | undefined;
    return () => {
      const source = store.get(key);
      if (current && Object.is(current.source, source)) return current.value;
      const selected = select(source);
      const previous = current ?? committed.current;
      const value =
        previous && isEqual(previous.value, selected)
          ? previous.value
          : selected;
      current = { source, value };
      return value;
    };
  }, [store, key, select, isEqual]);
  const value = useSyncExternalStore(subscribe, getSnapshot, getSnapshot);
  useEffect(() => {
    committed.current = { value };
  }, [value]);
  return value;
}

export function identity<T>(value: T): T {
  return value;
}

export function equalFields(
  before: readonly unknown[],
  after: readonly unknown[],
): boolean {
  return (
    before.length === after.length &&
    before.every((value, index) => Object.is(value, after[index]))
  );
}

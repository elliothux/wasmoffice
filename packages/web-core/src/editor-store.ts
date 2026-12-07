export function shallowEqual<T extends object>(before: T, after: T): boolean {
  if (Object.is(before, after)) return true;
  const keys = Object.keys(before);
  return (
    keys.length === Object.keys(after).length &&
    keys.every(
      (key) =>
        Object.hasOwn(after, key) &&
        Object.is(Reflect.get(before, key), Reflect.get(after, key)),
    )
  );
}

/** Publishes a consistent set of domain values before notifying any subscriber. */
export class EditorStore<S extends object> {
  private readonly epochs = new Map<keyof S, number>();
  private readonly listeners = new Map<keyof S, Set<() => void>>();

  constructor(private values: S) {}

  get<K extends keyof S>(key: K): S[K] {
    return this.values[key];
  }

  version(key: keyof S): number {
    return this.epochs.get(key) ?? 0;
  }

  subscribe(key: keyof S, listener: () => void): () => void {
    const listeners = this.listeners.get(key) ?? new Set();
    this.listeners.set(key, listeners);
    listeners.add(listener);
    return () => {
      listeners.delete(listener);
      if (!listeners.size && this.listeners.get(key) === listeners)
        this.listeners.delete(key);
    };
  }

  publish(values: Partial<S>, beforeNotify?: () => void): void {
    const changed: (keyof S)[] = [];
    for (const key in values) {
      if (Object.is(this.values[key], values[key])) continue;
      this.epochs.set(key, this.version(key) + 1);
      changed.push(key);
    }
    if (!changed.length) return;
    this.values = { ...this.values, ...values };
    beforeNotify?.();
    for (const key of changed)
      for (const listener of this.listeners.get(key) ?? []) {
        try {
          listener();
        } catch {
          /* Observers cannot change an accepted transaction. */
        }
      }
  }

  clear(): void {
    this.listeners.clear();
  }
}

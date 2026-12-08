type Fields = Record<string, unknown>;
type Domain = {
  _domain: string;
  epoch: number;
  value?: unknown;
  base?: number;
  length?: number;
  changes?: unknown;
};
type Location = { parent?: string; key: string; domain: Domain; wire: Domain };

const locations = new WeakMap<Fields, Location[]>();
const paths = [
  ["editView", "choices"],
  ["slideLayout", "choices"],
  [undefined, "slides"],
  [undefined, "objects"],
  [undefined, "semantics"],
  [undefined, "sheets"],
  [undefined, "tableStyles"],
  [undefined, "fieldOptions"],
  [undefined, "pages"],
] as const;

function fields(value: unknown): Fields | undefined {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Fields)
    : undefined;
}

function copyJson(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(copyJson);
  const object = fields(value);
  if (!object) return value;
  const copy = { ...object };
  for (const key of Object.keys(copy)) {
    const child = copy[key];
    if (child && typeof child === "object") copy[key] = copyJson(child);
  }
  return copy;
}

function snapshot(target: Fields, key: string, value: unknown): void {
  const write = (copy: unknown) =>
    Object.defineProperty(target, key, {
      configurable: true,
      enumerable: true,
      writable: true,
      value: copy,
    });
  Object.defineProperty(target, key, {
    configurable: true,
    enumerable: true,
    get() {
      const copy = copyJson(value);
      write(copy);
      return copy;
    },
    set: write,
  });
}

function domain(value: unknown): Domain | undefined {
  const entry = fields(value);
  if (typeof entry?._domain !== "string" || typeof entry.epoch !== "number")
    return;
  return entry as Domain;
}

function restoreFields(root: Fields, options: Fields): void {
  if (!Array.isArray(root.fields)) throw new Error("Missing PDF fields");
  root.fields = root.fields.map((entry: unknown) => {
    const field = fields(entry);
    if (
      !field ||
      typeof field.id !== "string" ||
      !Object.hasOwn(options, field.id)
    )
      throw new Error("Missing retained PDF field options");
    return { ...field, options: options[field.id] };
  });
  delete root.fieldOptions;
}

function restoreArray(previous: Domain | undefined, delta: Domain): Domain {
  const { _domain, epoch, base, length, changes } = delta;
  if (
    previous?.epoch !== base ||
    !Array.isArray(previous?.value) ||
    typeof length !== "number" ||
    !Number.isSafeInteger(length) ||
    length < 0 ||
    !Array.isArray(changes)
  )
    throw new Error(`Invalid retained array ${_domain}`);
  const value: unknown[] = previous.value.slice(0, length);
  let last = -1;
  for (const update of changes) {
    if (!Array.isArray(update) || update.length !== 2)
      throw new Error(`Invalid retained array update ${_domain}`);
    const index: unknown = update[0];
    if (
      typeof index !== "number" ||
      !Number.isSafeInteger(index) ||
      index <= last ||
      index >= length ||
      index > value.length
    )
      throw new Error(`Invalid retained array index ${_domain}`);
    last = index;
    value[index] = update[1];
  }
  if (value.length !== length)
    throw new Error(`Incomplete retained array ${_domain}`);
  return { _domain, epoch, value };
}

function visit(value: unknown, process: (value: Fields) => Fields): unknown {
  const root = fields(value);
  if (!root) return value;
  for (const key of ["state", "query"]) {
    const child = fields(root[key]);
    if (child) {
      const result = process(child);
      if (result !== child) return { ...root, [key]: result };
    }
  }
  return process(root);
}

/** Per-connection catalog versions, retained across refused or skipped presentations. */
export class DomainDelta {
  private readonly retained = new Map<string, Domain>();
  private readonly sent = new Map<string, number>();

  clear(): void {
    this.retained.clear();
    this.sent.clear();
  }

  decode(value: unknown): unknown {
    return visit(value, (wireRoot) => {
      let root = wireRoot;
      const received: Location[] = [];
      for (const [parent, key] of paths) {
        const entry = domain(
          (parent ? fields(wireRoot[parent]) : wireRoot)?.[key],
        );
        if (!entry) continue;
        if (root === wireRoot) root = { ...wireRoot };
        const target = parent ? { ...fields(root[parent]) } : root;
        if (parent) root[parent] = target;
        if (Object.hasOwn(entry, "value"))
          this.retained.set(entry._domain, entry);
        else if (entry.base !== undefined)
          this.retained.set(
            entry._domain,
            restoreArray(this.retained.get(entry._domain), entry),
          );
        const current = this.retained.get(entry._domain);
        if (!current || entry.epoch !== current.epoch)
          throw new Error(`Missing retained catalog ${entry._domain}`);
        if (key === "fieldOptions") {
          const options = fields(current.value);
          if (!options) throw new Error("Invalid PDF field options");
          restoreFields(root, options);
        } else if (key === "objects" || key === "semantics")
          snapshot(target, key, current.value);
        else target[key] = current.value;
        received.push({
          key,
          ...(parent ? { parent } : {}),
          domain: current,
          wire: entry,
        });
      }
      if (received.length) locations.set(root, received);
      return root;
    });
  }

  send(value: unknown, send: (value: unknown) => void): void {
    const updates: Domain[] = [];
    const encoded = visit(value, (root) => {
      const received = locations.get(root);
      if (!received) return root;
      // Relaying an untouched catalog requires only its retained wire entry.
      const result: Fields = Object.defineProperties(
        {},
        Object.getOwnPropertyDescriptors(root),
      );
      for (const { key, parent, domain: entry, wire } of received) {
        const target = parent ? { ...fields(result[parent]) } : result;
        if (parent) result[parent] = target;
        const sent = this.sent.get(entry._domain);
        const encoded =
          sent === entry.epoch
            ? { _domain: entry._domain, epoch: entry.epoch }
            : wire.base !== undefined && sent === wire.base
              ? wire
              : entry;
        Object.defineProperty(target, key, {
          enumerable: true,
          configurable: true,
          writable: true,
          value: encoded,
        });
        if (key === "fieldOptions" && Array.isArray(result.fields))
          result.fields = result.fields.map((value: unknown) => {
            const field = { ...fields(value) };
            delete field.options;
            return field;
          });
        updates.push(entry);
      }
      return result;
    });
    send(encoded);
    for (const { _domain, epoch } of updates) this.sent.set(_domain, epoch);
  }
}

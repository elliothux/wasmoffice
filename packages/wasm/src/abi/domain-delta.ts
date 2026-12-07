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

function domain(value: unknown): Domain | undefined {
  const entry = fields(value);
  if (typeof entry?._domain !== "string" || typeof entry.epoch !== "number")
    return;
  return entry as Domain;
}

function restoreFields(root: Fields, options: Fields): void {
  if (!Array.isArray(root.fields)) throw new Error("Missing PDF fields");
  for (const entry of root.fields) {
    const field = fields(entry);
    if (
      !field ||
      typeof field.id !== "string" ||
      !Object.hasOwn(options, field.id)
    )
      throw new Error("Missing retained PDF field options");
    field.options = options[field.id];
  }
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
    return visit(value, (root) => {
      const received: Location[] = [];
      for (const [parent, key] of paths) {
        const target = parent ? fields(root[parent]) : root;
        const entry = domain(target?.[key]);
        if (!entry || !target) continue;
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
        } else {
          // Public object and semantics arrays are mutable snapshots.
          target[key] =
            key === "objects" || key === "semantics"
              ? structuredClone(current.value)
              : current.value;
        }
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
      const result = { ...root };
      for (const { key, parent, domain: entry, wire } of received) {
        const target = parent ? { ...fields(result[parent]) } : result;
        if (parent) result[parent] = target;
        const sent = this.sent.get(entry._domain);
        target[key] =
          sent === entry.epoch
            ? { _domain: entry._domain, epoch: entry.epoch }
            : wire.base !== undefined && sent === wire.base
              ? wire
              : entry;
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

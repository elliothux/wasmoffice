import type { DrawingBatch } from "./drawing.js";

type Outline = DrawingBatch["outlines"][number];

const dictionaryKeyLimit = 2048;
const dictionaryUnitLimit = 1048576;

/** The Wasm boundary retains one batch. Worker transport can also retain a bounded dictionary. */
export class OutlineDelta {
  private previous = new Map<string, string>();
  private readonly dictionary: Map<string, string> | undefined;
  private dictionaryUnits = 0;

  constructor(mode?: "worker") {
    if (mode === "worker") this.dictionary = new Map();
  }

  clear(): void {
    this.previous.clear();
    this.dictionary?.clear();
    this.dictionaryUnits = 0;
  }

  update(
    value: unknown,
    encode = false,
    send?: (value: unknown) => void,
  ): unknown {
    const dictionary = this.dictionary;
    const next = new Map<string, string>();
    let drawing = false;
    const retained = (key: string) =>
      (dictionary ? next.get(key) : undefined) ??
      this.previous.get(key) ??
      dictionary?.get(key);
    const outline = (entry: Outline | string) => {
      if (typeof entry === "string") {
        const path = retained(entry);
        if (path === undefined) throw new Error("Missing retained outline");
        next.set(entry, path);
        return { key: entry, path };
      }
      const { key, path } = entry;
      if (typeof key !== "string" || typeof path !== "string")
        throw new Error("Invalid outline key or path");
      const reference = encode && retained(key) === path;
      next.set(key, path);
      return reference ? key : entry;
    };
    const visit = (entry: unknown): unknown => {
      if (!entry || typeof entry !== "object") return entry;
      const record = entry as Record<string, unknown>;
      if (
        (record.flatScene instanceof ArrayBuffer ||
          Array.isArray(record.regions)) &&
        Array.isArray(record.outlines)
      ) {
        drawing = true;
        return { ...record, outlines: record.outlines.map(outline) };
      }
      if (record.flatScene instanceof ArrayBuffer) return { ...record };
      if (!dictionary) return entry;
      let result = record;
      for (const key of [
        "presentation",
        "scene",
        "layout",
        "drawing",
        "views",
      ]) {
        const child = record[key];
        if (child === undefined) continue;
        const replacement = Array.isArray(child)
          ? child.map(visit)
          : visit(child);
        if (replacement !== child) result = { ...result, [key]: replacement };
      }
      return result;
    };
    const result = visit(value);
    send?.(result);
    if (drawing) {
      this.previous = next;
      if (dictionary) this.remember(dictionary, next);
    }
    return result;
  }

  private remember(
    dictionary: Map<string, string>,
    batch: ReadonlyMap<string, string>,
  ): void {
    for (const [key, path] of batch) {
      const oldPath = dictionary.get(key);
      if (oldPath === path) continue;
      if (oldPath !== undefined) {
        dictionary.delete(key);
        this.dictionaryUnits -= key.length + oldPath.length;
      }
      const units = key.length + path.length;
      if (units > dictionaryUnitLimit) continue;
      if (
        dictionary.size === dictionaryKeyLimit ||
        this.dictionaryUnits + units > dictionaryUnitLimit
      ) {
        dictionary.clear();
        this.dictionaryUnits = 0;
      }
      dictionary.set(key, path);
      this.dictionaryUnits += units;
    }
  }
}

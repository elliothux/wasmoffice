import type { DrawingBatch } from "./drawing.js";
import { ChartDelta } from "./chart-delta.js";

type Outline = DrawingBatch["outlines"][number];

const dictionaryKeyLimit = 2048;
const dictionaryUnitLimit = 1048576;

/** The Wasm boundary retains one batch. Worker transport can also retain a bounded dictionary. */
export class OutlineDelta {
  private previous = new Map<string, string>();
  private readonly charts = new ChartDelta();
  private readonly dictionary: Map<string, string> | undefined;
  private dictionaryUnits = 0;

  constructor(mode?: "worker") {
    if (mode === "worker") this.dictionary = new Map();
  }

  clear(): void {
    this.previous.clear();
    this.charts.clear();
    this.dictionary?.clear();
    this.dictionaryUnits = 0;
  }

  update(
    value: unknown,
    encode = false,
    send?: (value: unknown) => void,
  ): unknown {
    if (
      !value ||
      typeof value !== "object" ||
      !("regions" in value) ||
      !Array.isArray(value.regions) ||
      !("outlines" in value) ||
      !Array.isArray(value.outlines)
    ) {
      send?.(value);
      return value;
    }

    const dictionary = this.dictionary;
    const next = new Map<string, string>();
    const retained = (key: string) =>
      (dictionary ? next.get(key) : undefined) ??
      this.previous.get(key) ??
      dictionary?.get(key);
    const outlines = (value.outlines as (Outline | string)[]).map((entry) => {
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
    });
    const result = this.charts.update(
      { ...value, regions: value.regions, outlines },
      encode,
    );
    try {
      send?.(result);
    } catch (error) {
      // A failed send leaves the receiver's dictionary unchanged. Resend chart bodies next time.
      this.charts.clear();
      throw error;
    }
    this.previous = next;
    if (dictionary) this.remember(dictionary, next);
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

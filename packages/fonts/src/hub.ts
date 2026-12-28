import { abortError } from "./manifest.js";
import { createMemoryFontCache } from "./sources.js";
import {
  DEFAULT_BROWSER_FONT_BUDGET,
  type FontBudgetConfig,
  type FontCache,
  type FontCacheMeta,
  type FontSource,
  type FontSourceKind,
  type Woff2Decoder,
} from "./types.js";

const PUBLIC_CACHEABLE_KINDS: ReadonlySet<FontSourceKind> = new Set([
  "official-pack",
  "http-pack",
]);

interface InFlightEntry<T> {
  readonly controller: AbortController;
  readonly promise: Promise<T>;
  subscribers: number;
}

interface Waiter {
  readonly neededBytes: number;
  readonly wake: () => void;
}

export interface FontHubOptions {
  readonly budget?: Partial<FontBudgetConfig> | undefined;
  readonly cache?: FontCache | undefined;
  readonly woff2Decoder?: Woff2Decoder | undefined;
  readonly fallbackMemoryCacheBytes?: number | undefined;
}

/**
 * Coordinates registered `FontSource` instances with single-flight deduplication,
 * independent per-subscriber cancellation, concurrency limits, in-flight decode
 * byte reservations, and safe public-only caching.
 */
export class FontHub {
  readonly budget: FontBudgetConfig;
  readonly woff2Decoder: Woff2Decoder | undefined;
  private readonly sources = new Map<string, FontSource>();
  private readonly persistentCache: FontCache | undefined;
  private readonly memoryCache: FontCache;
  private readonly inflightManifests = new Map<string, InFlightEntry<string>>();
  private readonly inflightFiles = new Map<string, InFlightEntry<Uint8Array>>();
  private readonly inflightRanges = new Map<
    string,
    InFlightEntry<Uint8Array>
  >();
  private activeFetches = 0;
  private reservedDecodeBytes = 0;
  private readonly fetchWaiters: Waiter[] = [];
  private readonly byteWaiters: Waiter[] = [];

  constructor(options: FontHubOptions = {}) {
    this.budget = {
      ...DEFAULT_BROWSER_FONT_BUDGET,
      ...options.budget,
    };
    this.persistentCache = options.cache;
    this.woff2Decoder = options.woff2Decoder;
    this.memoryCache = createMemoryFontCache(
      options.fallbackMemoryCacheBytes ?? 32 * 1024 * 1024,
    );
  }

  registerSource(source: FontSource): void {
    if (typeof source.id !== "string" || source.id.length === 0) {
      throw new Error("FontSource id must be a non-empty string");
    }
    if (this.sources.has(source.id)) {
      throw new Error(`Duplicate FontSource id: ${source.id}`);
    }
    this.sources.set(source.id, source);
  }

  unregisterSource(sourceId: string): boolean {
    return this.sources.delete(sourceId);
  }

  getSource(sourceId: string): FontSource | undefined {
    return this.sources.get(sourceId);
  }

  listSources(): readonly FontSource[] {
    return [...this.sources.values()];
  }

  private requireSource(sourceId: string): FontSource {
    const source = this.sources.get(sourceId);
    if (!source) {
      throw new Error(`Unknown FontSource id: ${sourceId}`);
    }
    return source;
  }

  private isPublicCacheable(kind: FontSourceKind): boolean {
    return PUBLIC_CACHEABLE_KINDS.has(kind);
  }

  private async readCache(
    kind: FontSourceKind,
    key: string,
  ): Promise<Uint8Array | undefined> {
    if (this.isPublicCacheable(kind) && this.persistentCache) {
      try {
        const hit = await this.persistentCache.get(key);
        if (hit !== undefined) return hit;
      } catch {
        /* Degrade cleanly to in-memory cache on quota/security/IO errors. */
      }
    }
    return this.memoryCache.get(key);
  }

  private async writeCache(
    kind: FontSourceKind,
    key: string,
    bytes: Uint8Array,
    meta?: FontCacheMeta,
  ): Promise<void> {
    await this.memoryCache.put(key, bytes, meta);
    if (this.isPublicCacheable(kind) && this.persistentCache) {
      try {
        await this.persistentCache.put(key, bytes, meta);
      } catch {
        /* Keep running from memory cache if persistent storage fails. */
      }
    }
  }

  private acquireFetchSlot(signal: AbortSignal): Promise<void> {
    if (signal.aborted) return Promise.reject(abortError(signal));
    if (this.activeFetches < this.budget.maxConcurrentFetches) {
      this.activeFetches += 1;
      return Promise.resolve();
    }
    return new Promise<void>((resolve, reject) => {
      const waiter: Waiter = {
        neededBytes: 0,
        wake: () => {
          signal.removeEventListener("abort", onAbort);
          this.activeFetches += 1;
          resolve();
        },
      };
      const onAbort = (): void => {
        const idx = this.fetchWaiters.indexOf(waiter);
        if (idx >= 0) this.fetchWaiters.splice(idx, 1);
        reject(abortError(signal));
      };
      this.fetchWaiters.push(waiter);
      signal.addEventListener("abort", onAbort, { once: true });
    });
  }

  private releaseFetchSlot(): void {
    this.activeFetches = Math.max(0, this.activeFetches - 1);
    while (
      this.activeFetches < this.budget.maxConcurrentFetches &&
      this.fetchWaiters.length > 0
    ) {
      const next = this.fetchWaiters.shift();
      next?.wake();
    }
  }

  private acquireDecodeBytes(
    bytes: number,
    signal: AbortSignal,
  ): Promise<void> {
    if (bytes <= 0) return Promise.resolve();
    if (bytes > this.budget.maxInFlightDecodeBytes) {
      return Promise.reject(
        new Error(
          `In-flight font reservation (${bytes} bytes) exceeds maxInFlightDecodeBytes (${this.budget.maxInFlightDecodeBytes})`,
        ),
      );
    }
    if (signal.aborted) return Promise.reject(abortError(signal));
    if (
      this.reservedDecodeBytes + bytes <=
      this.budget.maxInFlightDecodeBytes
    ) {
      this.reservedDecodeBytes += bytes;
      return Promise.resolve();
    }
    return new Promise<void>((resolve, reject) => {
      const waiter: Waiter = {
        neededBytes: bytes,
        wake: () => {
          signal.removeEventListener("abort", onAbort);
          this.reservedDecodeBytes += bytes;
          resolve();
        },
      };
      const onAbort = (): void => {
        const idx = this.byteWaiters.indexOf(waiter);
        if (idx >= 0) this.byteWaiters.splice(idx, 1);
        reject(abortError(signal));
      };
      this.byteWaiters.push(waiter);
      signal.addEventListener("abort", onAbort, { once: true });
    });
  }

  private releaseDecodeBytes(bytes: number): void {
    if (bytes <= 0) return;
    this.reservedDecodeBytes = Math.max(0, this.reservedDecodeBytes - bytes);
    while (this.byteWaiters.length > 0) {
      const head = this.byteWaiters[0];
      if (!head) break;
      if (
        this.reservedDecodeBytes + head.neededBytes >
        this.budget.maxInFlightDecodeBytes
      ) {
        break;
      }
      this.byteWaiters.shift();
      head.wake();
    }
  }

  private runSingleFlight<T>(
    map: Map<string, InFlightEntry<T>>,
    key: string,
    reserveBytes: number,
    work: (signal: AbortSignal) => Promise<T>,
    signal?: AbortSignal,
  ): Promise<T> {
    if (signal?.aborted) {
      return Promise.reject(abortError(signal));
    }
    let entry = map.get(key);
    if (!entry || entry.controller.signal.aborted) {
      const controller = new AbortController();
      const promise = (async () => {
        await this.acquireFetchSlot(controller.signal);
        try {
          await this.acquireDecodeBytes(reserveBytes, controller.signal);
          try {
            return await work(controller.signal);
          } finally {
            this.releaseDecodeBytes(reserveBytes);
          }
        } finally {
          this.releaseFetchSlot();
        }
      })();
      entry = { controller, promise, subscribers: 0 };
      const created = entry;
      map.set(key, created);
      void created.promise.then(
        () => {
          if (map.get(key) === created) map.delete(key);
        },
        () => {
          if (map.get(key) === created) map.delete(key);
        },
      );
    }

    const active = entry;
    active.subscribers += 1;
    let released = false;
    const detach = (aborted: boolean): void => {
      if (released) return;
      released = true;
      active.subscribers = Math.max(0, active.subscribers - 1);
      if (aborted && active.subscribers === 0) {
        if (map.get(key) === active) map.delete(key);
        active.controller.abort(signal?.reason);
      }
    };

    if (!signal) {
      return active.promise.finally(() => detach(false));
    }
    return new Promise<T>((resolve, reject) => {
      const onAbort = (): void => {
        detach(true);
        reject(abortError(signal));
      };
      signal.addEventListener("abort", onAbort, { once: true });
      active.promise.then(
        (value) => {
          signal.removeEventListener("abort", onAbort);
          detach(false);
          resolve(value);
        },
        (error: unknown) => {
          signal.removeEventListener("abort", onAbort);
          detach(false);
          reject(error);
        },
      );
    });
  }

  loadManifest(sourceId: string, signal?: AbortSignal): Promise<string> {
    const source = this.requireSource(sourceId);
    const key = `manifest:${source.id}`;
    return this.runSingleFlight(
      this.inflightManifests,
      key,
      0,
      (sharedSignal) => source.loadManifest(sharedSignal),
      signal,
    );
  }

  fetchFile(
    sourceId: string,
    fileId: string,
    options?: {
      readonly signal?: AbortSignal | undefined;
      readonly estimatedBytes?: number | undefined;
      readonly cacheKey?: string | undefined;
    },
  ): Promise<Uint8Array> {
    const source = this.requireSource(sourceId);
    const signal = options?.signal;
    const reserveBytes = options?.estimatedBytes ?? 0;
    const flightKey = `file:${source.id}:${fileId}`;
    const cacheKey = options?.cacheKey ?? flightKey;
    return this.runSingleFlight(
      this.inflightFiles,
      flightKey,
      reserveBytes,
      async (sharedSignal) => {
        const cached = await this.readCache(source.kind, cacheKey);
        if (cached !== undefined) return cached;
        const bytes = await source.fetchFile(fileId, sharedSignal);
        if (bytes.byteLength > this.budget.maxSingleFileBytes) {
          throw new Error(
            `Fetched font ${source.id}/${fileId} exceeds maxSingleFileBytes (${this.budget.maxSingleFileBytes})`,
          );
        }
        await this.writeCache(source.kind, cacheKey, bytes, {
          sourceKind: source.kind,
        });
        return bytes;
      },
      signal,
    );
  }

  fetchRange(
    sourceId: string,
    fileId: string,
    offset: number,
    length: number,
    etagOrVersion: string,
    signal?: AbortSignal,
  ): Promise<Uint8Array> {
    const source = this.requireSource(sourceId);
    if (!source.fetchRange) {
      return Promise.reject(
        new Error(`FontSource "${source.id}" does not support fetchRange`),
      );
    }
    const fetchRangeFn = source.fetchRange.bind(source);
    if (
      !Number.isSafeInteger(offset) ||
      offset < 0 ||
      !Number.isSafeInteger(length) ||
      length <= 0
    ) {
      return Promise.reject(
        new Error(`Invalid font range (${offset}, ${length}) for ${fileId}`),
      );
    }
    const flightKey = `range:${source.id}:${fileId}:${etagOrVersion}:${offset}:${length}`;
    return this.runSingleFlight(
      this.inflightRanges,
      flightKey,
      length,
      (sharedSignal) =>
        fetchRangeFn(fileId, offset, length, etagOrVersion, sharedSignal),
      signal,
    );
  }
}

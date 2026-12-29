export interface ResourceReloadDiagnostic {
  readonly key: string;
  readonly page: number;
  readonly code: string;
  readonly message: string;
  readonly attempts: number;
  readonly retryable: boolean;
  readonly timestamp: number;
}

export interface LoadedViewportResource<TResource> {
  readonly resource: TResource;
  readonly bytes: number;
}

export type ViewportResourceLoader<TResource> = (
  signal: AbortSignal,
) => Promise<LoadedViewportResource<TResource>>;

export interface ViewportResourceBudgetOptions<TResource> {
  readonly maxBytes: number;
  readonly dispose?: ((resource: TResource, key: string) => void) | undefined;
  readonly maxDiagnostics?: number | undefined;
}

export interface ViewportResourceStats {
  readonly bytes: number;
  readonly maxBytes: number;
  readonly entries: number;
  readonly pinned: number;
  readonly inflight: number;
  readonly activePage: number;
  readonly overBudget: boolean;
}

interface CacheEntry<TResource> {
  readonly key: string;
  page: number;
  resource: TResource;
  bytes: number;
  lastAccess: number;
}

interface InflightLoad<TResource> {
  readonly key: string;
  page: number;
  readonly controller: AbortController;
  readonly promise: Promise<TResource>;
}

interface ReloadSource<TResource> {
  readonly key: string;
  page: number;
  load: ViewportResourceLoader<TResource>;
}

const defaultMaxDiagnostics = 256;

function isAbortError(error: unknown, signal: AbortSignal): boolean {
  if (signal.aborted) return true;
  if (error instanceof DOMException && error.name === "AbortError") return true;
  return error instanceof Error && error.name === "AbortError";
}

function extractErrorCode(error: unknown): string {
  if (typeof error === "object" && error !== null && "code" in error) {
    const code = error.code;
    if (typeof code === "string" && code.length > 0) return code;
  }
  return "reload-failed";
}

function errorMessage(error: unknown): string {
  if (error instanceof Error && error.message.length > 0) return error.message;
  return String(error);
}

function validByteCount(bytes: number): number {
  if (!Number.isFinite(bytes) || bytes < 0) {
    throw new RangeError(
      `Resource byte size must be finite and >= 0, got ${bytes}`,
    );
  }
  return Math.ceil(bytes);
}

/**
 * Byte-budgeted LRU cache for decoded viewport resources with pinning,
 * active-window prefetch cancellation, reload metadata retention, and
 * structured retryable diagnostics.
 */
export class ViewportResourceBudget<TResource> {
  readonly maxBytes: number;
  private readonly disposeResource:
    ((resource: TResource, key: string) => void) | undefined;
  private readonly maxDiagnostics: number;
  private readonly entries = new Map<string, CacheEntry<TResource>>();
  private readonly inflight = new Map<string, InflightLoad<TResource>>();
  private readonly sources = new Map<string, ReloadSource<TResource>>();
  private readonly pinned = new Set<string>();
  private readonly diagnosticMap = new Map<string, ResourceReloadDiagnostic>();
  private readonly attempts = new Map<string, number>();
  private activePageValue = 0;
  private windowPages = new Set<number>([0]);
  private totalBytes = 0;
  private clock = 0;
  private disposed = false;

  constructor(options: ViewportResourceBudgetOptions<TResource>) {
    if (!Number.isFinite(options.maxBytes) || options.maxBytes < 0) {
      throw new RangeError(
        `ViewportResourceBudget maxBytes must be finite and >= 0, got ${options.maxBytes}`,
      );
    }
    this.maxBytes = options.maxBytes;
    this.disposeResource = options.dispose;
    this.maxDiagnostics =
      options.maxDiagnostics !== undefined && options.maxDiagnostics > 0
        ? Math.floor(options.maxDiagnostics)
        : defaultMaxDiagnostics;
  }

  get bytes(): number {
    return this.totalBytes;
  }

  get size(): number {
    return this.entries.size;
  }

  get activePage(): number {
    return this.activePageValue;
  }

  get overBudget(): boolean {
    return this.totalBytes > this.maxBytes;
  }

  get isDisposed(): boolean {
    return this.disposed;
  }

  stats(): ViewportResourceStats {
    return {
      bytes: this.totalBytes,
      maxBytes: this.maxBytes,
      entries: this.entries.size,
      pinned: this.pinned.size,
      inflight: this.inflight.size,
      activePage: this.activePageValue,
      overBudget: this.totalBytes > this.maxBytes,
    };
  }

  has(key: string): boolean {
    return this.entries.has(key);
  }

  isPinned(key: string): boolean {
    return this.pinned.has(key);
  }

  isInWindow(page: number): boolean {
    return this.windowPages.has(page);
  }

  pinnedKeys(): ReadonlySet<string> {
    return new Set(this.pinned);
  }

  /** Touch and return a decoded entry without altering its pin state. */
  get(key: string): TResource | undefined {
    const entry = this.entries.get(key);
    if (!entry) return undefined;
    entry.lastAccess = ++this.clock;
    return entry.resource;
  }

  /** Inspect a decoded entry without updating LRU recency. */
  peek(key: string): TResource | undefined {
    return this.entries.get(key)?.resource;
  }

  /** Pin a resource key so it is never evicted under budget pressure. */
  pin(key: string): void {
    if (this.disposed) return;
    this.pinned.add(key);
  }

  /** Release a pin and trim unpinned entries if currently over budget. */
  unpin(key: string): void {
    if (!this.pinned.delete(key)) return;
    this.enforceBudget(0);
  }

  /** Replace the full pinned key set (shared masters, active media, unsaved edits). */
  setPinnedKeys(keys: Iterable<string>): void {
    if (this.disposed) return;
    this.pinned.clear();
    for (const key of keys) this.pinned.add(key);
    this.enforceBudget(0);
  }

  /**
   * Update the active page and adjacent retained window. Aborts any in-flight
   * unpinned prefetch targeting a page outside the new window and evicts
   * excess unpinned entries outside the window first.
   */
  setActiveWindow(
    activePage: number,
    neighborPages: Iterable<number> = [],
  ): void {
    if (this.disposed) return;
    this.activePageValue = activePage;
    const nextWindow = new Set<number>([activePage]);
    for (const page of neighborPages) nextWindow.add(page);
    this.windowPages = nextWindow;
    this.abortOutOfWindow();
    this.enforceBudget(0);
  }

  /** Abort all in-flight unpinned loads whose page is outside the active window. */
  abortOutOfWindow(): number {
    let aborted = 0;
    for (const [key, record] of this.inflight) {
      if (!this.windowPages.has(record.page) && !this.pinned.has(key)) {
        this.inflight.delete(key);
        record.controller.abort(
          new DOMException(
            `Prefetch cancelled for page ${record.page} outside active window`,
            "AbortError",
          ),
        );
        aborted++;
      }
    }
    return aborted;
  }

  /** Insert an already-decoded resource directly, preserving optional reload metadata. */
  put(
    key: string,
    page: number,
    resource: TResource,
    bytes: number,
    reload?: ViewportResourceLoader<TResource>,
  ): void {
    if (this.disposed) {
      this.disposeResource?.(resource, key);
      return;
    }
    const size = validByteCount(bytes);
    if (reload) this.sources.set(key, { key, page, load: reload });
    const existing = this.entries.get(key);
    if (existing) {
      const oldResource = existing.resource;
      this.totalBytes -= existing.bytes;
      existing.page = page;
      existing.resource = resource;
      existing.bytes = size;
      existing.lastAccess = ++this.clock;
      this.totalBytes += size;
      if (oldResource !== resource) this.disposeResource?.(oldResource, key);
    } else {
      this.entries.set(key, {
        key,
        page,
        resource,
        bytes: size,
        lastAccess: ++this.clock,
      });
      this.totalBytes += size;
    }
    this.clearDiagnosticForKey(key);
    this.enforceBudget(0, key);
  }

  /**
   * Retrieve a cached resource or start a deduplicated load tracked under the
   * current active window. Reload metadata is retained across evictions.
   */
  acquire(
    key: string,
    page: number,
    load: ViewportResourceLoader<TResource>,
  ): Promise<TResource> {
    if (this.disposed) {
      return Promise.reject(new Error("ViewportResourceBudget is disposed"));
    }
    this.sources.set(key, { key, page, load });
    const cached = this.entries.get(key);
    if (cached) {
      cached.page = page;
      cached.lastAccess = ++this.clock;
      return Promise.resolve(cached.resource);
    }
    const pending = this.inflight.get(key);
    if (pending) {
      pending.page = page;
      return pending.promise;
    }
    return this.startLoad(key, page, load);
  }

  /** Retry loading a resource using its preserved reload metadata. */
  retry(key: string): Promise<TResource> {
    if (this.disposed) {
      return Promise.reject(new Error("ViewportResourceBudget is disposed"));
    }
    const cached = this.entries.get(key);
    if (cached) {
      cached.lastAccess = ++this.clock;
      this.clearDiagnosticForKey(key);
      return Promise.resolve(cached.resource);
    }
    const pending = this.inflight.get(key);
    if (pending) return pending.promise;
    const source = this.sources.get(key);
    if (!source) {
      return Promise.reject(
        new Error(`No reload metadata recorded for resource "${key}"`),
      );
    }
    return this.startLoad(source.key, source.page, source.load);
  }

  /** Evict a single decoded entry while keeping reload metadata unless requested. */
  delete(key: string, forgetSource = false): boolean {
    const inflight = this.inflight.get(key);
    if (inflight) {
      this.inflight.delete(key);
      inflight.controller.abort(
        new DOMException(`Resource load cancelled for "${key}"`, "AbortError"),
      );
    }
    if (forgetSource) {
      this.sources.delete(key);
      this.attempts.delete(key);
      this.clearDiagnosticForKey(key);
    }
    const entry = this.entries.get(key);
    if (!entry) return false;
    this.entries.delete(key);
    this.totalBytes -= entry.bytes;
    this.disposeResource?.(entry.resource, key);
    return true;
  }

  /** Evict all unpinned decoded entries while preserving reload metadata. */
  evictUnpinned(): number {
    let evicted = 0;
    for (const [key, entry] of Array.from(this.entries)) {
      if (this.pinned.has(key)) continue;
      this.entries.delete(key);
      this.totalBytes -= entry.bytes;
      this.disposeResource?.(entry.resource, key);
      evicted++;
    }
    return evicted;
  }

  /** Clear decoded entries; reload metadata stays unless `forgetSources` is true. */
  clear(forgetSources = false): void {
    for (const [, record] of this.inflight) {
      record.controller.abort(
        new DOMException("ViewportResourceBudget cleared", "AbortError"),
      );
    }
    this.inflight.clear();
    for (const entry of this.entries.values()) {
      this.disposeResource?.(entry.resource, entry.key);
    }
    this.entries.clear();
    this.totalBytes = 0;
    if (forgetSources) {
      this.sources.clear();
      this.attempts.clear();
      this.diagnosticMap.clear();
    }
  }

  diagnostics(): readonly ResourceReloadDiagnostic[] {
    return [...this.diagnosticMap.values()];
  }

  clearDiagnostics(): void {
    this.diagnosticMap.clear();
  }

  /** Abort all in-flight loads and dispose every retained decoded resource. */
  dispose(): void {
    if (this.disposed) return;
    this.disposed = true;
    for (const [, record] of this.inflight) {
      record.controller.abort(
        new DOMException("ViewportResourceBudget disposed", "AbortError"),
      );
    }
    this.inflight.clear();
    for (const entry of this.entries.values()) {
      this.disposeResource?.(entry.resource, entry.key);
    }
    this.entries.clear();
    this.pinned.clear();
    this.sources.clear();
    this.attempts.clear();
    this.totalBytes = 0;
  }

  private startLoad(
    key: string,
    page: number,
    load: ViewportResourceLoader<TResource>,
  ): Promise<TResource> {
    const controller = new AbortController();
    const state = { page };
    const { promise, resolve, reject } = Promise.withResolvers<TResource>();
    const tracked: InflightLoad<TResource> = {
      key,
      get page() {
        return state.page;
      },
      set page(value: number) {
        state.page = value;
      },
      controller,
      promise,
    };
    this.inflight.set(key, tracked);
    void (async () => {
      try {
        const loaded = await load(controller.signal);
        const size = validByteCount(loaded.bytes);
        if (this.disposed || controller.signal.aborted) {
          this.disposeResource?.(loaded.resource, key);
          throw (
            controller.signal.reason ??
            new DOMException("Resource load cancelled", "AbortError")
          );
        }
        this.put(key, state.page, loaded.resource, size);
        resolve(loaded.resource);
      } catch (error: unknown) {
        if (!this.disposed && !isAbortError(error, controller.signal)) {
          const nextAttempts = (this.attempts.get(key) ?? 0) + 1;
          this.attempts.set(key, nextAttempts);
          this.recordDiagnostic({
            key,
            page: state.page,
            code: extractErrorCode(error),
            message: errorMessage(error),
            attempts: nextAttempts,
            retryable: true,
            timestamp: Date.now(),
          });
        }
        reject(error);
      } finally {
        if (this.inflight.get(key) === tracked) {
          this.inflight.delete(key);
        }
      }
    })();
    return promise;
  }

  private enforceBudget(extraBytes: number, protectedKey?: string): void {
    const target = this.totalBytes + extraBytes;
    if (target <= this.maxBytes) {
      for (const [diagKey, diag] of this.diagnosticMap) {
        if (diag.code === "budget-pressure") this.diagnosticMap.delete(diagKey);
      }
      return;
    }
    const outside: CacheEntry<TResource>[] = [];
    const inside: CacheEntry<TResource>[] = [];
    for (const entry of this.entries.values()) {
      if (this.pinned.has(entry.key) || entry.key === protectedKey) continue;
      if (this.windowPages.has(entry.page)) inside.push(entry);
      else outside.push(entry);
    }
    // Evict oldest unpinned entries outside the active window first.
    outside.sort((a, b) => a.lastAccess - b.lastAccess);
    // Then evict unpinned entries furthest from the active page, breaking ties by LRU.
    inside.sort((a, b) => {
      const distA = Math.abs(a.page - this.activePageValue);
      const distB = Math.abs(b.page - this.activePageValue);
      if (distB !== distA) return distB - distA;
      return a.lastAccess - b.lastAccess;
    });
    for (const entry of outside) {
      if (this.totalBytes + extraBytes <= this.maxBytes) break;
      this.entries.delete(entry.key);
      this.totalBytes -= entry.bytes;
      this.disposeResource?.(entry.resource, entry.key);
    }
    for (const entry of inside) {
      if (this.totalBytes + extraBytes <= this.maxBytes) break;
      this.entries.delete(entry.key);
      this.totalBytes -= entry.bytes;
      this.disposeResource?.(entry.resource, entry.key);
    }
    if (this.totalBytes + extraBytes > this.maxBytes) {
      const diagKey = `pressure:${protectedKey ?? this.activePageValue}`;
      this.recordDiagnostic(
        {
          key: protectedKey ?? `page:${this.activePageValue}`,
          page: this.activePageValue,
          code: "budget-pressure",
          message: `Retained resources (${this.totalBytes + extraBytes} bytes) exceed budget (${this.maxBytes} bytes) because pinned or active items cannot be evicted`,
          attempts: 1,
          retryable: false,
          timestamp: Date.now(),
        },
        diagKey,
      );
    }
  }

  private clearDiagnosticForKey(key: string): void {
    this.diagnosticMap.delete(key);
    this.diagnosticMap.delete(`pressure:${key}`);
  }

  private recordDiagnostic(
    diagnostic: ResourceReloadDiagnostic,
    mapKey = diagnostic.key,
  ): void {
    this.diagnosticMap.delete(mapKey);
    this.diagnosticMap.set(mapKey, diagnostic);
    while (this.diagnosticMap.size > this.maxDiagnostics) {
      const oldest = this.diagnosticMap.keys().next().value;
      if (oldest === undefined) break;
      this.diagnosticMap.delete(oldest);
    }
  }
}

export function createViewportResourceBudget<TResource>(
  options: ViewportResourceBudgetOptions<TResource>,
): ViewportResourceBudget<TResource> {
  return new ViewportResourceBudget(options);
}

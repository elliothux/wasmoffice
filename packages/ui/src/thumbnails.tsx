import {
  memo,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useLayoutEffect,
  useSyncExternalStore,
} from "react";

type LoadThumbnail = (
  key: string,
  revision: number,
  signal: AbortSignal,
) => Promise<ImageBitmap>;
type Entry = { bitmap: ImageBitmap; bytes: number; version: number };

const navigationSettleMs = 160;
const entryLimit = 96;
const byteLimit = 16 * 1024 * 1024;

export function scheduleIdleWork(
  task: () => void,
  timeout: number,
): () => void {
  if (
    typeof globalThis.requestIdleCallback === "function" &&
    typeof globalThis.cancelIdleCallback === "function"
  ) {
    const handle = globalThis.requestIdleCallback(task, { timeout });
    return () => globalThis.cancelIdleCallback(handle);
  }
  const handle = globalThis.setTimeout(task, 16);
  return () => globalThis.clearTimeout(handle);
}

class ThumbnailCache {
  private readonly entries = new Map<string, Entry>();
  private readonly attempted = new Map<string, number>();
  private readonly failed = new Map<string, number>();
  private readonly visible = new Set<string>();
  private readonly elements = new Map<Element, string>();
  private readonly listeners = new Map<string, Set<() => void>>();
  private versions = new Map<string, number>();
  private order: string[] = [];
  private observer: IntersectionObserver | undefined;
  private running:
    { key: string; version: number; abort: AbortController } | undefined;
  private cancelIdle: (() => void) | undefined;
  private cancelTimer: (() => void) | undefined;
  private revision = -1;
  private active = "";
  private readyAt = 0;
  private paused = false;
  private bytes = 0;

  constructor(private readonly load: LoadThumbnail) {}

  setPaused(paused: boolean) {
    this.paused = paused;
    if (paused) this.running?.abort.abort();
    else this.schedule();
  }

  update(
    keys: string[],
    active: string,
    revision: number,
    version: (key: string) => number,
  ) {
    // Let rapid page navigation settle before starting another background decode.
    if (
      this.revision !== -1 &&
      (this.active !== active || this.revision !== revision)
    )
      this.readyAt = performance.now() + navigationSettleMs;
    if (this.active !== active) {
      this.active = active;
      this.attempted.delete(active);
      this.failed.delete(active);
    }
    this.revision = revision;
    this.versions = new Map(keys.map((key) => [key, version(key)]));
    const running = this.running;
    if (running && this.versions.get(running.key) !== running.version)
      running.abort.abort();
    const pivot = Math.max(0, keys.indexOf(active));
    this.order = keys
      .map((key, index) => ({ key, distance: Math.abs(index - pivot) }))
      .sort((a, b) => a.distance - b.distance)
      .map(({ key }) => key);
    for (const key of this.entries.keys())
      if (!this.versions.has(key)) this.remove(key);
    for (const key of this.attempted.keys())
      if (!this.versions.has(key)) this.attempted.delete(key);
    for (const key of this.failed.keys())
      if (!this.versions.has(key)) this.failed.delete(key);
    this.schedule();
  }

  watch(element: Element, key: string): () => void {
    this.observer ??= new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          const key = this.elements.get(entry.target);
          if (key === undefined) continue;
          if (entry.isIntersecting) {
            if (!this.visible.has(key)) this.attempted.delete(key);
            this.visible.add(key);
            const cached = this.entries.get(key);
            if (cached) {
              this.entries.delete(key);
              this.entries.set(key, cached);
            }
          } else this.visible.delete(key);
        }
        this.schedule();
      },
      { root: element.closest("nav"), rootMargin: "160px 0px" },
    );
    this.elements.set(element, key);
    this.observer.observe(element);
    return () => {
      this.observer?.unobserve(element);
      this.elements.delete(element);
      this.visible.delete(key);
      if (!this.elements.size) {
        this.observer?.disconnect();
        this.observer = undefined;
      }
    };
  }

  get(key: string): ImageBitmap | undefined {
    return this.entries.get(key)?.bitmap;
  }

  subscribe(key: string, listener: () => void): () => void {
    const set = this.listeners.get(key) ?? new Set();
    this.listeners.set(key, set);
    set.add(listener);
    return () => {
      set.delete(listener);
      if (!set.size) this.listeners.delete(key);
    };
  }

  reset() {
    this.running?.abort.abort();
    this.cancelIdle?.();
    this.cancelTimer?.();
    this.cancelIdle = this.cancelTimer = undefined;
    this.order = [];
    this.versions.clear();
    this.attempted.clear();
    this.failed.clear();
    for (const key of this.entries.keys()) this.remove(key);
    this.revision = -1;
    this.readyAt = 0;
  }

  private remove(key: string) {
    const entry = this.entries.get(key);
    if (!entry) return;
    entry.bitmap.close();
    this.entries.delete(key);
    this.bytes -= entry.bytes;
    this.notify(key);
  }

  private notify(key: string) {
    for (const listener of this.listeners.get(key) ?? []) listener();
  }

  private next(): string | undefined {
    if (this.paused) return undefined;
    const needs = (key: string) => {
      const version = this.versions.get(key);
      return (
        version !== undefined &&
        this.entries.get(key)?.version !== version &&
        this.attempted.get(key) !== version &&
        this.failed.get(key) !== version
      );
    };
    return (
      this.order.find((key) => this.visible.has(key) && needs(key)) ??
      this.order.find(
        (key) =>
          needs(key) &&
          (this.entries.has(key) ||
            (this.entries.size < entryLimit && this.bytes < byteLimit)),
      )
    );
  }

  private schedule() {
    if (
      this.running ||
      this.cancelIdle !== undefined ||
      this.cancelTimer !== undefined ||
      !this.next()
    )
      return;
    const delay = this.readyAt - performance.now();
    if (delay > 0) {
      const handle = globalThis.setTimeout(() => {
        this.cancelTimer = undefined;
        this.schedule();
      }, delay);
      this.cancelTimer = () => globalThis.clearTimeout(handle);
      return;
    }
    this.cancelIdle = scheduleIdleWork(() => {
      this.cancelIdle = undefined;
      if (performance.now() < this.readyAt) {
        this.schedule();
        return;
      }
      const key = this.next();
      if (key !== undefined) void this.render(key);
    }, 250);
  }

  private async render(key: string) {
    const version = this.versions.get(key)!;
    const revision = this.revision;
    const abort = new AbortController();
    this.running = { key, version, abort };
    let bitmap: ImageBitmap | undefined;
    try {
      bitmap = await this.load(key, revision, abort.signal);
      if (abort.signal.aborted || this.versions.get(key) !== version) return;
      const bytes = bitmap.width * bitmap.height * 4;
      if (bytes <= 0 || bytes > byteLimit)
        throw new Error("Thumbnail exceeds cache budget");
      const old = this.entries.get(key);
      if (old) {
        old.bitmap.close();
        this.bytes -= old.bytes;
        this.entries.delete(key);
      }
      while (
        this.entries.size >= entryLimit ||
        this.bytes + bytes > byteLimit
      ) {
        const oldest = this.entries.keys().next().value!;
        const offscreen = [...this.entries.keys()].find(
          (item) => !this.visible.has(item),
        );
        this.remove(offscreen ?? oldest);
      }
      this.entries.set(key, {
        bitmap,
        bytes,
        version,
      });
      bitmap = undefined;
      this.bytes += bytes;
      this.attempted.set(key, version);
      // Give a page click priority before starting a neighboring page's decode.
      if (key === this.active)
        this.readyAt = performance.now() + navigationSettleMs;
      this.notify(key);
    } catch {
      if (
        !abort.signal.aborted &&
        this.versions.get(key) === version &&
        this.revision === revision
      )
        this.failed.set(key, version);
    } finally {
      bitmap?.close();
      this.running = undefined;
      this.schedule();
    }
  }
}

interface ThumbnailState {
  readonly keys: string[];
  readonly active: string;
  readonly revision: number;
  readonly paused: boolean;
  version(key: string): number;
}

export function useThumbnails(
  load: LoadThumbnail,
  subscribe: (listener: () => void) => () => void,
  read: () => ThumbnailState,
): ThumbnailCache {
  const cache = useMemo(() => new ThumbnailCache(load), [load]);
  useLayoutEffect(() => {
    let previous: ThumbnailState | undefined;
    const refresh = () => {
      const next = read();
      if (previous?.paused !== next.paused) cache.setPaused(next.paused);
      if (
        !previous ||
        previous.revision !== next.revision ||
        previous.active !== next.active ||
        previous.keys.length !== next.keys.length ||
        previous.keys.some((key, index) => key !== next.keys[index])
      )
        cache.update(next.keys, next.active, next.revision, next.version);
      previous = next;
    };
    refresh();
    return subscribe(refresh);
  }, [cache, read, subscribe]);
  useEffect(() => () => cache.reset(), [cache]);
  return cache;
}

export const CachedThumbnail = memo(function CachedThumbnail({
  cache,
  id,
  className,
  aspectRatio,
}: {
  cache: ThumbnailCache;
  id: string;
  className: string;
  aspectRatio?: number;
}) {
  const watch = useCallback(
    (element: HTMLSpanElement | null) =>
      element ? cache.watch(element, id) : undefined,
    [cache, id],
  );
  const subscribe = useCallback(
    (listener: () => void) => cache.subscribe(id, listener),
    [cache, id],
  );
  const bitmap = useSyncExternalStore(subscribe, () => cache.get(id));
  return (
    <span
      ref={watch}
      className={className}
      style={aspectRatio ? { aspectRatio } : undefined}
      aria-hidden="true"
    >
      {bitmap && <ThumbnailBitmap bitmap={bitmap} />}
    </span>
  );
});

export function ThumbnailBitmap({ bitmap }: { bitmap: ImageBitmap }) {
  const host = useRef<HTMLSpanElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);
  useLayoutEffect(() => {
    const element = host.current;
    if (!element || !bitmap.width || !bitmap.height) return;
    canvas.current ??= createThumbnailCanvas(element);
    const surface = canvas.current;
    if (surface.width === bitmap.width && surface.height === bitmap.height)
      surface.getContext("2d")?.clearRect(0, 0, surface.width, surface.height);
    else {
      surface.width = bitmap.width;
      surface.height = bitmap.height;
    }
    surface.getContext("2d")?.drawImage(bitmap, 0, 0);
  }, [bitmap]);
  return (
    <span
      ref={host}
      className="wasmoffice-thumbnail-bitmap"
      style={{ aspectRatio: bitmap.width / bitmap.height }}
    />
  );
}

export function createThumbnailCanvas(
  host: HTMLSpanElement,
): HTMLCanvasElement {
  const root = host.attachShadow({ mode: "closed" });
  const canvas = host.ownerDocument.createElement("canvas");
  Object.assign(canvas.style, {
    display: "block",
    width: "100%",
    height: "100%",
    objectFit: "contain",
    background: "white",
  });
  root.append(canvas);
  return canvas;
}

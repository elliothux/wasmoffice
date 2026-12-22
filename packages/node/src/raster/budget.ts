import { DocumentError } from "@wasmoffice/wasm";

export interface RenderBudgetLimits {
  readonly maxEdge: number;
  readonly maxPixels: number;
  readonly maxOutputBytes: number;
  readonly maxWorkingSetBytes: number;
  readonly maxStreamPages: number;
  readonly poolMaxWorkingSetBytes: number;
}

export const defaultRenderBudgetLimits: RenderBudgetLimits = Object.freeze({
  maxEdge: 4096,
  maxPixels: 8_388_608,
  maxOutputBytes: 32 * 1024 * 1024,
  maxWorkingSetBytes: 96 * 1024 * 1024,
  maxStreamPages: 100,
  poolMaxWorkingSetBytes: 256 * 1024 * 1024,
});

export interface RenderEstimateOptions {
  readonly workingSetLayers?: number | undefined;
  readonly limits?: Partial<RenderBudgetLimits> | undefined;
}

export interface RenderBudgetEstimate {
  readonly width: number;
  readonly height: number;
  readonly pixels: number;
  readonly stride: number;
  readonly surfaceBytes: number;
  readonly workingSetBytes: number;
  readonly maxOutputBytes: number;
  readonly limits: RenderBudgetLimits;
}

export interface RenderBudgetLease {
  readonly bytes: number;
  release(): void;
}

const limitError = (msg: string) =>
  new DocumentError("limit-exceeded", msg, "", -1, "draw");
const abortError = () =>
  new DocumentError("aborted", "Operation was aborted", "", -1, "draw");

function assertPositiveLimit(value: number, name: string): number {
  if (!Number.isSafeInteger(value) || value <= 0) {
    throw new DocumentError(
      "invalid-budget",
      `${name} must be a positive safe integer`,
      "",
      -1,
      "draw",
    );
  }
  return value;
}

export function resolveRenderBudgetLimits(
  overrides?: Partial<RenderBudgetLimits>,
): RenderBudgetLimits {
  if (!overrides) return defaultRenderBudgetLimits;
  return {
    maxEdge: assertPositiveLimit(
      overrides.maxEdge ?? defaultRenderBudgetLimits.maxEdge,
      "limits.maxEdge",
    ),
    maxPixels: assertPositiveLimit(
      overrides.maxPixels ?? defaultRenderBudgetLimits.maxPixels,
      "limits.maxPixels",
    ),
    maxOutputBytes: assertPositiveLimit(
      overrides.maxOutputBytes ?? defaultRenderBudgetLimits.maxOutputBytes,
      "limits.maxOutputBytes",
    ),
    maxWorkingSetBytes: assertPositiveLimit(
      overrides.maxWorkingSetBytes ??
        defaultRenderBudgetLimits.maxWorkingSetBytes,
      "limits.maxWorkingSetBytes",
    ),
    maxStreamPages: assertPositiveLimit(
      overrides.maxStreamPages ?? defaultRenderBudgetLimits.maxStreamPages,
      "limits.maxStreamPages",
    ),
    poolMaxWorkingSetBytes: assertPositiveLimit(
      overrides.poolMaxWorkingSetBytes ??
        defaultRenderBudgetLimits.poolMaxWorkingSetBytes,
      "limits.poolMaxWorkingSetBytes",
    ),
  };
}

/**
 * Validate render dimensions, multiplication overflow, stride, working set,
 * and output ceiling BEFORE allocating any pixel buffer. Never downscales.
 */
export function validateAndEstimateRender(
  width: number,
  height: number,
  options?: RenderEstimateOptions,
): RenderBudgetEstimate {
  const limits = resolveRenderBudgetLimits(options?.limits);
  const layers = options?.workingSetLayers ?? 2;
  if (!Number.isSafeInteger(layers) || layers < 1) {
    throw new DocumentError(
      "invalid-budget",
      "workingSetLayers must be a positive safe integer",
      "",
      -1,
      "draw",
    );
  }
  if (!Number.isFinite(width) || !Number.isFinite(height)) {
    throw limitError(
      `Render dimensions (${width}x${height}) exceed finite limit`,
    );
  }
  if (
    !Number.isSafeInteger(width) ||
    !Number.isSafeInteger(height) ||
    width <= 0 ||
    height <= 0
  ) {
    throw new DocumentError(
      "invalid-operation",
      `Render dimensions must be positive integers (${width}x${height})`,
      "",
      -1,
      "draw",
    );
  }
  if (width > limits.maxEdge || height > limits.maxEdge) {
    throw limitError(
      `Render edge ${Math.max(width, height)} exceeds maxEdge ${limits.maxEdge}`,
    );
  }
  if (width > Math.floor(Number.MAX_SAFE_INTEGER / height)) {
    throw limitError(
      `Render pixel count ${width}x${height} overflows safe integer`,
    );
  }
  const pixels = width * height;
  if (!Number.isSafeInteger(pixels) || pixels > limits.maxPixels) {
    throw limitError(
      `Render pixel count ${pixels} exceeds maxPixels ${limits.maxPixels}`,
    );
  }
  if (width > Math.floor(Number.MAX_SAFE_INTEGER / 4)) {
    throw limitError(`Render stride for width ${width} overflows safe integer`);
  }
  const stride = width * 4;
  if (
    pixels > Math.floor(Number.MAX_SAFE_INTEGER / 4) ||
    pixels > Math.floor(0x7fffffff / 4)
  ) {
    throw limitError(
      `Render surface bytes for ${pixels} pixels overflows buffer limit`,
    );
  }
  const surfaceBytes = pixels * 4;
  if (surfaceBytes > limits.maxOutputBytes) {
    throw limitError(
      `Estimated output bytes ${surfaceBytes} exceeds maxOutputBytes ${limits.maxOutputBytes}`,
    );
  }
  if (surfaceBytes > Math.floor(Number.MAX_SAFE_INTEGER / layers)) {
    throw limitError(
      `Working set bytes (${surfaceBytes} * ${layers}) overflows safe integer`,
    );
  }
  const workingSetBytes = surfaceBytes * layers;
  if (workingSetBytes > limits.maxWorkingSetBytes) {
    throw limitError(
      `Estimated working set ${workingSetBytes} exceeds maxWorkingSetBytes ${limits.maxWorkingSetBytes}`,
    );
  }
  return {
    width,
    height,
    pixels,
    stride,
    surfaceBytes,
    workingSetBytes,
    maxOutputBytes: limits.maxOutputBytes,
    limits,
  };
}

interface PendingBudgetWaiter {
  readonly bytes: number;
  readonly resolve: (lease: RenderBudgetLease) => void;
  readonly reject: (reason: unknown) => void;
  readonly cleanupAbort?: () => void;
}

/** Bounded FIFO working-set reservation pool with cancellable waiters. */
export class RenderBudgetPool {
  readonly maxWorkingSetBytes: number;
  private _reservedBytes = 0;
  private _activeTasks = 0;
  private _peakReservedBytes = 0;
  private readonly queue: PendingBudgetWaiter[] = [];

  constructor(
    maxWorkingSetBytes = defaultRenderBudgetLimits.poolMaxWorkingSetBytes,
  ) {
    this.maxWorkingSetBytes = assertPositiveLimit(
      maxWorkingSetBytes,
      "poolMaxWorkingSetBytes",
    );
  }

  get reservedBytes(): number {
    return this._reservedBytes;
  }
  get activeTasks(): number {
    return this._activeTasks;
  }
  get peakReservedBytes(): number {
    return this._peakReservedBytes;
  }
  get queuedTasks(): number {
    return this.queue.length;
  }

  acquire(bytes: number, signal?: AbortSignal): Promise<RenderBudgetLease> {
    if (signal?.aborted) return Promise.reject(abortError());
    if (!Number.isSafeInteger(bytes) || bytes < 0) {
      return Promise.reject(
        new DocumentError(
          "invalid-budget",
          `Reservation bytes must be a non-negative safe integer (got ${bytes})`,
          "",
          -1,
          "draw",
        ),
      );
    }
    if (bytes > this.maxWorkingSetBytes) {
      return Promise.reject(
        limitError(
          `Requested working set ${bytes} exceeds poolMaxWorkingSetBytes ${this.maxWorkingSetBytes}`,
        ),
      );
    }
    if (
      this.queue.length === 0 &&
      this._reservedBytes + bytes <= this.maxWorkingSetBytes
    ) {
      return Promise.resolve(this.grantLease(bytes));
    }
    return new Promise<RenderBudgetLease>((resolve, reject) => {
      const onAbort = () => {
        const index = this.queue.indexOf(waiter);
        if (index !== -1) this.queue.splice(index, 1);
        waiter.cleanupAbort?.();
        reject(abortError());
        this.drainQueue();
      };
      const waiter: PendingBudgetWaiter = {
        bytes,
        resolve,
        reject,
        ...(signal
          ? { cleanupAbort: () => signal.removeEventListener("abort", onAbort) }
          : {}),
      };
      if (signal) signal.addEventListener("abort", onAbort, { once: true });
      this.queue.push(waiter);
    });
  }

  private grantLease(bytes: number): RenderBudgetLease {
    this._reservedBytes += bytes;
    this._activeTasks += 1;
    if (this._reservedBytes > this._peakReservedBytes)
      this._peakReservedBytes = this._reservedBytes;
    let released = false;
    return {
      bytes,
      release: () => {
        if (released) return;
        released = true;
        this._reservedBytes -= bytes;
        this._activeTasks -= 1;
        this.drainQueue();
      },
    };
  }

  private drainQueue(): void {
    while (this.queue.length > 0) {
      const head = this.queue[0]!;
      if (this._reservedBytes + head.bytes > this.maxWorkingSetBytes) break;
      this.queue.shift();
      head.cleanupAbort?.();
      head.resolve(this.grantLease(head.bytes));
    }
  }
}

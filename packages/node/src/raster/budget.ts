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
  readonly extraBytes?: number | undefined;
  readonly output?: "png" | "rgba" | undefined;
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
  readonly effectiveCap: number;
  expand(deltaBytes: number, requestMaxBytes?: number): void;
  release(): void;
}

export interface WorkingSetLease {
  readonly bytes: number;
  release(): void;
}

/** Per-task live working-set byte tracker enforcing maxWorkingSetBytes before allocation. */
export class WorkingSetTracker {
  private _liveBytes = 0;
  private _peakBytes = 0;

  constructor(
    readonly limitBytes: number,
    readonly target = "",
  ) {
    assertPositiveLimit(limitBytes, "limits.maxWorkingSetBytes");
  }

  get liveBytes(): number {
    return this._liveBytes;
  }

  get peakBytes(): number {
    return this._peakBytes;
  }

  get remainingBytes(): number {
    return Math.max(0, this.limitBytes - this._liveBytes);
  }

  reserve(bytes: number, label: string): WorkingSetLease {
    if (!Number.isSafeInteger(bytes) || bytes < 0) {
      throw new DocumentError(
        "invalid-budget",
        `Working set reservation for ${label} must be a non-negative safe integer (got ${bytes})`,
        this.target,
        -1,
        "draw",
      );
    }
    if (bytes > this.limitBytes || this._liveBytes > this.limitBytes - bytes) {
      throw new DocumentError(
        "limit-exceeded",
        `Working set for ${label} (${this._liveBytes} + ${bytes} bytes) exceeds maxWorkingSetBytes ${this.limitBytes}`,
        this.target,
        -1,
        "draw",
      );
    }
    this._liveBytes += bytes;
    if (this._liveBytes > this._peakBytes) {
      this._peakBytes = this._liveBytes;
    }
    let released = false;
    return {
      bytes,
      release: () => {
        if (released) return;
        released = true;
        this._liveBytes -= bytes;
      },
    };
  }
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
  if (options?.output === "rgba" && surfaceBytes > limits.maxOutputBytes) {
    throw limitError(
      `Estimated RGBA output bytes ${surfaceBytes} exceeds maxOutputBytes ${limits.maxOutputBytes}`,
    );
  }
  const extraBytes = options?.extraBytes ?? 0;
  if (!Number.isSafeInteger(extraBytes) || extraBytes < 0) {
    throw new DocumentError(
      "invalid-budget",
      "extraBytes must be a non-negative safe integer",
      "",
      -1,
      "draw",
    );
  }
  if (surfaceBytes > Math.floor(Number.MAX_SAFE_INTEGER / layers)) {
    throw limitError(
      `Working set bytes (${surfaceBytes} * ${layers}) overflows safe integer`,
    );
  }
  const baseWorkingSet = surfaceBytes * layers;
  if (baseWorkingSet > Number.MAX_SAFE_INTEGER - extraBytes) {
    throw limitError(
      `Working set bytes (${baseWorkingSet} + ${extraBytes}) overflows safe integer`,
    );
  }
  const workingSetBytes = baseWorkingSet + extraBytes;
  if (workingSetBytes > limits.maxWorkingSetBytes) {
    throw limitError(
      `Estimated working set ${workingSetBytes} exceeds maxWorkingSetBytes ${limits.maxWorkingSetBytes}`,
    );
  }
  if (workingSetBytes > limits.poolMaxWorkingSetBytes) {
    throw limitError(
      `Estimated working set ${workingSetBytes} exceeds poolMaxWorkingSetBytes ${limits.poolMaxWorkingSetBytes}`,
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
  readonly effectiveCap: number;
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

  availableBytes(requestMaxBytes?: number): number {
    const cap =
      requestMaxBytes !== undefined
        ? Math.min(
            this.maxWorkingSetBytes,
            assertPositiveLimit(
              requestMaxBytes,
              "limits.poolMaxWorkingSetBytes",
            ),
          )
        : this.maxWorkingSetBytes;
    return Math.max(0, cap - this._reservedBytes);
  }

  acquire(
    bytes: number,
    signal?: AbortSignal,
    requestMaxBytes?: number,
  ): Promise<RenderBudgetLease> {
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
    let effectiveCap = this.maxWorkingSetBytes;
    if (requestMaxBytes !== undefined) {
      try {
        effectiveCap = Math.min(
          this.maxWorkingSetBytes,
          assertPositiveLimit(requestMaxBytes, "limits.poolMaxWorkingSetBytes"),
        );
      } catch (error) {
        return Promise.reject(error);
      }
    }
    if (bytes > effectiveCap) {
      return Promise.reject(
        limitError(
          `Requested working set ${bytes} exceeds poolMaxWorkingSetBytes ${effectiveCap}`,
        ),
      );
    }
    if (
      this.queue.length === 0 &&
      this._reservedBytes + bytes <= effectiveCap
    ) {
      return Promise.resolve(this.grantLease(bytes, effectiveCap));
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
        effectiveCap,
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

  private grantLease(bytes: number, effectiveCap: number): RenderBudgetLease {
    let currentBytes = bytes;
    this._reservedBytes += bytes;
    this._activeTasks += 1;
    if (this._reservedBytes > this._peakReservedBytes)
      this._peakReservedBytes = this._reservedBytes;
    let released = false;
    return {
      get bytes(): number {
        return currentBytes;
      },
      effectiveCap,
      expand: (deltaBytes: number, requestMaxBytes?: number): void => {
        if (released) {
          throw new DocumentError(
            "closed-session",
            "Budget lease has already been released",
            "",
            -1,
            "draw",
          );
        }
        if (!Number.isSafeInteger(deltaBytes) || deltaBytes < 0) {
          throw new DocumentError(
            "invalid-budget",
            `Budget expansion delta must be a non-negative safe integer (got ${deltaBytes})`,
            "",
            -1,
            "draw",
          );
        }
        if (deltaBytes === 0) return;
        const cap =
          requestMaxBytes !== undefined
            ? Math.min(
                effectiveCap,
                assertPositiveLimit(
                  requestMaxBytes,
                  "limits.poolMaxWorkingSetBytes",
                ),
              )
            : effectiveCap;
        if (
          currentBytes > Number.MAX_SAFE_INTEGER - deltaBytes ||
          currentBytes + deltaBytes > cap
        ) {
          throw limitError(
            `Expanded working set (${currentBytes} + ${deltaBytes}) exceeds poolMaxWorkingSetBytes ${cap}`,
          );
        }
        if (
          this._reservedBytes > Number.MAX_SAFE_INTEGER - deltaBytes ||
          this._reservedBytes + deltaBytes > cap
        ) {
          throw limitError(
            `Pool working set (${this._reservedBytes} + ${deltaBytes}) exceeds poolMaxWorkingSetBytes ${cap}`,
          );
        }
        currentBytes += deltaBytes;
        this._reservedBytes += deltaBytes;
        if (this._reservedBytes > this._peakReservedBytes) {
          this._peakReservedBytes = this._reservedBytes;
        }
      },
      release: () => {
        if (released) return;
        released = true;
        this._reservedBytes -= currentBytes;
        this._activeTasks -= 1;
        this.drainQueue();
      },
    };
  }

  private drainQueue(): void {
    while (this.queue.length > 0) {
      const head = this.queue[0]!;
      if (this._reservedBytes + head.bytes > head.effectiveCap) break;
      this.queue.shift();
      head.cleanupAbort?.();
      head.resolve(this.grantLease(head.bytes, head.effectiveCap));
    }
  }
}

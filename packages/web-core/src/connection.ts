import {
  isFontControlBypassOp,
  isFontControlOp,
  type CancelFontOperationControl,
  type Request,
  type RequestOptions,
  type Response,
  type ResumeFontOperationControl,
  type SetFontCatalogControl,
  type SetFontPolicyControl,
  type SupplyFontResourceControl,
  type WorkerInitialization,
  type WorkerControl,
  type RecoveryReceipt,
  type RecoveryPoint,
  type RecoveryRequest,
  type WorkerHeartbeat,
} from "./protocol.js";
export type { WorkerInitialization } from "./protocol.js";
import {
  DocumentError,
  checkFontInput,
  isFontPendingResult,
  type CancelFontOperationControlResult,
  type DocumentStage,
  type FontCatalogControlResult,
  type FontSnapshotControlResult,
  type InputLimits,
  type SupplyFontResourceControlResult,
} from "@wasmoffice/wasm/abi/session";
import { OutlineDelta } from "@wasmoffice/wasm/abi/outline-delta";
import {
  SceneStrings,
  sceneRegions,
  visitScenes,
} from "@wasmoffice/wasm/abi/flat-scene";
import { DomainDelta } from "@wasmoffice/wasm/abi/domain-delta";
import { visitBitmaps } from "./image.js";
import { rasterPatchNodes } from "./drawing-damage.js";
import {
  isRasterOutlines,
  type RasterCommand,
  type SceneRasterClient,
} from "./raster-frame.js";
import {
  canvasUnavailableError,
  createCanvas2D,
  isCanvasUnavailableError,
  tryTransferControlToOffscreen,
  type CanvasBacking,
} from "./canvas-context.js";
import { FontPullController, type FontControlOptions } from "./font-pull.js";
export {
  canvasUnavailableError,
  createCanvas2D,
  isCanvasUnavailableError,
  type CanvasBacking,
};
export type { FontControlOptions };

export function documentFailure(
  stage: DocumentStage,
  cause: unknown,
  resource?: string,
): Error {
  if (
    (cause instanceof DocumentError && cause.stage) ||
    (cause instanceof DOMException &&
      (cause.name === "AbortError" || "stage" in cause))
  )
    return cause;
  const error = cause instanceof DocumentError ? cause : undefined;
  if (
    stage === "open" &&
    (error?.code === "malformed-package" ||
      error?.code === "unsupported-package")
  )
    stage = "container";
  const message = `Document ${stage} failed${resource ? ` (${resource})` : ""}: ${cause instanceof Error ? cause.message : String(cause)}`;
  if (cause instanceof DOMException)
    return Object.assign(new DOMException(message, cause.name), {
      stage,
      resource,
      cause,
    });
  return new DocumentError(
    error?.code ?? "host-error",
    message,
    error?.part ?? "",
    error?.offset ?? -1,
    stage,
    { cause, resource },
  );
}

export async function registerFonts(
  connection: {
    addFont(bytes: Uint8Array, identity: string): Promise<unknown>;
  },
  fonts:
    | readonly { readonly identity: string; readonly bytes: Uint8Array }[]
    | undefined,
  signal: AbortSignal,
): Promise<void> {
  if (!fonts) return;
  for (const font of fonts) {
    signal.throwIfAborted();
    try {
      await connection.addFont(font.bytes, font.identity);
    } catch (cause) {
      signal.throwIfAborted();
      throw documentFailure("font", cause, font.identity);
    }
  }
}

export async function initializeFontPull(
  connection: {
    readonly fontPullController?:
      { readonly families: readonly string[] } | undefined;
    configureFonts(
      options: FontControlOptions,
      signal?: AbortSignal,
    ): Promise<void>;
    addFont(bytes: Uint8Array, identity: string): Promise<unknown>;
  },
  options: FontControlOptions,
  inlineFonts:
    | readonly { readonly identity: string; readonly bytes: Uint8Array }[]
    | undefined,
  signal: AbortSignal,
): Promise<readonly string[]> {
  signal.throwIfAborted();
  try {
    await connection.configureFonts(options, signal);
  } catch (cause) {
    signal.throwIfAborted();
    throw documentFailure("font", cause);
  }
  await registerFonts(connection, inlineFonts, signal);
  return connection.fontPullController?.families ?? [];
}

interface PendingRequest {
  resolve: (value: unknown) => void;
  reject: (reason: unknown) => void;
  detach: () => void;
  aborted: boolean;
  coalesceKey?: string;
  confirm?: (point: RecoveryPoint) => Promise<void>;
  confirmation?: Promise<void>;
}

/** One Worker owner routes each reply to its request. */
export class Connection<
  Operation extends { operation: string },
  Limits extends InputLimits = InputLimits,
> {
  private nextId = 0;
  private rasterId = 0;
  private closed = false;
  private reusable = false;
  private heartbeat: ReturnType<typeof setInterval> | undefined;
  private missedHeartbeats = 0;
  private onLoss: (() => void) | undefined;
  private limits: Limits | undefined;
  private fontPull: FontPullController | undefined;
  private readonly outlines = new OutlineDelta("worker");
  private readonly domains = new DomainDelta();
  private readonly sceneStrings = new SceneStrings();
  private readonly rasterScenes = new WeakMap<
    ArrayBuffer,
    { id: number; outlines: string[] }
  >();
  private latestRasterScene = 0;
  private readonly pending = new Map<number, PendingRequest>();
  private readonly coalescedViewport = new Map<string, number>();

  constructor(
    private readonly worker: Worker,
    private readonly release?: (worker: Worker, id: number) => void,
  ) {
    worker.onmessage = (
      event: MessageEvent<Response | RecoveryReceipt | WorkerHeartbeat>,
    ) => {
      const response = event.data;
      this.missedHeartbeats = 0;
      if ("operation" in response) return;
      const pending = this.pending.get(
        "recovery" in response ? response.targetId : response.id,
      );
      if (!pending) {
        if ("ok" in response && response.ok)
          visitBitmaps(response.value, (bitmap) => bitmap.close());
        return;
      }
      if ("recovery" in response) {
        if (!pending.confirm || pending.confirmation) {
          this.fail(new Error("Unexpected Worker recovery receipt"));
          return;
        }
        pending.confirmation = pending.confirm({
          sequence: response.sequence,
          revision: response.revision,
        });
        void pending.confirmation.catch(() => {});
        return;
      }
      this.pending.delete(response.id);
      if (
        pending.coalesceKey !== undefined &&
        this.coalescedViewport.get(pending.coalesceKey) === response.id
      )
        this.coalescedViewport.delete(pending.coalesceKey);
      pending.detach();
      if (response.ok) {
        if (response.reusable) this.reusable = true;
        try {
          const decoded = this.outlines.update(response.value);
          const scenes = new Map<
            ArrayBuffer,
            ReturnType<typeof sceneRegions>
          >();
          visitScenes(decoded, (value) => {
            if (!(value.flatScene instanceof ArrayBuffer)) return;
            const regions =
              scenes.get(value.flatScene) ??
              sceneRegions(value.flatScene, this.sceneStrings);
            scenes.set(value.flatScene, regions);
            const id = value.rasterScene;
            if (
              typeof id === "number" &&
              Number.isSafeInteger(id) &&
              id > 0 &&
              isRasterOutlines(value.outlines)
            ) {
              const outlines = [];
              for (const { key, path } of value.outlines)
                outlines.push(key, path);
              this.rasterScenes.set(value.flatScene, { id, outlines });
              this.latestRasterScene = Math.max(this.latestRasterScene, id);
            }
            delete value.rasterScene;
            value.regions = regions;
          });
          const value = this.domains.decode(decoded);
          if (pending.aborted) visitBitmaps(value, (bitmap) => bitmap.close());
          else if (pending.confirm && !pending.confirmation) {
            visitBitmaps(value, (bitmap) => bitmap.close());
            throw new Error("Missing Worker recovery receipt");
          } else if (pending.confirmation) {
            void pending.confirmation.then(
              () => pending.resolve(value),
              (error: unknown) => {
                visitBitmaps(value, (bitmap) => bitmap.close());
                pending.reject(error);
              },
            );
          } else pending.resolve(value);
        } catch (error) {
          visitBitmaps(response.value, (bitmap) => bitmap.close());
          const failure = new DocumentError(
            "worker",
            error instanceof Error ? error.message : String(error),
            "",
            -1,
          );
          pending.reject(failure);
          this.fail(failure);
        }
      } else if ("pending" in response) {
        if (pending.confirmation) {
          void pending.confirmation.then(
            () => pending.resolve({ pending: response.pending }),
            (error: unknown) => pending.reject(error),
          );
        } else {
          pending.resolve({ pending: response.pending });
        }
      } else if (response.cancelled) {
        if (!pending.aborted)
          pending.reject(new DOMException(response.error, "AbortError"));
      } else if (!pending.aborted)
        pending.reject(
          response.code
            ? new DocumentError(
                response.code,
                response.error,
                response.part ?? "",
                response.offset ?? -1,
              )
            : new Error(response.error),
        );
    };
    worker.onerror = (event) =>
      this.fail(
        new Error(
          event.message ||
            "Worker script could not load or stopped unexpectedly",
        ),
      );
    worker.onmessageerror = () =>
      this.fail(new Error("Worker message could not be decoded"));
  }

  get fontPullController(): FontPullController | undefined {
    return this.fontPull;
  }

  attachFontPull(controller: FontPullController): void {
    this.fontPull = controller;
  }

  async configureFonts(
    options: FontControlOptions,
    signal?: AbortSignal,
  ): Promise<void> {
    const controller = new FontPullController(options);
    this.fontPull = controller;
    await controller.registerAll(
      (control, transfer, ctrlSignal) =>
        this.requestRaw(
          control,
          { lane: "control", ...(ctrlSignal ? { signal: ctrlSignal } : {}) },
          transfer,
        ),
      signal,
    );
  }

  setFontCatalog(
    control: Omit<SetFontCatalogControl, "operation">,
    signal?: AbortSignal,
  ): Promise<FontCatalogControlResult> {
    return this.requestRaw(
      { operation: "setFontCatalog", ...control },
      { lane: "control", ...(signal ? { signal } : {}) },
    ) as Promise<FontCatalogControlResult>;
  }

  setFontPolicy(
    control: Omit<SetFontPolicyControl, "operation">,
    signal?: AbortSignal,
  ): Promise<FontSnapshotControlResult> {
    return this.requestRaw(
      { operation: "setFontPolicy", ...control },
      { lane: "control", ...(signal ? { signal } : {}) },
    ) as Promise<FontSnapshotControlResult>;
  }

  getFontSnapshot(signal?: AbortSignal): Promise<FontSnapshotControlResult> {
    return this.requestRaw(
      { operation: "getFontSnapshot" },
      { lane: "control", ...(signal ? { signal } : {}) },
    ) as Promise<FontSnapshotControlResult>;
  }

  supplyFontResource(
    control: Omit<SupplyFontResourceControl, "operation">,
    transfer: Transferable[] = [],
    signal?: AbortSignal,
  ): Promise<SupplyFontResourceControlResult> {
    return this.requestRaw(
      { operation: "supplyFontResource", ...control },
      { lane: "control", ...(signal ? { signal } : {}) },
      transfer,
    ) as Promise<SupplyFontResourceControlResult>;
  }

  resumeFontOperation(
    operationId: number,
    options?: RequestOptions,
    recovery?: RecoveryRequest,
    confirm?: (point: RecoveryPoint) => Promise<void>,
  ): Promise<unknown> {
    return this.requestRaw(
      {
        operation: "resumeFontOperation",
        operationId,
      } satisfies ResumeFontOperationControl,
      options,
      [],
      recovery,
      confirm,
    );
  }

  cancelFontOperation(
    operationId: number,
    signal?: AbortSignal,
  ): Promise<CancelFontOperationControlResult> {
    return this.requestRaw(
      {
        operation: "cancelFontOperation",
        operationId,
      } satisfies CancelFontOperationControl,
      { lane: "control", ...(signal ? { signal } : {}) },
    ) as Promise<CancelFontOperationControlResult>;
  }

  private fail(error: Error): void {
    if (this.closed) return;
    this.rejectPending(new DocumentError("worker", error.message, "", -1));
    this.dispose(false);
    this.onLoss?.();
  }

  private rejectPending(reason: unknown): void {
    for (const pending of this.pending.values()) {
      pending.detach();
      pending.reject(reason);
    }
    this.pending.clear();
    this.coalescedViewport.clear();
  }

  inputLimits(): Limits {
    if (this.closed) throw new Error("Client is closed");
    if (!this.limits) throw new Error("Session is not open");
    return this.limits;
  }

  requestRaw(
    operation: Operation | WorkerControl | RasterCommand,
    options: RequestOptions = {},
    transfer: Transferable[] = [],
    recovery?: RecoveryRequest,
    confirm?: (point: RecoveryPoint) => Promise<void>,
  ): Promise<unknown> {
    const lane =
      options.lane ??
      (isFontControlBypassOp(operation.operation) ? "control" : "interactive");
    const { coalesce, signal, awaitCancellation } = options;
    if (this.closed)
      return Promise.reject(
        new DocumentError("worker", "Client is closed", "", -1),
      );
    if (signal?.aborted) return Promise.reject(signal.reason);
    if (operation.operation === "font") {
      try {
        checkFontInput(
          "bytes" in operation ? operation.bytes : undefined,
          "identity" in operation ? operation.identity : undefined,
          this.inputLimits(),
        );
      } catch (error) {
        return Promise.reject(error);
      }
    }
    const id = this.nextId++;
    const coalesceKey =
      lane === "viewport" && !awaitCancellation
        ? (coalesce ?? "viewport")
        : undefined;
    return new Promise((resolve, reject) => {
      const abort = () => {
        if (!awaitCancellation) {
          pending.aborted = true;
          reject(signal?.reason);
        }
        try {
          this.worker.postMessage({ operation: "cancel", targetId: id });
        } catch (cause) {
          this.fail(new Error("Cannot cancel Worker request", { cause }));
        }
      };
      const pending: PendingRequest = {
        resolve,
        reject,
        detach: () => signal?.removeEventListener("abort", abort),
        aborted: false,
        ...(coalesceKey === undefined ? {} : { coalesceKey }),
        ...(confirm ? { confirm } : {}),
      };
      if (coalesceKey !== undefined) {
        const previousId = this.coalescedViewport.get(coalesceKey);
        const previous =
          previousId === undefined ? undefined : this.pending.get(previousId);
        if (previous && !previous.aborted) {
          previous.aborted = true;
          previous.detach();
          previous.reject(
            new DOMException("Superseded viewport request", "AbortError"),
          );
        }
        this.coalescedViewport.set(coalesceKey, id);
      }
      this.pending.set(id, pending);
      const request: Request<Operation | WorkerControl | RasterCommand> = {
        id,
        command: operation,
        lane,
        ...(coalesce === undefined ? {} : { coalesce }),
        ...(recovery === undefined ? {} : { recovery }),
      };
      try {
        if (transfer.length) this.worker.postMessage(request, transfer);
        else this.worker.postMessage(request);
        signal?.addEventListener("abort", abort, { once: true });
        if (signal?.aborted) abort();
      } catch (error) {
        this.pending.delete(id);
        if (
          coalesceKey !== undefined &&
          this.coalescedViewport.get(coalesceKey) === id
        )
          this.coalescedViewport.delete(coalesceKey);
        pending.detach();
        if (
          operation.operation === "attachSceneRaster" &&
          error instanceof DOMException &&
          (error.name === "DataCloneError" ||
            error.name === "NotSupportedError")
        ) {
          reject(
            canvasUnavailableError("OffscreenCanvas transfer failed", error),
          );
          return;
        }
        this.fail(new Error("Could not send Worker request", { cause: error }));
        reject(error);
      }
    });
  }

  async request(
    operation: Operation | WorkerControl | RasterCommand,
    options: RequestOptions = {},
    transfer: Transferable[] = [],
    recovery?: RecoveryRequest,
    confirm?: (point: RecoveryPoint) => Promise<void>,
  ): Promise<unknown> {
    const initial = await this.requestRaw(
      operation,
      options,
      transfer,
      recovery,
      confirm,
    );
    if (!isFontPendingResult(initial) || isFontControlOp(operation.operation)) {
      return initial;
    }
    const pull = this.fontPull;
    if (!pull) {
      await this.cancelFontOperation(initial.pending.operationId).catch(
        () => undefined,
      );
      throw new DocumentError(
        "font",
        "Font resource requested, but no FontPullController is configured",
        "font",
        -1,
        "font",
      );
    }
    return pull.drivePending(
      initial.pending,
      (control, ctrlTransfer, ctrlSignal) =>
        this.requestRaw(
          control,
          { lane: "control", ...(ctrlSignal ? { signal: ctrlSignal } : {}) },
          ctrlTransfer,
        ),
      (operationId, phase) =>
        this.resumeFontOperation(
          operationId,
          {
            lane: "interactive",
            ...(options.signal ? { signal: options.signal } : {}),
            ...(options.awaitCancellation
              ? { awaitCancellation: options.awaitCancellation }
              : {}),
          },
          phase === "pre-commit" ? recovery : undefined,
          phase === "pre-commit" ? confirm : undefined,
        ),
      options.signal,
    );
  }

  get lost(): boolean {
    return this.closed;
  }

  watch(onLoss: () => void): void {
    if (this.heartbeat || this.closed) return;
    this.onLoss = onLoss;
    this.missedHeartbeats = 0;
    this.heartbeat = setInterval(() => {
      if (++this.missedHeartbeats > 12) {
        this.fail(new Error("Worker stopped responding"));
        return;
      }
      try {
        this.worker.postMessage({
          operation: "heartbeat",
        } satisfies WorkerHeartbeat);
      } catch {
        this.fail(new Error("Cannot reach Worker"));
      }
    }, 5_000);
  }

  createSceneRaster(): SceneRasterClient {
    if (typeof document !== "object" || document === null)
      throw canvasUnavailableError("OffscreenCanvas transfer is unavailable");
    const base = tryTransferControlToOffscreen(
      document.createElement("canvas"),
    );
    if (!base)
      throw canvasUnavailableError("OffscreenCanvas transfer is unavailable");
    const active = tryTransferControlToOffscreen(
      document.createElement("canvas"),
    );
    if (!active) {
      base.width = base.height = 0;
      throw canvasUnavailableError("OffscreenCanvas transfer is unavailable");
    }
    const id = this.rasterId++;
    const attached = this.request(
      { operation: "attachSceneRaster", id, base, active },
      undefined,
      [base, active],
    );
    void attached.catch(() => undefined);
    return {
      paint: async (frame) => {
        await attached;
        const { source, outlines, baseIds, ...options } = frame;
        const { data, region, index } = source;
        const retained = this.rasterScenes.get(data.buffer);
        let bitmap: unknown = null;
        if (
          index !== undefined &&
          retained &&
          retained.id + 1 >= this.latestRasterScene &&
          this.pending.size === 0 &&
          retained.outlines.length === 2 * outlines.length &&
          outlines.every(
            ({ key, path }, index) =>
              retained.outlines[2 * index] === key &&
              retained.outlines[2 * index + 1] === path,
          )
        ) {
          bitmap = await this.request({
            operation: "paintSceneRaster",
            id,
            frame: {
              ...options,
              ...(options.refreshBase && { baseIds }),
              scene: { id: retained.id, index },
            },
          });
        }
        if (bitmap === null) {
          const { damage, width, height, scale } = frame;
          const nodes =
            region.nodes && (damage.width !== width || damage.height !== height)
              ? rasterPatchNodes(region.nodes, new Set(baseIds), damage, scale)
              : region.nodes;
          const bytes = data.buffer.slice(
            data.byteOffset,
            data.byteOffset + data.byteLength,
          );
          bitmap = await this.request({
            operation: "paintSceneRaster",
            id,
            frame: {
              ...frame,
              source: {
                ...source,
                data: new DataView(bytes),
                region: {
                  ...region,
                  ...(nodes && { nodes }),
                  ...(frame.officeImageSampling && { imageSampling: "office" }),
                },
              },
            },
          });
        }
        if (!(bitmap instanceof ImageBitmap))
          throw canvasUnavailableError("Scene raster did not return a bitmap");
        return bitmap;
      },
      dispose: () => {
        void attached
          .then(() => this.request({ operation: "releaseSceneRaster", id }))
          .catch(() => {});
      },
    };
  }

  async initialize(
    operation: Operation | WorkerInitialization,
    signal?: AbortSignal,
  ): Promise<void> {
    signal?.throwIfAborted();
    const abort = () => this.dispose(false);
    signal?.addEventListener("abort", abort, { once: true });
    try {
      const limits = (await this.requestRaw(operation)) as Limits;
      signal?.throwIfAborted();
      this.limits = Object.freeze(limits);
    } catch (error) {
      signal?.throwIfAborted();
      throw error;
    } finally {
      signal?.removeEventListener("abort", abort);
    }
  }

  dispose(recycle = true): void {
    if (this.closed) return;
    this.closed = true;
    clearInterval(this.heartbeat);
    const idle = this.pending.size === 0;
    this.rejectPending(new Error("Client is closed"));
    this.outlines.clear();
    this.domains.clear();
    this.sceneStrings.clear();
    if (recycle && idle && this.limits && this.reusable && this.release)
      this.release(this.worker, this.nextId);
    else this.worker.terminate();
  }
}

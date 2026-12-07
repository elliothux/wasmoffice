import type {
  Request,
  RequestOptions,
  Response,
  WorkerInitialization,
} from "./protocol.js";
export type { WorkerInitialization } from "./protocol.js";
import { DocumentError, checkFontInput } from "@open-document/wasm/abi/session";
import { OutlineDelta } from "@open-document/wasm/abi/outline-delta";
import {
  SceneStrings,
  sceneRegions,
  visitScenes,
} from "@open-document/wasm/abi/flat-scene";
import { DomainDelta } from "@open-document/wasm/abi/domain-delta";
import { visitBitmaps } from "./image.js";
import type { RasterCommand, SceneRasterClient } from "./raster-frame.js";
import type {
  DocumentStage,
  InputLimits,
} from "@open-document/wasm/abi/session";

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
  fonts: readonly { readonly identity: string; readonly bytes: Uint8Array }[],
  signal: AbortSignal,
): Promise<void> {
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

interface PendingRequest {
  resolve: (value: unknown) => void;
  reject: (reason: unknown) => void;
  detach: () => void;
  aborted: boolean;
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
  private limits: Limits | undefined;
  private readonly outlines = new OutlineDelta("worker");
  private readonly domains = new DomainDelta();
  private readonly sceneStrings = new SceneStrings();
  private readonly pending = new Map<number, PendingRequest>();

  constructor(
    private readonly worker: Worker,
    private readonly release?: (worker: Worker, id: number) => void,
  ) {
    worker.onmessage = (event: MessageEvent<Response>) => {
      const response = event.data;
      const pending = this.pending.get(response.id);
      if (!pending) {
        if (response.ok)
          visitBitmaps(response.value, (bitmap) => bitmap.close());
        return;
      }
      this.pending.delete(response.id);
      pending.detach();
      if (response.ok) {
        if (response.reusable) this.reusable = true;
        try {
          const scenes = new Map<
            ArrayBuffer,
            ReturnType<typeof sceneRegions>
          >();
          visitScenes(response.value, (value) => {
            if (!(value.flatScene instanceof ArrayBuffer)) return;
            const regions =
              scenes.get(value.flatScene) ??
              sceneRegions(value.flatScene, this.sceneStrings);
            scenes.set(value.flatScene, regions);
            value.regions = regions;
          });
          const value = this.domains.decode(
            this.outlines.update(response.value),
          );
          if (pending.aborted) visitBitmaps(value, (bitmap) => bitmap.close());
          else pending.resolve(value);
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
      } else if (response.cancelled) {
        pending.reject(new DOMException(response.error, "AbortError"));
      } else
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

  private fail(error: Error): void {
    this.rejectPending(new DocumentError("worker", error.message, "", -1));
    this.dispose(false);
  }

  private rejectPending(reason: unknown): void {
    for (const pending of this.pending.values()) {
      pending.detach();
      pending.reject(reason);
    }
    this.pending.clear();
  }

  inputLimits(): Limits {
    if (this.closed) throw new Error("Client is closed");
    if (!this.limits) throw new Error("Session is not open");
    return this.limits;
  }

  request(
    operation: Operation | WorkerInitialization | RasterCommand,
    { lane = "interactive", coalesce, signal }: RequestOptions = {},
    transfer: Transferable[] = [],
  ): Promise<unknown> {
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
    return new Promise((resolve, reject) => {
      const abort = () => {
        pending.aborted = true;
        reject(signal?.reason);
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
      };
      this.pending.set(id, pending);
      const request: Request<Operation | WorkerInitialization | RasterCommand> =
        {
          id,
          command: operation,
          lane,
          ...(coalesce === undefined ? {} : { coalesce }),
        };
      try {
        if (transfer.length) this.worker.postMessage(request, transfer);
        else this.worker.postMessage(request);
        signal?.addEventListener("abort", abort, { once: true });
        if (signal?.aborted) abort();
      } catch (error) {
        this.pending.delete(id);
        pending.detach();
        this.dispose(false);
        reject(error);
      }
    });
  }

  createSceneRaster(): SceneRasterClient {
    const id = this.rasterId++;
    const layer = () =>
      document.createElement("canvas").transferControlToOffscreen();
    const base = layer();
    const active = layer();
    const attached = this.request(
      { operation: "attachSceneRaster", id, base, active },
      undefined,
      [base, active],
    );
    return {
      paint: async (frame) => {
        await attached;
        const bitmap = await this.request({
          operation: "paintSceneRaster",
          id,
          frame,
        });
        if (!(bitmap instanceof ImageBitmap))
          throw new Error("Scene raster did not return a bitmap");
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
      const limits = (await this.request(operation)) as Limits;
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

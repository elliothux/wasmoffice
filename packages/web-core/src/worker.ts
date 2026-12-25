import {
  cancelledResponse,
  errorResponse,
  type Response,
  type WorkerControl,
  type WorkerMessage,
  type WorkerOperation,
  type RecoveryPoint,
  type RecoveryRequest,
  type RecoveryReceipt,
} from "./protocol.js";
import { DocumentError } from "@wasmoffice/wasm/abi/session";
import { WorkerQueue, workerYield } from "./worker-queue.js";
import { OutlineDelta } from "@wasmoffice/wasm/abi/outline-delta";
import { SceneStrings, visitScenes } from "@wasmoffice/wasm/abi/flat-scene";
import { DomainDelta } from "@wasmoffice/wasm/abi/domain-delta";
import { visitBitmaps } from "./image.js";
import {
  isRasterOutlines,
  type RasterCommand,
  type RasterFrame,
} from "./raster-frame.js";
import { isRasterCommand, WorkerRasters } from "./worker-raster.js";

/** Let a queued input or cancellation message reach the active thumbnail. */
export async function backgroundCheckpoint(signal: AbortSignal): Promise<void> {
  signal.throwIfAborted();
  await new Promise<void>((resolve) => setTimeout(resolve, 0));
  signal.throwIfAborted();
}

type SessionLifecycle = {
  inputLimits(): unknown;
  addFont(bytes: Uint8Array, identity: string): void;
  close(): void;
  recoveryClock: string | undefined;
  recoveryStep(
    operation: "recoveryPoint" | "recoveryCheck" | "recoveryAdvance",
    point?: RecoveryPoint,
  ): RecoveryPoint;
};

export class WorkerDocument<
  Session extends { inputLimits(): unknown; close(): void },
> {
  private module: WebAssembly.Module | undefined;
  private current: Session | undefined;

  constructor(
    private readonly instantiate: (module: WebAssembly.Module) => Session,
  ) {}

  initialize(module?: WebAssembly.Module): unknown {
    if (this.current) throw new Error("Session is already open");
    const engine = module ?? this.module;
    if (!engine) throw new Error("Missing engine module");
    this.current = this.instantiate(engine);
    this.module = engine;
    return this.current.inputLimits();
  }

  session(): Session {
    if (!this.current) throw new Error("Session is not open");
    return this.current;
  }

  release(): void {
    this.current?.close();
    this.current = undefined;
  }
}

function isWorkerControl<Command extends { operation: string }>(
  request: WorkerOperation<Command>,
): request is WorkerControl {
  return (
    request.operation === "initialize" ||
    request.operation === "font" ||
    request.operation === "recoveryPoint"
  );
}

export function serveDocument<
  Session extends SessionLifecycle,
  Command extends { operation: string },
>(
  instantiate: (module: WebAssembly.Module) => Session,
  execute: (session: Session, command: Command, signal: AbortSignal) => unknown,
): void {
  const document = new WorkerDocument(instantiate);
  serveWorker<WorkerOperation<Command>>(
    async (request, signal, recovery, confirm) => {
      if (isWorkerControl(request)) {
        if (request.operation === "initialize")
          return document.initialize(request.module);
        if (request.operation === "recoveryPoint")
          return document.session().recoveryStep("recoveryPoint");
        document.session().addFont(request.bytes, request.identity);
        return null;
      }
      const session = document.session();
      if (!recovery) return execute(session, request, signal);
      const { before, expected, clock } = recovery;
      const next = { sequence: before.sequence + 1, revision: before.revision };
      session.recoveryStep("recoveryCheck", next);
      session.recoveryClock = clock;
      try {
        const value = await execute(session, request, signal);
        const { revision } = session.recoveryStep("recoveryPoint");
        if (
          expected &&
          (expected.sequence !== next.sequence ||
            expected.revision !== revision)
        ) {
          visitBitmaps(value, (bitmap) => bitmap.close());
          throw new DocumentError("worker", "Recovery result diverged", "", -1);
        }
        const point = session.recoveryStep("recoveryAdvance", {
          ...next,
          revision,
        });
        if (expected) {
          visitBitmaps(value, (bitmap) => bitmap.close());
          return point;
        }
        confirm?.(point);
        return value;
      } catch (error) {
        const current = session.recoveryStep("recoveryPoint");
        if (current.revision !== before.revision)
          throw new DocumentError(
            "worker",
            "Worker did not confirm the edit",
            "",
            -1,
          );
        throw error;
      } finally {
        session.recoveryClock = undefined;
      }
    },
    () => document.release(),
  );
}

function transferableOutput(operation: string): boolean {
  return (
    operation.startsWith("save") ||
    operation.startsWith("export") ||
    operation === "convertPdfOffice" ||
    operation === "extractPdfSignatureMaterial" ||
    operation === "preparePdfIncrementalSign" ||
    operation === "commitPdfIncrementalSign" ||
    operation === "decodePdfRaster" ||
    operation === "rasterHeaderPdf" ||
    operation === "markupImages" ||
    operation === "tableFragmentImages" ||
    operation === "bodyFragmentImages" ||
    operation === "pictureResourceXlsx" ||
    operation === "inspectPptxSlides" ||
    operation === "objectFragmentResourcesPptx" ||
    operation === "extractPdfPages" ||
    operation === "splitPdfFiles"
  );
}

function fileBuffers(value: unknown): ArrayBuffer[] {
  const buffers = new Set<ArrayBuffer>();
  const add = (output: unknown) => {
    const bytes =
      output !== null && typeof output === "object" && "bytes" in output
        ? output.bytes
        : output;
    if (
      bytes instanceof Uint8Array &&
      bytes.buffer instanceof ArrayBuffer &&
      bytes.byteOffset === 0 &&
      bytes.byteLength === bytes.buffer.byteLength
    ) {
      buffers.add(bytes.buffer);
    }
  };
  add(value);
  if (value !== null && typeof value === "object") {
    if ("files" in value && Array.isArray(value.files))
      for (const file of value.files) add(file);
    if ("images" in value && Array.isArray(value.images))
      for (const image of value.images) add(image);
    if ("media" in value && Array.isArray(value.media))
      for (const clip of value.media) add(clip);
  }
  return [...buffers];
}

/** Prioritize input and retain document ownership in one Worker. */
export function serveWorker<Operation extends { operation: string }>(
  dispatch: (
    request: Operation,
    signal: AbortSignal,
    recovery?: RecoveryRequest,
    confirm?: (point: RecoveryPoint) => void,
  ) => Promise<unknown>,
  release?: () => void,
): void {
  const outlines = new OutlineDelta("worker");
  const domains = new DomainDelta();
  const sceneStrings = new SceneStrings();
  const rasters = new WorkerRasters();
  const queue = new WorkerQueue<Operation | RasterCommand>(
    async (request, signal) => {
      let retained:
        Map<ArrayBuffer, RasterFrame["outlines"] | null> | undefined;
      const send = (value: unknown) =>
        sceneStrings.send(() => {
          const response: Response = {
            id: request.id,
            ok: true,
            value,
            ...(release && request.command.operation === "initialize"
              ? { reusable: true as const }
              : {}),
          };
          const transfer: Transferable[] = transferableOutput(
            request.command.operation,
          )
            ? fileBuffers(value)
            : [];
          visitBitmaps(value, (bitmap) => {
            if (!transfer.includes(bitmap)) transfer.push(bitmap);
          });
          const encoded = new Map<
            ArrayBuffer,
            { buffer: ArrayBuffer; id?: number }
          >();
          visitScenes(value, (scene) => {
            if (!(scene.flatScene instanceof ArrayBuffer)) return;
            const original = scene.flatScene;
            let packed = encoded.get(original);
            if (!packed) {
              const buffer = sceneStrings.encode(original);
              const paths = retained?.get(original);
              const id = paths
                ? rasters.retain(original, buffer, paths)
                : undefined;
              packed = id === undefined ? { buffer } : { buffer, id };
              encoded.set(original, packed);
              encoded.set(buffer, packed);
            }
            scene.flatScene = packed.buffer;
            if (packed.id !== undefined) scene.rasterScene = packed.id;
            if (!transfer.includes(packed.buffer)) transfer.push(packed.buffer);
            Object.defineProperty(scene, "regions", { enumerable: false });
          });
          globalThis.postMessage(response, { transfer });
        });
      let value: unknown;
      let committed = false;
      try {
        if (release && request.command.operation === "release") {
          release();
          rasters.clear();
          outlines.clear();
          domains.clear();
          sceneStrings.clear();
          send(null);
        } else {
          value = isRasterCommand(request.command)
            ? await rasters.execute(request.command)
            : await dispatch(
                request.command,
                signal,
                request.recovery,
                (point) => {
                  const receipt: RecoveryReceipt = {
                    targetId: request.id,
                    recovery: "committed",
                    ...point,
                  };
                  globalThis.postMessage(receipt);
                  committed = true;
                },
              );
          if (!committed) signal.throwIfAborted();
          visitScenes(value, ({ flatScene, outlines }) => {
            if (
              !(flatScene instanceof ArrayBuffer) ||
              !isRasterOutlines(outlines)
            )
              return;
            retained ??= new Map();
            const before = retained.get(flatScene);
            retained.set(
              flatScene,
              before === undefined || before === outlines ? outlines : null,
            );
          });
          domains.send(value, (encoded) =>
            outlines.update(encoded, true, send),
          );
        }
      } catch (error) {
        visitBitmaps(value, (bitmap) => bitmap.close());
        if (signal.reason === workerYield) return;
        globalThis.postMessage(
          signal.aborted && !committed
            ? cancelledResponse(request.id)
            : errorResponse(request.id, error),
        );
      }
    },
    (response) => globalThis.postMessage(response),
  );
  globalThis.onmessage = (
    event: MessageEvent<WorkerMessage<Operation | RasterCommand>>,
  ) => {
    const message = event.data;
    if ("command" in message) queue.push(message);
    else if (message.operation === "heartbeat") globalThis.postMessage(message);
    else queue.cancel(message.targetId);
  };
}

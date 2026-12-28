import {
  cancelledResponse,
  errorResponse,
  isFontControlBypassOp,
  type Response,
  type WorkerControl,
  type WorkerMessage,
  type WorkerOperation,
  type RecoveryPoint,
  type RecoveryRequest,
  type RecoveryReceipt,
} from "./protocol.js";
import {
  DocumentError,
  isFontPendingResult,
  type CancelFontOperationControlResult,
  type FontCatalogControlRequest,
  type FontCatalogControlResult,
  type FontPendingResult,
  type FontPolicyControlRequest,
  type FontSnapshotControlResult,
  type SupplyFontResourceControlRequest,
  type SupplyFontResourceControlResult,
} from "@wasmoffice/wasm/abi/session";
import { completeFrame } from "./frame.js";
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
  setFontCatalog(request: FontCatalogControlRequest): FontCatalogControlResult;
  setFontPolicy(request: FontPolicyControlRequest): FontSnapshotControlResult;
  getFontSnapshot(): FontSnapshotControlResult;
  supplyFontResource(
    request: SupplyFontResourceControlRequest,
  ): SupplyFontResourceControlResult;
  resumeFontOperation(operationId: number): unknown;
  cancelFontOperation(operationId: number): CancelFontOperationControlResult;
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
    request.operation === "recoveryPoint" ||
    request.operation === "setFontCatalog" ||
    request.operation === "setFontPolicy" ||
    request.operation === "getFontSnapshot" ||
    request.operation === "supplyFontResource" ||
    request.operation === "resumeFontOperation" ||
    request.operation === "cancelFontOperation"
  );
}

function executeControl<Session extends SessionLifecycle>(
  document: WorkerDocument<Session>,
  request: Exclude<WorkerControl, { operation: "resumeFontOperation" }>,
): unknown {
  switch (request.operation) {
    case "initialize":
      return document.initialize(request.module);
    case "recoveryPoint":
      return document.session().recoveryStep("recoveryPoint");
    case "font":
      document.session().addFont(request.bytes, request.identity);
      return null;
    case "setFontCatalog":
      return document.session().setFontCatalog(request);
    case "setFontPolicy":
      return document.session().setFontPolicy(request);
    case "getFontSnapshot":
      return document.session().getFontSnapshot();
    case "supplyFontResource":
      return document.session().supplyFontResource(request);
    case "cancelFontOperation":
      return document.session().cancelFontOperation(request.operationId);
  }
}

type FontPendingReplay = (operationId: number) => Promise<unknown>;

const pendingReplayMap = new WeakMap<FontPendingResult, FontPendingReplay>();

/** Attach a composite worker replay continuation to a suspended font Pull result. */
export function withFontPendingReplay(
  result: FontPendingResult,
  replay: FontPendingReplay,
): FontPendingResult {
  pendingReplayMap.set(result, replay);
  return result;
}

/** Re-tag a suspended Pull envelope as post-commit-view when an edit already committed. */
export function asPostCommitPending(
  result: FontPendingResult,
): FontPendingResult {
  return {
    pending: {
      ...result.pending,
      commitPhase: "post-commit-view",
    },
  };
}

/** Replay a non-mutating composite worker operation after requested fonts are supplied. */
export async function runWithFontReplay(
  run: () => Promise<unknown>,
  cancelOperation: (operationId: number) => unknown,
): Promise<unknown> {
  const value = await run();
  if (!isFontPendingResult(value)) return value;
  return withFontPendingReplay(value, async (operationId) => {
    cancelOperation(operationId);
    return runWithFontReplay(run, cancelOperation);
  });
}

/** Run an edit+present composite frame while preserving pre-commit and post-commit-view Pull invariants. */
export async function runCompositeDispatchFrame<State, Scene>(
  runCommand: () => Promise<unknown>,
  resumeCommand: (operationId: number) => Promise<unknown>,
  present: (state: State) => Promise<Scene | FontPendingResult>,
  cancelOperation: (operationId: number) => unknown,
  unwrapFrame?: (
    state: State,
    scene: Exclude<Scene, FontPendingResult>,
  ) => { readonly state: State; readonly scene: unknown },
): Promise<unknown> {
  const finish = async (state: State): Promise<unknown> => {
    const frame = await completeFrame(state, async () => present(state));
    if (frame.presentation.ok) {
      const scene = frame.presentation.scene;
      if (isFontPendingResult(scene)) {
        const post = asPostCommitPending(scene);
        return withFontPendingReplay(post, async (operationId) => {
          cancelOperation(operationId);
          return finish(state);
        });
      }
      if (unwrapFrame) {
        const unwrapped = unwrapFrame(
          state,
          scene as Exclude<Scene, FontPendingResult>,
        );
        return {
          state: unwrapped.state,
          presentation: { ok: true, scene: unwrapped.scene },
        };
      }
    }
    return frame;
  };
  const step = async (raw: unknown): Promise<unknown> => {
    if (isFontPendingResult(raw)) {
      return withFontPendingReplay(raw, async (operationId) =>
        step(await resumeCommand(operationId)),
      );
    }
    return finish(raw as State);
  };
  return step(await runCommand());
}

export function serveDocument<
  Session extends SessionLifecycle,
  Command extends { operation: string },
>(
  instantiate: (module: WebAssembly.Module) => Session,
  execute: (session: Session, command: Command, signal: AbortSignal) => unknown,
): void {
  const document = new WorkerDocument(instantiate);
  const pendingReplays = new Map<number, FontPendingReplay>();
  serveWorker<WorkerOperation<Command>>(
    async (request, signal, recovery, confirm) => {
      if (
        isWorkerControl(request) &&
        request.operation !== "resumeFontOperation"
      ) {
        if (request.operation === "cancelFontOperation") {
          pendingReplays.delete(request.operationId);
        }
        return executeControl(document, request);
      }
      const session = document.session();
      const runOp = async () => {
        const result =
          isWorkerControl(request) &&
          request.operation === "resumeFontOperation"
            ? (() => {
                const replay = pendingReplays.get(request.operationId);
                if (replay) {
                  pendingReplays.delete(request.operationId);
                  return replay(request.operationId);
                }
                return session.resumeFontOperation(request.operationId);
              })()
            : execute(session, request as Command, signal);
        const resolved = await result;
        if (isFontPendingResult(resolved)) {
          const replay = pendingReplayMap.get(resolved);
          if (replay) {
            pendingReplays.set(resolved.pending.operationId, replay);
          }
        }
        return resolved;
      };
      if (!recovery) return runOp();
      const { before, expected, clock } = recovery;
      const next = { sequence: before.sequence + 1, revision: before.revision };
      session.recoveryStep("recoveryCheck", next);
      session.recoveryClock = clock;
      try {
        const value = await runOp();
        if (isFontPendingResult(value)) {
          if (value.pending.commitPhase === "pre-commit") {
            return value;
          }
          const { revision } = session.recoveryStep("recoveryPoint");
          if (
            expected &&
            (expected.sequence !== next.sequence ||
              expected.revision !== revision)
          ) {
            throw new DocumentError(
              "worker",
              "Recovery result diverged",
              "",
              -1,
            );
          }
          const point = session.recoveryStep("recoveryAdvance", {
            ...next,
            revision,
          });
          if (!expected) {
            confirm?.(point);
          }
          return value;
        }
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
    () => {
      pendingReplays.clear();
      document.release();
    },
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
      const bypass =
        request.lane === "control" ||
        isFontControlBypassOp(request.command.operation);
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
          if (isFontPendingResult(value)) {
            globalThis.postMessage({
              id: request.id,
              ok: false,
              pending: value.pending,
            } satisfies Response);
            return;
          }
          if (bypass) {
            globalThis.postMessage({
              id: request.id,
              ok: true,
              value,
            } satisfies Response);
            return;
          }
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
    if ("command" in message) {
      if (
        message.lane === "control" ||
        isFontControlBypassOp(message.command.operation)
      ) {
        queue.runControl(message);
      } else if (message.command.operation === "resumeFontOperation") {
        queue.pushFront(message);
      } else {
        queue.push(message);
      }
    } else if (message.operation === "heartbeat") {
      globalThis.postMessage(message);
    } else {
      queue.cancel(message.targetId);
    }
  };
}

import type { WasmExports } from "../loader.js";
import { record, hasFields } from "./validation.js";
import type { Budget } from "./validation.js";
import { OutlineDelta } from "./outline-delta.js";
import {
  attachmentBudget,
  base64Output,
  ByteTransport,
} from "./byte-transport.js";
import { sceneRegions, visitScenes } from "./flat-scene.js";
import { DomainDelta } from "./domain-delta.js";

export type DocumentStage =
  | "engine"
  | "worker"
  | "input"
  | "container"
  | "open"
  | "font"
  | "image"
  | "layout"
  | "draw"
  | "save";

export class DocumentError extends Error {
  readonly resource: string | undefined;

  constructor(
    readonly code: string,
    message: string,
    readonly part: string,
    readonly offset: number,
    readonly stage?: DocumentStage,
    options?: ErrorOptions & { readonly resource?: string | undefined },
  ) {
    super(message, options);
    this.name = "DocumentError";
    this.resource = options?.resource;
  }
}

export interface InputLimits {
  readonly fontBytes: number;
}

export type FontCommitPhase = "pre-commit" | "post-commit-view";

export interface FontPendingRequestItem {
  readonly requestId: number;
  readonly operationId: number;
  readonly sourceKey: string;
  readonly fileId: string;
  readonly sfntKey: string | null;
  readonly offset: number | null;
  readonly length: number | null;
  readonly stage: string;
}

export interface FontPendingEnvelope {
  readonly operationId: number;
  readonly commitPhase: FontCommitPhase;
  readonly catalogEpoch: number;
  readonly requests: readonly FontPendingRequestItem[];
}

export interface FontPendingResult {
  readonly pending: FontPendingEnvelope;
}

export interface FontCatalogControlRequest {
  readonly sourceKey: string;
  readonly kind: string;
  readonly trust?: string | undefined;
  readonly manifestJson: string;
}

export interface FontCatalogControlResult {
  readonly sourceKey: string;
  readonly catalogEpoch: number;
  readonly fileCount: number;
  readonly faceCount: number;
}

export interface FontPolicyBudgetOverrides {
  readonly maxActiveFacesPerDoc?: number | undefined;
  readonly maxResidentBytes?: number | undefined;
  readonly maxSingleFileBytes?: number | undefined;
  readonly maxDecompressedWoff2Bytes?: number | undefined;
  readonly maxInFlightDecodeBytes?: number | undefined;
  readonly maxCatalogFaces?: number | undefined;
  readonly maxBitmapPixels?: number | undefined;
  readonly maxBitmapBatchBytes?: number | undefined;
  readonly maxConcurrentFetches?: number | undefined;
  readonly maxFetchRoundsPerStage?: number | undefined;
}

export interface FontPolicyControlRequest {
  readonly mode?: string | undefined;
  readonly allowSyntheticBold?: boolean | undefined;
  readonly allowFallback?: boolean | undefined;
  readonly aliases?: Readonly<Record<string, readonly string[]>> | undefined;
  readonly allowedAliases?: readonly string[] | undefined;
  readonly budget?: FontPolicyBudgetOverrides | undefined;
}

export interface FontSnapshotFaceRecord {
  readonly identity: string;
  readonly face: number;
  readonly variation: string;
  readonly sha256: string;
}

export interface FontSnapshotControlResult {
  readonly snapshotId: string;
  readonly catalogEpoch: number;
  readonly fontEpoch: number;
  readonly residentFaces: number;
  readonly residentBytes: number;
  readonly catalogFaces: number;
  readonly pendingRequests: number;
  readonly loadedFaces: readonly FontSnapshotFaceRecord[];
}

export interface SupplyFontResourceControlRequest {
  readonly operationId: number;
  readonly requestId: number;
  readonly status: "supplied" | "unavailable" | "cancelled";
  readonly bytes?: Uint8Array | undefined;
  readonly reason?: string | undefined;
}

export interface SupplyFontResourceControlResult {
  readonly acknowledged: boolean;
  readonly operationId: number;
  readonly requestId: number;
  readonly pendingRequests: number;
}

export interface CancelFontOperationControlResult {
  readonly cancelled: boolean;
  readonly operationId: number;
}

function isSafeInt(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value);
}

function parsePendingEnvelope(raw: unknown): FontPendingEnvelope {
  const obj = record(raw);
  if (
    !isSafeInt(obj.operationId) ||
    (obj.commitPhase !== "pre-commit" &&
      obj.commitPhase !== "post-commit-view") ||
    !isSafeInt(obj.catalogEpoch) ||
    !Array.isArray(obj.requests)
  ) {
    throw new Error("Invalid Wasm font pending envelope");
  }
  const requests: FontPendingRequestItem[] = [];
  for (const item of obj.requests) {
    const req = record(item);
    if (
      !isSafeInt(req.requestId) ||
      !isSafeInt(req.operationId) ||
      typeof req.sourceKey !== "string" ||
      typeof req.fileId !== "string" ||
      (req.sfntKey !== null &&
        req.sfntKey !== undefined &&
        typeof req.sfntKey !== "string") ||
      (req.offset !== null &&
        req.offset !== undefined &&
        !isSafeInt(req.offset)) ||
      (req.length !== null &&
        req.length !== undefined &&
        !isSafeInt(req.length)) ||
      typeof req.stage !== "string"
    ) {
      throw new Error("Invalid Wasm font pending request item");
    }
    requests.push({
      requestId: req.requestId,
      operationId: req.operationId,
      sourceKey: req.sourceKey,
      fileId: req.fileId,
      sfntKey: typeof req.sfntKey === "string" ? req.sfntKey : null,
      offset: typeof req.offset === "number" ? req.offset : null,
      length: typeof req.length === "number" ? req.length : null,
      stage: req.stage,
    });
  }
  return {
    operationId: obj.operationId,
    commitPhase: obj.commitPhase,
    catalogEpoch: obj.catalogEpoch,
    requests,
  };
}

export function isFontPendingResult(
  value: unknown,
): value is FontPendingResult {
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    return false;
  }
  const keys = Object.keys(value);
  if (keys.length !== 1 || keys[0] !== "pending") return false;
  const pending = (value as { pending?: unknown }).pending;
  if (
    pending === null ||
    typeof pending !== "object" ||
    Array.isArray(pending)
  ) {
    return false;
  }
  const p = pending as Record<string, unknown>;
  return (
    isSafeInt(p.operationId) &&
    (p.commitPhase === "pre-commit" || p.commitPhase === "post-commit-view") &&
    isSafeInt(p.catalogEpoch) &&
    Array.isArray(p.requests)
  );
}

/** Reject host input before encoding or structured cloning. */
export function checkByteInput(
  bytes: unknown,
  ceiling: number,
): asserts bytes is Uint8Array {
  if (!(bytes instanceof Uint8Array))
    throw new DocumentError("invalid-operation", "Invalid byte input", "", -1);
  if (bytes.length > ceiling)
    throw new DocumentError(
      "limit-exceeded",
      "Byte input exceeds budget",
      "",
      -1,
    );
}

/** Apply core limits before allocating or cloning host input. */
export function checkFontInput(
  bytes: unknown,
  identity: unknown,
  limits: InputLimits,
): void {
  if (!(bytes instanceof Uint8Array))
    throw new DocumentError("invalid-operation", "Invalid byte input", "", -1);
  if (bytes.length > limits.fontBytes)
    throw new DocumentError(
      "limit-exceeded",
      "Font input exceeds budget",
      "",
      -1,
    );
  if (typeof identity !== "string")
    throw new DocumentError(
      "invalid-operation",
      "Invalid string field: identity",
      "",
      -1,
    );
}

export class WasmSession<Limits extends InputLimits = InputLimits> {
  /** @internal The Worker supplies the same clock during execution and replay. */
  recoveryClock: string | undefined;

  /** @internal Read or advance the core's replay cursor without querying layout. */
  recoveryStep(
    operation: "recoveryPoint" | "recoveryCheck" | "recoveryAdvance",
    point?: { revision: number; sequence: number },
  ): { revision: number; sequence: number } {
    return this.call({ operation, ...point });
  }

  private closed = false;
  private workerScenes = false;
  private limits: Limits | undefined;
  private readonly outlines = new OutlineDelta();
  private readonly domains = new DomainDelta();
  private readonly transport: ByteTransport;

  constructor(
    private readonly exports: WasmExports,
    private readonly handle: unknown,
    private readonly format: "docx" | "xlsx" | "pptx" | "pdf",
  ) {
    this.transport = new ByteTransport(exports);
  }

  protected checkOpen(): void {
    if (this.closed) throw new Error("Session is closed");
  }

  /** @internal A Worker forwards scene bytes and reads regions for local paint only. */
  deferSceneRegions(): this {
    this.workerScenes = true;
    return this;
  }

  private invokeRaw(name: string, ...args: unknown[]): unknown {
    this.checkOpen();
    const fn = this.exports[name];
    if (typeof fn !== "function") throw new Error(`Missing ${name} export`);
    return fn(this.handle, ...args);
  }

  protected invoke(name: string, ...args: unknown[]): unknown {
    return this.invokeInternal(name, false, ...args);
  }

  private invokeInternal(
    name: string,
    skipDeltas: boolean,
    ...args: unknown[]
  ): unknown {
    const output = this.invokeRaw(name, ...args);
    if (typeof output !== "string") throw new Error("Invalid Wasm response");
    const result = record(JSON.parse(output));
    if (result.ok === true) {
      if (skipDeltas) return result.value;
      visitScenes(result.value, (value) => {
        const slot = value.sceneSlot;
        if (typeof slot !== "number")
          throw new Error("Missing Wasm scene slot");
        const scene = this.outputBytes(slot).buffer;
        delete value.sceneSlot;
        value.flatScene = scene;
        if (!this.workerScenes) value.regions = sceneRegions(scene);
      });
      const decoded = this.domains.decode(this.outlines.update(result.value));
      if (this.workerScenes)
        visitScenes(decoded, (value) => {
          const scene = value.flatScene;
          if (!(scene instanceof ArrayBuffer)) return;
          let regions: ReturnType<typeof sceneRegions> | undefined;
          Object.defineProperty(value, "regions", {
            configurable: true,
            get: () => (regions ??= sceneRegions(scene)),
          });
        });
      return decoded;
    }
    if (result.ok === false && Object.hasOwn(result, "pending")) {
      return {
        pending: parsePendingEnvelope(result.pending),
      } satisfies FontPendingResult;
    }
    const error = record(result.error);
    if (
      result.ok !== false ||
      !hasFields(error, ["code", "message", "part"], ["offset"])
    )
      throw new Error("Invalid Wasm error");
    if (
      typeof error.code === "string" &&
      typeof error.message === "string" &&
      typeof error.part === "string" &&
      typeof error.offset === "number"
    )
      throw new DocumentError(
        error.code,
        error.message,
        error.part,
        error.offset,
      );
    throw new Error("Invalid Wasm error");
  }

  protected call<T = unknown>(request: object): T {
    return this.callInternal(request, false);
  }

  protected control<T = unknown>(request: object): T {
    return this.callInternal(request, true);
  }

  private callInternal<T = unknown>(request: object, skipDeltas: boolean): T {
    this.checkOpen();
    const attachments: Uint8Array[] = [];
    let byteLength = 0;
    const input = JSON.stringify(
      request,
      function (this: object, key, value: unknown) {
        // JSON calls Buffer.toJSON before the replacer receives its value.
        const bytes: unknown =
          value !== null &&
          typeof value === "object" &&
          !(value instanceof Uint8Array)
            ? Object.getOwnPropertyDescriptor(this, key)?.value
            : value;
        if (!(bytes instanceof Uint8Array)) return value;
        byteLength += bytes.byteLength;
        if (!attachmentBudget(byteLength))
          throw new DocumentError(
            "limit-exceeded",
            "ABI input exceeds budget",
            "",
            -1,
          );
        const index = attachments.length;
        attachments.push(bytes);
        return index;
      },
    );
    return this.invokeInternal(
      `${this.format}_call`,
      skipDeltas,
      input,
      this.transport.attachments(attachments),
    ) as T;
  }

  inputLimits(): Limits {
    this.checkOpen();
    return (this.limits ??= Object.freeze(
      this.call<Limits>({ operation: "inputLimits" }),
    ));
  }

  addFont(bytes: Uint8Array, identity: string): void {
    checkFontInput(bytes, identity, this.inputLimits());
    this.invoke(
      `${this.format}_add_font`,
      this.transport.input(bytes),
      identity,
    );
  }

  setFontCatalog(request: FontCatalogControlRequest): FontCatalogControlResult {
    return this.control<FontCatalogControlResult>({
      operation: "setFontCatalog",
      sourceKey: request.sourceKey,
      kind: request.kind,
      ...(request.trust !== undefined ? { trust: request.trust } : {}),
      manifestJson: request.manifestJson,
    });
  }

  setFontPolicy(request: FontPolicyControlRequest): FontSnapshotControlResult {
    return this.control<FontSnapshotControlResult>({
      operation: "setFontPolicy",
      ...(request.mode !== undefined ? { mode: request.mode } : {}),
      ...(request.allowSyntheticBold !== undefined
        ? { allowSyntheticBold: request.allowSyntheticBold }
        : {}),
      ...(request.allowFallback !== undefined
        ? { allowFallback: request.allowFallback }
        : {}),
      ...(request.aliases !== undefined ? { aliases: request.aliases } : {}),
      ...(request.allowedAliases !== undefined
        ? { allowedAliases: request.allowedAliases }
        : {}),
      ...(request.budget !== undefined ? { budget: request.budget } : {}),
    });
  }

  getFontSnapshot(): FontSnapshotControlResult {
    return this.control<FontSnapshotControlResult>({
      operation: "getFontSnapshot",
    });
  }

  supplyFontResource(
    request: SupplyFontResourceControlRequest,
  ): SupplyFontResourceControlResult {
    return this.control<SupplyFontResourceControlResult>({
      operation: "supplyFontResource",
      operationId: request.operationId,
      requestId: request.requestId,
      status: request.status,
      ...(request.bytes !== undefined ? { bytes: request.bytes } : {}),
      ...(request.reason !== undefined ? { reason: request.reason } : {}),
    });
  }

  resumeFontOperation(operationId: number): unknown {
    return this.call({ operation: "resumeFontOperation", operationId });
  }

  cancelFontOperation(operationId: number): CancelFontOperationControlResult {
    return this.control<CancelFontOperationControlResult>({
      operation: "cancelFontOperation",
      operationId,
    });
  }

  callWithPending(request: Record<string, unknown>): unknown {
    return this.call<unknown>(request);
  }

  takeOutputBytes(slot: number): Uint8Array<ArrayBuffer> {
    return this.outputBytes(slot);
  }

  protected bytes(request: Record<string, unknown>): Uint8Array {
    const result = this.call<{ bytes: number }>(request);
    return this.outputBytes(result.bytes);
  }

  protected outputBytes(slot: number): Uint8Array<ArrayBuffer> {
    if (!Number.isSafeInteger(slot) || slot < 0 || slot > 2147483647)
      throw new Error("Invalid Wasm byte output slot");
    return this.transport.output(this.invokeRaw(`${this.format}_output`, slot));
  }

  protected outputBase64(slot: number): string {
    return base64Output(this.outputBytes(slot));
  }

  close(): void {
    if (this.closed) return;
    const fn = this.exports[`${this.format}_close`];
    if (typeof fn !== "function")
      throw new Error(`Missing ${this.format}_close export`);
    fn(this.handle);
    this.outlines.clear();
    this.domains.clear();
    this.closed = true;
  }
}

export class OfficeSession<
  Limits extends InputLimits = InputLimits,
> extends WasmSession<Limits> {
  defaultBudget(): Budget {
    return this.call<Budget>({ operation: "budget" });
  }
}

export type { Budget } from "./validation.js";

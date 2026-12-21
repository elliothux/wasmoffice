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
    const output = this.invokeRaw(name, ...args);
    if (typeof output !== "string") throw new Error("Invalid Wasm response");
    const result = record(JSON.parse(output));
    if (result.ok === true) {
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
    return this.invoke(
      `${this.format}_call`,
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

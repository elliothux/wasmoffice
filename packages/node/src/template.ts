import { stat } from "node:fs/promises";
import { DocumentError, inspectBytes } from "@wasmoffice/wasm";
import { packNamedAttachments } from "@wasmoffice/wasm/abi/attachment-pack";
import type {
  ProtocolArchiveBudget,
  ProtocolTemplateDiagnostic,
  ProtocolTemplateLimits,
  ProtocolTemplateSchemaField,
} from "@wasmoffice/wasm/protocol-manifest";
import { loadNodeInspectHandle } from "./assets.js";
import {
  abortedError,
  assertValidByteBudget,
  checkAborted,
  isRandomAccessReader,
  maxNodeByteBudget,
  prepareOpenInput,
  resolveLocalPath,
  snapshotReaderVersion,
  assertReaderVersionSnapshot,
  wrapVersionedReader,
  type NodeFontSource,
  type NodeOpenInput,
} from "./io.js";
import { NodeSessionHandle } from "./pool.js";

export type TemplateFormat = "docx" | "xlsx" | "pptx" | "pdf";
export type TemplateMissingPolicy = "error" | "empty";

export interface CompileTemplateOptions {
  readonly missing?: TemplateMissingPolicy | undefined;
  readonly limits?: ProtocolTemplateLimits | undefined;
  readonly bindings?: unknown | undefined;
  readonly format?: TemplateFormat | undefined;
  readonly fonts?: readonly NodeFontSource[] | undefined;
  readonly profile?: Readonly<Record<string, string>> | undefined;
  readonly password?: string | undefined;
  readonly date?: string | undefined;
  readonly maxBytes?: number | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface TemplateGenerateOptions {
  readonly images?: Readonly<Record<string, Uint8Array>> | undefined;
  readonly missing?: TemplateMissingPolicy | undefined;
  readonly timezoneOffsetMinutes?: number | undefined;
  readonly defaultDate?: string | undefined;
  readonly limits?: ProtocolTemplateLimits | undefined;
  readonly budget?: ProtocolArchiveBudget | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface TemplateGenerateManyOptions extends TemplateGenerateOptions {
  /** Maximum concurrent in-flight worker generations (default: 1, capped at 2). */
  readonly concurrency?: number | undefined;
  readonly stopOnError?: boolean | undefined;
}

export interface TemplateGenerateResult {
  readonly bytes: Uint8Array;
  readonly diagnostics: readonly ProtocolTemplateDiagnostic[];
}

export type TemplateBatchItem =
  | {
      readonly index: number;
      readonly ok: true;
      readonly bytes: Uint8Array;
      readonly diagnostics: readonly ProtocolTemplateDiagnostic[];
    }
  | {
      readonly index: number;
      readonly ok: false;
      readonly error: unknown;
    };

const maxTemplateValidationDepth = 64;
const maxTemplateConcurrency = 2;

const compileOpByFormat: Readonly<Record<TemplateFormat, string>> = {
  docx: "compileDocxTemplate",
  xlsx: "compileXlsxTemplate",
  pptx: "compilePptxTemplate",
  pdf: "compilePdfTemplate",
};

const generateOpByFormat: Readonly<Record<TemplateFormat, string>> = {
  docx: "generateDocxTemplate",
  xlsx: "generateXlsxTemplate",
  pptx: "generatePptxTemplate",
  pdf: "generatePdfTemplate",
};

function invalidTemplateDataError(message: string): DocumentError {
  return new DocumentError("invalid-template-data", message, "", -1, "input");
}

function validateAndClonePureValue(
  value: unknown,
  path: string,
  ancestors: Set<object>,
  depth: number,
): unknown {
  if (depth > maxTemplateValidationDepth) {
    throw invalidTemplateDataError(
      `Template data exceeds maximum nesting depth (${maxTemplateValidationDepth}) at ${path}`,
    );
  }
  if (
    value === null ||
    typeof value === "boolean" ||
    typeof value === "string"
  ) {
    return value;
  }
  if (typeof value === "number") {
    if (!Number.isFinite(value)) {
      throw invalidTemplateDataError(
        `Template data number must be finite at ${path}`,
      );
    }
    return value;
  }
  if (typeof value !== "object") {
    throw invalidTemplateDataError(
      `Unsupported template data type "${typeof value}" at ${path}`,
    );
  }
  if (ancestors.has(value)) {
    throw invalidTemplateDataError(
      `Circular reference detected in template data at ${path}`,
    );
  }
  const proto: unknown = Object.getPrototypeOf(value);
  ancestors.add(value);
  try {
    if (Array.isArray(value)) {
      if (proto !== Array.prototype) {
        throw invalidTemplateDataError(
          `Array subclass is not allowed in template data at ${path}`,
        );
      }
      if (Object.getOwnPropertySymbols(value).length > 0) {
        throw invalidTemplateDataError(
          `Symbol properties are not allowed in template data at ${path}`,
        );
      }
      const ownNames = Object.getOwnPropertyNames(value);
      const length = value.length;
      const cloned: unknown[] = Array.from<unknown>({ length });
      for (const key of ownNames) {
        if (key === "length") continue;
        const idx = Number(key);
        if (
          !Number.isInteger(idx) ||
          idx < 0 ||
          idx >= length ||
          String(idx) !== key
        ) {
          throw invalidTemplateDataError(
            `Non-index property "${key}" is not allowed on array at ${path}`,
          );
        }
      }
      for (let i = 0; i < length; i += 1) {
        const desc = Object.getOwnPropertyDescriptor(value, i);
        if (!desc) {
          throw invalidTemplateDataError(
            `Sparse array hole is not allowed in template data at ${path}[${i}]`,
          );
        }
        if (
          desc.get !== undefined ||
          desc.set !== undefined ||
          !("value" in desc)
        ) {
          throw invalidTemplateDataError(
            `Accessor property is not allowed in template data at ${path}[${i}]`,
          );
        }
        cloned[i] = validateAndClonePureValue(
          desc.value,
          `${path}[${i}]`,
          ancestors,
          depth + 1,
        );
      }
      return cloned;
    }

    if (proto !== Object.prototype && proto !== null) {
      throw invalidTemplateDataError(
        `Non-plain object instance is not allowed in template data at ${path}`,
      );
    }
    if (Object.getOwnPropertySymbols(value).length > 0) {
      throw invalidTemplateDataError(
        `Symbol properties are not allowed in template data at ${path}`,
      );
    }
    const keys = Object.getOwnPropertyNames(value);
    const cloned: Record<string, unknown> = Object.create(null) as Record<
      string,
      unknown
    >;
    for (const key of keys) {
      const desc = Object.getOwnPropertyDescriptor(value, key);
      if (
        !desc ||
        desc.get !== undefined ||
        desc.set !== undefined ||
        !("value" in desc)
      ) {
        throw invalidTemplateDataError(
          `Accessor property "${key}" is not allowed at ${path}.${key}`,
        );
      }
      const child = validateAndClonePureValue(
        desc.value,
        `${path}.${key}`,
        ancestors,
        depth + 1,
      );
      Object.defineProperty(cloned, key, {
        value: child,
        enumerable: true,
        writable: true,
        configurable: true,
      });
    }
    return cloned;
  } finally {
    ancestors.delete(value);
  }
}

/**
 * Deeply validate that `value` contains only pure JSON-compatible data:
 * plain objects (`Object.prototype` or `null`), plain arrays, strings, finite
 * numbers, booleans, and `null`, with no accessors, symbols, functions,
 * bigints, non-plain instances, or circular references.
 */
export function assertPureTemplateData(value: unknown): void {
  validateAndClonePureValue(value, "$", new Set<object>(), 0);
}

function cloneAndValidateRootData(value: unknown): Record<string, unknown> {
  const cloned = validateAndClonePureValue(value, "$", new Set<object>(), 0);
  if (typeof cloned !== "object" || cloned === null || Array.isArray(cloned)) {
    throw invalidTemplateDataError("Template data root must be a plain object");
  }
  return cloned as Record<string, unknown>;
}

function checkMissingPolicy(
  missing: TemplateMissingPolicy | undefined,
): TemplateMissingPolicy | undefined {
  if (missing === undefined) return undefined;
  if (missing !== "error" && missing !== "empty") {
    throw new DocumentError(
      "invalid-operation",
      `Template missing policy must be "error" or "empty", got "${String(missing)}"`,
      "",
      -1,
      "input",
    );
  }
  return missing;
}

function checkTimezoneOffset(value: number | undefined): number | undefined {
  if (value === undefined) return undefined;
  if (!Number.isInteger(value) || value < -840 || value > 840) {
    throw new DocumentError(
      "invalid-operation",
      "timezoneOffsetMinutes must be an integer between -840 and 840",
      "",
      -1,
      "input",
    );
  }
  return value;
}

function checkConcurrency(value: number | undefined): number {
  if (value === undefined) return 1;
  if (!Number.isInteger(value) || value < 1) {
    throw new DocumentError(
      "invalid-operation",
      "concurrency must be a positive integer",
      "",
      -1,
      "input",
    );
  }
  return Math.min(value, maxTemplateConcurrency);
}

function packValidatedImages(
  format: TemplateFormat,
  images: Readonly<Record<string, Uint8Array>> | undefined,
): Uint8Array | undefined {
  if (!images) return undefined;
  const keys = Object.keys(images);
  if (keys.length === 0) return undefined;
  if (format === "pdf") {
    throw new DocumentError(
      "unsupported-option",
      "PDF templates do not support named image attachments",
      "",
      -1,
      "input",
    );
  }
  const cloned: Record<string, Uint8Array> = {};
  for (const key of keys) {
    const entry = images[key];
    if (!(entry instanceof Uint8Array)) {
      throw new DocumentError(
        "invalid-operation",
        `Template image "${key}" must be a Uint8Array`,
        "",
        -1,
        "input",
      );
    }
    const buffer = entry.buffer as ArrayBufferLike & { detached?: boolean };
    if (buffer.detached) {
      throw new DocumentError(
        "invalid-operation",
        `Template image "${key}" buffer is detached`,
        "",
        -1,
        "input",
      );
    }
    cloned[key] = Uint8Array.from(entry);
  }
  return packNamedAttachments(cloned);
}

function isTemplateFormat(value: unknown): value is TemplateFormat {
  return (
    value === "docx" || value === "xlsx" || value === "pptx" || value === "pdf"
  );
}

function createAbortErrorSignal(parent?: AbortSignal): {
  controller: AbortController;
  cleanup: () => void;
} {
  const controller = new AbortController();
  if (!parent) {
    return { controller, cleanup: () => undefined };
  }
  if (parent.aborted) {
    controller.abort(parent.reason);
    return { controller, cleanup: () => undefined };
  }
  const onAbort = () => controller.abort(parent.reason);
  parent.addEventListener("abort", onAbort, { once: true });
  return {
    controller,
    cleanup: () => parent.removeEventListener("abort", onAbort),
  };
}

interface CompiledPlanWireResult {
  readonly templateId: string;
  readonly revision: number;
  readonly schema: readonly ProtocolTemplateSchemaField[];
  readonly diagnostics: readonly ProtocolTemplateDiagnostic[];
}

interface GenerateTemplateWireResult {
  readonly bytes: Uint8Array;
  readonly diagnostics: readonly ProtocolTemplateDiagnostic[];
}

interface TemplateWorkerSlot {
  readonly handle: NodeSessionHandle;
  readonly templateId: string;
  busy: boolean;
}

interface TemplateOpenConfig {
  readonly fonts?: readonly NodeFontSource[] | undefined;
  readonly profile?: Readonly<Record<string, string>> | undefined;
  readonly password?: string | undefined;
  readonly date?: string | undefined;
  readonly missing?: TemplateMissingPolicy | undefined;
  readonly limits?: ProtocolTemplateLimits | undefined;
  readonly bindings?: unknown | undefined;
}

async function openAndCompileSlot(
  format: TemplateFormat,
  sourceBytes: Uint8Array,
  config: TemplateOpenConfig,
  signal?: AbortSignal,
): Promise<{ slot: TemplateWorkerSlot; compiled: CompiledPlanWireResult }> {
  const { handle } = await NodeSessionHandle.open(format, sourceBytes, {
    ...(config.fonts !== undefined ? { fonts: config.fonts } : {}),
    ...(config.profile !== undefined ? { profile: config.profile } : {}),
    ...(config.password !== undefined ? { password: config.password } : {}),
    ...(config.date !== undefined ? { date: config.date } : {}),
    ...(signal !== undefined ? { signal } : {}),
  });
  try {
    const command: Record<string, unknown> = {
      operation: compileOpByFormat[format],
      revision: handle.revision,
      ...(config.missing !== undefined ? { missing: config.missing } : {}),
      ...(config.limits !== undefined ? { limits: config.limits } : {}),
      ...(config.bindings !== undefined ? { bindings: config.bindings } : {}),
    };
    const compiled = await handle.executeRaw<CompiledPlanWireResult>(
      command,
      signal !== undefined ? { signal } : {},
    );
    return {
      slot: {
        handle,
        templateId: compiled.templateId,
        busy: false,
      },
      compiled,
    };
  } catch (error) {
    await handle.close().catch(() => undefined);
    throw error;
  }
}

function getIterator(
  records: Iterable<unknown> | AsyncIterable<unknown>,
): Iterator<unknown> | AsyncIterator<unknown> {
  if (
    records !== null &&
    (typeof records === "object" || typeof records === "function")
  ) {
    const asyncIter = (records as AsyncIterable<unknown>)[Symbol.asyncIterator];
    if (typeof asyncIter === "function") {
      return asyncIter.call(records);
    }
    const syncIter = (records as Iterable<unknown>)[Symbol.iterator];
    if (typeof syncIter === "function") {
      return syncIter.call(records);
    }
  }
  throw new DocumentError(
    "invalid-operation",
    "generateMany expects an Iterable or AsyncIterable of records",
    "",
    -1,
    "input",
  );
}

/**
 * Immutable compiled template supporting isolated single-record and bounded
 * lazy batch generation across DOCX, XLSX, PPTX, and PDF.
 */
export class CompiledTemplate {
  readonly format: TemplateFormat;
  readonly schema: readonly ProtocolTemplateSchemaField[];
  readonly diagnostics: readonly ProtocolTemplateDiagnostic[];
  private sourceBytes: Uint8Array | undefined;
  private readonly config: TemplateOpenConfig;
  private readonly slots: TemplateWorkerSlot[];
  private readonly waiters: ((slot: TemplateWorkerSlot | undefined) => void)[] =
    [];
  private spawningSecond = false;
  private closing = false;
  private closePromise: Promise<void> | undefined;

  private constructor(
    format: TemplateFormat,
    sourceBytes: Uint8Array,
    config: TemplateOpenConfig,
    initialSlot: TemplateWorkerSlot,
    schema: readonly ProtocolTemplateSchemaField[],
    diagnostics: readonly ProtocolTemplateDiagnostic[],
  ) {
    this.format = format;
    this.sourceBytes = sourceBytes;
    this.config = config;
    this.slots = [initialSlot];
    this.schema = schema;
    this.diagnostics = diagnostics;
  }

  /** @internal */
  static async create(
    format: TemplateFormat,
    sourceBytes: Uint8Array,
    config: TemplateOpenConfig,
    signal?: AbortSignal,
  ): Promise<CompiledTemplate> {
    const { slot, compiled } = await openAndCompileSlot(
      format,
      sourceBytes,
      config,
      signal,
    );
    return new CompiledTemplate(
      format,
      sourceBytes,
      config,
      slot,
      compiled.schema,
      compiled.diagnostics,
    );
  }

  get isClosed(): boolean {
    return this.closing || this.closePromise !== undefined;
  }

  private assertOpen(): void {
    if (this.isClosed) {
      throw new DocumentError(
        "closed-session",
        "Compiled template is closed",
        "",
        -1,
        "input",
      );
    }
  }

  private async acquireSlot(
    maxSlots: number,
    signal?: AbortSignal,
  ): Promise<TemplateWorkerSlot> {
    this.assertOpen();
    checkAborted(signal);
    const free = this.slots.find((slot) => !slot.busy);
    if (free) {
      free.busy = true;
      return free;
    }
    const targetSlots = Math.min(maxSlots, maxTemplateConcurrency);
    if (
      this.slots.length < targetSlots &&
      !this.spawningSecond &&
      this.sourceBytes !== undefined
    ) {
      this.spawningSecond = true;
      try {
        const { slot } = await openAndCompileSlot(
          this.format,
          this.sourceBytes,
          this.config,
          signal,
        );
        if (this.isClosed || signal?.aborted) {
          await slot.handle.close().catch(() => undefined);
          if (this.isClosed) {
            throw new DocumentError(
              "closed-session",
              "Compiled template is closed",
              "",
              -1,
              "input",
            );
          }
          throw abortedError();
        }
        slot.busy = true;
        this.slots.push(slot);
        return slot;
      } finally {
        this.spawningSecond = false;
      }
    }
    return await new Promise<TemplateWorkerSlot>((resolve, reject) => {
      const cleanup = () => {
        signal?.removeEventListener("abort", onAbort);
      };
      const waiter = (slot: TemplateWorkerSlot | undefined) => {
        cleanup();
        if (!slot || this.isClosed) {
          reject(
            new DocumentError(
              "closed-session",
              "Compiled template is closed",
              "",
              -1,
              "input",
            ),
          );
          return;
        }
        if (signal?.aborted) {
          this.releaseSlot(slot);
          reject(abortedError());
          return;
        }
        resolve(slot);
      };
      const onAbort = () => {
        const index = this.waiters.indexOf(waiter);
        if (index >= 0) this.waiters.splice(index, 1);
        cleanup();
        reject(abortedError());
      };
      signal?.addEventListener("abort", onAbort, { once: true });
      this.waiters.push(waiter);
    });
  }

  private releaseSlot(slot: TemplateWorkerSlot): void {
    const next = this.waiters.shift();
    if (next && !this.isClosed) {
      slot.busy = true;
      next(slot);
      return;
    }
    slot.busy = false;
    if (next) {
      next(undefined);
    }
  }

  private async generateWithSlotLimit(
    data: unknown,
    options: TemplateGenerateOptions | undefined,
    maxSlots: number,
  ): Promise<TemplateGenerateResult> {
    this.assertOpen();
    checkAborted(options?.signal);
    const clonedData = cloneAndValidateRootData(data);
    const missing = checkMissingPolicy(options?.missing);
    const timezoneOffsetMinutes = checkTimezoneOffset(
      options?.timezoneOffsetMinutes,
    );
    const packedImages = packValidatedImages(this.format, options?.images);

    const slot = await this.acquireSlot(maxSlots, options?.signal);
    try {
      checkAborted(options?.signal);
      const command: Record<string, unknown> = {
        operation: generateOpByFormat[this.format],
        templateId: slot.templateId,
        data: clonedData,
        ...(packedImages !== undefined ? { images: packedImages } : {}),
        ...(missing !== undefined ? { missing } : {}),
        ...(timezoneOffsetMinutes !== undefined
          ? { timezoneOffsetMinutes }
          : {}),
        ...(options?.defaultDate !== undefined
          ? { defaultDate: options.defaultDate }
          : {}),
        ...(this.format === "pdf" && options?.limits !== undefined
          ? { limits: options.limits }
          : {}),
        ...(this.format === "pptx" && options?.budget !== undefined
          ? { budget: options.budget }
          : {}),
      };
      const result = await slot.handle.executeRaw<GenerateTemplateWireResult>(
        command,
        options?.signal !== undefined ? { signal: options.signal } : {},
      );
      return {
        bytes: Uint8Array.from(result.bytes),
        diagnostics: result.diagnostics,
      };
    } finally {
      this.releaseSlot(slot);
    }
  }

  generate(
    data: unknown,
    options?: TemplateGenerateOptions,
  ): Promise<TemplateGenerateResult> {
    return this.generateWithSlotLimit(data, options, maxTemplateConcurrency);
  }

  async *generateMany(
    records: Iterable<unknown> | AsyncIterable<unknown>,
    options?: TemplateGenerateManyOptions,
  ): AsyncGenerator<TemplateBatchItem> {
    this.assertOpen();
    const concurrency = checkConcurrency(options?.concurrency);
    const stopOnError = options?.stopOnError ?? false;
    checkMissingPolicy(options?.missing);
    checkTimezoneOffset(options?.timezoneOffsetMinutes);

    const iterator = getIterator(records);
    const { controller: batchAbort, cleanup: cleanupAbort } =
      createAbortErrorSignal(options?.signal);
    const sharedGenOptions: TemplateGenerateOptions = {
      ...(options?.images !== undefined ? { images: options.images } : {}),
      ...(options?.missing !== undefined ? { missing: options.missing } : {}),
      ...(options?.timezoneOffsetMinutes !== undefined
        ? { timezoneOffsetMinutes: options.timezoneOffsetMinutes }
        : {}),
      ...(options?.defaultDate !== undefined
        ? { defaultDate: options.defaultDate }
        : {}),
      ...(options?.limits !== undefined ? { limits: options.limits } : {}),
      ...(options?.budget !== undefined ? { budget: options.budget } : {}),
      signal: batchAbort.signal,
    };

    const inFlight = new Map<number, Promise<TemplateBatchItem>>();
    const completed = new Map<number, TemplateBatchItem>();
    let nextIndex = 0;
    let nextYieldIndex = 0;
    let inputDone = false;
    let stopPulling = false;

    const launchRecord = (index: number, record: unknown): void => {
      const task = this.generateWithSlotLimit(
        record,
        sharedGenOptions,
        concurrency,
      ).then<TemplateBatchItem, TemplateBatchItem>(
        (result) => ({
          index,
          ok: true,
          bytes: result.bytes,
          diagnostics: result.diagnostics,
        }),
        (error: unknown) => ({
          index,
          ok: false,
          error,
        }),
      );
      const tracked = task.then((item) => {
        inFlight.delete(index);
        completed.set(index, item);
        if (stopOnError && !item.ok) {
          stopPulling = true;
        }
        return item;
      });
      inFlight.set(index, tracked);
    };

    const fillWindow = async (): Promise<void> => {
      while (
        !inputDone &&
        !stopPulling &&
        !batchAbort.signal.aborted &&
        !this.isClosed &&
        inFlight.size + completed.size < concurrency
      ) {
        let step: IteratorResult<unknown>;
        const currentIndex = nextIndex;
        try {
          step = await iterator.next();
        } catch (error) {
          inputDone = true;
          nextIndex += 1;
          completed.set(currentIndex, {
            index: currentIndex,
            ok: false,
            error,
          });
          if (stopOnError) {
            stopPulling = true;
          }
          return;
        }
        if (batchAbort.signal.aborted || this.isClosed) {
          inputDone = true;
          return;
        }
        if (step.done) {
          inputDone = true;
          return;
        }
        nextIndex += 1;
        launchRecord(currentIndex, step.value);
      }
    };

    try {
      let racing = false;
      while (!this.isClosed && !batchAbort.signal.aborted) {
        if (racing) {
          await Promise.race(inFlight.values());
          racing = false;
        } else {
          await fillWindow();
        }
        while (completed.has(nextYieldIndex)) {
          const item = completed.get(nextYieldIndex)!;
          completed.delete(nextYieldIndex);
          nextYieldIndex += 1;
          yield item;
          if (stopOnError && !item.ok) {
            stopPulling = true;
            batchAbort.abort();
            return;
          }
          if (batchAbort.signal.aborted || this.isClosed) return;
        }
        if (inFlight.size === 0) {
          if (inputDone || stopPulling) return;
          continue;
        }
        if (inFlight.size + completed.size >= concurrency || inputDone) {
          racing = true;
        }
      }
    } finally {
      stopPulling = true;
      batchAbort.abort();
      if (inFlight.size > 0) {
        await Promise.allSettled(inFlight.values());
      }
      completed.clear();
      if (typeof iterator.return === "function") {
        try {
          await iterator.return();
        } catch {
          // Ignore iterator teardown errors after cancellation or early exit.
        }
      }
      cleanupAbort();
    }
  }

  close(): Promise<void> {
    if (this.closePromise) return this.closePromise;
    this.closing = true;
    while (this.waiters.length > 0) {
      this.waiters.shift()?.(undefined);
    }
    this.closePromise = (async () => {
      const toClose = this.slots.splice(0, this.slots.length);
      this.sourceBytes = undefined;
      await Promise.allSettled(toClose.map((slot) => slot.handle.close()));
    })();
    return this.closePromise;
  }
}

async function readAllInputBytes(
  input: NodeOpenInput,
  maxBytes: number,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const localPath =
    typeof input === "string" || input instanceof URL
      ? resolveLocalPath(input)
      : undefined;
  const beforeStat =
    localPath !== undefined ? await stat(localPath) : undefined;
  const readerSnapshot = isRandomAccessReader(input)
    ? snapshotReaderVersion(input)
    : undefined;
  const effectiveInput =
    readerSnapshot && isRandomAccessReader(input)
      ? wrapVersionedReader(input, readerSnapshot)
      : input;
  const prepared = await prepareOpenInput(effectiveInput, {
    forceBytes: true,
    maxBytes,
    ...(signal !== undefined ? { signal } : {}),
  });
  try {
    let bytes: Uint8Array;
    if (prepared.kind === "bytes") {
      bytes = Uint8Array.from(prepared.bytes!);
    } else {
      const reader = prepared.reader!;
      if (reader.size > maxBytes) {
        throw new DocumentError(
          "limit-exceeded",
          `Template input exceeds maxBytes limit (${maxBytes} bytes)`,
          "",
          -1,
          "open",
        );
      }
      bytes = Uint8Array.from(await reader.read(0, reader.size, signal));
      checkAborted(signal);
    }
    if (readerSnapshot && isRandomAccessReader(input)) {
      assertReaderVersionSnapshot(input, readerSnapshot);
    }
    if (localPath !== undefined && beforeStat !== undefined) {
      const afterStat = await stat(localPath);
      if (
        afterStat.dev !== beforeStat.dev ||
        afterStat.ino !== beforeStat.ino ||
        afterStat.mtimeMs !== beforeStat.mtimeMs ||
        afterStat.size !== beforeStat.size
      ) {
        throw new DocumentError(
          "conflict",
          `Template file changed while reading: ${localPath}`,
          "",
          -1,
          "open",
          { resource: localPath },
        );
      }
    }
    return bytes;
  } finally {
    await prepared.cleanup?.();
  }
}

/**
 * Explicitly compile a DOCX, XLSX, PPTX, or PDF template into an immutable
 * `CompiledTemplate` for single or bounded batch generation.
 */
export async function compileTemplate(
  input: NodeOpenInput,
  options?: CompileTemplateOptions,
): Promise<CompiledTemplate> {
  checkAborted(options?.signal);
  const missing = checkMissingPolicy(options?.missing);
  const maxBytes =
    options?.maxBytes !== undefined
      ? assertValidByteBudget(options.maxBytes, "maxBytes")
      : maxNodeByteBudget;
  if (options?.format !== undefined && !isTemplateFormat(options.format)) {
    throw new DocumentError(
      "unsupported-option",
      `Unsupported template format: ${String(options.format)}`,
      "",
      -1,
      "input",
    );
  }
  const sourceBytes = await readAllInputBytes(input, maxBytes, options?.signal);
  checkAborted(options?.signal);

  let format: TemplateFormat;
  if (options?.format !== undefined) {
    format = options.format;
  } else {
    const inspectHandle = await loadNodeInspectHandle();
    const report = await inspectBytes(
      inspectHandle,
      sourceBytes,
      options?.signal !== undefined ? { signal: options.signal } : {},
    );
    if (
      report.status === "corrupt" ||
      report.status === "conflict" ||
      (report.status === "encrypted" && options?.password === undefined)
    ) {
      const firstDiag = report.diagnostics[0];
      throw new DocumentError(
        report.status,
        firstDiag?.message ||
          `Cannot compile template (format: ${report.format}, status: ${report.status})`,
        firstDiag?.part ?? "",
        -1,
        "open",
      );
    }
    if (!isTemplateFormat(report.format)) {
      throw new DocumentError(
        "unsupported",
        `Template format "${report.format}" is not supported; expected docx, xlsx, pptx, or pdf`,
        "",
        -1,
        "open",
      );
    }
    format = report.format;
  }

  return await CompiledTemplate.create(
    format,
    sourceBytes,
    {
      ...(options?.fonts !== undefined ? { fonts: options.fonts } : {}),
      ...(options?.profile !== undefined ? { profile: options.profile } : {}),
      ...(options?.password !== undefined
        ? { password: options.password }
        : {}),
      ...(options?.date !== undefined ? { date: options.date } : {}),
      ...(missing !== undefined ? { missing } : {}),
      ...(options?.limits !== undefined ? { limits: options.limits } : {}),
      ...(options?.bindings !== undefined
        ? { bindings: options.bindings }
        : {}),
    },
    options?.signal,
  );
}

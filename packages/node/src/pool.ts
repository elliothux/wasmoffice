import { DocumentError, type InspectReport } from "@wasmoffice/wasm";
import { packIndexedAttachments } from "@wasmoffice/wasm/abi/attachment-pack";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import {
  abortedError,
  assertValidByteBudget,
  checkAborted,
  cloneSlice,
  maxNodeByteBudget,
  prepareOpenInput,
  resolveReaderContentVersion,
  saveChunksAtomically,
  validateSaveDestination,
  writeChunksToTarget,
  type ImportedSourceIdentity,
  type NodeCallOptions,
  type NodeOpenInput,
  type NodeSaveBytesOptions,
  type NodeSaveOptions,
  type NodeSaveTarget,
  type NodeStreamSaveOptions,
  type SourceFileIdentity,
  type StatSnapshot,
} from "./io.js";
import {
  batchFailedError,
  buildBatchWireCommand,
  collectBatchCommands,
  NodePluginHost,
  normalizeBatchResult,
  singleChunkPuller,
  validateCorePlugins,
  validatePreviewForCommit,
  type PluginCommandRecord,
  type TransactionBuilder,
  type TransactionOptions,
  type TransactionPreview,
  type TransactionResult,
} from "./plugins.js";
import {
  buildImportMarkupPayload,
  finalizeOpenedPlugins,
  hasProfileOverride,
  openStreamCallbacks,
  pullStreamBytes,
  runEntryWithRangeRequestLimit,
  sha256Hex,
  waitForQueueTurn,
  type ExclusiveSession,
  type NodeCreateWithPluginsOptions,
  type NodeImportMarkupOptions,
  type NodeOpenWithPluginsOptions,
} from "./pool-helpers.js";
import {
  allocateSessionId,
  assertReaderVersionUnchanged,
  closedSessionError,
  extractRevision,
  pickSlot,
  rpc,
  type RegisteredReader,
  type WorkerSlot,
} from "./pool-worker.js";
import type {
  RenderRasterReply,
  RenderRasterRequest,
} from "./worker-raster.js";

export type {
  TransactionBuilder,
  TransactionOptions,
  TransactionPreview,
  TransactionResult,
} from "./plugins.js";
export type {
  ExclusiveSession,
  NodeCreateWithPluginsOptions,
  NodeImportMarkupOptions,
  NodeOpenWithPluginsOptions,
};

const sessionOwnerHandles = new WeakMap<object, NodeSessionHandle>();

export function registerSessionOwner(
  owner: object,
  handle: NodeSessionHandle,
): void {
  sessionOwnerHandles.set(owner, handle);
}

export function getSessionHandle(owner: object): NodeSessionHandle | undefined {
  return sessionOwnerHandles.get(owner);
}

export function attachSessionQuickReport(
  owner: object,
  report: InspectReport,
): void {
  sessionOwnerHandles.get(owner)?.setQuickReport(report);
}

export function attachSessionImportedSourceIdentity(
  owner: object,
  identity: ImportedSourceIdentity,
): void {
  sessionOwnerHandles.get(owner)?.setImportedSourceIdentity(identity);
}

/** Per-session FIFO queue and lifecycle manager backed by the bounded worker pool. */
export class NodeSessionHandle {
  private readonly slot: WorkerSlot;
  readonly sessionId: number;
  readonly format: OfficeFormat;
  readonly contentVersion: string | undefined;
  readonly initialRevision: number;
  readonly sourceSize: number | undefined;
  private readonly readerEntry: RegisteredReader | undefined;
  private readonly sourceIdentity: SourceFileIdentity | undefined;
  private _importedSourceIdentity: ImportedSourceIdentity | undefined;
  private readonly savedIdentities = new Map<string, StatSnapshot>();
  private readonly cleanupInput: (() => Promise<void>) | undefined;
  private readonly pluginHost: NodePluginHost | undefined;
  private queue: Promise<void> = Promise.resolve();
  private closing = false;
  private closed = false;
  private closePromise: Promise<void> | undefined;
  private _revision: number;
  private _fontGeneration = 0;
  private _quickReport: InspectReport | undefined;

  private constructor(
    slot: WorkerSlot,
    sessionId: number,
    format: OfficeFormat,
    initialRevision: number,
    contentVersion: string | undefined,
    sourceSize: number | undefined,
    readerEntry?: RegisteredReader,
    sourceIdentity?: SourceFileIdentity,
    cleanupInput?: () => Promise<void>,
    pluginHost?: NodePluginHost,
  ) {
    this.slot = slot;
    this.sessionId = sessionId;
    this.format = format;
    this.initialRevision = initialRevision;
    this._revision = initialRevision;
    this.contentVersion = contentVersion;
    this.sourceSize = sourceSize;
    this.readerEntry = readerEntry;
    this.sourceIdentity = sourceIdentity;
    this.cleanupInput = cleanupInput;
    this.pluginHost = pluginHost;
    this.slot.activeSessions++;
  }

  get revision(): number {
    return this._revision;
  }

  setRevision(next: number): void {
    this._revision = next;
  }

  get fontGeneration(): number {
    return this._fontGeneration;
  }

  get quickReport(): InspectReport | undefined {
    return this._quickReport;
  }

  setQuickReport(report: InspectReport): void {
    this._quickReport = report;
  }

  setImportedSourceIdentity(identity: ImportedSourceIdentity): void {
    if (this._importedSourceIdentity !== undefined) {
      throw new DocumentError(
        "invalid-operation",
        "Imported source identity is already set and cannot be changed",
        "",
        -1,
        "open",
      );
    }
    this._importedSourceIdentity = Object.freeze({ ...identity });
  }

  get isRanged(): boolean {
    return this.readerEntry !== undefined;
  }

  readerMetrics(): {
    readonly bytesRead: number;
    readonly rangeRequests: number;
  } {
    return {
      bytesRead: this.readerEntry?.bytesRead ?? 0,
      rangeRequests: this.readerEntry?.rangeRequests ?? 0,
    };
  }

  runWithRangeRequestLimit<T>(
    limit: number,
    fn: () => Promise<T>,
  ): Promise<
    | { readonly exceeded: false; readonly value: T }
    | { readonly exceeded: true; readonly error: DocumentError }
  > {
    return runEntryWithRangeRequestLimit(this.readerEntry, limit, fn);
  }

  assertOpen(): void {
    if (this.closing || this.closed) throw closedSessionError();
  }

  assertReaderVersion(): void {
    if (this.readerEntry) assertReaderVersionUnchanged(this.readerEntry);
  }

  get isClosed(): boolean {
    return this.closing || this.closed;
  }

  static async create(
    format: OfficeFormat,
    options?: NodeCreateWithPluginsOptions,
  ): Promise<{ handle: NodeSessionHandle; initial: unknown }> {
    checkAborted(options?.signal);
    if (options?.plugins) validateCorePlugins(options.plugins, format);
    const slot = pickSlot();
    const sessionId = allocateSessionId();
    const reply = await rpc<{
      sessionId: number;
      result: { revision?: number };
    }>(
      slot,
      {
        action: "create",
        sessionId,
        format,
        fonts: options?.fonts,
        profile: options?.profile,
        date: options?.date,
        width: options?.width,
        height: options?.height,
      },
      { signal: options?.signal },
    );
    const pluginHost = await finalizeOpenedPlugins(
      slot,
      reply.sessionId,
      format,
      options?.plugins,
      options?.signal,
      options?.onPluginError,
    );
    const rev = extractRevision(reply.result) ?? 0;
    return {
      handle: new NodeSessionHandle(
        slot,
        reply.sessionId,
        format,
        rev,
        undefined,
        undefined,
        undefined,
        undefined,
        undefined,
        pluginHost,
      ),
      initial: reply.result,
    };
  }

  static async importMarkup(
    input: Uint8Array,
    options?: NodeImportMarkupOptions,
  ): Promise<{ handle: NodeSessionHandle; initial: unknown }> {
    checkAborted(options?.signal);
    if (options?.plugins) validateCorePlugins(options.plugins, "docx");
    const slot = pickSlot();
    const sessionId = allocateSessionId();
    const { copy, payload } = buildImportMarkupPayload(
      sessionId,
      input,
      options,
    );
    const reply = await rpc<{
      sessionId: number;
      result: { query?: { revision?: number } };
    }>(slot, payload, { signal: options?.signal });
    const pluginHost = await finalizeOpenedPlugins(
      slot,
      reply.sessionId,
      "docx",
      options?.plugins,
      options?.signal,
      options?.onPluginError,
    );
    const rev = extractRevision(reply.result?.query) ?? 0;
    return {
      handle: new NodeSessionHandle(
        // Imported markup has no writable sourceIdentity; openDocument attaches immutable importedSourceIdentity.
        slot,
        reply.sessionId,
        "docx",
        rev,
        sha256Hex(copy),
        copy.byteLength,
        undefined,
        undefined,
        undefined,
        pluginHost,
      ),
      initial: reply.result,
    };
  }

  static async open(
    format: OfficeFormat,
    input: NodeOpenInput,
    options?: NodeOpenWithPluginsOptions,
  ): Promise<{ handle: NodeSessionHandle; initial: unknown }> {
    checkAborted(options?.signal);
    if (options?.plugins) validateCorePlugins(options.plugins, format);
    const hasPassword = options?.password !== undefined;
    if (hasPassword && format !== "docx" && format !== "pdf") {
      throw new DocumentError(
        "unsupported-option",
        `Password-protected open is not supported for ${format}`,
        "",
        -1,
        "open",
      );
    }
    const prepared = await prepareOpenInput(input, {
      ...options,
      forceBytes: hasPassword,
    });
    if (hasPassword && prepared.kind !== "bytes") {
      await prepared.cleanup?.();
      throw new DocumentError(
        "unsupported-option",
        "Password-protected ranged open is not supported; pass a file path, FileHandle, or Uint8Array",
        "",
        -1,
        "open",
      );
    }
    const slot = pickSlot();
    const sessionId = allocateSessionId();
    if (prepared.kind === "bytes") {
      const bytes = prepared.bytes!;
      const reply = await rpc<{
        sessionId: number;
        result: { revision?: number };
      }>(
        slot,
        {
          action: "openBytes",
          sessionId,
          format,
          bytes: cloneSlice(bytes),
          fonts: options?.fonts,
          profile: options?.profile,
          password: options?.password,
          date: options?.date,
        },
        { signal: options?.signal },
      );
      const pluginHost = await finalizeOpenedPlugins(
        slot,
        reply.sessionId,
        format,
        options?.plugins,
        options?.signal,
        options?.onPluginError,
      );
      return {
        handle: new NodeSessionHandle(
          slot,
          reply.sessionId,
          format,
          extractRevision(reply.result) ?? 0,
          sha256Hex(bytes),
          bytes.byteLength,
          undefined,
          prepared.sourceIdentity,
          undefined,
          pluginHost,
        ),
        initial: reply.result,
      };
    }

    const reader = prepared.reader!;
    const readerEntry: RegisteredReader = {
      reader,
      contentVersion: reader.contentVersion,
      legacyVersion: reader.version,
      bytesRead: 0,
      rangeRequests: 0,
    };
    // Pre-register the reader under the parent-allocated sessionId before sending openRanged.
    slot.readers.set(sessionId, readerEntry);
    let workerSessionOpened = false;
    let openedSessionId = sessionId;
    let pluginHost: NodePluginHost | undefined;
    try {
      const reply = await rpc<{
        sessionId: number;
        result: { revision?: number };
      }>(
        slot,
        {
          action: "openRanged",
          sessionId,
          format,
          size: reader.size,
          fonts: options?.fonts,
          profile: options?.profile,
          password: options?.password,
          date: options?.date,
        },
        { signal: options?.signal },
      );
      workerSessionOpened = true;
      openedSessionId = reply.sessionId;
      assertReaderVersionUnchanged(readerEntry);
      checkAborted(options?.signal);
      if (options?.plugins && options.plugins.length > 0) {
        pluginHost = await NodePluginHost.create(
          format,
          options.plugins,
          reply.sessionId,
          options.onPluginError,
        );
      }
      checkAborted(options?.signal);
      return {
        handle: new NodeSessionHandle(
          slot,
          reply.sessionId,
          format,
          extractRevision(reply.result) ?? 0,
          resolveReaderContentVersion(readerEntry),
          reader.size,
          readerEntry,
          prepared.sourceIdentity,
          prepared.cleanup,
          pluginHost,
        ),
        initial: reply.result,
      };
    } catch (error) {
      await pluginHost?.close();
      if (workerSessionOpened && !slot.terminated) {
        await rpc(slot, { action: "close", sessionId: openedSessionId }).catch(
          () => undefined,
        );
      }
      slot.readers.delete(sessionId);
      await prepared.cleanup?.();
      throw error;
    }
  }

  enqueue<T>(task: () => Promise<T>, options?: NodeCallOptions): Promise<T> {
    if (this.closing || this.closed)
      return Promise.reject(closedSessionError());
    if (options?.signal?.aborted) return Promise.reject(abortedError());
    const prev = this.queue;
    let release!: () => void;
    this.queue = new Promise<void>((resolve) => {
      release = resolve;
    });
    return (async () => {
      try {
        await waitForQueueTurn(prev, options?.signal);
      } catch (error) {
        prev.then(release, release);
        throw error;
      }
      if (this.closed) {
        release();
        throw closedSessionError();
      }
      if (options?.signal?.aborted) {
        release();
        throw abortedError();
      }
      try {
        return await task();
      } finally {
        release();
      }
    })();
  }

  private async execInLock<T>(
    command: unknown,
    options?: NodeCallOptions & {
      ensureBundledFonts?: boolean;
      runPlugins?: boolean;
    },
  ): Promise<T> {
    const pluginHost =
      options?.runPlugins === true ? this.pluginHost : undefined;
    let effectiveCommand = command;
    if (
      pluginHost?.hasBeforeCommand &&
      typeof effectiveCommand === "object" &&
      effectiveCommand !== null &&
      "operation" in effectiveCommand &&
      typeof (effectiveCommand as { readonly operation?: unknown })
        .operation === "string"
    ) {
      effectiveCommand = await pluginHost.runBeforeCommand(
        effectiveCommand as PluginCommandRecord,
        this._revision,
      );
    }
    this.assertReaderVersion();
    const prevRev = this._revision;
    const result = await rpc<T>(
      this.slot,
      {
        action: "execute",
        sessionId: this.sessionId,
        command: effectiveCommand,
        ensureBundledFonts: options?.ensureBundledFonts ?? false,
      },
      { signal: options?.signal },
    );
    this.assertReaderVersion();
    if (hasProfileOverride(effectiveCommand)) this._fontGeneration += 1;
    if (pluginHost?.hasOnCommit) {
      const nextRev = extractRevision(result);
      if (nextRev !== undefined && nextRev !== prevRev) {
        const operation =
          typeof effectiveCommand === "object" &&
          effectiveCommand !== null &&
          "operation" in effectiveCommand &&
          typeof (effectiveCommand as { readonly operation?: unknown })
            .operation === "string"
            ? (effectiveCommand as { readonly operation: string }).operation
            : "command";
        await pluginHost.runOnCommit({
          format: this.format,
          operation,
          revision: nextRev,
          changed: true,
          commandCount: 1,
          source: "command",
        });
      }
    }
    return result;
  }

  async executeCommand<T>(
    command: unknown,
    options?: NodeCallOptions & { ensureBundledFonts?: boolean },
  ): Promise<T> {
    return await this.enqueue(async () => {
      const result = await this.execInLock<T>(command, {
        ...options,
        runPlugins: true,
      });
      const nextRev = extractRevision(result);
      if (nextRev !== undefined) this._revision = nextRev;
      return result;
    }, options);
  }

  private async dispatchBatch(
    label: string,
    baseRevision: number,
    commands: readonly PluginCommandRecord[],
    attachments: readonly Uint8Array[],
    dryRun: boolean,
    candidateId: string | undefined,
    profile: Readonly<Record<string, string>> | undefined,
    signal?: AbortSignal,
    trackingAuthor?: string | undefined,
    trackingDate?: string | undefined,
  ): Promise<TransactionResult> {
    const packed =
      attachments.length > 0 ? packIndexedAttachments(attachments) : undefined;
    const wire = buildBatchWireCommand(
      this.format,
      label,
      baseRevision,
      commands,
      packed,
      dryRun,
      candidateId,
      profile,
      trackingAuthor,
      trackingDate,
    );
    const raw = await this.execInLock<unknown>(wire, {
      ...(signal !== undefined ? { signal } : {}),
      ensureBundledFonts: this.format === "docx" || this.format === "pptx",
    });
    return normalizeBatchResult(raw);
  }

  private async commitBatchAndNotify(
    label: string,
    baseRevision: number,
    commands: readonly PluginCommandRecord[],
    attachments: readonly Uint8Array[],
    candidateId: string | undefined,
    profile: Readonly<Record<string, string>> | undefined,
    signal?: AbortSignal,
    trackingAuthor?: string | undefined,
    trackingDate?: string | undefined,
  ): Promise<TransactionResult> {
    const result = await this.dispatchBatch(
      label,
      baseRevision,
      commands,
      attachments,
      false,
      candidateId,
      profile,
      signal,
      trackingAuthor,
      trackingDate,
    );
    if (!result.committed || result.error)
      throw batchFailedError(result.error, label);
    this._revision = result.revision;
    const operation =
      this.format === "docx"
        ? "executeBatchDocx"
        : this.format === "xlsx"
          ? "executeBatchXlsx"
          : this.format === "pptx"
            ? "executeBatchPptx"
            : "executeBatchPdf";
    if (result.changed && this.pluginHost?.hasOnCommit) {
      await this.pluginHost.runOnCommit({
        format: this.format,
        operation,
        revision: result.revision,
        ...(result.contentRevision !== undefined
          ? { contentRevision: result.contentRevision }
          : {}),
        label,
        changed: result.changed,
        ...(result.summary !== undefined ? { summary: result.summary } : {}),
        commandCount: commands.length,
        appliedSteps: result.appliedSteps,
        source: "transaction",
      });
    }
    return result;
  }

  transaction<TCommand extends PluginCommandRecord = PluginCommandRecord>(
    label: string,
    fn: (tx: TransactionBuilder<TCommand>) => void | Promise<void>,
    options?: TransactionOptions,
  ): Promise<TransactionResult> {
    const callOpts =
      options?.signal !== undefined ? { signal: options.signal } : undefined;
    return this.enqueue(async () => {
      const batch = await collectBatchCommands(
        this.format,
        this._revision,
        this.sessionId,
        this.pluginHost,
        label,
        fn as (
          tx: TransactionBuilder<PluginCommandRecord>,
        ) => void | Promise<void>,
        options,
      );
      checkAborted(options?.signal);
      return await this.commitBatchAndNotify(
        label,
        batch.baseRevision,
        batch.commands,
        batch.attachments,
        undefined,
        batch.profile,
        options?.signal,
        batch.trackingAuthor,
        batch.trackingDate,
      );
    }, callOpts);
  }

  previewTransaction<
    TCommand extends PluginCommandRecord = PluginCommandRecord,
  >(
    label: string,
    fn: (tx: TransactionBuilder<TCommand>) => void | Promise<void>,
    options?: TransactionOptions,
  ): Promise<TransactionPreview> {
    const callOpts =
      options?.signal !== undefined ? { signal: options.signal } : undefined;
    return this.enqueue(async () => {
      const batch = await collectBatchCommands(
        this.format,
        this._revision,
        this.sessionId,
        this.pluginHost,
        label,
        fn as (
          tx: TransactionBuilder<PluginCommandRecord>,
        ) => void | Promise<void>,
        options,
      );
      checkAborted(options?.signal);
      const result = await this.dispatchBatch(
        label,
        batch.baseRevision,
        batch.commands,
        batch.attachments,
        true,
        undefined,
        batch.profile,
        options?.signal,
        batch.trackingAuthor,
        batch.trackingDate,
      );
      return {
        ...result,
        format: this.format,
        label,
        baseRevision: batch.baseRevision,
        commands: batch.commands,
        attachments: batch.attachments,
        ...(batch.profile !== undefined ? { profile: batch.profile } : {}),
        ...(batch.trackingAuthor !== undefined
          ? { trackingAuthor: batch.trackingAuthor }
          : {}),
        ...(batch.trackingDate !== undefined
          ? { trackingDate: batch.trackingDate }
          : {}),
      };
    }, callOpts);
  }

  commitPreview(
    preview: TransactionPreview,
    options?: NodeCallOptions,
  ): Promise<TransactionResult> {
    try {
      validatePreviewForCommit(this.format, preview);
    } catch (error) {
      return Promise.reject(error);
    }
    return this.enqueue(async () => {
      if (this._revision !== preview.baseRevision) {
        throw new DocumentError(
          "stale-revision",
          "Document changed since preview; preview again",
          "",
          -1,
          "input",
        );
      }
      if (preview.candidateId === undefined) {
        if (preview.changed) {
          throw new DocumentError(
            "stale-candidate",
            "Preview candidate is missing; preview again",
            "",
            -1,
            "input",
          );
        }
        return {
          committed: true,
          dryRun: false,
          changed: false,
          revision: this._revision,
          ...(preview.contentRevision !== undefined
            ? { contentRevision: preview.contentRevision }
            : {}),
          appliedSteps: preview.appliedSteps,
          summary: preview.summary,
          state: preview.state,
        };
      }
      return await this.commitBatchAndNotify(
        preview.label,
        preview.baseRevision,
        preview.commands,
        preview.attachments,
        preview.candidateId,
        preview.profile,
        options?.signal,
        preview.trackingAuthor,
        preview.trackingDate,
      );
    }, options);
  }

  runExclusive<T>(
    fn: (tx: ExclusiveSession) => Promise<T>,
    options?: NodeCallOptions,
  ): Promise<T> {
    return this.enqueue(() => {
      const getRevision = () => this._revision;
      const tx: ExclusiveSession = {
        get revision() {
          return getRevision();
        },
        setRevision: (next) => {
          this._revision = next;
        },
        executeRaw: (command, callOptions) =>
          this.execInLock(command, callOptions ?? options),
      };
      return fn(tx);
    }, options);
  }

  executeRaw<T>(
    command: unknown,
    options?: NodeCallOptions & {
      ensureBundledFonts?: boolean;
      runPlugins?: boolean;
    },
  ): Promise<T> {
    return this.enqueue(() => this.execInLock<T>(command, options), options);
  }

  renderRaster(
    request: RenderRasterRequest,
    options?: NodeCallOptions,
  ): Promise<RenderRasterReply> {
    return this.enqueue(async () => {
      this.assertReaderVersion();
      const reply = await rpc<RenderRasterReply>(
        this.slot,
        { action: "renderRaster", sessionId: this.sessionId, request },
        { signal: options?.signal, withCancelFlag: true },
      );
      this.assertReaderVersion();
      return reply;
    }, options);
  }

  private pullBytesUnlocked(
    maxBytes: number,
    signal?: AbortSignal,
  ): Promise<Uint8Array> {
    return pullStreamBytes(
      this.slot,
      this.sessionId,
      this._revision,
      maxBytes,
      () => this.assertReaderVersion(),
      signal,
    );
  }

  private streamCallbacks(signal?: AbortSignal) {
    return openStreamCallbacks(
      this.slot,
      this.sessionId,
      this._revision,
      () => this.assertReaderVersion(),
      signal,
    );
  }

  saveBytes(options?: NodeSaveBytesOptions): Promise<Uint8Array> {
    let maxBytes: number;
    try {
      maxBytes =
        options?.maxBytes !== undefined
          ? assertValidByteBudget(options.maxBytes, "maxBytes")
          : 64 * 1024 * 1024;
    } catch (error) {
      return Promise.reject(error);
    }
    return this.enqueue(async () => {
      const bytes = await this.pullBytesUnlocked(maxBytes, options?.signal);
      if (!this.pluginHost?.hasBeforeSave) return bytes;
      const transformed = await this.pluginHost.runBeforeSave(
        bytes,
        this._revision,
      );
      if (transformed.byteLength > maxBytes) {
        throw new DocumentError(
          "limit-exceeded",
          `Saved document exceeds saveBytes limit (${maxBytes} bytes)`,
          "",
          -1,
          "save",
        );
      }
      return transformed;
    }, options);
  }

  save(path: string | URL, options?: NodeSaveOptions): Promise<string> {
    return this.enqueue(async () => {
      this.assertReaderVersion();
      const destination = await validateSaveDestination(
        path,
        options?.overwrite ?? false,
        this.sourceIdentity,
        this.savedIdentities,
        this._importedSourceIdentity,
      );
      if (this.pluginHost?.hasBeforeSave) {
        const bytes = await this.pullBytesUnlocked(
          maxNodeByteBudget,
          options?.signal,
        );
        const transformed = await this.pluginHost.runBeforeSave(
          bytes,
          this._revision,
        );
        const saved = await saveChunksAtomically(
          destination,
          singleChunkPuller(transformed),
          () => Promise.resolve(),
          options,
        );
        this.savedIdentities.set(saved.destPath, saved.committed);
        return saved.destPath;
      }
      const stream = await this.streamCallbacks(options?.signal);
      const saved = await saveChunksAtomically(
        destination,
        stream.pull,
        stream.cancel,
        options,
      );
      this.savedIdentities.set(saved.destPath, saved.committed);
      return saved.destPath;
    }, options);
  }

  saveTo(
    target: NodeSaveTarget,
    options?: NodeStreamSaveOptions,
  ): Promise<void> {
    return this.enqueue(async () => {
      this.assertReaderVersion();
      if (this.pluginHost?.hasBeforeSave) {
        const bytes = await this.pullBytesUnlocked(
          maxNodeByteBudget,
          options?.signal,
        );
        const transformed = await this.pluginHost.runBeforeSave(
          bytes,
          this._revision,
        );
        await writeChunksToTarget(
          singleChunkPuller(transformed),
          () => Promise.resolve(),
          target,
          options?.signal,
        );
        return;
      }
      const stream = await this.streamCallbacks(options?.signal);
      await writeChunksToTarget(
        stream.pull,
        stream.cancel,
        target,
        options?.signal,
      );
    }, options);
  }

  close(): Promise<void> {
    if (this.closePromise) return this.closePromise;
    // Set closing synchronously so subsequent enqueue calls reject immediately.
    this.closing = true;
    this.closePromise = (async () => {
      await this.queue.catch(() => undefined);
      this.closed = true;
      this.slot.readers.delete(this.sessionId);
      this.slot.activeSessions = Math.max(0, this.slot.activeSessions - 1);
      try {
        if (!this.slot.terminated) {
          await rpc(this.slot, { action: "close", sessionId: this.sessionId });
        }
      } finally {
        await this.pluginHost?.close();
        await this.cleanupInput?.();
      }
    })();
    return this.closePromise;
  }
}

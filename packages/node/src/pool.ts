import { createHash } from "node:crypto";
import { DocumentError } from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import {
  abortedError,
  assertValidByteBudget,
  assertValidStreamChunk,
  checkAborted,
  cloneSlice,
  prepareOpenInput,
  saveChunksAtomically,
  validateSaveDestination,
  writeChunksToTarget,
  type NodeCallOptions,
  type NodeCreateOptions,
  type NodeOpenInput,
  type NodeOpenOptions,
  type NodeSaveBytesOptions,
  type NodeSaveOptions,
  type NodeSaveTarget,
  type NodeStreamChunk,
  type NodeStreamSaveOptions,
  type SourceFileIdentity,
  type StatSnapshot,
} from "./io.js";
import {
  allocateSessionId,
  closedSessionError,
  extractRevision,
  pickSlot,
  rpc,
  type WorkerSlot,
} from "./pool-worker.js";
import type {
  RenderRasterReply,
  RenderRasterRequest,
} from "./worker-raster.js";

export interface ExclusiveSession {
  readonly revision: number;
  setRevision(next: number): void;
  executeRaw<T>(
    command: unknown,
    options?: NodeCallOptions & { ensureBundledFonts?: boolean },
  ): Promise<T>;
}

function sha256Hex(bytes: Uint8Array): string {
  return createHash("sha256").update(bytes).digest("hex");
}

function readReaderVersion(input: NodeOpenInput): string | undefined {
  if (
    typeof input !== "object" ||
    input === null ||
    input instanceof Uint8Array
  ) {
    return undefined;
  }
  const version = (input as { readonly version?: unknown }).version;
  return typeof version === "string" && version.length > 0
    ? version
    : undefined;
}

function hasProfileOverride(command: unknown): boolean {
  return (
    typeof command === "object" &&
    command !== null &&
    "profile" in command &&
    (command as { readonly profile?: unknown }).profile !== undefined
  );
}

function waitForQueueTurn(
  prev: Promise<void>,
  callSignal?: AbortSignal,
): Promise<void> {
  if (callSignal?.aborted) return Promise.reject(abortedError());
  return new Promise<void>((resolve, reject) => {
    let settled = false;
    const cleanup = () => {
      callSignal?.removeEventListener("abort", onCallAbort);
    };
    const onCallAbort = () => {
      if (settled) return;
      settled = true;
      cleanup();
      reject(abortedError());
    };
    callSignal?.addEventListener("abort", onCallAbort, { once: true });
    prev.then(
      () => {
        if (settled) return;
        settled = true;
        cleanup();
        if (callSignal?.aborted) {
          reject(abortedError());
        } else {
          resolve();
        }
      },
      () => {
        if (settled) return;
        settled = true;
        cleanup();
        if (callSignal?.aborted) {
          reject(abortedError());
        } else {
          resolve();
        }
      },
    );
  });
}

/** Per-session FIFO queue and lifecycle manager backed by the bounded worker pool. */
export class NodeSessionHandle {
  private readonly slot: WorkerSlot;
  readonly sessionId: number;
  readonly format: OfficeFormat;
  readonly contentVersion: string | undefined;
  readonly initialRevision: number;
  private readonly sourceIdentity: SourceFileIdentity | undefined;
  private readonly savedIdentities = new Map<string, StatSnapshot>();
  private readonly cleanupInput: (() => Promise<void>) | undefined;
  private queue: Promise<void> = Promise.resolve();
  private closing = false;
  private closed = false;
  private closePromise: Promise<void> | undefined;
  private _revision: number;
  private _fontGeneration = 0;

  private constructor(
    slot: WorkerSlot,
    sessionId: number,
    format: OfficeFormat,
    initialRevision: number,
    contentVersion: string | undefined,
    sourceIdentity?: SourceFileIdentity,
    cleanupInput?: () => Promise<void>,
  ) {
    this.slot = slot;
    this.sessionId = sessionId;
    this.format = format;
    this.initialRevision = initialRevision;
    this._revision = initialRevision;
    this.contentVersion = contentVersion;
    this.sourceIdentity = sourceIdentity;
    this.cleanupInput = cleanupInput;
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

  get isClosed(): boolean {
    return this.closing || this.closed;
  }

  static async create(
    format: OfficeFormat,
    options?: NodeCreateOptions,
  ): Promise<{ handle: NodeSessionHandle; initial: unknown }> {
    checkAborted(options?.signal);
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
    if (options?.signal?.aborted) {
      await rpc(slot, { action: "close", sessionId: reply.sessionId }).catch(
        () => undefined,
      );
      throw abortedError();
    }
    const rev = extractRevision(reply.result) ?? 0;
    return {
      handle: new NodeSessionHandle(
        slot,
        reply.sessionId,
        format,
        rev,
        undefined,
      ),
      initial: reply.result,
    };
  }

  static async open(
    format: OfficeFormat,
    input: NodeOpenInput,
    options?: NodeOpenOptions,
  ): Promise<{ handle: NodeSessionHandle; initial: unknown }> {
    checkAborted(options?.signal);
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
      const contentVersion = sha256Hex(bytes);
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
      if (options?.signal?.aborted) {
        await rpc(slot, { action: "close", sessionId: reply.sessionId }).catch(
          () => undefined,
        );
        throw abortedError();
      }
      const rev = extractRevision(reply.result) ?? 0;
      return {
        handle: new NodeSessionHandle(
          slot,
          reply.sessionId,
          format,
          rev,
          contentVersion,
          prepared.sourceIdentity,
        ),
        initial: reply.result,
      };
    }

    const reader = prepared.reader!;
    const contentVersion = readReaderVersion(input);
    // Pre-register the reader under the parent-allocated sessionId before sending openRanged.
    slot.readers.set(sessionId, reader);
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
      if (options?.signal?.aborted) {
        slot.readers.delete(sessionId);
        await rpc(slot, { action: "close", sessionId: reply.sessionId }).catch(
          () => undefined,
        );
        await prepared.cleanup?.();
        throw abortedError();
      }
      const rev = extractRevision(reply.result) ?? 0;
      return {
        handle: new NodeSessionHandle(
          slot,
          reply.sessionId,
          format,
          rev,
          contentVersion,
          prepared.sourceIdentity,
          prepared.cleanup,
        ),
        initial: reply.result,
      };
    } catch (error) {
      slot.readers.delete(sessionId);
      await prepared.cleanup?.();
      throw error;
    }
  }

  enqueue<T>(task: () => Promise<T>, options?: NodeCallOptions): Promise<T> {
    if (this.closing || this.closed) {
      return Promise.reject(closedSessionError());
    }
    if (options?.signal?.aborted) {
      return Promise.reject(abortedError());
    }
    const prev = this.queue;
    let release!: () => void;
    this.queue = new Promise<void>((resolve) => {
      release = resolve;
    });
    const run = (async () => {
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
    return run;
  }

  private async execInLock<T>(
    command: unknown,
    options?: NodeCallOptions & { ensureBundledFonts?: boolean },
  ): Promise<T> {
    const result = await rpc<T>(
      this.slot,
      {
        action: "execute",
        sessionId: this.sessionId,
        command,
        ensureBundledFonts: options?.ensureBundledFonts ?? false,
      },
      { signal: options?.signal },
    );
    if (hasProfileOverride(command)) {
      this._fontGeneration += 1;
    }
    return result;
  }

  async executeCommand<T>(
    command: unknown,
    options?: NodeCallOptions & { ensureBundledFonts?: boolean },
  ): Promise<T> {
    return await this.enqueue(async () => {
      const result = await this.execInLock<T>(command, options);
      const nextRev = extractRevision(result);
      if (nextRev !== undefined) {
        this._revision = nextRev;
      }
      return result;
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
    options?: NodeCallOptions & { ensureBundledFonts?: boolean },
  ): Promise<T> {
    return this.enqueue(() => this.execInLock<T>(command, options), options);
  }

  renderRaster(
    request: RenderRasterRequest,
    options?: NodeCallOptions,
  ): Promise<RenderRasterReply> {
    return this.enqueue(
      () =>
        rpc<RenderRasterReply>(
          this.slot,
          {
            action: "renderRaster",
            sessionId: this.sessionId,
            request,
          },
          { signal: options?.signal },
        ),
      options,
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
      await rpc(
        this.slot,
        {
          action: "beginStream",
          sessionId: this.sessionId,
          revision: this._revision,
          maxBytes,
        },
        { signal: options?.signal },
      );
      const chunks: Uint8Array[] = [];
      let total = 0;
      try {
        while (true) {
          checkAborted(options?.signal);
          const chunk = await rpc<NodeStreamChunk>(
            this.slot,
            { action: "pullStream", sessionId: this.sessionId },
            { signal: options?.signal },
          );
          const nextTotal = assertValidStreamChunk(chunk, total);
          if (chunk.bytes.byteLength > 0) {
            total = nextTotal;
            if (total > maxBytes) {
              throw new DocumentError(
                "limit-exceeded",
                `Saved document exceeds saveBytes limit (${maxBytes} bytes)`,
                "",
                -1,
                "save",
              );
            }
            chunks.push(chunk.bytes);
          }
          if (!chunk.more) {
            if (!chunk.validated) {
              throw new DocumentError(
                "invalid-operation",
                "Save was not validated",
                "",
                -1,
                "save",
              );
            }
            break;
          }
        }
      } catch (error) {
        await rpc(this.slot, {
          action: "cancelStream",
          sessionId: this.sessionId,
        }).catch(() => undefined);
        throw error;
      }
      const out = new Uint8Array(total);
      let offset = 0;
      for (const chunk of chunks) {
        out.set(chunk, offset);
        offset += chunk.byteLength;
      }
      return out;
    }, options);
  }

  save(path: string | URL, options?: NodeSaveOptions): Promise<string> {
    return this.enqueue(async () => {
      const overwrite = options?.overwrite ?? false;
      const destination = await validateSaveDestination(
        path,
        overwrite,
        this.sourceIdentity,
        this.savedIdentities,
      );
      await rpc(
        this.slot,
        {
          action: "beginStream",
          sessionId: this.sessionId,
          revision: this._revision,
        },
        { signal: options?.signal },
      );
      const saved = await saveChunksAtomically(
        destination,
        () =>
          rpc<NodeStreamChunk>(
            this.slot,
            { action: "pullStream", sessionId: this.sessionId },
            { signal: options?.signal },
          ),
        () =>
          rpc(this.slot, {
            action: "cancelStream",
            sessionId: this.sessionId,
          }).then(() => undefined),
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
      await rpc(
        this.slot,
        {
          action: "beginStream",
          sessionId: this.sessionId,
          revision: this._revision,
        },
        { signal: options?.signal },
      );
      await writeChunksToTarget(
        () =>
          rpc<NodeStreamChunk>(
            this.slot,
            { action: "pullStream", sessionId: this.sessionId },
            { signal: options?.signal },
          ),
        () =>
          rpc(this.slot, {
            action: "cancelStream",
            sessionId: this.sessionId,
          }).then(() => undefined),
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
          await rpc(this.slot, {
            action: "close",
            sessionId: this.sessionId,
          });
        }
      } finally {
        await this.cleanupInput?.();
      }
    })();
    return this.closePromise;
  }
}

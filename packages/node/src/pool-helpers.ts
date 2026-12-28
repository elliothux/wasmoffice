import { createHash } from "node:crypto";
import type {
  FontBudgetConfig,
  FontSource,
  Woff2Decoder,
} from "@wasmoffice/fonts";
import type { SystemFontsOptions } from "@wasmoffice/fonts/node";
import { DocumentError, type FontPolicyControlRequest } from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import {
  abortedError,
  assertValidByteBudget,
  assertValidStreamChunk,
  checkAborted,
  cloneSlice,
  type NodeCallOptions,
  type NodeCreateOptions,
  type NodeFontSource,
  type NodeOpenOptions,
  type NodeStreamChunk,
} from "./io.js";
import {
  NodePluginHost,
  singleChunkPuller,
  type CorePlugin,
  type NodePluginOptions,
  type PluginErrorHandler,
} from "./plugins.js";
import { rpc, type RegisteredReader, type WorkerSlot } from "./pool-worker.js";

export type NodeCreateWithPluginsOptions = NodeCreateOptions &
  NodePluginOptions;
export type NodeOpenWithPluginsOptions = NodeOpenOptions & NodePluginOptions;

export interface NodeImportMarkupOptions
  extends NodeCallOptions, NodePluginOptions {
  readonly kind?: "markdown" | "html" | undefined;
  readonly filename?: string | undefined;
  readonly maxBytes?: number | undefined;
  readonly maxChars?: number | undefined;
  readonly maxDepth?: number | undefined;
  readonly maxNodes?: number | undefined;
  readonly maxParagraphs?: number | undefined;
  readonly maxImages?: number | undefined;
  readonly maxImageBytes?: number | undefined;
  readonly fonts?: readonly NodeFontSource[] | undefined;
  readonly fontSources?: readonly FontSource[] | undefined;
  readonly fontPolicy?: FontPolicyControlRequest | undefined;
  readonly systemFonts?: boolean | SystemFontsOptions | undefined;
  readonly fontBudget?: Partial<FontBudgetConfig> | undefined;
  readonly woff2Decoder?: Woff2Decoder | undefined;
}

export interface ExclusiveSession {
  readonly revision: number;
  setRevision(next: number): void;
  executeRaw<T>(
    command: unknown,
    options?: NodeCallOptions & {
      runPlugins?: boolean;
    },
  ): Promise<T>;
}

export function sha256Hex(bytes: Uint8Array): string {
  return createHash("sha256").update(bytes).digest("hex");
}

export function waitForQueueTurn(
  prev: Promise<void>,
  callSignal?: AbortSignal,
): Promise<void> {
  if (callSignal?.aborted) return Promise.reject(abortedError());
  return new Promise<void>((resolve, reject) => {
    let settled = false;
    const finish = (error?: Error) => {
      if (settled) return;
      settled = true;
      callSignal?.removeEventListener("abort", onAbort);
      if (error) reject(error);
      else if (callSignal?.aborted) reject(abortedError());
      else resolve();
    };
    const onAbort = () => finish(abortedError());
    callSignal?.addEventListener("abort", onAbort, { once: true });
    prev.then(
      () => finish(),
      () => finish(),
    );
  });
}

export async function finalizeOpenedPlugins(
  slot: WorkerSlot,
  sessionId: number,
  format: OfficeFormat,
  plugins: readonly CorePlugin[] | undefined,
  signal?: AbortSignal,
  onPluginError?: PluginErrorHandler,
): Promise<NodePluginHost | undefined> {
  let pluginHost: NodePluginHost | undefined;
  try {
    checkAborted(signal);
    if (plugins && plugins.length > 0) {
      pluginHost = await NodePluginHost.create(
        format,
        plugins,
        sessionId,
        onPluginError,
      );
    }
    checkAborted(signal);
    return pluginHost;
  } catch (error) {
    await pluginHost?.close();
    await rpc(slot, { action: "close", sessionId }).catch(() => undefined);
    throw error;
  }
}

export function buildImportMarkupPayload(
  sessionId: number,
  input: Uint8Array,
  options?: NodeImportMarkupOptions,
): { readonly copy: Uint8Array; readonly payload: Record<string, unknown> } {
  if (!(input instanceof Uint8Array)) {
    throw new DocumentError(
      "invalid-operation",
      "Markup input must be a Uint8Array",
      "",
      -1,
      "input",
    );
  }
  if (
    options?.kind !== undefined &&
    options.kind !== "markdown" &&
    options.kind !== "html"
  ) {
    throw new DocumentError(
      "invalid-operation",
      `Unsupported markup kind: ${String(options.kind)}`,
      "",
      -1,
      "input",
    );
  }
  if (options?.maxBytes !== undefined) {
    const cap = assertValidByteBudget(options.maxBytes, "maxBytes");
    if (input.byteLength > cap) {
      throw new DocumentError(
        "limit-exceeded",
        `Markup input exceeds maxBytes limit (${cap} bytes)`,
        "",
        -1,
        "open",
      );
    }
  }
  const copy = Uint8Array.from(input);
  return {
    copy,
    payload: {
      action: "importMarkup",
      sessionId,
      format: "docx",
      bytes: cloneSlice(copy),
      ...(options?.kind !== undefined ? { kind: options.kind } : {}),
      ...(options?.filename !== undefined
        ? { filename: options.filename }
        : {}),
      ...(options?.maxBytes !== undefined
        ? { maxBytes: options.maxBytes }
        : {}),
      ...(options?.maxChars !== undefined
        ? { maxChars: options.maxChars }
        : {}),
      ...(options?.maxDepth !== undefined
        ? { maxDepth: options.maxDepth }
        : {}),
      ...(options?.maxNodes !== undefined
        ? { maxNodes: options.maxNodes }
        : {}),
      ...(options?.maxParagraphs !== undefined
        ? { maxParagraphs: options.maxParagraphs }
        : {}),
      ...(options?.maxImages !== undefined
        ? { maxImages: options.maxImages }
        : {}),
      ...(options?.maxImageBytes !== undefined
        ? { maxImageBytes: options.maxImageBytes }
        : {}),
      ...(options?.fonts !== undefined ? { fonts: options.fonts } : {}),
    },
  };
}

export async function pullStreamBytes(
  slot: WorkerSlot,
  sessionId: number,
  revision: number,
  maxBytes: number,
  assertReaderVersion: () => void,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  assertReaderVersion();
  await rpc(
    slot,
    {
      action: "beginStream",
      sessionId,
      revision,
      maxBytes,
    },
    { signal },
  );
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      checkAborted(signal);
      assertReaderVersion();
      const chunk = await rpc<NodeStreamChunk>(
        slot,
        { action: "pullStream", sessionId },
        { signal },
      );
      assertReaderVersion();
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
    await rpc(slot, { action: "cancelStream", sessionId }).catch(
      () => undefined,
    );
    throw error;
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return out;
}

export async function runEntryWithRangeRequestLimit<T>(
  entry: RegisteredReader | undefined,
  limit: number,
  fn: () => Promise<T>,
): Promise<
  | { readonly exceeded: false; readonly value: T }
  | { readonly exceeded: true; readonly error: DocumentError }
> {
  if (!entry) return { exceeded: false, value: await fn() };
  const prevLimit = entry.rangeRequestLimit;
  const prevUsed = entry.rangeRequestUsed;
  const prevExceeded = entry.rangeRequestExceeded;
  entry.rangeRequestLimit = limit;
  entry.rangeRequestUsed = 0;
  entry.rangeRequestExceeded = false;
  try {
    return { exceeded: false, value: await fn() };
  } catch (error) {
    if (
      entry.rangeRequestExceeded &&
      error instanceof DocumentError &&
      error.code === "probe-budget-exceeded"
    ) {
      return { exceeded: true, error };
    }
    throw error;
  } finally {
    entry.rangeRequestLimit = prevLimit;
    entry.rangeRequestUsed = prevUsed;
    entry.rangeRequestExceeded = prevExceeded;
  }
}

export async function openStreamCallbacks(
  slot: WorkerSlot,
  sessionId: number,
  revision: number,
  assertReaderVersion: () => void,
  signal?: AbortSignal,
): Promise<{
  pull: () => Promise<NodeStreamChunk>;
  cancel: () => Promise<void>;
}> {
  await rpc(slot, { action: "beginStream", sessionId, revision }, { signal });
  return {
    pull: async () => {
      assertReaderVersion();
      const chunk = await rpc<NodeStreamChunk>(
        slot,
        { action: "pullStream", sessionId },
        { signal },
      );
      assertReaderVersion();
      return chunk;
    },
    cancel: () =>
      rpc(slot, { action: "cancelStream", sessionId }).then(() => undefined),
  };
}

export async function readTransformedSaveBytes(
  pullBytes: (maxBytes: number, signal?: AbortSignal) => Promise<Uint8Array>,
  pluginHost: NodePluginHost,
  revision: number,
  maxBytes: number,
  signal?: AbortSignal,
): Promise<Uint8Array> {
  const bytes = await pullBytes(maxBytes, signal);
  const transformed = await pluginHost.runBeforeSave(bytes, revision);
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
}

export async function openEffectiveSaveStream(
  slot: WorkerSlot,
  sessionId: number,
  revision: number,
  maxBytes: number,
  pluginHost: NodePluginHost | undefined,
  assertReaderVersion: () => void,
  signal?: AbortSignal,
): Promise<{
  pull: () => Promise<NodeStreamChunk>;
  cancel: () => Promise<void>;
}> {
  if (pluginHost?.hasBeforeSave) {
    const transformed = await readTransformedSaveBytes(
      (max, sig) =>
        pullStreamBytes(
          slot,
          sessionId,
          revision,
          max,
          assertReaderVersion,
          sig,
        ),
      pluginHost,
      revision,
      maxBytes,
      signal,
    );
    return {
      pull: singleChunkPuller(transformed),
      cancel: () => Promise.resolve(),
    };
  }
  return openStreamCallbacks(
    slot,
    sessionId,
    revision,
    assertReaderVersion,
    signal,
  );
}

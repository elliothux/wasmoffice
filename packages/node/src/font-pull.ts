import {
  DEFAULT_NODE_FONT_BUDGET,
  FontHub,
  parseFontManifestV1,
  type FontBudgetConfig,
  type FontCache,
  type FontManifestFile,
  type FontSource,
  type Woff2Decoder,
} from "@wasmoffice/fonts";
import {
  localFontPack,
  systemFonts,
  type SystemFontsOptions,
} from "@wasmoffice/fonts/node";
import {
  DocumentError,
  isFontPendingResult,
  type FontCommitPhase,
  type FontPendingEnvelope,
  type FontPendingRequestItem,
  type FontCatalogControlRequest,
  type FontPolicyControlRequest,
  type SupplyFontResourceControlRequest,
} from "@wasmoffice/wasm";
import { loadBundledFontsManifest } from "./assets.js";
import { rpc, type WorkerSlot } from "./pool-worker.js";

export interface NodeFontOptions {
  /** Explicit font sources. Defaults to the verified bundled offline pack. */
  readonly fontSources?: readonly FontSource[] | undefined;
  /** Optional policy override applied via `setFontPolicy`. */
  readonly fontPolicy?: FontPolicyControlRequest | undefined;
  /**
   * Opt in to scanning host OS system fonts.
   * Disabled by default to preserve deterministic server and CI rendering.
   */
  readonly systemFonts?: boolean | SystemFontsOptions | undefined;
  readonly fontBudget?: Partial<FontBudgetConfig> | undefined;
  readonly fontCache?: FontCache | undefined;
  readonly woff2Decoder?: Woff2Decoder | undefined;
}

function hasWoff2Magic(bytes: Uint8Array): boolean {
  return (
    bytes.byteLength >= 4 &&
    bytes[0] === 0x77 &&
    bytes[1] === 0x4f &&
    bytes[2] === 0x46 &&
    bytes[3] === 0x32
  );
}

function isAbortLike(error: unknown, signal?: AbortSignal): boolean {
  if (signal?.aborted) return true;
  return (
    typeof error === "object" &&
    error !== null &&
    "name" in error &&
    (error as { name?: unknown }).name === "AbortError"
  );
}

function manifestFileKey(sourceKey: string, fileId: string): string {
  return `${sourceKey}\u0000${fileId}`;
}

export interface ByteOutputSessionLike {
  callWithPending(request: Record<string, unknown>): unknown;
  takeOutputBytes(slot: number): Uint8Array<ArrayBuffer>;
}

export interface FontControlSessionLike {
  setFontCatalog(request: FontCatalogControlRequest): unknown;
  setFontPolicy(request: FontPolicyControlRequest): unknown;
  getFontSnapshot(): unknown;
  supplyFontResource(request: SupplyFontResourceControlRequest): unknown;
  cancelFontOperation(operationId: number): unknown;
}

export type WorkerFontControlMessage =
  | {
      readonly action: "setFontCatalog";
      readonly sourceKey: string;
      readonly sourceKind: string;
      readonly trust?: string | undefined;
      readonly manifestJson: string;
    }
  | {
      readonly action: "setFontPolicy";
      readonly policy: FontPolicyControlRequest;
    }
  | { readonly action: "getFontSnapshot" }
  | {
      readonly action: "supplyFontResource";
      readonly operationId: number;
      readonly requestId: number;
      readonly status: "supplied" | "unavailable" | "cancelled";
      readonly bytes?: Uint8Array | undefined;
      readonly reason?: string | undefined;
    }
  | {
      readonly action: "cancelFontOperation";
      readonly operationId: number;
    };

/** Dispatch a control-lane font message against a Node worker session. */
export function dispatchFontControl(
  session: FontControlSessionLike,
  msg: WorkerFontControlMessage,
): unknown {
  switch (msg.action) {
    case "setFontCatalog":
      return session.setFontCatalog({
        sourceKey: msg.sourceKey,
        kind: msg.sourceKind,
        ...(msg.trust !== undefined ? { trust: msg.trust } : {}),
        manifestJson: msg.manifestJson,
      });
    case "setFontPolicy":
      return session.setFontPolicy(msg.policy);
    case "getFontSnapshot":
      return session.getFontSnapshot();
    case "supplyFontResource":
      return session.supplyFontResource({
        operationId: msg.operationId,
        requestId: msg.requestId,
        status: msg.status,
        ...(msg.bytes !== undefined ? { bytes: msg.bytes } : {}),
        ...(msg.reason !== undefined ? { reason: msg.reason } : {}),
      });
    case "cancelFontOperation":
      return session.cancelFontOperation(msg.operationId);
  }
}

const BYTE_OUTPUT_OPERATIONS: ReadonlySet<string> = new Set([
  "exportXlsxDocumentPdf",
  "exportXlsxPdf",
  "exportDocxPdf",
  "exportPdf",
  "exportPptxPdf",
]);
const pendingByteOutputOps = new Map<number, Set<number>>();

function unwrapBytesSlot(
  session: Pick<ByteOutputSessionLike, "takeOutputBytes">,
  raw: unknown,
): unknown {
  if (
    raw !== null &&
    typeof raw === "object" &&
    "bytes" in raw &&
    typeof (raw as { bytes?: unknown }).bytes === "number"
  ) {
    return session.takeOutputBytes((raw as { bytes: number }).bytes);
  }
  return raw;
}

/** Run byte-output commands that may suspend on ABI 20 font Pull before returning a slot. */
export function tryExecuteByteOutput(
  sessionId: number,
  session: ByteOutputSessionLike,
  command: Record<string, unknown> & { readonly operation: string },
):
  | { readonly handled: false }
  | { readonly handled: true; readonly value: unknown } {
  if (!BYTE_OUTPUT_OPERATIONS.has(command.operation)) {
    return { handled: false };
  }
  const res = session.callWithPending(command);
  if (isFontPendingResult(res)) {
    let set = pendingByteOutputOps.get(sessionId);
    if (!set) {
      set = new Set();
      pendingByteOutputOps.set(sessionId, set);
    }
    set.add(res.pending.operationId);
    return { handled: true, value: res };
  }
  return { handled: true, value: unwrapBytesSlot(session, res) };
}

/** Unwrap `{ bytes: slot }` returned after resuming a suspended byte-output operation. */
export function finalizeResumedByteOutput(
  sessionId: number,
  operationId: number,
  session: Pick<ByteOutputSessionLike, "takeOutputBytes">,
  res: unknown,
): unknown {
  if (isFontPendingResult(res)) return res;
  const set = pendingByteOutputOps.get(sessionId);
  if (set?.delete(operationId)) {
    return unwrapBytesSlot(session, res);
  }
  return res;
}

/** Clear any pending byte-output tracking when a Node worker session closes. */
export function clearPendingByteOutputs(sessionId: number): void {
  pendingByteOutputOps.delete(sessionId);
}

/**
 * Coordinates Node SDK font catalog registration and ABI 20 Pull transport
 * against a `node:worker_threads` slot via control-channel bypass RPCs.
 */
export class NodeFontPullController {
  readonly hub: FontHub;
  private readonly manifestFiles = new Map<string, FontManifestFile>();
  private readonly canonicalToSourceId = new Map<string, string>();
  private readonly fontPolicy: FontPolicyControlRequest | undefined;
  private readonly useDefaultBundled: boolean;
  private readonly systemFontsOpt: boolean | SystemFontsOptions | undefined;
  private readonly woff2Decoder: Woff2Decoder | undefined;
  private initialized = false;

  constructor(options: NodeFontOptions = {}) {
    this.woff2Decoder = options.woff2Decoder;
    this.hub = new FontHub({
      budget: {
        ...DEFAULT_NODE_FONT_BUDGET,
        ...options.fontBudget,
      },
      ...(options.fontCache !== undefined ? { cache: options.fontCache } : {}),
      ...(options.woff2Decoder !== undefined
        ? { woff2Decoder: options.woff2Decoder }
        : {}),
    });
    this.fontPolicy = options.fontPolicy;
    this.systemFontsOpt = options.systemFonts;
    if (options.fontSources && options.fontSources.length > 0) {
      this.useDefaultBundled = false;
      for (const source of options.fontSources) {
        this.hub.registerSource(source);
      }
    } else {
      this.useDefaultBundled = true;
    }
    if (this.systemFontsOpt === true) {
      this.hub.registerSource(systemFonts());
    } else if (typeof this.systemFontsOpt === "object") {
      this.hub.registerSource(systemFonts(this.systemFontsOpt));
    }
  }

  private async ensureSourcesRegistered(): Promise<void> {
    if (this.initialized) return;
    if (this.useDefaultBundled) {
      const { dir } = await loadBundledFontsManifest();
      if (!this.hub.getSource("bundled-core")) {
        this.hub.registerSource(
          localFontPack({
            id: "bundled-core",
            dir,
            ...(this.woff2Decoder !== undefined
              ? { woff2Decoder: this.woff2Decoder }
              : {}),
          }),
        );
      }
    }
    this.initialized = true;
  }

  private indexManifest(sourceKey: string, manifestJson: string): void {
    const manifest = parseFontManifestV1(manifestJson, {
      maxCatalogFaces: this.hub.budget.maxCatalogFaces,
    });
    for (const file of manifest.files) {
      this.manifestFiles.set(manifestFileKey(sourceKey, file.fileId), file);
    }
  }

  async registerCatalogs(
    slot: WorkerSlot,
    sessionId: number,
    signal?: AbortSignal,
  ): Promise<void> {
    await this.ensureSourcesRegistered();
    this.manifestFiles.clear();
    this.canonicalToSourceId.clear();
    for (const source of this.hub.listSources()) {
      signal?.throwIfAborted();
      const manifestJson = await this.hub.loadManifest(source.id, signal);
      const reply = await rpc<unknown>(
        slot,
        {
          action: "setFontCatalog",
          sessionId,
          sourceKey: source.id,
          sourceKind: source.kind,
          manifestJson,
        },
        { signal },
      );
      const canonicalKey =
        reply !== null &&
        typeof reply === "object" &&
        "sourceKey" in reply &&
        typeof (reply as { sourceKey?: unknown }).sourceKey === "string"
          ? (reply as { sourceKey: string }).sourceKey
          : source.id;
      this.canonicalToSourceId.set(canonicalKey, source.id);
      this.indexManifest(canonicalKey, manifestJson);
    }
    if (this.fontPolicy) {
      await rpc(
        slot,
        {
          action: "setFontPolicy",
          sessionId,
          policy: this.fontPolicy,
        },
        { signal },
      );
    }
  }

  private async fetchOne(
    req: FontPendingRequestItem,
    signal?: AbortSignal,
  ): Promise<
    | { readonly status: "supplied"; readonly bytes: Uint8Array }
    | { readonly status: "unavailable"; readonly reason: string }
  > {
    const sourceId =
      this.canonicalToSourceId.get(req.sourceKey) ?? req.sourceKey;
    const meta = this.manifestFiles.get(
      manifestFileKey(req.sourceKey, req.fileId),
    );
    if (meta?.format === "woff2" && !this.hub.woff2Decoder) {
      return {
        status: "unavailable",
        reason: "woff2-decoder-unavailable",
      };
    }
    let bytes: Uint8Array;
    if (req.offset !== null && req.length !== null) {
      const etag = meta?.fileSha256 ?? req.sfntKey ?? "";
      bytes = await this.hub.fetchRange(
        sourceId,
        req.fileId,
        req.offset,
        req.length,
        etag,
        signal,
      );
    } else {
      bytes = await this.hub.fetchFile(sourceId, req.fileId, {
        signal,
        ...(meta ? { estimatedBytes: meta.bytes } : {}),
        ...(meta ? { cacheKey: `${sourceId}:${meta.fileSha256}` } : {}),
      });
    }
    if (hasWoff2Magic(bytes)) {
      if (!this.hub.woff2Decoder) {
        return {
          status: "unavailable",
          reason: "woff2-decoder-unavailable",
        };
      }
      const decoded = await this.hub.woff2Decoder.decode(
        bytes,
        this.hub.budget.maxDecompressedWoff2Bytes,
        signal,
      );
      if (
        decoded.byteLength === 0 ||
        decoded.byteLength > this.hub.budget.maxDecompressedWoff2Bytes
      ) {
        return { status: "unavailable", reason: "font-budget-exceeded" };
      }
      bytes = decoded;
    }
    if (bytes.byteLength > this.hub.budget.maxSingleFileBytes) {
      return { status: "unavailable", reason: "font-budget-exceeded" };
    }
    const copy = new Uint8Array(bytes.byteLength);
    copy.set(bytes);
    return { status: "supplied", bytes: copy };
  }

  private async supplyPending(
    slot: WorkerSlot,
    sessionId: number,
    pending: FontPendingEnvelope,
    signal?: AbortSignal,
  ): Promise<void> {
    for (const req of pending.requests) {
      let fetched:
        | { readonly status: "supplied"; readonly bytes: Uint8Array }
        | { readonly status: "unavailable"; readonly reason: string };
      try {
        fetched = await this.fetchOne(req, signal);
      } catch (error) {
        if (isAbortLike(error, signal)) {
          await rpc(slot, {
            action: "cancelFontOperation",
            sessionId,
            operationId: pending.operationId,
          }).catch(() => undefined);
          throw error;
        }
        fetched = {
          status: "unavailable",
          reason: error instanceof Error ? error.message : "font-fetch-failed",
        };
      }
      await rpc(
        slot,
        {
          action: "supplyFontResource",
          sessionId,
          operationId: pending.operationId,
          requestId: req.requestId,
          status: fetched.status,
          ...(fetched.status === "supplied"
            ? { bytes: fetched.bytes }
            : { reason: fetched.reason }),
        },
        { signal },
      );
    }
  }

  async drivePending(
    slot: WorkerSlot,
    sessionId: number,
    initial: FontPendingEnvelope,
    resumeFn: (operationId: number) => Promise<unknown>,
    signal?: AbortSignal,
  ): Promise<unknown> {
    const rounds: Record<FontCommitPhase, number> = {
      "pre-commit": 0,
      "post-commit-view": 0,
    };
    let current = initial;
    for (;;) {
      rounds[current.commitPhase] += 1;
      if (
        rounds[current.commitPhase] > this.hub.budget.maxFetchRoundsPerStage
      ) {
        await rpc(slot, {
          action: "cancelFontOperation",
          sessionId,
          operationId: current.operationId,
        }).catch(() => undefined);
        throw new DocumentError(
          "font-budget-exceeded",
          `Font pull exceeded maxFetchRoundsPerStage (${this.hub.budget.maxFetchRoundsPerStage}) in ${current.commitPhase}`,
          "font",
          -1,
          "font",
        );
      }
      await this.supplyPending(slot, sessionId, current, signal);
      const next = await resumeFn(current.operationId);
      if (!isFontPendingResult(next)) {
        return next;
      }
      current = next.pending;
    }
  }

  /** Run an RPC that may return `{ pending }`, supplying fonts via control bypass and retrying. */
  async runWithPendingRetry<T>(
    slot: WorkerSlot,
    sessionId: number,
    invoke: () => Promise<unknown>,
    onFontLoaded: () => void,
    signal?: AbortSignal,
  ): Promise<T> {
    const maxRounds = this.hub.budget.maxFetchRoundsPerStage;
    for (let round = 0; round <= maxRounds; round += 1) {
      const reply = await invoke();
      if (!isFontPendingResult(reply)) {
        return reply as T;
      }
      onFontLoaded();
      await this.drivePending(
        slot,
        sessionId,
        reply.pending,
        (operationId) =>
          rpc(
            slot,
            { action: "cancelFontOperation", sessionId, operationId },
            { signal },
          ),
        signal,
      );
    }
    throw new DocumentError(
      "font-budget-exceeded",
      "Render exceeded maxFetchRoundsPerStage while loading fonts",
      "font",
      -1,
      "font",
    );
  }
}

import {
  FontHub,
  bundledCoreFonts,
  createBrowserFontCache,
  parseFontManifestV1,
  type FontBudgetConfig,
  type FontCache,
  type FontManifestFile,
  type FontSource,
  type Woff2Decoder,
} from "@wasmoffice/fonts";
import {
  DocumentError,
  isFontPendingResult,
  type FontCommitPhase,
  type FontPendingEnvelope,
  type FontPendingRequestItem,
  type FontPolicyControlRequest,
} from "@wasmoffice/wasm/abi/session";
import type { SetFontCatalogControl, WorkerControl } from "./protocol.js";

export interface FontControlOptions {
  readonly fontSources?: readonly FontSource[] | undefined;
  readonly fontHub?: FontHub | undefined;
  readonly fontPolicy?: FontPolicyControlRequest | undefined;
  readonly fontBudget?: Partial<FontBudgetConfig> | undefined;
  readonly fontCache?: FontCache | undefined;
  readonly woff2Decoder?: Woff2Decoder | undefined;
  readonly fontsManifestUrl?: string | URL | undefined;
  readonly bundledFontsManifestSha256?: string | undefined;
}

export type FontControlSender = (
  control: WorkerControl,
  transfer?: Transferable[],
  signal?: AbortSignal,
) => Promise<unknown>;

export type FontResumeSender = (
  operationId: number,
  commitPhase: FontCommitPhase,
) => Promise<unknown>;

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

function toTransferCopy(bytes: Uint8Array): Uint8Array {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  return copy;
}

/**
 * Coordinates `@wasmoffice/fonts` catalog registration and the ABI 20 Pull loop
 * (`pending -> FontHub.fetch -> supplyFontResource -> resumeFontOperation`).
 */
export class FontPullController {
  readonly hub: FontHub;
  private readonly manifestFiles = new Map<string, FontManifestFile>();
  private readonly canonicalToSourceId = new Map<string, string>();
  private readonly catalogFamiliesSet = new Set<string>();
  private readonly registeredCatalogs: SetFontCatalogControl[] = [];
  private policy: FontPolicyControlRequest | undefined;

  constructor(options: FontControlOptions = {}) {
    if (options.fontHub) {
      this.hub = options.fontHub;
    } else {
      const cache = options.fontCache ?? createBrowserFontCache();
      this.hub = new FontHub({
        ...(options.fontBudget !== undefined
          ? { budget: options.fontBudget }
          : {}),
        cache,
        ...(options.woff2Decoder !== undefined
          ? { woff2Decoder: options.woff2Decoder }
          : {}),
      });
      if (options.fontSources !== undefined) {
        for (const source of options.fontSources) {
          this.hub.registerSource(source);
        }
      } else if (options.fontsManifestUrl !== undefined) {
        this.hub.registerSource(
          bundledCoreFonts({
            manifestUrl: options.fontsManifestUrl,
            ...(options.bundledFontsManifestSha256 !== undefined
              ? { trustedManifestSha256: options.bundledFontsManifestSha256 }
              : {}),
            cache,
            ...(options.woff2Decoder !== undefined
              ? { woff2Decoder: options.woff2Decoder }
              : {}),
          }),
        );
      }
    }
    this.policy = options.fontPolicy;
  }

  get catalogs(): readonly SetFontCatalogControl[] {
    return this.registeredCatalogs;
  }

  get families(): readonly string[] {
    return [...this.catalogFamiliesSet];
  }

  get fontPolicy(): FontPolicyControlRequest | undefined {
    return this.policy;
  }

  private indexManifest(sourceKey: string, manifestJson: string): void {
    const manifest = parseFontManifestV1(manifestJson, {
      maxCatalogFaces: this.hub.budget.maxCatalogFaces,
    });
    for (const file of manifest.files) {
      this.manifestFiles.set(manifestFileKey(sourceKey, file.fileId), file);
    }
    for (const face of manifest.faces) {
      for (const name of face.families) {
        if (name) this.catalogFamiliesSet.add(name);
      }
      for (const name of face.metricEquivalents ?? []) {
        if (name) this.catalogFamiliesSet.add(name);
      }
    }
  }

  async registerAll(
    sendControl: FontControlSender,
    signal?: AbortSignal,
  ): Promise<void> {
    this.registeredCatalogs.length = 0;
    this.manifestFiles.clear();
    this.canonicalToSourceId.clear();
    this.catalogFamiliesSet.clear();
    for (const source of this.hub.listSources()) {
      signal?.throwIfAborted();
      const manifestJson = await this.hub.loadManifest(source.id, signal);
      const control: SetFontCatalogControl = {
        operation: "setFontCatalog",
        sourceKey: source.id,
        kind: source.kind,
        manifestJson,
      };
      const reply = await sendControl(control, [], signal);
      const canonicalKey =
        reply !== null &&
        typeof reply === "object" &&
        "sourceKey" in reply &&
        typeof (reply as { sourceKey?: unknown }).sourceKey === "string"
          ? (reply as { sourceKey: string }).sourceKey
          : source.id;
      this.canonicalToSourceId.set(canonicalKey, source.id);
      this.indexManifest(canonicalKey, manifestJson);
      this.registeredCatalogs.push(control);
    }
    if (this.policy) {
      await sendControl(
        { operation: "setFontPolicy", ...this.policy },
        [],
        signal,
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
        return {
          status: "unavailable",
          reason: "font-budget-exceeded",
        };
      }
      bytes = decoded;
    }
    if (bytes.byteLength > this.hub.budget.maxSingleFileBytes) {
      return { status: "unavailable", reason: "font-budget-exceeded" };
    }
    return { status: "supplied", bytes: toTransferCopy(bytes) };
  }

  /**
   * Drive a suspended Pull operation until a concrete value is returned, respecting
   * `maxFetchRoundsPerStage` and cancelling cleanly on abort or budget exhaustion.
   */
  async drivePending(
    initial: FontPendingEnvelope,
    sendControl: FontControlSender,
    sendResume: FontResumeSender,
    signal?: AbortSignal,
  ): Promise<unknown> {
    const rounds: Record<FontCommitPhase, number> = {
      "pre-commit": 0,
      "post-commit-view": 0,
    };
    const unavailableInDrive = new Map<
      string,
      { readonly file: string; readonly reason: string }
    >();
    let current = initial;
    for (;;) {
      rounds[current.commitPhase] += 1;
      if (
        rounds[current.commitPhase] > this.hub.budget.maxFetchRoundsPerStage
      ) {
        await sendControl({
          operation: "cancelFontOperation",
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

      if (signal?.aborted) {
        await sendControl({
          operation: "cancelFontOperation",
          operationId: current.operationId,
        }).catch(() => undefined);
        throw signal.reason;
      }

      for (const req of current.requests) {
        let fetched:
          | { readonly status: "supplied"; readonly bytes: Uint8Array }
          | { readonly status: "unavailable"; readonly reason: string };
        try {
          fetched = await this.fetchOne(req, signal);
        } catch (error) {
          if (isAbortLike(error, signal)) {
            await sendControl({
              operation: "cancelFontOperation",
              operationId: current.operationId,
            }).catch(() => undefined);
            throw error;
          }
          fetched = {
            status: "unavailable",
            reason:
              error instanceof Error ? error.message : "font-fetch-failed",
          };
        }
        if (fetched.status === "supplied") {
          const transfer: Transferable[] =
            fetched.bytes.buffer instanceof ArrayBuffer
              ? [fetched.bytes.buffer]
              : [];
          await sendControl(
            {
              operation: "supplyFontResource",
              operationId: current.operationId,
              requestId: req.requestId,
              status: "supplied",
              bytes: fetched.bytes,
            },
            transfer,
            signal,
          );
        } else {
          const key = manifestFileKey(req.sourceKey, req.fileId);
          const meta = this.manifestFiles.get(key);
          unavailableInDrive.set(key, {
            file: meta?.file ?? req.fileId,
            reason: fetched.reason,
          });
          await sendControl(
            {
              operation: "supplyFontResource",
              operationId: current.operationId,
              requestId: req.requestId,
              status: "unavailable",
              reason: fetched.reason,
            },
            [],
            signal,
          );
        }
      }

      let resumed: unknown;
      try {
        resumed = await sendResume(current.operationId, current.commitPhase);
      } catch (error) {
        if (
          error instanceof DocumentError &&
          (error.code === "pull-cycle-detected" ||
            error.code === "missing-font") &&
          unavailableInDrive.size > 0
        ) {
          const first = unavailableInDrive.values().next().value!;
          throw new DocumentError(
            "font",
            `Cannot load preview font ${first.file}: ${first.reason}`,
            "font",
            -1,
            "font",
          );
        }
        throw error;
      }
      if (!isFontPendingResult(resumed)) {
        return resumed;
      }
      if (
        resumed.pending.requests.length > 0 &&
        resumed.pending.requests.every((req) =>
          unavailableInDrive.has(manifestFileKey(req.sourceKey, req.fileId)),
        )
      ) {
        await sendControl({
          operation: "cancelFontOperation",
          operationId: resumed.pending.operationId,
        }).catch(() => undefined);
        const firstReq = resumed.pending.requests[0]!;
        const first = unavailableInDrive.get(
          manifestFileKey(firstReq.sourceKey, firstReq.fileId),
        )!;
        throw new DocumentError(
          "font",
          `Cannot load preview font ${first.file}: ${first.reason}`,
          "font",
          -1,
          "font",
        );
      }
      current = resumed.pending;
    }
  }
}

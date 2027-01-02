import type {
  FaultHookKind,
  OverlayBox,
  PresentationTelemetry,
  VelloApplyOutcome,
  VelloBackendKind,
  VelloCanvasHostOptions,
  WasmRasterModule,
  WasmVelloWebHostInstance,
  WoscResourceKind,
  WoscResourceRef,
} from "./types.js";

export const DEFAULT_PROBE_MEDIAN_LIMIT_MS = 50;

const MAX_DIMENSION_U16 = 65_535;
const MAX_U32 = 4_294_967_295;
const UNSIGNED_DECIMAL_RE = /^[0-9]+$/;
const MAX_U64 = 18446744073709551615n;

function nowMs(): number {
  if (
    typeof globalThis.performance !== "undefined" &&
    typeof globalThis.performance.now === "function"
  ) {
    return globalThis.performance.now();
  }
  return Date.now();
}

function assertDimensionU16(name: string, value: number): void {
  if (!Number.isInteger(value) || value <= 0 || value > MAX_DIMENSION_U16) {
    throw new RangeError(
      `${name} must be an integer in 1..${MAX_DIMENSION_U16}, got ${value}`,
    );
  }
}

function assertU32(name: string, value: number): void {
  if (!Number.isInteger(value) || value < 0 || value > MAX_U32) {
    throw new RangeError(
      `${name} must be an integer in 0..${MAX_U32}, got ${value}`,
    );
  }
}

function assertU64(name: string, value: bigint): void {
  if (typeof value !== "bigint" || value < 0n || value > MAX_U64) {
    throw new RangeError(`${name} must be a bigint in 0..${MAX_U64}`);
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function readNumberField(
  obj: Record<string, unknown>,
  key: string,
  context: string,
): number {
  const val = obj[key];
  if (typeof val !== "number" || !Number.isFinite(val)) {
    throw new Error(`Invalid ${context}.${key}: expected finite number`);
  }
  return val;
}

function readBigIntField(
  obj: Record<string, unknown>,
  key: string,
  context: string,
): bigint {
  const val = obj[key];
  if (typeof val !== "string" || !UNSIGNED_DECIMAL_RE.test(val)) {
    throw new Error(
      `Invalid ${context}.${key}: expected unsigned decimal string`,
    );
  }
  const parsed = BigInt(val);
  if (parsed < 0n || parsed > MAX_U64) {
    throw new Error(`Invalid ${context}.${key}: u64 out of range`);
  }
  return parsed;
}

function readBooleanField(
  obj: Record<string, unknown>,
  key: string,
  context: string,
): boolean {
  const val = obj[key];
  if (typeof val !== "boolean") {
    throw new Error(`Invalid ${context}.${key}: expected boolean`);
  }
  return val;
}

function readStringField(
  obj: Record<string, unknown>,
  key: string,
  context: string,
): string {
  const val = obj[key];
  if (typeof val !== "string") {
    throw new Error(`Invalid ${context}.${key}: expected string`);
  }
  return val;
}

function parseBackendKind(value: unknown, context: string): VelloBackendKind {
  if (value === "webgl2" || value === "cpu") {
    return value;
  }
  throw new Error(`Invalid ${context}: expected "webgl2" or "cpu"`);
}

function parseResourceKind(value: unknown): WoscResourceKind {
  if (value === "FontFace" || value === "GlyphOutline" || value === "Image") {
    return value;
  }
  throw new Error("Invalid WOSC ResourceRef.kind");
}

function parseResourceRef(value: unknown): WoscResourceRef {
  if (!isRecord(value)) {
    throw new Error("Invalid WOSC ResourceRef: expected object");
  }
  return {
    id: readBigIntField(value, "id", "ResourceRef"),
    version: readBigIntField(value, "version", "ResourceRef"),
    kind: parseResourceKind(value["kind"]),
  };
}

type StagedFrameOutcome =
  | {
      readonly status: "Staged";
      readonly generation: bigint;
      readonly docVersion: bigint;
      readonly residentNodes: number;
      readonly dirtyTiles: number;
      readonly totalTiles: number;
      readonly redrawnPixels: number;
      readonly gpuRedrawnPixels: number;
      readonly copiedBytes: number;
      readonly prepareVisitedNodes: number;
      readonly dirtySortedNodes: number;
      readonly rasterVisitedNodes: number;
      readonly visitedNodes: number;
      readonly sortedNodes: number;
      readonly overlayOnly: boolean;
      readonly peakMaskBytes: number;
      readonly peakAllocBytes: number;
      readonly backend: VelloBackendKind;
    }
  | Exclude<VelloApplyOutcome, { readonly status: "Applied" }>;

function parseNonAppliedOutcome(
  parsed: Record<string, unknown>,
  status: string,
): Exclude<VelloApplyOutcome, { readonly status: "Applied" }> {
  switch (status) {
    case "NeedResync":
      return {
        status: "NeedResync",
        expectedBase: readBigIntField(parsed, "expected_base", "NeedResync"),
        gotBase: readBigIntField(parsed, "got_base", "NeedResync"),
      };
    case "WaitingForResource": {
      const missingRaw = parsed["missing"];
      if (!Array.isArray(missingRaw)) {
        throw new Error("Invalid WaitingForResource.missing: expected array");
      }
      return {
        status: "WaitingForResource",
        missing: missingRaw.map(parseResourceRef),
      };
    }
    case "Rejected":
      return {
        status: "Rejected",
        reason: readStringField(parsed, "reason", "Rejected"),
      };
    case "Fault":
      return {
        status: "Fault",
        reason: readStringField(parsed, "reason", "Fault"),
      };
    case "StaleEpoch":
      return {
        status: "StaleEpoch",
        expectedEpoch: readNumberField(parsed, "expected_epoch", "StaleEpoch"),
        gotEpoch: readNumberField(parsed, "got_epoch", "StaleEpoch"),
      };
    case "Paused":
      return {
        status: "Paused",
        deviceEpoch: readNumberField(parsed, "device_epoch", "Paused"),
      };
    default:
      throw new Error(`Unknown apply_wosc_frame status: ${status}`);
  }
}

function parseJsonObject(
  rawJson: string,
  context: string,
): Record<string, unknown> {
  let parsed: unknown;
  try {
    parsed = JSON.parse(rawJson);
  } catch (err) {
    const detail = err instanceof Error ? err.message : String(err);
    throw new Error(`Failed to parse ${context} response: ${detail}`);
  }
  if (!isRecord(parsed)) {
    throw new Error(`Invalid ${context} response: expected JSON object`);
  }
  return parsed;
}

function parseFrameMetrics(parsed: Record<string, unknown>, context: string) {
  return {
    generation: readBigIntField(parsed, "generation", context),
    docVersion: readBigIntField(parsed, "doc_version", context),
    residentNodes: readNumberField(parsed, "resident_nodes", context),
    dirtyTiles: readNumberField(parsed, "dirty_tiles", context),
    totalTiles: readNumberField(parsed, "total_tiles", context),
    redrawnPixels: readNumberField(parsed, "redrawn_pixels", context),
    gpuRedrawnPixels: readNumberField(parsed, "gpu_redrawn_pixels", context),
    copiedBytes: readNumberField(parsed, "copied_bytes", context),
    prepareVisitedNodes: readNumberField(
      parsed,
      "prepare_visited_nodes",
      context,
    ),
    dirtySortedNodes: readNumberField(parsed, "dirty_sorted_nodes", context),
    rasterVisitedNodes: readNumberField(
      parsed,
      "raster_visited_nodes",
      context,
    ),
    visitedNodes: readNumberField(parsed, "visited_nodes", context),
    sortedNodes: readNumberField(parsed, "sorted_nodes", context),
    overlayOnly: readBooleanField(parsed, "overlay_only", context),
    peakMaskBytes: readNumberField(parsed, "peak_mask_bytes", context),
    peakAllocBytes: readNumberField(parsed, "peak_alloc_bytes", context),
    backend: parseBackendKind(parsed["backend"], `${context}.backend`),
  };
}

function parseStageOutcome(rawJson: string): StagedFrameOutcome {
  const parsed = parseJsonObject(rawJson, "stage_wosc_frame");
  const status = readStringField(parsed, "status", "outcome");
  if (status === "Staged") {
    return { status: "Staged", ...parseFrameMetrics(parsed, "Staged") };
  }
  return parseNonAppliedOutcome(parsed, status);
}

function parsePublishOutcome(
  rawJson: string,
):
  | { readonly status: "Published" }
  | { readonly status: "Fault"; readonly reason: string } {
  const parsed = parseJsonObject(rawJson, "publish_staged_webgl2");
  const status = readStringField(parsed, "status", "publish_staged_webgl2");
  if (status === "Published") {
    return { status: "Published" };
  }
  if (status === "Fault") {
    return {
      status: "Fault",
      reason: readStringField(parsed, "reason", "Fault"),
    };
  }
  throw new Error(`Unknown publish_staged_webgl2 status: ${status}`);
}

function parseApplyOutcome(rawJson: string): VelloApplyOutcome {
  const parsed = parseJsonObject(rawJson, "apply_wosc_frame");
  const status = readStringField(parsed, "status", "outcome");
  if (status === "Applied") {
    return { status: "Applied", ...parseFrameMetrics(parsed, "Applied") };
  }
  return parseNonAppliedOutcome(parsed, status);
}

function disposeAndFreeHost(host: WasmVelloWebHostInstance): void {
  try {
    host.dispose();
  } finally {
    host.free();
  }
}

function copyPreservedCanvasAttributes(
  source: HTMLCanvasElement,
  target: HTMLCanvasElement,
): void {
  const attrs = source.attributes;
  for (let i = 0; i < attrs.length; i += 1) {
    const attr = attrs.item(i);
    if (attr === null) {
      continue;
    }
    const name = attr.name;
    if (
      name === "role" ||
      name === "tabindex" ||
      name.startsWith("aria-") ||
      name.startsWith("data-")
    ) {
      target.setAttribute(name, attr.value);
    }
  }
}

function loseProbeContext(canvas: HTMLCanvasElement): void {
  try {
    const gl = canvas.getContext("webgl2");
    if (gl !== null) {
      gl.getExtension("WEBGL_lose_context")?.loseContext();
    }
  } catch {
    // Ignore cleanup errors on already-lost or detached probe canvases.
  }
}

let webGl2ProbeCache = new WeakMap<
  WasmRasterModule,
  Map<string, VelloBackendKind>
>();

/**
 * Clears cached WebGL2 probe decisions (for all modules or a single Wasm module).
 */
export function resetWebGl2ProbeCache(wasmModule?: WasmRasterModule): void {
  if (wasmModule !== undefined) {
    webGl2ProbeCache.delete(wasmModule);
  } else {
    webGl2ProbeCache = new WeakMap<
      WasmRasterModule,
      Map<string, VelloBackendKind>
    >();
  }
}

/**
 * Probes WebGL2 usability on a detached canvas via `probe_webgl2_canvas` (zero
 * smoke frames) and caches the decision per Wasm module until
 * `webglcontextlost` or `resetWebGl2ProbeCache()`.
 * Returns `"cpu"` when `probe_webgl2_canvas` is absent, returns `false`, or throws.
 */
export function probeWebGl2Capability(
  wasmModule: WasmRasterModule,
  width: number,
  height: number,
  _probeMedianLimitMs: number = DEFAULT_PROBE_MEDIAN_LIMIT_MS,
): VelloBackendKind {
  assertDimensionU16("width", width);
  assertDimensionU16("height", height);
  if (
    typeof document === "undefined" ||
    typeof document.createElement !== "function"
  ) {
    return "cpu";
  }

  const probeCanvasFn = wasmModule.VelloWebHost.probe_webgl2_canvas;
  const cacheKey = "probe_webgl2_canvas";

  let moduleCache = webGl2ProbeCache.get(wasmModule);
  const cached = moduleCache?.get(cacheKey);
  if (cached !== undefined) {
    return cached;
  }

  let result: VelloBackendKind = "cpu";
  if (typeof probeCanvasFn === "function") {
    const probeCanvas = document.createElement("canvas");
    probeCanvas.width = width;
    probeCanvas.height = height;
    try {
      result = probeCanvasFn.call(
        wasmModule.VelloWebHost,
        probeCanvas,
        width,
        height,
      )
        ? "webgl2"
        : "cpu";
    } catch {
      result = "cpu";
    } finally {
      loseProbeContext(probeCanvas);
    }
  }

  if (moduleCache === undefined) {
    moduleCache = new Map<string, VelloBackendKind>();
    webGl2ProbeCache.set(wasmModule, moduleCache);
  }
  moduleCache.set(cacheKey, result);
  return result;
}

export class VelloCanvasHost {
  private readonly wasmModule: WasmRasterModule;
  private readonly overlayCanvas: HTMLCanvasElement | null;
  private readonly overlayCtx2d: CanvasRenderingContext2D | null;
  private readonly onDeviceLost: ((epoch: number) => void) | undefined;
  private readonly contextLostListener: (event: Event) => void;
  private readonly registeredFonts = new Map<
    string,
    { faceId: bigint; faceVersion: bigint; ttfBytes: Uint8Array }
  >();

  private width: number;
  private height: number;
  private assetBudget: {
    maxImageBytes: number;
    maxGlyphEntries: number;
  } | null = null;
  private canvas: HTMLCanvasElement;
  private ctx2d: CanvasRenderingContext2D | null;
  private wasmHost: WasmVelloWebHostInstance;
  private activeBackend: VelloBackendKind;
  private listenerAttached = false;

  private firstFrameMs: number | null = null;
  private lastCommitMs = 0;
  private bitmapCopyBytes = 0;
  private copiedBytes = 0;
  private prepareVisitedNodes = 0;
  private dirtySortedNodes = 0;
  private rasterVisitedNodes = 0;
  private visitedNodes = 0;
  private sortedNodes = 0;
  private gpuRedrawnPixels = 0;
  private peakMaskBytes = 0;
  private peakAllocBytes = 0;
  private overlayRedraws = 0;
  private contentRedraws = 0;

  private lastPresentedGeneration = 0n;
  private lastPresentedDocVersion = 0n;
  private lastResidentNodes = 0;
  private lastDeviceEpoch = 0;
  private lastPaused = false;
  private disposed = false;

  private constructor(
    options: VelloCanvasHostOptions,
    wasmHost: WasmVelloWebHostInstance,
    activeBackend: VelloBackendKind,
    ctx2d: CanvasRenderingContext2D | null,
  ) {
    this.wasmModule = options.wasmModule;
    this.width = options.width;
    this.height = options.height;
    this.canvas = options.canvas;
    this.overlayCanvas = options.overlayCanvas ?? null;
    this.overlayCtx2d =
      this.overlayCanvas !== null ? this.overlayCanvas.getContext("2d") : null;
    this.onDeviceLost = options.onDeviceLost;
    this.wasmHost = wasmHost;
    this.activeBackend = activeBackend;
    this.ctx2d = ctx2d;

    this.contextLostListener = (event: Event) => {
      event.preventDefault();
      if (!this.disposed) {
        this.handleDeviceLost();
      }
    };

    if (this.activeBackend === "webgl2") {
      this.attachContextLostListener(this.canvas);
    }
    this.syncCachedHostState();
  }

  static async create(
    options: VelloCanvasHostOptions,
  ): Promise<VelloCanvasHost> {
    assertDimensionU16("width", options.width);
    assertDimensionU16("height", options.height);

    options.canvas.width = options.width;
    options.canvas.height = options.height;
    if (options.overlayCanvas !== undefined) {
      options.overlayCanvas.width = options.width;
      options.overlayCanvas.height = options.height;
    }

    const selected =
      options.forceBackend ??
      probeWebGl2Capability(
        options.wasmModule,
        options.width,
        options.height,
        options.probeMedianLimitMs ?? DEFAULT_PROBE_MEDIAN_LIMIT_MS,
      );

    let activeBackend: VelloBackendKind = selected;
    let wasmHost: WasmVelloWebHostInstance;
    let ctx2d: CanvasRenderingContext2D | null = null;

    if (selected === "webgl2") {
      try {
        wasmHost = options.wasmModule.VelloWebHost.new_webgl2(
          options.canvas,
          options.width,
          options.height,
        );
      } catch {
        activeBackend = "cpu";
        wasmHost = options.wasmModule.VelloWebHost.new_cpu(
          options.width,
          options.height,
        );
        ctx2d = options.canvas.getContext("2d");
      }
    } else {
      wasmHost = options.wasmModule.VelloWebHost.new_cpu(
        options.width,
        options.height,
      );
      ctx2d = options.canvas.getContext("2d");
    }

    return new VelloCanvasHost(options, wasmHost, activeBackend, ctx2d);
  }

  get canvasElement(): HTMLCanvasElement {
    return this.canvas;
  }

  private assertAlive(): void {
    if (this.disposed) {
      throw new Error("VelloCanvasHost is disposed");
    }
  }

  private deviceEpoch(): number {
    return this.wasmHost.device_epoch() >>> 0;
  }

  private syncCachedHostState(): void {
    this.lastPresentedGeneration = this.wasmHost.presented_generation();
    this.lastPresentedDocVersion = this.wasmHost.presented_doc_version();
    this.lastResidentNodes = this.wasmHost.resident_nodes();
    this.lastDeviceEpoch = this.deviceEpoch();
    this.lastPaused = this.wasmHost.is_paused();
  }

  private attachContextLostListener(target: HTMLCanvasElement): void {
    if (this.listenerAttached) {
      return;
    }
    target.addEventListener("webglcontextlost", this.contextLostListener);
    this.listenerAttached = true;
  }

  private detachContextLostListener(target: HTMLCanvasElement): void {
    if (!this.listenerAttached) {
      return;
    }
    target.removeEventListener("webglcontextlost", this.contextLostListener);
    this.listenerAttached = false;
  }

  private handleDeviceLost(): number {
    resetWebGl2ProbeCache(this.wasmModule);
    this.wasmHost.simulate_device_lost();
    this.syncCachedHostState();
    const epoch = this.lastDeviceEpoch;
    this.onDeviceLost?.(epoch);
    return epoch;
  }

  applyWoscFrame(
    frameBytes: Uint8Array,
    expectedEpoch?: number,
  ): VelloApplyOutcome {
    this.assertAlive();
    const currentEpoch = this.deviceEpoch();
    if (expectedEpoch !== undefined && expectedEpoch !== currentEpoch) {
      return {
        status: "StaleEpoch",
        expectedEpoch: currentEpoch,
        gotEpoch: expectedEpoch,
      };
    }

    const start = nowMs();
    const hostEpoch = this.wasmHost.device_epoch();
    const stagedRaw = this.wasmHost.stage_wosc_frame(frameBytes, hostEpoch);
    const staged = parseStageOutcome(stagedRaw);
    if (staged.status !== "Staged") {
      this.syncCachedHostState();
      return staged;
    }

    let copiedToCanvas = 0;
    let outcome: VelloApplyOutcome;
    try {
      if (this.activeBackend === "cpu") {
        if (this.ctx2d === null) {
          this.wasmHost.discard_staged_presentation();
          this.syncCachedHostState();
          return {
            status: "Fault",
            reason: "2D canvas context unavailable for CPU presentation",
          };
        }
        copiedToCanvas = this.wasmHost.present_staged_to_2d_context(this.ctx2d);
      } else {
        const pubOutcome = parsePublishOutcome(
          this.wasmHost.publish_staged_webgl2(),
        );
        if (pubOutcome.status === "Fault") {
          this.syncCachedHostState();
          return pubOutcome;
        }
      }
      const commitRaw = this.wasmHost.commit_staged_presentation(hostEpoch);
      outcome = parseApplyOutcome(commitRaw);
    } catch (err) {
      this.wasmHost.discard_staged_presentation();
      this.syncCachedHostState();
      throw err;
    }

    if (outcome.status === "Applied") {
      this.bitmapCopyBytes += copiedToCanvas;
      const elapsed = nowMs() - start;
      this.lastCommitMs = elapsed;
      if (this.firstFrameMs === null) {
        this.firstFrameMs = elapsed;
      }
      this.copiedBytes = outcome.copiedBytes;
      this.prepareVisitedNodes = outcome.prepareVisitedNodes;
      this.dirtySortedNodes = outcome.dirtySortedNodes;
      this.rasterVisitedNodes = outcome.rasterVisitedNodes;
      this.visitedNodes = outcome.visitedNodes;
      this.sortedNodes = outcome.sortedNodes;
      this.gpuRedrawnPixels = outcome.gpuRedrawnPixels;
      this.peakMaskBytes = Math.max(this.peakMaskBytes, outcome.peakMaskBytes);
      this.peakAllocBytes = Math.max(
        this.peakAllocBytes,
        outcome.peakAllocBytes,
      );
      if (!outcome.overlayOnly) {
        this.contentRedraws += 1;
      }
    }

    this.syncCachedHostState();
    return outcome;
  }

  updateOverlaysOnly(overlays: readonly OverlayBox[]): void {
    this.assertAlive();
    const ctx = this.overlayCtx2d;
    if (ctx === null) {
      return;
    }

    ctx.save();
    ctx.clearRect(0, 0, this.width, this.height);
    for (const box of overlays) {
      if (box.kind === "drag_guide" && box.w > 2 && box.h > 2) {
        ctx.strokeStyle = box.color;
        ctx.lineWidth = 1;
        ctx.strokeRect(box.x, box.y, box.w, box.h);
      } else {
        ctx.fillStyle = box.color;
        ctx.fillRect(box.x, box.y, box.w, box.h);
      }
    }
    ctx.restore();
    this.overlayRedraws += 1;
  }

  private replayRegisteredState(target: WasmVelloWebHostInstance): void {
    if (this.assetBudget !== null) {
      target.set_asset_budget(
        this.assetBudget.maxImageBytes,
        this.assetBudget.maxGlyphEntries,
      );
    }
    for (const font of this.registeredFonts.values()) {
      target.register_font_ttf(font.faceId, font.faceVersion, font.ttfBytes);
    }
  }

  /**
   * Resizes canvas backing buffers to `width` x `height` pixels and recreates
   * the raster host while preserving asset budget and registered font faces.
   */
  resize(width: number, height: number): VelloBackendKind {
    this.assertAlive();
    assertDimensionU16("width", width);
    assertDimensionU16("height", height);
    if (width === this.width && height === this.height) {
      return this.activeBackend;
    }

    const prevWidth = this.width;
    const prevHeight = this.height;
    this.canvas.width = width;
    this.canvas.height = height;
    if (this.overlayCanvas !== null) {
      this.overlayCanvas.width = width;
      this.overlayCanvas.height = height;
    }

    let nextBackend: VelloBackendKind = this.activeBackend;
    let nextHost: WasmVelloWebHostInstance;
    let nextCtx2d: CanvasRenderingContext2D | null = null;
    try {
      if (this.activeBackend === "webgl2") {
        try {
          nextHost = this.wasmModule.VelloWebHost.new_webgl2(
            this.canvas,
            width,
            height,
          );
        } catch {
          nextBackend = "cpu";
          nextHost = this.wasmModule.VelloWebHost.new_cpu(width, height);
          nextCtx2d = this.canvas.getContext("2d");
          if (nextCtx2d === null) {
            disposeAndFreeHost(nextHost);
            throw new Error(
              "WebGL2 resize failed and 2D context is unavailable",
            );
          }
        }
      } else {
        nextHost = this.wasmModule.VelloWebHost.new_cpu(width, height);
        nextCtx2d = this.ctx2d ?? this.canvas.getContext("2d");
      }
      try {
        this.replayRegisteredState(nextHost);
      } catch (err) {
        disposeAndFreeHost(nextHost);
        throw err;
      }
    } catch (err) {
      this.canvas.width = prevWidth;
      this.canvas.height = prevHeight;
      if (this.overlayCanvas !== null) {
        this.overlayCanvas.width = prevWidth;
        this.overlayCanvas.height = prevHeight;
      }
      throw err;
    }

    const oldHost = this.wasmHost;
    if (this.activeBackend === "webgl2" && nextBackend === "cpu") {
      this.detachContextLostListener(this.canvas);
    }
    this.width = width;
    this.height = height;
    this.wasmHost = nextHost;
    this.activeBackend = nextBackend;
    this.ctx2d = nextCtx2d;
    disposeAndFreeHost(oldHost);
    this.syncCachedHostState();
    return this.activeBackend;
  }

  registerFontTtf(
    faceId: bigint,
    faceVersion: bigint,
    ttfBytes: Uint8Array,
  ): void {
    this.assertAlive();
    assertU64("faceId", faceId);
    assertU64("faceVersion", faceVersion);
    this.wasmHost.register_font_ttf(faceId, faceVersion, ttfBytes);
    this.registeredFonts.set(`${faceId}:${faceVersion}`, {
      faceId,
      faceVersion,
      ttfBytes,
    });
  }

  registerImageRgba(
    imageId: bigint,
    imageVersion: bigint,
    width: number,
    height: number,
    rgba: Uint8Array,
  ): void {
    this.assertAlive();
    assertU64("imageId", imageId);
    assertU64("imageVersion", imageVersion);
    assertDimensionU16("image.width", width);
    assertDimensionU16("image.height", height);
    this.wasmHost.register_image_rgba(
      imageId,
      imageVersion,
      width,
      height,
      rgba,
    );
  }

  setAssetBudget(maxImageBytes: number, maxGlyphEntries: number): void {
    this.assertAlive();
    assertU32("maxImageBytes", maxImageBytes);
    assertU32("maxGlyphEntries", maxGlyphEntries);
    this.wasmHost.set_asset_budget(maxImageBytes, maxGlyphEntries);
    this.assetBudget = { maxImageBytes, maxGlyphEntries };
  }

  setFaultHook(kind: FaultHookKind, regionId: bigint = 0n): void {
    this.assertAlive();
    assertU64("regionId", regionId);
    const hookFn = this.wasmHost.set_fault_hook;
    if (typeof hookFn !== "function") {
      throw new Error(
        "setFaultHook requires a raster Wasm build compiled with test-hooks",
      );
    }
    hookFn.call(this.wasmHost, kind, regionId);
  }

  simulateDeviceLost(): number {
    this.assertAlive();
    return this.handleDeviceLost();
  }

  rebuildAfterDeviceLost(canvas?: HTMLCanvasElement): VelloBackendKind {
    this.assertAlive();
    const oldCanvas = this.canvas;
    const targetCanvas = canvas ?? oldCanvas;
    const canvasChanged = targetCanvas !== oldCanvas;
    if (canvasChanged) {
      targetCanvas.width = this.width;
      targetCanvas.height = this.height;
    }

    let webgl2Error: unknown;
    try {
      this.wasmHost.rebuild_webgl2(targetCanvas);
      if (canvasChanged) {
        this.detachContextLostListener(oldCanvas);
        this.canvas = targetCanvas;
      }
      this.activeBackend = "webgl2";
      this.ctx2d = null;
      this.attachContextLostListener(this.canvas);
      this.syncCachedHostState();
      return "webgl2";
    } catch (err) {
      webgl2Error = err;
    }

    let cpuError: unknown;
    let triedTarget2d = false;
    if (canvasChanged) {
      const ctx2d = targetCanvas.getContext("2d");
      if (ctx2d !== null) {
        triedTarget2d = true;
        try {
          const copied = this.wasmHost.rebuild_cpu(ctx2d);
          this.detachContextLostListener(oldCanvas);
          this.canvas = targetCanvas;
          this.ctx2d = ctx2d;
          this.activeBackend = "cpu";
          this.bitmapCopyBytes += copied;
          this.syncCachedHostState();
          return "cpu";
        } catch (err) {
          cpuError = err;
        }
      }
    }

    const parent = targetCanvas.parentNode ?? oldCanvas.parentNode;
    const mountedCanvas =
      targetCanvas.parentNode !== null ? targetCanvas : oldCanvas;
    if (!triedTarget2d) {
      if (
        parent !== null &&
        typeof document !== "undefined" &&
        typeof document.createElement === "function"
      ) {
        const replacement = document.createElement("canvas");
        replacement.width = this.width;
        replacement.height = this.height;
        if (mountedCanvas.className !== "") {
          replacement.className = mountedCanvas.className;
        }
        if (mountedCanvas.id !== "") {
          replacement.id = mountedCanvas.id;
        }
        if (mountedCanvas.style.cssText !== "") {
          replacement.style.cssText = mountedCanvas.style.cssText;
        }
        copyPreservedCanvasAttributes(mountedCanvas, replacement);

        const ctx2d = replacement.getContext("2d");
        if (ctx2d !== null) {
          try {
            const copied = this.wasmHost.rebuild_cpu(ctx2d);
            parent.replaceChild(replacement, mountedCanvas);
            this.detachContextLostListener(oldCanvas);
            this.canvas = replacement;
            this.ctx2d = ctx2d;
            this.activeBackend = "cpu";
            this.bitmapCopyBytes += copied;
            this.syncCachedHostState();
            return "cpu";
          } catch (err) {
            cpuError = err;
          }
        } else {
          cpuError = new Error(
            canvasChanged
              ? "Provided replacement canvas and fallback canvas have no 2D context"
              : "Replacement canvas has no 2D context",
          );
        }
      } else {
        cpuError = new Error(
          canvasChanged
            ? "Provided replacement canvas has no 2D context and canvas is detached or document.createElement is unavailable"
            : "Old canvas is detached or document.createElement is unavailable",
        );
      }
    }

    this.syncCachedHostState();
    const glDetail =
      webgl2Error instanceof Error ? webgl2Error.message : String(webgl2Error);
    const cpuDetail =
      cpuError instanceof Error ? cpuError.message : String(cpuError);
    throw new Error(
      `CPU fallback unavailable: WebGL2 rebuild failed (${glDetail}); CPU fallback failed (${cpuDetail})`,
    );
  }

  readPresentedRgba(): Uint8Array {
    this.assertAlive();
    return this.wasmHost.read_presented_rgba();
  }

  telemetry(): PresentationTelemetry {
    if (!this.disposed) {
      this.syncCachedHostState();
    }
    return {
      activeBackend: this.activeBackend,
      firstFrameMs: this.firstFrameMs,
      lastCommitMs: this.lastCommitMs,
      bitmapCopyBytes: this.bitmapCopyBytes,
      copiedBytes: this.copiedBytes,
      prepareVisitedNodes: this.prepareVisitedNodes,
      dirtySortedNodes: this.dirtySortedNodes,
      rasterVisitedNodes: this.rasterVisitedNodes,
      visitedNodes: this.visitedNodes,
      sortedNodes: this.sortedNodes,
      gpuRedrawnPixels: this.gpuRedrawnPixels,
      peakMaskBytes: this.peakMaskBytes,
      peakAllocBytes: this.peakAllocBytes,
      presentedGeneration: this.lastPresentedGeneration,
      presentedDocVersion: this.lastPresentedDocVersion,
      residentNodes: this.lastResidentNodes,
      deviceEpoch: this.lastDeviceEpoch,
      paused: this.lastPaused,
      disposed: this.disposed,
      overlayRedraws: this.overlayRedraws,
      contentRedraws: this.contentRedraws,
    };
  }

  dispose(): void {
    if (this.disposed) {
      return;
    }
    this.syncCachedHostState();
    this.lastPaused = true;
    this.disposed = true;
    this.registeredFonts.clear();
    this.assetBudget = null;
    this.detachContextLostListener(this.canvas);
    if (this.overlayCtx2d !== null) {
      this.overlayCtx2d.clearRect(0, 0, this.width, this.height);
    }
    disposeAndFreeHost(this.wasmHost);
  }
}

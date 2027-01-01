import { mkdirSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname } from "node:path";

const MAX_DIMENSION_U16 = 65_535;
const MAX_U32 = 4_294_967_295;
const UNSIGNED_DECIMAL_RE = /^[0-9]+$/;
const MAX_U64 = 18446744073709551615n;

export type NodeResourceKind = "FontFace" | "GlyphOutline" | "Image";

export interface NodeResourceRef {
  readonly id: bigint;
  readonly version: bigint;
  readonly kind: NodeResourceKind;
}

export interface NodeAssetBudget {
  readonly maxImageBytes: number;
  readonly maxGlyphEntries: number;
}

export type NodeApplyOutcome =
  | {
      readonly status: "Applied";
      readonly generation: bigint;
      readonly docVersion: bigint;
      readonly residentNodes: number;
      readonly dirtyTiles: number;
      readonly totalTiles: number;
      readonly redrawnPixels: number;
      readonly gpuRedrawnPixels: number;
      readonly copiedBytes: number;
      readonly prepareVisitedNodes: number;
      /** Draw-order membership mutations (insert, remove, or z-order change) or full-shadow sort inputs. */
      readonly dirtySortedNodes: number;
      readonly rasterVisitedNodes: number;
      readonly visitedNodes: number;
      /** Nodes actually passed to a sort algorithm (`0` on linear merges, removals-only, `NoOp`, or `OverlayOnly`). */
      readonly sortedNodes: number;
      readonly overlayOnly: boolean;
      readonly peakMaskBytes: number;
      readonly peakStagingBytes: number;
      readonly peakAllocBytes: number;
      readonly backend: "cpu";
    }
  | {
      readonly status: "NeedResync";
      readonly expectedBase: bigint;
      readonly gotBase: bigint;
    }
  | {
      readonly status: "WaitingForResource";
      readonly missing: readonly NodeResourceRef[];
    }
  | {
      readonly status: "Rejected";
      readonly reason: string;
    }
  | {
      readonly status: "Fault";
      readonly reason: string;
    };

export interface RenderFontInput {
  readonly faceId: bigint;
  readonly faceVersion: bigint;
  readonly ttfBytes: Uint8Array;
}

export interface RenderImageInput {
  readonly imageId: bigint;
  readonly imageVersion: bigint;
  readonly width: number;
  readonly height: number;
  readonly rgba: Uint8Array;
}

export interface RenderWoscOptions {
  readonly woscBytes: Uint8Array;
  readonly width: number;
  readonly height: number;
  readonly fonts?: readonly RenderFontInput[] | undefined;
  readonly images?: readonly RenderImageInput[] | undefined;
  readonly assetBudget?: NodeAssetBudget | undefined;
}

export interface RenderWoscPngOptions extends RenderWoscOptions {
  readonly outPngPath?: string | undefined;
}

interface RenderWoscMetrics {
  readonly ok: true;
  readonly width: number;
  readonly height: number;
  readonly presentedGeneration: bigint;
  readonly docVersion: bigint;
  readonly residentNodes: number;
  readonly dirtyTiles: number;
  readonly totalTiles: number;
  readonly redrawnPixels: number;
  readonly copiedBytes: number;
  readonly visitedNodes: number;
  /** Nodes actually passed to a sort algorithm (`0` on linear merges, removals-only, `NoOp`, or `OverlayOnly`). */
  readonly sortedNodes: number;
  readonly overlayOnly: boolean;
  readonly peakMaskBytes: number;
  readonly peakStagingBytes: number;
  readonly peakAllocBytes: number;
}

export interface RenderWoscRgbaResult extends RenderWoscMetrics {
  readonly rgba: Uint8Array;
}

export interface RenderWoscPngResult extends RenderWoscMetrics {
  readonly png: Uint8Array;
  readonly outPngPath?: string | undefined;
}

interface WasmNodeRasterHostInstance {
  apply_wosc_frame(frameBytes: Uint8Array): string;
  encode_presented_png(): Uint8Array;
  free(): void;
  height(): number;
  presented_doc_version(): bigint;
  presented_generation(): bigint;
  read_presented_rgba(): Uint8Array;
  register_font_ttf(
    faceId: bigint,
    faceVersion: bigint,
    ttfBytes: Uint8Array,
  ): void;
  register_image_rgba(
    imageId: bigint,
    imageVersion: bigint,
    width: number,
    height: number,
    rgba: Uint8Array,
  ): void;
  resident_nodes(): number;
  set_asset_budget(maxImageBytes: number, maxGlyphEntries: number): void;
  width(): number;
}

type WasmNodeRasterHostCtor = new (
  width: number,
  height: number,
) => WasmNodeRasterHostInstance;

const HOST_METHODS = [
  "apply_wosc_frame",
  "encode_presented_png",
  "free",
  "height",
  "presented_doc_version",
  "presented_generation",
  "read_presented_rgba",
  "register_font_ttf",
  "register_image_rgba",
  "resident_nodes",
  "set_asset_budget",
  "width",
] as const;

let cachedHostCtor: WasmNodeRasterHostCtor | null = null;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function hasHostMethods(
  value: unknown,
): value is Record<(typeof HOST_METHODS)[number], unknown> {
  if (typeof value !== "object" || value === null) {
    return false;
  }
  for (const name of HOST_METHODS) {
    if (!(name in value) || typeof Reflect.get(value, name) !== "function") {
      return false;
    }
  }
  return true;
}

function isWasmNodeRasterHostCtor(
  value: unknown,
): value is WasmNodeRasterHostCtor {
  if (typeof value !== "function") {
    return false;
  }
  const proto: unknown = Reflect.get(value, "prototype");
  return hasHostMethods(proto);
}

function loadHostCtor(): WasmNodeRasterHostCtor {
  if (cachedHostCtor !== null) {
    return cachedHostCtor;
  }
  const require = createRequire(import.meta.url);
  const wasmModule: unknown = require("./wasm/wasmoffice_raster.js");
  if (!isRecord(wasmModule)) {
    throw new Error("Invalid @wasmoffice/node Wasm module export");
  }
  const ctor = wasmModule["NodeRasterHost"];
  if (!isWasmNodeRasterHostCtor(ctor)) {
    throw new Error(
      "Missing or invalid NodeRasterHost export in @wasmoffice/node Wasm module",
    );
  }
  cachedHostCtor = ctor;
  return ctor;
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

function readNumberField(
  obj: Record<string, unknown>,
  key: string,
  context: string,
): number {
  const value = obj[key];
  if (typeof value !== "number" || !Number.isFinite(value)) {
    throw new Error(`Invalid ${context}.${key}: expected finite number`);
  }
  return value;
}

function readBigIntField(
  obj: Record<string, unknown>,
  key: string,
  context: string,
): bigint {
  const value = obj[key];
  if (typeof value !== "string" || !UNSIGNED_DECIMAL_RE.test(value)) {
    throw new Error(
      `Invalid ${context}.${key}: expected unsigned decimal string`,
    );
  }
  const parsed = BigInt(value);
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
  const value = obj[key];
  if (typeof value !== "boolean") {
    throw new Error(`Invalid ${context}.${key}: expected boolean`);
  }
  return value;
}

function readStringField(
  obj: Record<string, unknown>,
  key: string,
  context: string,
): string {
  const value = obj[key];
  if (typeof value !== "string") {
    throw new Error(`Invalid ${context}.${key}: expected string`);
  }
  return value;
}

function parseResourceKind(value: unknown): NodeResourceKind {
  if (value === "FontFace" || value === "GlyphOutline" || value === "Image") {
    return value;
  }
  throw new Error("Invalid WOSC ResourceRef.kind");
}

function parseResourceRef(value: unknown): NodeResourceRef {
  if (!isRecord(value)) {
    throw new Error("Invalid WOSC ResourceRef: expected object");
  }
  return {
    id: readBigIntField(value, "id", "ResourceRef"),
    version: readBigIntField(value, "version", "ResourceRef"),
    kind: parseResourceKind(value["kind"]),
  };
}

function parseApplyOutcome(rawJson: string): NodeApplyOutcome {
  let parsed: unknown;
  try {
    parsed = JSON.parse(rawJson);
  } catch (err) {
    const detail = err instanceof Error ? err.message : String(err);
    throw new Error(`Failed to parse apply_wosc_frame response: ${detail}`);
  }
  if (!isRecord(parsed)) {
    throw new Error("Invalid apply_wosc_frame response: expected JSON object");
  }
  const status = readStringField(parsed, "status", "outcome");
  switch (status) {
    case "Applied": {
      const backend = readStringField(parsed, "backend", "Applied");
      if (backend !== "cpu") {
        throw new Error(
          `Invalid Applied.backend: expected "cpu", got ${backend}`,
        );
      }
      return {
        status: "Applied",
        generation: readBigIntField(parsed, "generation", "Applied"),
        docVersion: readBigIntField(parsed, "doc_version", "Applied"),
        residentNodes: readNumberField(parsed, "resident_nodes", "Applied"),
        dirtyTiles: readNumberField(parsed, "dirty_tiles", "Applied"),
        totalTiles: readNumberField(parsed, "total_tiles", "Applied"),
        redrawnPixels: readNumberField(parsed, "redrawn_pixels", "Applied"),
        gpuRedrawnPixels: readNumberField(
          parsed,
          "gpu_redrawn_pixels",
          "Applied",
        ),
        copiedBytes: readNumberField(parsed, "copied_bytes", "Applied"),
        prepareVisitedNodes: readNumberField(
          parsed,
          "prepare_visited_nodes",
          "Applied",
        ),
        dirtySortedNodes: readNumberField(
          parsed,
          "dirty_sorted_nodes",
          "Applied",
        ),
        rasterVisitedNodes: readNumberField(
          parsed,
          "raster_visited_nodes",
          "Applied",
        ),
        visitedNodes: readNumberField(parsed, "visited_nodes", "Applied"),
        sortedNodes: readNumberField(parsed, "sorted_nodes", "Applied"),
        overlayOnly: readBooleanField(parsed, "overlay_only", "Applied"),
        peakMaskBytes: readNumberField(parsed, "peak_mask_bytes", "Applied"),
        peakStagingBytes: readNumberField(
          parsed,
          "peak_staging_bytes",
          "Applied",
        ),
        peakAllocBytes: readNumberField(parsed, "peak_alloc_bytes", "Applied"),
        backend: "cpu",
      };
    }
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
    default:
      throw new Error(`Unknown apply_wosc_frame status: ${status}`);
  }
}

/**
 * Stateful in-process Node.js WOSC v2 CPU rasterizer backed by the `node-wasm` build.
 */
export class NodeRasterSession {
  private readonly host: WasmNodeRasterHostInstance;
  private isDisposed = false;

  constructor(width: number, height: number) {
    assertDimensionU16("width", width);
    assertDimensionU16("height", height);
    const HostCtor = loadHostCtor();
    this.host = new HostCtor(width, height);
  }

  private assertAlive(): void {
    if (this.isDisposed) {
      throw new Error("NodeRasterSession is disposed");
    }
  }

  get width(): number {
    this.assertAlive();
    return this.host.width();
  }

  get height(): number {
    this.assertAlive();
    return this.host.height();
  }

  get presentedGeneration(): bigint {
    this.assertAlive();
    return this.host.presented_generation();
  }

  get presentedDocVersion(): bigint {
    this.assertAlive();
    return this.host.presented_doc_version();
  }

  get residentNodes(): number {
    this.assertAlive();
    return this.host.resident_nodes();
  }

  get disposed(): boolean {
    return this.isDisposed;
  }

  setAssetBudget(maxImageBytes: number, maxGlyphEntries: number): void {
    this.assertAlive();
    assertU32("maxImageBytes", maxImageBytes);
    assertU32("maxGlyphEntries", maxGlyphEntries);
    this.host.set_asset_budget(maxImageBytes, maxGlyphEntries);
  }

  registerFontTtf(
    faceId: bigint,
    faceVersion: bigint,
    ttfBytes: Uint8Array,
  ): void {
    this.assertAlive();
    assertU64("faceId", faceId);
    assertU64("faceVersion", faceVersion);
    this.host.register_font_ttf(faceId, faceVersion, ttfBytes);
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
    this.host.register_image_rgba(imageId, imageVersion, width, height, rgba);
  }

  applyWoscFrame(frameBytes: Uint8Array): NodeApplyOutcome {
    this.assertAlive();
    return parseApplyOutcome(this.host.apply_wosc_frame(frameBytes));
  }

  readPresentedRgba(): Uint8Array {
    this.assertAlive();
    return this.host.read_presented_rgba();
  }

  encodePresentedPng(): Uint8Array {
    this.assertAlive();
    return this.host.encode_presented_png();
  }

  dispose(): void {
    if (this.isDisposed) {
      return;
    }
    this.isDisposed = true;
    this.host.free();
  }
}

function renderSingleFrame(
  session: NodeRasterSession,
  options: RenderWoscOptions,
): RenderWoscMetrics {
  if (options.assetBudget !== undefined) {
    session.setAssetBudget(
      options.assetBudget.maxImageBytes,
      options.assetBudget.maxGlyphEntries,
    );
  }
  for (const font of options.fonts ?? []) {
    session.registerFontTtf(font.faceId, font.faceVersion, font.ttfBytes);
  }
  for (const image of options.images ?? []) {
    session.registerImageRgba(
      image.imageId,
      image.imageVersion,
      image.width,
      image.height,
      image.rgba,
    );
  }
  const outcome = session.applyWoscFrame(options.woscBytes);
  if (outcome.status !== "Applied") {
    throw new Error(`WOSC frame did not apply: ${outcome.status}`);
  }
  return {
    ok: true,
    width: options.width,
    height: options.height,
    presentedGeneration: outcome.generation,
    docVersion: outcome.docVersion,
    residentNodes: outcome.residentNodes,
    dirtyTiles: outcome.dirtyTiles,
    totalTiles: outcome.totalTiles,
    redrawnPixels: outcome.redrawnPixels,
    copiedBytes: outcome.copiedBytes,
    visitedNodes: outcome.visitedNodes,
    sortedNodes: outcome.sortedNodes,
    overlayOnly: outcome.overlayOnly,
    peakMaskBytes: outcome.peakMaskBytes,
    peakStagingBytes: outcome.peakStagingBytes,
    peakAllocBytes: outcome.peakAllocBytes,
  };
}

export function renderWoscToRgba(
  options: RenderWoscOptions,
): RenderWoscRgbaResult {
  const session = new NodeRasterSession(options.width, options.height);
  try {
    const metrics = renderSingleFrame(session, options);
    return {
      ...metrics,
      rgba: session.readPresentedRgba(),
    };
  } finally {
    session.dispose();
  }
}

export function renderWoscToPng(
  options: RenderWoscPngOptions,
): RenderWoscPngResult {
  const session = new NodeRasterSession(options.width, options.height);
  try {
    const metrics = renderSingleFrame(session, options);
    const png = session.encodePresentedPng();
    if (options.outPngPath !== undefined) {
      const parent = dirname(options.outPngPath);
      if (parent !== "" && parent !== ".") {
        mkdirSync(parent, { recursive: true });
      }
      writeFileSync(options.outPngPath, png);
      return {
        ...metrics,
        png,
        outPngPath: options.outPngPath,
      };
    }
    return {
      ...metrics,
      png,
    };
  } finally {
    session.dispose();
  }
}

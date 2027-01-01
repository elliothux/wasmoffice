import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const DEFAULT_MAX_BUFFER_BYTES = 16 * 1024 * 1024;
const MAX_DIMENSION_U16 = 65_535;
const HEX_PATTERN = /^(?:[0-9a-fA-F]{2})+$/;

export interface RenderFontInput {
  readonly faceId: bigint;
  readonly faceVersion: bigint;
  readonly ttfPath: string;
}

export interface RenderImageInput {
  readonly imageId: bigint;
  readonly imageVersion: bigint;
  readonly width: number;
  readonly height: number;
  readonly rgbaHex: string;
}

export interface RenderWoscOptions {
  readonly woscPath: string;
  readonly outPngPath: string;
  readonly width: number;
  readonly height: number;
  readonly fonts?: readonly RenderFontInput[] | undefined;
  readonly images?: readonly RenderImageInput[] | undefined;
  readonly cliPath?: string | undefined;
}

export interface RenderWoscResult {
  readonly ok: true;
  readonly presentedGeneration: number;
  readonly docVersion: number;
  readonly residentNodes: number;
  readonly dirtyTiles: number;
  readonly totalTiles: number;
  readonly redrawnPixels: number;
  readonly overlayOnly: boolean;
  readonly peakMaskBytes: number;
  readonly peakStagingBytes: number;
  readonly peakAllocBytes: number;
  readonly sha256: string;
  readonly out: string;
}

export interface OpcodeRoiReport {
  readonly opcode: number;
  readonly name: string;
  readonly coveredPixels: number;
}

export interface Verify26OpsResult {
  readonly ok: true;
  readonly opcodesVerified: number;
  readonly incrementalVsFullDiffPixels: number;
  readonly peakMaskBytes: number;
  readonly peakAllocBytes: number;
  readonly rois: readonly OpcodeRoiReport[];
}

export interface VerifyG06AtomicResult {
  readonly ok: true;
  readonly faultRejected: boolean;
  readonly pixelsUnchangedOnFault: boolean;
  readonly generationUnchangedOnFault: boolean;
  readonly retryVsColdDiffPixels: number;
  readonly waitingForResourceOk: boolean;
  readonly badCrcRejected: boolean;
  readonly badOpcode14Rejected: boolean;
}

export interface PixelRoi {
  readonly x: number;
  readonly y: number;
  readonly w: number;
  readonly h: number;
}

export interface ComparePngResult {
  readonly ok: true;
  readonly width: number;
  readonly height: number;
  readonly totalPixels: number;
  readonly diffPixels: number;
  readonly maxChannelDiff: number;
  readonly mae: number;
  readonly rmse: number;
  readonly changedRatio: number;
}

function defaultCliPath(): string {
  const currentDir = dirname(fileURLToPath(import.meta.url));
  return resolve(
    currentDir,
    "../../../native/target/release/wasmoffice-raster-cli",
  );
}

function resolveCliPath(explicitPath?: string): string {
  const candidate = explicitPath ?? defaultCliPath();
  if (!existsSync(candidate)) {
    throw new Error(`wasmoffice-raster-cli not found at: ${candidate}`);
  }
  return candidate;
}

function assertDimensionU16(name: string, value: number): void {
  if (!Number.isInteger(value) || value <= 0 || value > MAX_DIMENSION_U16) {
    throw new RangeError(
      `${name} must be an integer in 1..${MAX_DIMENSION_U16}, got ${value}`,
    );
  }
}

function assertNonNegativeInt(name: string, value: number): void {
  if (!Number.isInteger(value) || value < 0) {
    throw new RangeError(
      `${name} must be a non-negative integer, got ${value}`,
    );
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
  const value = obj[key];
  if (typeof value !== "number" || !Number.isFinite(value)) {
    throw new Error(`Invalid ${context}.${key}: expected finite number`);
  }
  return value;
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

function assertOkTrue(obj: Record<string, unknown>, context: string): void {
  if (obj["ok"] !== true) {
    const error = typeof obj["error"] === "string" ? obj["error"] : "unknown";
    throw new Error(`${context} returned ok=false: ${error}`);
  }
}

function runCliJson(
  args: readonly string[],
  context: string,
  cliPath?: string,
): Record<string, unknown> {
  const binary = resolveCliPath(cliPath);
  const stdout = execFileSync(binary, [...args], {
    encoding: "utf8",
    maxBuffer: DEFAULT_MAX_BUFFER_BYTES,
  });
  let parsed: unknown;
  try {
    parsed = JSON.parse(stdout);
  } catch (err) {
    const detail = err instanceof Error ? err.message : String(err);
    throw new Error(`Failed to parse ${context} JSON output: ${detail}`);
  }
  if (!isRecord(parsed)) {
    throw new Error(`Invalid ${context} JSON output: expected object`);
  }
  assertOkTrue(parsed, context);
  return parsed;
}

export function renderWoscToPng(options: RenderWoscOptions): RenderWoscResult {
  assertDimensionU16("width", options.width);
  assertDimensionU16("height", options.height);

  const args: string[] = [
    "render-wosc",
    "--in",
    options.woscPath,
    "--out",
    options.outPngPath,
    "--width",
    String(options.width),
    "--height",
    String(options.height),
  ];

  for (const font of options.fonts ?? []) {
    args.push("--font", `${font.faceId}:${font.faceVersion}:${font.ttfPath}`);
  }

  for (const image of options.images ?? []) {
    assertDimensionU16("image.width", image.width);
    assertDimensionU16("image.height", image.height);
    if (!HEX_PATTERN.test(image.rgbaHex.trim())) {
      throw new Error("image.rgbaHex must be non-empty even-length hex");
    }
    args.push(
      "--image",
      `${image.imageId}:${image.imageVersion}:${image.width}:${image.height}:${image.rgbaHex.trim()}`,
    );
  }

  const obj = runCliJson(args, "render-wosc", options.cliPath);
  return {
    ok: true,
    presentedGeneration: readNumberField(
      obj,
      "presented_generation",
      "render-wosc",
    ),
    docVersion: readNumberField(obj, "doc_version", "render-wosc"),
    residentNodes: readNumberField(obj, "resident_nodes", "render-wosc"),
    dirtyTiles: readNumberField(obj, "dirty_tiles", "render-wosc"),
    totalTiles: readNumberField(obj, "total_tiles", "render-wosc"),
    redrawnPixels: readNumberField(obj, "redrawn_pixels", "render-wosc"),
    overlayOnly: readBooleanField(obj, "overlay_only", "render-wosc"),
    peakMaskBytes: readNumberField(obj, "peak_mask_bytes", "render-wosc"),
    peakStagingBytes: readNumberField(obj, "peak_staging_bytes", "render-wosc"),
    peakAllocBytes: readNumberField(obj, "peak_alloc_bytes", "render-wosc"),
    sha256: readStringField(obj, "sha256", "render-wosc"),
    out: readStringField(obj, "out", "render-wosc"),
  };
}

function parseOpcodeRoiReport(value: unknown): OpcodeRoiReport {
  if (!isRecord(value)) {
    throw new Error("Invalid verify-26-ops ROI entry: expected object");
  }
  return {
    opcode: readNumberField(value, "opcode", "roi"),
    name: readStringField(value, "name", "roi"),
    coveredPixels: readNumberField(value, "covered_pixels", "roi"),
  };
}

export function verify26Ops(
  outDir: string,
  cliPath?: string,
): Verify26OpsResult {
  const obj = runCliJson(
    ["verify-26-ops", "--out-dir", outDir],
    "verify-26-ops",
    cliPath,
  );
  const roisRaw = obj["rois"];
  if (!Array.isArray(roisRaw)) {
    throw new Error("Invalid verify-26-ops.rois: expected array");
  }
  return {
    ok: true,
    opcodesVerified: readNumberField(obj, "opcodes_verified", "verify-26-ops"),
    incrementalVsFullDiffPixels: readNumberField(
      obj,
      "incremental_vs_full_diff_pixels",
      "verify-26-ops",
    ),
    peakMaskBytes: readNumberField(obj, "peak_mask_bytes", "verify-26-ops"),
    peakAllocBytes: readNumberField(obj, "peak_alloc_bytes", "verify-26-ops"),
    rois: roisRaw.map(parseOpcodeRoiReport),
  };
}

export function verifyG06Atomic(cliPath?: string): VerifyG06AtomicResult {
  const obj = runCliJson(["verify-g06-atomic"], "verify-g06-atomic", cliPath);
  return {
    ok: true,
    faultRejected: readBooleanField(obj, "fault_rejected", "verify-g06-atomic"),
    pixelsUnchangedOnFault: readBooleanField(
      obj,
      "pixels_unchanged_on_fault",
      "verify-g06-atomic",
    ),
    generationUnchangedOnFault: readBooleanField(
      obj,
      "generation_unchanged_on_fault",
      "verify-g06-atomic",
    ),
    retryVsColdDiffPixels: readNumberField(
      obj,
      "retry_vs_cold_diff_pixels",
      "verify-g06-atomic",
    ),
    waitingForResourceOk: readBooleanField(
      obj,
      "waiting_for_resource_ok",
      "verify-g06-atomic",
    ),
    badCrcRejected: readBooleanField(
      obj,
      "bad_crc_rejected",
      "verify-g06-atomic",
    ),
    badOpcode14Rejected: readBooleanField(
      obj,
      "bad_opcode_14_rejected",
      "verify-g06-atomic",
    ),
  };
}

export function comparePngRoi(
  actualPng: string,
  expectedPng: string,
  roi?: PixelRoi,
  cliPath?: string,
): ComparePngResult {
  const args: string[] = [
    "compare-png",
    "--actual",
    actualPng,
    "--expected",
    expectedPng,
  ];
  if (roi !== undefined) {
    assertNonNegativeInt("roi.x", roi.x);
    assertNonNegativeInt("roi.y", roi.y);
    assertNonNegativeInt("roi.w", roi.w);
    assertNonNegativeInt("roi.h", roi.h);
    args.push("--roi", `${roi.x},${roi.y},${roi.w},${roi.h}`);
  }
  const obj = runCliJson(args, "compare-png", cliPath);
  return {
    ok: true,
    width: readNumberField(obj, "width", "compare-png"),
    height: readNumberField(obj, "height", "compare-png"),
    totalPixels: readNumberField(obj, "total_pixels", "compare-png"),
    diffPixels: readNumberField(obj, "diff_pixels", "compare-png"),
    maxChannelDiff: readNumberField(obj, "max_channel_diff", "compare-png"),
    mae: readNumberField(obj, "mae", "compare-png"),
    rmse: readNumberField(obj, "rmse", "compare-png"),
    changedRatio: readNumberField(obj, "changed_ratio", "compare-png"),
  };
}

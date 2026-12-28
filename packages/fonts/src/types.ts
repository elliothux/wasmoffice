export type FontSourceKind =
  | "embedded"
  | "system"
  | "official-pack"
  | "http-pack"
  | "local-pack"
  | "dsh-host"
  | "browser-local";

export type FontFileFormat = "ttf" | "otf" | "ttc" | "otc" | "woff2";

export type FontGenericFamily =
  | "sans-serif"
  | "serif"
  | "monospace"
  | "cjk"
  | "math"
  | "emoji"
  | "symbol"
  | "unknown";

export type FontColorKind = "none" | "colr-v0" | "colr-v1" | "sbix" | "cbdt";

/**
 * Host I/O adapter for a font catalog and its files.
 * Sources never self-declare trust; trust is computed by the core from
 * trusted configuration and verified digests.
 */
export interface FontSource {
  readonly id: string;
  readonly kind: FontSourceKind;
  loadManifest(signal?: AbortSignal): Promise<string>;
  fetchFile(fileId: string, signal?: AbortSignal): Promise<Uint8Array>;
  fetchRange?(
    fileId: string,
    offset: number,
    length: number,
    etagOrVersion: string,
    signal?: AbortSignal,
  ): Promise<Uint8Array>;
}

export interface FontManifestFile {
  readonly fileId: string;
  readonly file: string;
  readonly bytes: number;
  readonly format: FontFileFormat;
  readonly fileSha256: string;
  readonly sfntSha256?: string | undefined;
  readonly woff2Decoder?: string | undefined;
  readonly license?: string | undefined;
  readonly attributionUrl?: string | undefined;
}

export interface FontCoverageBlocks {
  readonly encoding: "unicode-blocks-bitset-v1";
  readonly bytes: number;
  readonly data: string;
}

export type FontAxisRange = readonly [
  min: number,
  defaultValue: number,
  max: number,
];

export interface FontManifestFace {
  readonly faceId: string;
  readonly fileId: string;
  readonly faceIndex: number;
  readonly families: readonly string[];
  readonly localizedFamilies?: Readonly<Record<string, string>> | undefined;
  readonly metricEquivalents?: readonly string[] | undefined;
  readonly weight?: number | undefined;
  readonly stretch?: number | undefined;
  readonly italic?: boolean | undefined;
  readonly obliqueAngle?: number | undefined;
  readonly axes?: Readonly<Record<string, FontAxisRange>> | undefined;
  readonly generic?: FontGenericFamily | undefined;
  readonly colorKind?: FontColorKind | undefined;
  readonly scripts?: readonly string[] | undefined;
  readonly coverageBlocks?: FontCoverageBlocks | undefined;
  readonly os2Version?: number | undefined;
  readonly fsTypeRaw?: number | undefined;
  readonly unicodeVersion?: string | undefined;
}

export interface FontManifestV1 {
  readonly schemaVersion: 1;
  readonly packId: string;
  readonly version: string;
  readonly unicodeVersion?: string | undefined;
  readonly noticeFile?: string | undefined;
  readonly files: readonly FontManifestFile[];
  readonly faces: readonly FontManifestFace[];
}

export interface FontBudgetConfig {
  readonly maxActiveFacesPerDoc: number;
  readonly maxResidentBytes: number;
  readonly maxSingleFileBytes: number;
  readonly maxDecompressedWoff2Bytes: number;
  readonly maxInFlightDecodeBytes: number;
  readonly maxCatalogFaces: number;
  readonly maxBitmapPixels: number;
  readonly maxBitmapBatchBytes: number;
  readonly maxConcurrentFetches: number;
  readonly maxFetchRoundsPerStage: number;
}

const MIB = 1024 * 1024;

export const DEFAULT_BROWSER_FONT_BUDGET: FontBudgetConfig = Object.freeze({
  maxActiveFacesPerDoc: 48,
  maxResidentBytes: 96 * MIB,
  maxSingleFileBytes: 48 * MIB,
  maxDecompressedWoff2Bytes: 48 * MIB,
  maxInFlightDecodeBytes: 64 * MIB,
  maxCatalogFaces: 4096,
  maxBitmapPixels: 512 * 512,
  maxBitmapBatchBytes: 8 * MIB,
  maxConcurrentFetches: 4,
  maxFetchRoundsPerStage: 4,
});

export const DEFAULT_NODE_FONT_BUDGET: FontBudgetConfig = Object.freeze({
  maxActiveFacesPerDoc: 96,
  maxResidentBytes: 256 * MIB,
  maxSingleFileBytes: 64 * MIB,
  maxDecompressedWoff2Bytes: 64 * MIB,
  maxInFlightDecodeBytes: 192 * MIB,
  maxCatalogFaces: 8192,
  maxBitmapPixels: 1024 * 1024,
  maxBitmapBatchBytes: 16 * MIB,
  maxConcurrentFetches: 8,
  maxFetchRoundsPerStage: 4,
});

export interface FontCacheMeta {
  readonly contentType?: string | undefined;
  readonly sha256?: string | undefined;
  readonly etag?: string | undefined;
  readonly sourceKind?: FontSourceKind | undefined;
}

export interface FontCache {
  get(key: string): Promise<Uint8Array | undefined>;
  put(key: string, bytes: Uint8Array, meta?: FontCacheMeta): Promise<void>;
  delete?(key: string): Promise<void>;
}

export interface Woff2Decoder {
  decode(
    bytes: Uint8Array,
    maxDecompressedBytes: number,
    signal?: AbortSignal,
  ): Promise<Uint8Array>;
}

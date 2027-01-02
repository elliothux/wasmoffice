import {
  expectNumber,
  expectRecord,
  toWireUint64,
  unwrapEnvelope,
} from "./errors.js";
import { WasmOfficeError } from "./errors.js";
import {
  createArtifactSession,
  type SessionBinding,
  type WasmSource,
} from "./registry.js";
import type { AbortSignalLike } from "./transport.js";

export type OutputFormat = "docx" | "xlsx" | "pptx" | "pdf";
export type VectorPdfFormat = "docx" | "xlsx" | "pptx";

export interface OutputFontInput {
  readonly faceId: bigint | string | number;
  readonly version?: bigint | string | number;
  readonly family: string;
  readonly weight?: number;
  readonly italic?: boolean;
  readonly faceIndex?: number;
  readonly sfntBytes?: Uint8Array;
}

export interface OutputFontLicenseInput {
  readonly faceId: bigint | string | number;
  readonly family: string;
  readonly printAllowed?: boolean;
  readonly embedAllowed?: boolean;
  readonly os2Version?: number;
  readonly fsTypeRaw?: number;
  readonly isCollection?: boolean;
}

export type PrintPageRangeInput =
  | "all"
  | {
      readonly kind: "range";
      readonly startPage: number;
      readonly endPage: number;
    }
  | { readonly kind: "explicit"; readonly pages: readonly number[] };

export type PrintPaperSizeInput =
  "letter" | "a4" | { readonly widthPt: number; readonly heightPt: number };

export type PrintScaleModeInput =
  "fitToPage" | "actualSize" | { readonly percent: number };

export interface OutputRect {
  readonly x: number;
  readonly y: number;
  readonly w: number;
  readonly h: number;
}

export interface PrintJobConfigInput {
  readonly pageRange?: PrintPageRangeInput;
  readonly paperSize?: PrintPaperSizeInput;
  readonly orientation?: "portrait" | "landscape";
  readonly scale?: PrintScaleModeInput;
  readonly marginPt?: number;
  readonly worksheetPrintArea?: OutputRect | null;
  readonly slideDimensions?: {
    readonly widthPt: number;
    readonly heightPt: number;
  } | null;
  readonly pdfRotation?: number | null;
  readonly fontLicenses?: readonly OutputFontLicenseInput[];
}

export interface VectorPdfOptionsInput {
  readonly title?: string | null;
  readonly producer?: string;
  readonly compressStreams?: boolean;
  readonly requireExplicitFontLicense?: boolean;
  /** Embed supplied SFNT/TrueType font programs as Type0 CIDFontType2 (defaults to true). */
  readonly embedFontRequested?: boolean;
  readonly lossyFallback?: boolean;
  readonly fontLicenses?: readonly OutputFontLicenseInput[];
}

export interface OpenOutputExporterOptions {
  readonly wasm: WasmSource;
  readonly docId?: bigint | string | number;
  readonly sourceVersion?: bigint | string | number;
  readonly primaryFontFamily?: string;
  readonly fonts?: readonly OutputFontInput[];
  readonly fontLicenses?: readonly OutputFontLicenseInput[];
  readonly signal?: AbortSignalLike;
}

export interface ExportPrintPage {
  readonly sourcePageIndex: number;
  readonly outputPageNumber: number;
  readonly paperWidthPt: number;
  readonly paperHeightPt: number;
  readonly contentRect: OutputRect;
  readonly sourceRect: OutputRect;
  readonly pdfRotationDeg: number;
  readonly scaleFactor: number;
  readonly offsetXPt: number;
  readonly offsetYPt: number;
  readonly drawOpCount: number;
  readonly woscBytes: Uint8Array;
}

export interface PrintJobResult {
  readonly totalSourcePages: number;
  readonly selectedPages: number;
  readonly totalDrawOps: number;
  readonly pages: ExportPrintPage[];
}

export interface VectorPdfMetrics {
  readonly pageCount: number;
  readonly vectorPathOps: number;
  readonly vectorRectOps: number;
  readonly textDrawOps: number;
  readonly imageXobjects: number;
  readonly extGstateCount: number;
  readonly shadingCount: number;
  readonly fullPageRasterFallbacks: number;
  readonly substitutedGlyphCount: number;
  readonly missingCodepoints: readonly number[];
}

export interface VectorPdfExportResult {
  readonly pdfBytes: Uint8Array;
  readonly metrics: VectorPdfMetrics;
}

export interface OutputImageAssetInput {
  readonly imgId?: bigint | string | number;
  readonly imgVer?: bigint | string | number;
  readonly partName?: string;
  readonly width?: number;
  readonly height?: number;
  readonly rgbaBytes?: Uint8Array;
  readonly pngBytes?: Uint8Array;
}

export interface OutputCallOptions {
  readonly sheetName?: string;
  readonly imageAssets?: readonly OutputImageAssetInput[];
  readonly signal?: AbortSignalLike;
}

function packCallInputs(
  binding: SessionBinding,
  imageAssets: readonly OutputImageAssetInput[] | undefined,
  signal: AbortSignalLike | undefined,
): {
  inputs: ReturnType<SessionBinding["packInputs"]>;
  wireAssets?: Record<string, unknown>[];
} {
  if (imageAssets === undefined || imageAssets.length === 0) {
    return { inputs: binding.exports.abi_new_inputs() };
  }
  const parts: Uint8Array[] = [];
  const wireAssets: Record<string, unknown>[] = [];
  for (const asset of imageAssets) {
    const entry: Record<string, unknown> = {};
    if (asset.imgId !== undefined) entry["imgId"] = toWireUint64(asset.imgId);
    if (asset.imgVer !== undefined) {
      entry["imgVer"] = toWireUint64(asset.imgVer);
    }
    if (asset.partName !== undefined) entry["partName"] = asset.partName;
    if (asset.rgbaBytes !== undefined) {
      if (asset.width === undefined || asset.height === undefined) {
        throw new WasmOfficeError(
          "InvalidTarget",
          "RGBA imageAsset requires width and height",
        );
      }
      entry["width"] = asset.width;
      entry["height"] = asset.height;
      entry["rgbaSlot"] = parts.length;
      parts.push(asset.rgbaBytes);
    } else if (asset.pngBytes !== undefined) {
      entry["pngSlot"] = parts.length;
      parts.push(asset.pngBytes);
    } else {
      throw new WasmOfficeError(
        "InvalidTarget",
        "imageAsset requires either rgbaBytes or pngBytes",
      );
    }
    wireAssets.push(entry);
  }
  return {
    inputs: binding.packInputs(parts, signal),
    wireAssets,
  };
}

function serializeLicenses(
  licenses: readonly OutputFontLicenseInput[],
): Record<string, unknown>[] {
  return licenses.map((lic) => {
    const out: Record<string, unknown> = {
      faceId: toWireUint64(lic.faceId),
      family: lic.family,
    };
    if (lic.printAllowed !== undefined) out["printAllowed"] = lic.printAllowed;
    if (lic.embedAllowed !== undefined) out["embedAllowed"] = lic.embedAllowed;
    if (lic.os2Version !== undefined) out["os2Version"] = lic.os2Version;
    if (lic.fsTypeRaw !== undefined) out["fsTypeRaw"] = lic.fsTypeRaw;
    if (lic.isCollection !== undefined) out["isCollection"] = lic.isCollection;
    return out;
  });
}

function serializePrintConfig(
  config: PrintJobConfigInput | undefined,
): Record<string, unknown> | undefined {
  if (config === undefined) {
    return undefined;
  }
  const out: Record<string, unknown> = {};
  if (config.pageRange !== undefined) out["pageRange"] = config.pageRange;
  if (config.paperSize !== undefined) out["paperSize"] = config.paperSize;
  if (config.orientation !== undefined) out["orientation"] = config.orientation;
  if (config.scale !== undefined) out["scale"] = config.scale;
  if (config.marginPt !== undefined) out["marginPt"] = config.marginPt;
  if (config.worksheetPrintArea !== undefined) {
    out["worksheetPrintArea"] = config.worksheetPrintArea;
  }
  if (config.slideDimensions !== undefined) {
    out["slideDimensions"] = config.slideDimensions;
  }
  if (config.pdfRotation !== undefined) out["pdfRotation"] = config.pdfRotation;
  if (config.fontLicenses !== undefined) {
    out["fontLicenses"] = serializeLicenses(config.fontLicenses);
  }
  return out;
}

function serializeVectorOptions(
  options: VectorPdfOptionsInput | undefined,
): Record<string, unknown> | undefined {
  if (options === undefined) {
    return undefined;
  }
  const out: Record<string, unknown> = {};
  if (options.title !== undefined) out["title"] = options.title;
  if (options.producer !== undefined) out["producer"] = options.producer;
  if (options.compressStreams !== undefined) {
    out["compressStreams"] = options.compressStreams;
  }
  if (options.requireExplicitFontLicense !== undefined) {
    out["requireExplicitFontLicense"] = options.requireExplicitFontLicense;
  }
  if (options.embedFontRequested !== undefined) {
    out["embedFontRequested"] = options.embedFontRequested;
  }
  if (options.lossyFallback !== undefined) {
    out["lossyFallback"] = options.lossyFallback;
  }
  if (options.fontLicenses !== undefined) {
    out["fontLicenses"] = serializeLicenses(options.fontLicenses);
  }
  return out;
}

function parseRect(raw: unknown, label: string): OutputRect {
  const obj = expectRecord(raw, label);
  return {
    x: expectNumber(obj, "x"),
    y: expectNumber(obj, "y"),
    w: expectNumber(obj, "w"),
    h: expectNumber(obj, "h"),
  };
}

function expectNumberArray(
  obj: Record<string, unknown>,
  key: string,
): number[] {
  const raw = obj[key];
  if (!Array.isArray(raw)) {
    throw new WasmOfficeError("Corruption", `Expected array field '${key}'`);
  }
  const out: number[] = [];
  for (const item of raw) {
    if (typeof item !== "number" || !Number.isFinite(item)) {
      throw new WasmOfficeError(
        "Corruption",
        `Expected finite number elements in '${key}'`,
      );
    }
    out.push(item);
  }
  return out;
}

export class OutputExporter {
  readonly format: OutputFormat;
  private readonly binding: SessionBinding;
  private closed = false;

  private constructor(format: OutputFormat, binding: SessionBinding) {
    this.format = format;
    this.binding = binding;
  }

  static async open(
    format: OutputFormat,
    bytes: Uint8Array,
    options: OpenOutputExporterOptions,
  ): Promise<OutputExporter> {
    const artifactId = `output-${format}` as const;
    const binding = await createArtifactSession(
      artifactId,
      options.wasm,
      options.signal,
    );
    const scope = binding.createCancelScope(options.signal);
    try {
      const inputParts: Uint8Array[] = [bytes];
      const wireFonts: Record<string, unknown>[] = [];
      if (options.fonts !== undefined) {
        for (const font of options.fonts) {
          const entry: Record<string, unknown> = {
            faceId: toWireUint64(font.faceId),
            family: font.family,
          };
          if (font.version !== undefined) {
            entry["version"] = toWireUint64(font.version);
          }
          if (font.weight !== undefined) entry["weight"] = font.weight;
          if (font.italic !== undefined) entry["italic"] = font.italic;
          if (font.faceIndex !== undefined) entry["faceIndex"] = font.faceIndex;
          if (font.sfntBytes !== undefined) {
            entry["sfntSlot"] = inputParts.length;
            inputParts.push(font.sfntBytes);
          }
          wireFonts.push(entry);
        }
      }
      const inputs = binding.packInputs(inputParts, options.signal);
      const req: Record<string, unknown> = {
        command: "open",
        bytesSlot: 0,
        cancelId: scope.cancelId,
      };
      if (options.docId !== undefined)
        req["docId"] = toWireUint64(options.docId);
      if (options.sourceVersion !== undefined) {
        req["sourceVersion"] = toWireUint64(options.sourceVersion);
      }
      if (options.primaryFontFamily !== undefined) {
        req["primaryFontFamily"] = options.primaryFontFamily;
      }
      if (options.fonts !== undefined) req["fonts"] = wireFonts;
      if (options.fontLicenses !== undefined) {
        req["fontLicenses"] = serializeLicenses(options.fontLicenses);
      }
      expectRecord(
        unwrapEnvelope(binding.call(JSON.stringify(req), inputs)),
        `output-${format}.open`,
      );
      return new OutputExporter(format, binding);
    } catch (err) {
      binding.close();
      throw err;
    } finally {
      scope.dispose();
    }
  }

  get isClosed(): boolean {
    return this.closed;
  }

  exportPrintJob(
    config?: PrintJobConfigInput,
    options?: OutputCallOptions,
  ): PrintJobResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const packed = packCallInputs(
        this.binding,
        options?.imageAssets,
        options?.signal,
      );
      const req: Record<string, unknown> = {
        command: "export_print_job",
        cancelId: scope.cancelId,
      };
      const serialized = serializePrintConfig(config);
      if (serialized !== undefined) req["config"] = serialized;
      if (options?.sheetName !== undefined) {
        req["sheetName"] = options.sheetName;
      }
      if (packed.wireAssets !== undefined) {
        req["imageAssets"] = packed.wireAssets;
      }
      const value = expectRecord(
        unwrapEnvelope(this.binding.call(JSON.stringify(req), packed.inputs)),
        `output-${this.format}.export_print_job`,
      );
      const rawPages = value["pages"];
      if (!Array.isArray(rawPages)) {
        throw new WasmOfficeError("Corruption", "Expected array field 'pages'");
      }
      const pages: ExportPrintPage[] = rawPages.map((raw) => {
        const obj = expectRecord(raw, "print page");
        const slot = expectNumber(obj, "outputSlot");
        return {
          sourcePageIndex: expectNumber(obj, "sourcePageIndex"),
          outputPageNumber: expectNumber(obj, "outputPageNumber"),
          paperWidthPt: expectNumber(obj, "paperWidthPt"),
          paperHeightPt: expectNumber(obj, "paperHeightPt"),
          contentRect: parseRect(obj["contentRect"], "contentRect"),
          sourceRect: parseRect(obj["sourceRect"], "sourceRect"),
          pdfRotationDeg: expectNumber(obj, "pdfRotationDeg"),
          scaleFactor: expectNumber(obj, "scaleFactor"),
          offsetXPt: expectNumber(obj, "offsetXPt"),
          offsetYPt: expectNumber(obj, "offsetYPt"),
          drawOpCount: expectNumber(obj, "drawOpCount"),
          woscBytes: this.binding.takeOutput(slot, options?.signal),
        };
      });
      return {
        totalSourcePages: expectNumber(value, "totalSourcePages"),
        selectedPages: expectNumber(value, "selectedPages"),
        totalDrawOps: expectNumber(value, "totalDrawOps"),
        pages,
      };
    } finally {
      scope.dispose();
    }
  }

  exportVectorPdf(
    config?: PrintJobConfigInput,
    vectorOptions?: VectorPdfOptionsInput,
    options?: OutputCallOptions,
  ): VectorPdfExportResult {
    if (this.format === "pdf") {
      throw new WasmOfficeError(
        "UnsupportedConstruct",
        "exportVectorPdf is supported for docx, xlsx, and pptx output artifacts",
      );
    }
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const packed = packCallInputs(
        this.binding,
        options?.imageAssets,
        options?.signal,
      );
      const req: Record<string, unknown> = {
        command: "export_vector_pdf",
        cancelId: scope.cancelId,
      };
      const serializedCfg = serializePrintConfig(config);
      if (serializedCfg !== undefined) req["config"] = serializedCfg;
      const serializedOpt = serializeVectorOptions(vectorOptions);
      if (serializedOpt !== undefined) req["options"] = serializedOpt;
      if (options?.sheetName !== undefined) {
        req["sheetName"] = options.sheetName;
      }
      if (packed.wireAssets !== undefined) {
        req["imageAssets"] = packed.wireAssets;
      }
      const value = expectRecord(
        unwrapEnvelope(this.binding.call(JSON.stringify(req), packed.inputs)),
        `output-${this.format}.export_vector_pdf`,
      );
      const outputSlot = expectNumber(value, "outputSlot");
      const pdfBytes = this.binding.takeOutput(outputSlot, options?.signal);
      // Validate byteLength consistency cleanly.
      const expectedBytes = expectNumber(value, "byteLength");
      if (pdfBytes.byteLength !== expectedBytes) {
        throw new WasmOfficeError(
          "Corruption",
          `Vector PDF byteLength mismatch: expected ${expectedBytes}, got ${pdfBytes.byteLength}`,
        );
      }
      return {
        pdfBytes,
        metrics: {
          pageCount: expectNumber(value, "pageCount"),
          vectorPathOps: expectNumber(value, "vectorPathOps"),
          vectorRectOps: expectNumber(value, "vectorRectOps"),
          textDrawOps: expectNumber(value, "textDrawOps"),
          imageXobjects: expectNumber(value, "imageXobjects"),
          extGstateCount: expectNumber(value, "extGstateCount"),
          shadingCount: expectNumber(value, "shadingCount"),
          fullPageRasterFallbacks: expectNumber(
            value,
            "fullPageRasterFallbacks",
          ),
          substitutedGlyphCount: expectNumber(value, "substitutedGlyphCount"),
          missingCodepoints: expectNumberArray(value, "missingCodepoints"),
        },
      };
    } finally {
      scope.dispose();
    }
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.binding.close();
  }
}

export async function openOutputExporter(
  format: OutputFormat,
  bytes: Uint8Array,
  options: OpenOutputExporterOptions,
): Promise<OutputExporter> {
  return OutputExporter.open(format, bytes, options);
}

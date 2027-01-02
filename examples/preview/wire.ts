import {
  openOutputExporter,
  unwrapEnvelope,
  type SessionBinding,
  type VectorPdfExportResult,
  type VectorPdfFormat,
} from "../../packages/wasm/src/index.js";
import type {
  OverlayBox,
  SurfaceViewport,
} from "../../packages/web-core/src/index.js";

export interface WireOverlay {
  readonly kind: "caret" | "selection" | "dragGuide";
  readonly x: number;
  readonly y: number;
  readonly w: number;
  readonly h: number;
  readonly color: {
    readonly r: number;
    readonly g: number;
    readonly b: number;
    readonly a: number;
  };
}

export function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function numField(
  obj: Record<string, unknown>,
  key: string,
): number | null {
  const v = obj[key];
  return typeof v === "number" && Number.isFinite(v) ? v : null;
}

export function boolField(
  obj: Record<string, unknown>,
  key: string,
): boolean | null {
  const v = obj[key];
  return typeof v === "boolean" ? v : null;
}

export function strField(obj: Record<string, unknown>, key: string): string {
  const v = obj[key];
  return typeof v === "string" ? v : "";
}

export function bigIntField(
  obj: Record<string, unknown>,
  key: string,
  fallback: bigint,
): bigint {
  const v = obj[key];
  return typeof v === "string" && /^[0-9]+$/.test(v) ? BigInt(v) : fallback;
}

export function strArrayField(
  obj: Record<string, unknown>,
  key: string,
): string[] {
  const raw = obj[key];
  if (!Array.isArray(raw)) return [];
  const out: string[] = [];
  for (const item of raw) {
    if (typeof item === "string") out.push(item);
  }
  return out;
}

export function callView(
  binding: SessionBinding,
  req: Record<string, unknown>,
  inputs?: readonly Uint8Array[],
): Record<string, unknown> {
  const packed =
    inputs !== undefined && inputs.length > 0
      ? binding.packInputs(inputs)
      : binding.exports.abi_new_inputs();
  const unwrapped = unwrapEnvelope(binding.call(JSON.stringify(req), packed));
  if (!isRecord(unwrapped)) {
    throw new Error(`Unexpected response for '${String(req["command"])}'`);
  }
  return unwrapped;
}

export function toWireOverlay(
  box: OverlayBox,
  viewport: SurfaceViewport,
): WireOverlay {
  const isSel = box.kind === "selection";
  const isGuide = box.kind === "drag_guide";
  const invZoom = viewport.zoom > 0 ? 1 / viewport.zoom : 1;
  return {
    kind: isSel ? "selection" : isGuide ? "dragGuide" : "caret",
    x: box.x * invZoom + viewport.scrollX,
    y: box.y * invZoom + viewport.scrollY,
    w: box.w * invZoom,
    h: box.h * invZoom,
    color: isSel
      ? { r: 37, g: 99, b: 235, a: 72 }
      : { r: 15, g: 23, b: 42, a: 255 },
  };
}

export function parseOverlayRect(
  raw: unknown,
  kind: "caret" | "selection",
  color: string,
): OverlayBox {
  if (!isRecord(raw)) {
    throw new Error(`selection_geometry returned invalid ${kind} rect`);
  }
  const x = numField(raw, "x");
  const y = numField(raw, "y");
  const w = numField(raw, "w");
  const h = numField(raw, "h");
  if (x === null || y === null || w === null || h === null) {
    throw new Error(`selection_geometry ${kind} rect missing numeric fields`);
  }
  return { kind, x, y, w, h, color };
}

export function formatCellValue(raw: unknown): string {
  if (!isRecord(raw)) return "";
  const kind = strField(raw, "kind");
  if (kind === "number") {
    const n = numField(raw, "value");
    return n === null ? "" : String(n);
  }
  if (kind === "string" || kind === "error") return strField(raw, "value");
  if (kind === "boolean") {
    return boolField(raw, "value") === true ? "TRUE" : "FALSE";
  }
  return "";
}

export async function exportVectorPdf(
  format: VectorPdfFormat,
  bytes: Uint8Array,
  fontBytes: Uint8Array,
  fontFamily: string,
  outputWasmBytes: Uint8Array,
  title?: string,
): Promise<VectorPdfExportResult> {
  const exporter = await openOutputExporter(format, bytes, {
    wasm: outputWasmBytes,
    primaryFontFamily: fontFamily,
    fonts: [
      { faceId: 1n, version: 1n, family: fontFamily, sfntBytes: fontBytes },
    ],
  });
  try {
    return exporter.exportVectorPdf(undefined, {
      title: title ?? `WasmOffice ${format.toUpperCase()} Export`,
      compressStreams: true,
    });
  } finally {
    exporter.close();
  }
}

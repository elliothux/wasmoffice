import type {
  ProtocolDecodeXlsxImageRequest,
  ProtocolExtractXlsxBlocksRequest,
  ProtocolExtractXlsxBlocksResult,
  ProtocolExtractXlsxRowsRequest,
  ProtocolExtractXlsxRowsResult,
  ProtocolInspectXlsxFullRequest,
  ProtocolInspectXlsxFullResult,
  ProtocolRenderXlsxTargetRequest,
  ProtocolSearchXlsxStructuredRequest,
  ProtocolSearchXlsxStructuredResult,
  ProtocolXlsxImagePixels,
  ProtocolXlsxRenderTargetMeta,
} from "./protocol.generated.js";
import type { XlsxRuntime } from "./xlsx-session.js";

export type XlsxInspectFullRequest = ProtocolInspectXlsxFullRequest;
export type XlsxInspectFullResult = ProtocolInspectXlsxFullResult;
export type XlsxRenderTargetRequest = ProtocolRenderXlsxTargetRequest;
export type XlsxRenderTargetMeta = ProtocolXlsxRenderTargetMeta;
export interface XlsxRenderTargetResult {
  readonly scene: Uint8Array;
  readonly meta: ProtocolXlsxRenderTargetMeta;
}
export type XlsxDecodeImageRequest = ProtocolDecodeXlsxImageRequest;
export type XlsxImagePixels = ProtocolXlsxImagePixels;
export type XlsxExtractRowsRequest = ProtocolExtractXlsxRowsRequest;
export type XlsxExtractRowsResult = ProtocolExtractXlsxRowsResult;
export type XlsxExtractBlocksRequest = ProtocolExtractXlsxBlocksRequest;
export type XlsxExtractBlocksResult = ProtocolExtractXlsxBlocksResult;
export type XlsxSearchStructuredRequest = ProtocolSearchXlsxStructuredRequest;
export type XlsxSearchStructuredResult = ProtocolSearchXlsxStructuredResult;

export const xlsxP26P28Commands = {
  inspectXlsxFull(
    session: XlsxRuntime,
    command?: ProtocolInspectXlsxFullRequest,
  ): ProtocolInspectXlsxFullResult {
    return session.call<ProtocolInspectXlsxFullResult>({
      operation: "inspectXlsxFull",
      ...command,
    });
  },
  renderXlsxTarget(
    session: XlsxRuntime,
    command: ProtocolRenderXlsxTargetRequest,
  ): XlsxRenderTargetResult {
    const raw = session.call<{
      readonly sceneSlot?: number | undefined;
      readonly flatScene?: ArrayBuffer | undefined;
      readonly meta: ProtocolXlsxRenderTargetMeta;
    }>({
      operation: "renderXlsxTarget",
      ...command,
    });
    const scene =
      raw.flatScene instanceof ArrayBuffer
        ? new Uint8Array(raw.flatScene)
        : typeof raw.sceneSlot === "number" && raw.sceneSlot >= 0
          ? session.outputBytes(raw.sceneSlot)
          : new Uint8Array();
    return { scene, meta: raw.meta };
  },
  decodeXlsxImageRgba(
    session: XlsxRuntime,
    command: ProtocolDecodeXlsxImageRequest,
  ): ProtocolXlsxImagePixels {
    const raw = session.call<{
      readonly width: number;
      readonly height: number;
      readonly bytes: number;
    }>({
      operation: "decodeXlsxImageRgba",
      ...command,
    });
    const bytes = session.outputBytes(raw.bytes);
    return { width: raw.width, height: raw.height, bytes };
  },
  extractXlsxRows(
    session: XlsxRuntime,
    command: ProtocolExtractXlsxRowsRequest,
  ): ProtocolExtractXlsxRowsResult {
    return session.call<ProtocolExtractXlsxRowsResult>({
      operation: "extractXlsxRows",
      ...command,
    });
  },
  extractXlsxBlocks(
    session: XlsxRuntime,
    command: ProtocolExtractXlsxBlocksRequest,
  ): ProtocolExtractXlsxBlocksResult {
    return session.call<ProtocolExtractXlsxBlocksResult>({
      operation: "extractXlsxBlocks",
      ...command,
    });
  },
  searchXlsxStructured(
    session: XlsxRuntime,
    command: ProtocolSearchXlsxStructuredRequest,
  ): ProtocolSearchXlsxStructuredResult {
    return session.call<ProtocolSearchXlsxStructuredResult>({
      operation: "searchXlsxStructured",
      ...command,
    });
  },
};

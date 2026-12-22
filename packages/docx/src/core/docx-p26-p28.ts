import type {
  ProtocolDecodeDocxImageRequest,
  ProtocolDocxImagePixels,
  ProtocolDocxRenderRect,
  ProtocolExtractDocxBlocksRequest,
  ProtocolExtractDocxBlocksResult,
  ProtocolInspectDocxFullRequest,
  ProtocolInspectDocxFullResult,
  ProtocolRenderDocxTargetRequest,
  ProtocolRenderDocxTargetResult,
  ProtocolSearchDocxStructuredRequest,
  ProtocolSearchDocxStructuredResult,
} from "./protocol.generated.js";
import type { DocxRuntime } from "./docx-session.js";

export type DocxInspectFullRequest = ProtocolInspectDocxFullRequest;
export type DocxInspectFullResult = ProtocolInspectDocxFullResult;
export type DocxRenderRect = ProtocolDocxRenderRect;
export type DocxRenderTargetRequest = ProtocolRenderDocxTargetRequest;
export type DocxRenderTargetMeta = ProtocolRenderDocxTargetResult["meta"];
export interface DocxRenderTargetResult {
  readonly scene: Uint8Array;
  readonly meta: DocxRenderTargetMeta;
}
export type DocxDecodeImageRequest = ProtocolDecodeDocxImageRequest;
export type DocxImagePixels = ProtocolDocxImagePixels;
export type DocxExtractBlocksRequest = ProtocolExtractDocxBlocksRequest;
export type DocxExtractBlocksResult = ProtocolExtractDocxBlocksResult;
export type DocxSearchStructuredRequest = ProtocolSearchDocxStructuredRequest;
export type DocxSearchStructuredResult = ProtocolSearchDocxStructuredResult;

export const docxP26P28Commands = {
  inspectDocxFull(
    session: DocxRuntime,
    command: ProtocolInspectDocxFullRequest,
  ): ProtocolInspectDocxFullResult {
    return session.call<ProtocolInspectDocxFullResult>({
      ...command,
      operation: "inspectDocxFull",
    });
  },
  renderDocxTarget(
    session: DocxRuntime,
    command: ProtocolRenderDocxTargetRequest,
  ): DocxRenderTargetResult {
    const raw = session.call<{
      readonly sceneSlot?: number | undefined;
      readonly flatScene?: ArrayBuffer | undefined;
      readonly meta: DocxRenderTargetMeta;
    }>({
      ...command,
      operation: "renderDocxTarget",
    });
    const scene =
      raw.flatScene instanceof ArrayBuffer
        ? new Uint8Array(raw.flatScene)
        : typeof raw.sceneSlot === "number" && raw.sceneSlot >= 0
          ? session.outputBytes(raw.sceneSlot)
          : new Uint8Array();
    return { scene, meta: raw.meta };
  },
  decodeDocxImageRgba(
    session: DocxRuntime,
    command: ProtocolDecodeDocxImageRequest,
  ): ProtocolDocxImagePixels {
    const raw = session.call<{
      readonly width: number;
      readonly height: number;
      readonly bytes: number;
    }>({
      ...command,
      operation: "decodeDocxImageRgba",
    });
    const bytes = session.outputBytes(raw.bytes);
    return { width: raw.width, height: raw.height, bytes };
  },
  extractDocxBlocks(
    session: DocxRuntime,
    command: ProtocolExtractDocxBlocksRequest,
  ): ProtocolExtractDocxBlocksResult {
    return session.call<ProtocolExtractDocxBlocksResult>({
      ...command,
      operation: "extractDocxBlocks",
    });
  },
  searchDocxStructured(
    session: DocxRuntime,
    command: ProtocolSearchDocxStructuredRequest,
  ): ProtocolSearchDocxStructuredResult {
    return session.call<ProtocolSearchDocxStructuredResult>({
      ...command,
      operation: "searchDocxStructured",
    });
  },
};

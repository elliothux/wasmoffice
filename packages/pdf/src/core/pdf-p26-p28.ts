import type {
  ProtocolExtractPdfBlocksRequest,
  ProtocolExtractPdfBlocksResult,
  ProtocolInspectPdfFullResult,
  ProtocolPdfExtractedBlock,
  ProtocolPdfExtractedGlyph,
  ProtocolPdfExtractedLine,
  ProtocolPdfRenderRect,
  ProtocolPdfRenderTargetMeta,
  ProtocolPdfStructuredSearchAnchor,
  ProtocolPdfStructuredSearchHit,
  ProtocolRenderPdfTargetRequest,
  ProtocolSearchPdfStructuredRequest,
  ProtocolSearchPdfStructuredResult,
} from "./protocol.generated.js";
import type { PdfRuntime } from "./pdf.js";

export type PdfInspectFullResult = ProtocolInspectPdfFullResult;
export type PdfRenderRect = ProtocolPdfRenderRect;
export type PdfRenderTargetRequest = ProtocolRenderPdfTargetRequest;
export type PdfRenderTargetMeta = ProtocolPdfRenderTargetMeta;
export interface PdfRenderTargetResult {
  readonly scene: Uint8Array;
  readonly meta: ProtocolPdfRenderTargetMeta;
}
export type PdfExtractBlocksRequest = ProtocolExtractPdfBlocksRequest;
export type PdfExtractBlocksResult = ProtocolExtractPdfBlocksResult;
export type PdfExtractedBlock = ProtocolPdfExtractedBlock;
export type PdfExtractedLine = ProtocolPdfExtractedLine;
export type PdfExtractedGlyph = ProtocolPdfExtractedGlyph;
export type PdfSearchStructuredRequest = ProtocolSearchPdfStructuredRequest;
export type PdfSearchStructuredResult = ProtocolSearchPdfStructuredResult;
export type PdfStructuredSearchHit = ProtocolPdfStructuredSearchHit;
export type PdfStructuredSearchAnchor = ProtocolPdfStructuredSearchAnchor;

export const pdfP26P28Commands = {
  inspectPdfFull(
    session: PdfRuntime,
    _command: Record<never, never>,
  ): ProtocolInspectPdfFullResult {
    return session.call<ProtocolInspectPdfFullResult>({
      operation: "inspectPdfFull",
    });
  },
  renderPdfTarget(
    session: PdfRuntime,
    command: ProtocolRenderPdfTargetRequest,
  ): PdfRenderTargetResult {
    const raw = session.call<{
      readonly sceneSlot?: number | undefined;
      readonly flatScene?: ArrayBuffer | undefined;
      readonly meta: ProtocolPdfRenderTargetMeta;
    }>({
      operation: "renderPdfTarget",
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
  extractPdfBlocks(
    session: PdfRuntime,
    command: ProtocolExtractPdfBlocksRequest,
  ): ProtocolExtractPdfBlocksResult {
    return session.call<ProtocolExtractPdfBlocksResult>({
      operation: "extractPdfBlocks",
      ...command,
    });
  },
  searchPdfStructured(
    session: PdfRuntime,
    command: ProtocolSearchPdfStructuredRequest,
  ): ProtocolSearchPdfStructuredResult {
    return session.call<ProtocolSearchPdfStructuredResult>({
      operation: "searchPdfStructured",
      ...command,
    });
  },
};

export type PdfP26P28Command = {
  [Operation in keyof typeof pdfP26P28Commands]: {
    operation: Operation;
  } & Parameters<(typeof pdfP26P28Commands)[Operation]>[1];
}[keyof typeof pdfP26P28Commands];

export type PdfP26P28Result<C extends PdfP26P28Command> = ReturnType<
  (typeof pdfP26P28Commands)[C["operation"]]
>;

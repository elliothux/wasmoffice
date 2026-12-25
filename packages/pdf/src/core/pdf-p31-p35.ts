import type { ProtocolPageGeometryIndex } from "@wasmoffice/wasm/protocol-manifest";
import type {
  ProtocolCompilePdfTemplateRequest,
  ProtocolCompilePdfTemplateResult,
  ProtocolExecuteBatchPdfRequest,
  ProtocolExecuteBatchPdfResult,
  ProtocolGeneratePdfTemplateRequest,
  ProtocolGeneratePdfTemplateResult,
  ProtocolPdfPageGeometryIndexRequest,
} from "./protocol.generated.js";
import type { PdfRuntime } from "./pdf.js";

export type PdfPageGeometryIndexRequest = ProtocolPdfPageGeometryIndexRequest;
export type PdfCompileTemplateRequest = ProtocolCompilePdfTemplateRequest;
export type PdfCompileTemplateResult = ProtocolCompilePdfTemplateResult;
export type PdfGenerateTemplateRequest = ProtocolGeneratePdfTemplateRequest;
export type PdfGenerateTemplateResult = ProtocolGeneratePdfTemplateResult;
export type PdfExecuteBatchRequest = ProtocolExecuteBatchPdfRequest;
export type PdfExecuteBatchResult = ProtocolExecuteBatchPdfResult;

interface RawGeneratePdfTemplateResult {
  readonly bytes: number | Uint8Array;
  readonly diagnostics: ProtocolGeneratePdfTemplateResult["diagnostics"];
}

export const pdfP31P35Commands = {
  pdfPageGeometryIndex(
    session: PdfRuntime,
    command: ProtocolPdfPageGeometryIndexRequest,
  ): ProtocolPageGeometryIndex {
    return session.call<ProtocolPageGeometryIndex>({
      ...command,
      operation: "pdfPageGeometryIndex",
    });
  },
  compilePdfTemplate(
    session: PdfRuntime,
    command: ProtocolCompilePdfTemplateRequest,
  ): ProtocolCompilePdfTemplateResult {
    return session.call<ProtocolCompilePdfTemplateResult>({
      ...command,
      operation: "compilePdfTemplate",
    });
  },
  generatePdfTemplate(
    session: PdfRuntime,
    command: ProtocolGeneratePdfTemplateRequest,
  ): ProtocolGeneratePdfTemplateResult {
    const raw = session.call<RawGeneratePdfTemplateResult>({
      ...command,
      operation: "generatePdfTemplate",
    });
    const bytes =
      raw.bytes instanceof Uint8Array
        ? raw.bytes
        : session.outputBytes(raw.bytes);
    return { bytes, diagnostics: raw.diagnostics };
  },
  executeBatchPdf(
    session: PdfRuntime,
    command: ProtocolExecuteBatchPdfRequest,
  ): ProtocolExecuteBatchPdfResult {
    return session.call<ProtocolExecuteBatchPdfResult>({
      ...command,
      operation: "executeBatchPdf",
    });
  },
};

export type PdfP31P35Command = {
  [Operation in keyof typeof pdfP31P35Commands]: {
    operation: Operation;
  } & Parameters<(typeof pdfP31P35Commands)[Operation]>[1];
}[keyof typeof pdfP31P35Commands];

export type PdfP31P35Result<C extends PdfP31P35Command> = ReturnType<
  (typeof pdfP31P35Commands)[C["operation"]]
>;

import type {
  ProtocolAuditReport,
  ProtocolDocumentOutlineResult,
  ProtocolScopeReadResult,
} from "@wasmoffice/wasm/protocol-manifest";
import type {
  ProtocolAuditPdfRequest,
  ProtocolOutlinePdfRequest,
  ProtocolReadPdfScopeRequest,
} from "./protocol.generated.js";
import type { PdfRuntime } from "./pdf.js";

export type PdfP36Command =
  | ({ operation: "outlinePdf" } & ProtocolOutlinePdfRequest)
  | ({ operation: "readPdfScope" } & ProtocolReadPdfScopeRequest)
  | ({ operation: "auditPdf" } & ProtocolAuditPdfRequest);

export type PdfP36Result<C extends PdfP36Command> = C extends {
  operation: "outlinePdf";
}
  ? ProtocolDocumentOutlineResult
  : C extends { operation: "readPdfScope" }
    ? ProtocolScopeReadResult
    : ProtocolAuditReport;

export const pdfP36Commands = {
  outlinePdf(
    session: PdfRuntime,
    command: ProtocolOutlinePdfRequest,
  ): ProtocolDocumentOutlineResult {
    return session.call<ProtocolDocumentOutlineResult>({
      ...command,
      operation: "outlinePdf",
    });
  },
  readPdfScope(
    session: PdfRuntime,
    command: ProtocolReadPdfScopeRequest,
  ): ProtocolScopeReadResult {
    return session.call<ProtocolScopeReadResult>({
      ...command,
      operation: "readPdfScope",
    });
  },
  auditPdf(
    session: PdfRuntime,
    command: ProtocolAuditPdfRequest,
  ): ProtocolAuditReport {
    return session.call<ProtocolAuditReport>({
      ...command,
      operation: "auditPdf",
    });
  },
};

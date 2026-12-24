import type {
  ProtocolAuditReport,
  ProtocolDocumentOutlineResult,
  ProtocolScopeReadResult,
} from "@wasmoffice/wasm/protocol-manifest";
import type {
  ProtocolAuditDocxRequest,
  ProtocolOutlineDocxRequest,
  ProtocolReadDocxScopeRequest,
} from "./protocol.generated.js";
import type { DocxRuntime } from "./docx-session.js";

export type DocxOutlineRequest = ProtocolOutlineDocxRequest;
export type DocxReadScopeRequest = ProtocolReadDocxScopeRequest;
export type DocxAuditRequest = ProtocolAuditDocxRequest;

export const docxP36Commands = {
  outlineDocx(
    session: DocxRuntime,
    command: ProtocolOutlineDocxRequest,
  ): ProtocolDocumentOutlineResult {
    return session.call<ProtocolDocumentOutlineResult>({
      ...command,
      operation: "outlineDocx",
    });
  },
  readDocxScope(
    session: DocxRuntime,
    command: ProtocolReadDocxScopeRequest,
  ): ProtocolScopeReadResult {
    return session.call<ProtocolScopeReadResult>({
      ...command,
      operation: "readDocxScope",
    });
  },
  auditDocx(
    session: DocxRuntime,
    command: ProtocolAuditDocxRequest,
  ): ProtocolAuditReport {
    return session.call<ProtocolAuditReport>({
      ...command,
      operation: "auditDocx",
    });
  },
};

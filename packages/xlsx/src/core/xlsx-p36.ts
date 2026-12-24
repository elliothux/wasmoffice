import type {
  ProtocolAuditReport,
  ProtocolDocumentOutlineResult,
  ProtocolScopeReadResult,
} from "@wasmoffice/wasm/protocol-manifest";
import type {
  ProtocolAuditXlsxRequest,
  ProtocolOutlineXlsxRequest,
  ProtocolReadXlsxScopeRequest,
} from "./protocol.generated.js";
import type { XlsxRuntime } from "./xlsx-session.js";

export type XlsxOutlineRequest = ProtocolOutlineXlsxRequest;
export type XlsxReadScopeRequest = ProtocolReadXlsxScopeRequest;
export type XlsxAuditRequest = ProtocolAuditXlsxRequest;

export const xlsxP36Commands = {
  outlineXlsx(
    session: XlsxRuntime,
    command: ProtocolOutlineXlsxRequest,
  ): ProtocolDocumentOutlineResult {
    return session.call<ProtocolDocumentOutlineResult>({
      ...command,
      operation: "outlineXlsx",
    });
  },
  readXlsxScope(
    session: XlsxRuntime,
    command: ProtocolReadXlsxScopeRequest,
  ): ProtocolScopeReadResult {
    return session.call<ProtocolScopeReadResult>({
      ...command,
      operation: "readXlsxScope",
    });
  },
  auditXlsx(
    session: XlsxRuntime,
    command: ProtocolAuditXlsxRequest,
  ): ProtocolAuditReport {
    return session.call<ProtocolAuditReport>({
      ...command,
      operation: "auditXlsx",
    });
  },
};

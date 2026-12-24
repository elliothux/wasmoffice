import type {
  ProtocolAuditReport,
  ProtocolDocumentOutlineResult,
  ProtocolScopeReadResult,
} from "@wasmoffice/wasm/protocol-manifest";
import type {
  ProtocolAuditPptxRequest,
  ProtocolOutlinePptxRequest,
  ProtocolReadPptxScopeRequest,
} from "./protocol.generated.js";
import type { PptxRuntime } from "./pptx-p26-p28.js";

export type PptxP36Command =
  | ({ operation: "outlinePptx" } & ProtocolOutlinePptxRequest)
  | ({ operation: "readPptxScope" } & ProtocolReadPptxScopeRequest)
  | ({ operation: "auditPptx" } & ProtocolAuditPptxRequest);

export const pptxP36Commands = {
  outlinePptx(
    session: PptxRuntime,
    command: ProtocolOutlinePptxRequest,
  ): ProtocolDocumentOutlineResult {
    return session.call<ProtocolDocumentOutlineResult>({
      ...command,
      operation: "outlinePptx",
    });
  },
  readPptxScope(
    session: PptxRuntime,
    command: ProtocolReadPptxScopeRequest,
  ): ProtocolScopeReadResult {
    return session.call<ProtocolScopeReadResult>({
      ...command,
      operation: "readPptxScope",
    });
  },
  auditPptx(
    session: PptxRuntime,
    command: ProtocolAuditPptxRequest,
  ): ProtocolAuditReport {
    return session.call<ProtocolAuditReport>({
      ...command,
      operation: "auditPptx",
    });
  },
};

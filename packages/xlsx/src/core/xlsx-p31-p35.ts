import type {
  ProtocolDiffPageResult,
  ProtocolPageGeometryIndex,
} from "@wasmoffice/wasm/protocol-manifest";
import type {
  ProtocolCloseXlsxDiffRequest,
  ProtocolCloseXlsxDiffResult,
  ProtocolCompareXlsxRequest,
  ProtocolCompareXlsxResult,
  ProtocolCompileXlsxTemplateRequest,
  ProtocolCompileXlsxTemplateResult,
  ProtocolExecuteBatchXlsxRequest,
  ProtocolExecuteBatchXlsxResult,
  ProtocolGenerateXlsxTemplateRequest,
  ProtocolGenerateXlsxTemplateResult,
  ProtocolGetXlsxDiffPageRequest,
  ProtocolXlsxPageGeometryIndexRequest,
} from "./protocol.generated.js";
import type { XlsxRuntime } from "./xlsx-session.js";

export type XlsxPageGeometryIndexRequest = ProtocolXlsxPageGeometryIndexRequest;
export type XlsxCompileTemplateRequest = ProtocolCompileXlsxTemplateRequest;
export type XlsxCompileTemplateResult = ProtocolCompileXlsxTemplateResult;
export type XlsxGenerateTemplateRequest = ProtocolGenerateXlsxTemplateRequest;
export type XlsxGenerateTemplateResult = ProtocolGenerateXlsxTemplateResult;
export type XlsxExecuteBatchRequest = ProtocolExecuteBatchXlsxRequest;
export type XlsxExecuteBatchResult = ProtocolExecuteBatchXlsxResult;
export type XlsxCompareRequest = ProtocolCompareXlsxRequest;
export type XlsxCompareResult = ProtocolCompareXlsxResult;
export type XlsxGetDiffPageRequest = ProtocolGetXlsxDiffPageRequest;
export type XlsxCloseDiffRequest = ProtocolCloseXlsxDiffRequest;
export type XlsxCloseDiffResult = ProtocolCloseXlsxDiffResult;

interface RawGenerateXlsxTemplateResult {
  readonly bytes: number | Uint8Array;
  readonly diagnostics: ProtocolGenerateXlsxTemplateResult["diagnostics"];
}

export const xlsxP31P35Commands = {
  xlsxPageGeometryIndex(
    session: XlsxRuntime,
    command: ProtocolXlsxPageGeometryIndexRequest,
  ): ProtocolPageGeometryIndex {
    return session.call<ProtocolPageGeometryIndex>({
      ...command,
      operation: "xlsxPageGeometryIndex",
    });
  },
  compileXlsxTemplate(
    session: XlsxRuntime,
    command: ProtocolCompileXlsxTemplateRequest,
  ): ProtocolCompileXlsxTemplateResult {
    return session.call<ProtocolCompileXlsxTemplateResult>({
      ...command,
      operation: "compileXlsxTemplate",
    });
  },
  generateXlsxTemplate(
    session: XlsxRuntime,
    command: ProtocolGenerateXlsxTemplateRequest,
  ): ProtocolGenerateXlsxTemplateResult {
    const raw = session.call<RawGenerateXlsxTemplateResult>({
      ...command,
      operation: "generateXlsxTemplate",
    });
    const bytes =
      raw.bytes instanceof Uint8Array
        ? raw.bytes
        : session.outputBytes(raw.bytes);
    return { bytes, diagnostics: raw.diagnostics };
  },
  executeBatchXlsx(
    session: XlsxRuntime,
    command: ProtocolExecuteBatchXlsxRequest,
  ): ProtocolExecuteBatchXlsxResult {
    return session.call<ProtocolExecuteBatchXlsxResult>({
      ...command,
      operation: "executeBatchXlsx",
    });
  },
  compareXlsx(
    session: XlsxRuntime,
    command: ProtocolCompareXlsxRequest,
  ): ProtocolCompareXlsxResult {
    return session.call<ProtocolCompareXlsxResult>({
      ...command,
      operation: "compareXlsx",
    });
  },
  getXlsxDiffPage(
    session: XlsxRuntime,
    command: ProtocolGetXlsxDiffPageRequest,
  ): ProtocolDiffPageResult {
    return session.call<ProtocolDiffPageResult>({
      ...command,
      operation: "getXlsxDiffPage",
    });
  },
  closeXlsxDiff(
    session: XlsxRuntime,
    command: ProtocolCloseXlsxDiffRequest,
  ): ProtocolCloseXlsxDiffResult {
    return session.call<ProtocolCloseXlsxDiffResult>({
      ...command,
      operation: "closeXlsxDiff",
    });
  },
};

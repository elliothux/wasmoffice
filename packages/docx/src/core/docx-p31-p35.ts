import type {
  ProtocolDiffPageResult,
  ProtocolPageGeometryIndex,
} from "@wasmoffice/wasm/protocol-manifest";
import type {
  ProtocolCloseDocxDiffRequest,
  ProtocolCloseDocxDiffResult,
  ProtocolCompareDocxRequest,
  ProtocolCompareDocxResult,
  ProtocolCompileDocxTemplateRequest,
  ProtocolCompileDocxTemplateResult,
  ProtocolDocxDiffGeometryRequest,
  ProtocolDocxDiffGeometryResult,
  ProtocolDocxPageGeometryIndexRequest,
  ProtocolExecuteBatchDocxRequest,
  ProtocolExecuteBatchDocxResult,
  ProtocolGenerateDocxTemplateRequest,
  ProtocolGenerateDocxTemplateResult,
  ProtocolGetDocxDiffPageRequest,
  ProtocolImportDocxMarkupRequest,
  ProtocolImportDocxMarkupResult,
} from "./protocol.generated.js";
import type { DocxRuntime } from "./docx-session.js";

export type DocxPageGeometryIndexRequest = ProtocolDocxPageGeometryIndexRequest;
export type DocxImportMarkupRequest = ProtocolImportDocxMarkupRequest;
export type DocxImportMarkupResult = ProtocolImportDocxMarkupResult;
export type DocxCompileTemplateRequest = ProtocolCompileDocxTemplateRequest;
export type DocxCompileTemplateResult = ProtocolCompileDocxTemplateResult;
export type DocxGenerateTemplateRequest = ProtocolGenerateDocxTemplateRequest;
export type DocxGenerateTemplateResult = ProtocolGenerateDocxTemplateResult;
export type DocxExecuteBatchRequest = ProtocolExecuteBatchDocxRequest;
export type DocxExecuteBatchResult = ProtocolExecuteBatchDocxResult;
export type DocxCompareRequest = ProtocolCompareDocxRequest;
export type DocxCompareResult = ProtocolCompareDocxResult;
export type DocxGetDiffPageRequest = ProtocolGetDocxDiffPageRequest;
export type DocxDiffGeometryRequest = ProtocolDocxDiffGeometryRequest;
export type DocxDiffGeometryResult = ProtocolDocxDiffGeometryResult;
export type DocxCloseDiffRequest = ProtocolCloseDocxDiffRequest;
export type DocxCloseDiffResult = ProtocolCloseDocxDiffResult;

interface RawGenerateDocxTemplateResult {
  readonly bytes: number | Uint8Array;
  readonly diagnostics: ProtocolGenerateDocxTemplateResult["diagnostics"];
}

export const docxP31P35Commands = {
  docxPageGeometryIndex(
    session: DocxRuntime,
    command: ProtocolDocxPageGeometryIndexRequest,
  ): ProtocolPageGeometryIndex {
    return session.call<ProtocolPageGeometryIndex>({
      ...command,
      operation: "docxPageGeometryIndex",
    });
  },
  importDocxMarkup(
    session: DocxRuntime,
    command: ProtocolImportDocxMarkupRequest,
  ): ProtocolImportDocxMarkupResult {
    return session.call<ProtocolImportDocxMarkupResult>({
      ...command,
      operation: "importDocxMarkup",
    });
  },
  compileDocxTemplate(
    session: DocxRuntime,
    command: ProtocolCompileDocxTemplateRequest,
  ): ProtocolCompileDocxTemplateResult {
    return session.call<ProtocolCompileDocxTemplateResult>({
      ...command,
      operation: "compileDocxTemplate",
    });
  },
  generateDocxTemplate(
    session: DocxRuntime,
    command: ProtocolGenerateDocxTemplateRequest,
  ): ProtocolGenerateDocxTemplateResult {
    const raw = session.call<RawGenerateDocxTemplateResult>({
      ...command,
      operation: "generateDocxTemplate",
    });
    const bytes =
      raw.bytes instanceof Uint8Array
        ? raw.bytes
        : session.outputBytes(raw.bytes);
    return { bytes, diagnostics: raw.diagnostics };
  },
  executeBatchDocx(
    session: DocxRuntime,
    command: ProtocolExecuteBatchDocxRequest,
  ): ProtocolExecuteBatchDocxResult {
    return session.call<ProtocolExecuteBatchDocxResult>({
      ...command,
      operation: "executeBatchDocx",
    });
  },
  compareDocx(
    session: DocxRuntime,
    command: ProtocolCompareDocxRequest,
  ): ProtocolCompareDocxResult {
    return session.call<ProtocolCompareDocxResult>({
      ...command,
      operation: "compareDocx",
    });
  },
  getDocxDiffPage(
    session: DocxRuntime,
    command: ProtocolGetDocxDiffPageRequest,
  ): ProtocolDiffPageResult {
    return session.call<ProtocolDiffPageResult>({
      ...command,
      operation: "getDocxDiffPage",
    });
  },
  docxDiffGeometry(
    session: DocxRuntime,
    command: ProtocolDocxDiffGeometryRequest,
  ): ProtocolDocxDiffGeometryResult {
    return session.call<ProtocolDocxDiffGeometryResult>({
      ...command,
      operation: "docxDiffGeometry",
    });
  },
  closeDocxDiff(
    session: DocxRuntime,
    command: ProtocolCloseDocxDiffRequest,
  ): ProtocolCloseDocxDiffResult {
    return session.call<ProtocolCloseDocxDiffResult>({
      ...command,
      operation: "closeDocxDiff",
    });
  },
};

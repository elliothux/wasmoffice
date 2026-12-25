import type {
  ProtocolDiffPageResult,
  ProtocolPageGeometryIndex,
} from "@wasmoffice/wasm/protocol-manifest";
import type {
  ProtocolClosePptxDiffRequest,
  ProtocolClosePptxDiffResult,
  ProtocolComparePptxRequest,
  ProtocolComparePptxResult,
  ProtocolCompilePptxTemplateRequest,
  ProtocolCompilePptxTemplateResult,
  ProtocolExecuteBatchPptxRequest,
  ProtocolExecuteBatchPptxResult,
  ProtocolGeneratePptxTemplateRequest,
  ProtocolGeneratePptxTemplateResult,
  ProtocolGetPptxDiffPageRequest,
  ProtocolPptxPageGeometryIndexRequest,
  ProtocolPptxPinnedImagesResult,
} from "./protocol.generated.js";
import type { PptxRuntime } from "./pptx-p26-p28.js";

export type PptxP31P35Command =
  | { operation: "pptxPinnedImages" }
  | ({
      operation: "pptxPageGeometryIndex";
    } & ProtocolPptxPageGeometryIndexRequest)
  | ({
      operation: "compilePptxTemplate";
    } & ProtocolCompilePptxTemplateRequest)
  | ({
      operation: "generatePptxTemplate";
    } & ProtocolGeneratePptxTemplateRequest)
  | ({ operation: "executeBatchPptx" } & ProtocolExecuteBatchPptxRequest)
  | ({ operation: "comparePptx" } & ProtocolComparePptxRequest)
  | ({ operation: "getPptxDiffPage" } & ProtocolGetPptxDiffPageRequest)
  | ({ operation: "closePptxDiff" } & ProtocolClosePptxDiffRequest);

interface RawGeneratePptxTemplateResult {
  readonly bytes: number | Uint8Array;
  readonly diagnostics: ProtocolGeneratePptxTemplateResult["diagnostics"];
}

export const pptxP31P35Commands = {
  pptxPinnedImages(session: PptxRuntime): ProtocolPptxPinnedImagesResult {
    return session.call<ProtocolPptxPinnedImagesResult>({
      operation: "pptxPinnedImages",
    });
  },
  pptxPageGeometryIndex(
    session: PptxRuntime,
    command: ProtocolPptxPageGeometryIndexRequest,
  ): ProtocolPageGeometryIndex {
    return session.call<ProtocolPageGeometryIndex>({
      ...command,
      operation: "pptxPageGeometryIndex",
    });
  },
  compilePptxTemplate(
    session: PptxRuntime,
    command: ProtocolCompilePptxTemplateRequest,
  ): ProtocolCompilePptxTemplateResult {
    return session.call<ProtocolCompilePptxTemplateResult>({
      ...command,
      operation: "compilePptxTemplate",
    });
  },
  generatePptxTemplate(
    session: PptxRuntime,
    command: ProtocolGeneratePptxTemplateRequest,
  ): ProtocolGeneratePptxTemplateResult {
    const raw = session.call<RawGeneratePptxTemplateResult>({
      ...command,
      operation: "generatePptxTemplate",
    });
    const bytes =
      raw.bytes instanceof Uint8Array
        ? raw.bytes
        : session.outputBytes(raw.bytes);
    return { bytes, diagnostics: raw.diagnostics };
  },
  executeBatchPptx(
    session: PptxRuntime,
    command: ProtocolExecuteBatchPptxRequest,
  ): ProtocolExecuteBatchPptxResult {
    return session.call<ProtocolExecuteBatchPptxResult>({
      ...command,
      operation: "executeBatchPptx",
    });
  },
  comparePptx(
    session: PptxRuntime,
    command: ProtocolComparePptxRequest,
  ): ProtocolComparePptxResult {
    return session.call<ProtocolComparePptxResult>({
      ...command,
      operation: "comparePptx",
    });
  },
  getPptxDiffPage(
    session: PptxRuntime,
    command: ProtocolGetPptxDiffPageRequest,
  ): ProtocolDiffPageResult {
    return session.call<ProtocolDiffPageResult>({
      ...command,
      operation: "getPptxDiffPage",
    });
  },
  closePptxDiff(
    session: PptxRuntime,
    command: ProtocolClosePptxDiffRequest,
  ): ProtocolClosePptxDiffResult {
    return session.call<ProtocolClosePptxDiffResult>({
      ...command,
      operation: "closePptxDiff",
    });
  },
};

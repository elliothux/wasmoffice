export * from "./foundation.js";
export * from "./protocol.generated.js";
export type { PageLayout, LayoutPreparation } from "./preview.js";
export { openDocx, instantiateDocx } from "./engine.js";
export * from "./chinese-font-sizes.js";
export type { DocxReviewView } from "./docx-command-review.js";
export type { DocxContentControl } from "./docx-content-controls.js";
export { bookmarkNamePattern } from "./docx-overview.js";
export * from "./docx-hit.js";
export {
  checkSectionBreak,
  type DocxPageSetup,
  type DocxSectionBreak as DocxFlowSectionBreak,
} from "./docx-sections.js";
export type {
  DocxDecodeImageRequest,
  DocxExtractBlocksRequest,
  DocxExtractBlocksResult,
  DocxImagePixels,
  DocxInspectFullRequest,
  DocxInspectFullResult,
  DocxRenderRect,
  DocxRenderTargetMeta,
  DocxRenderTargetRequest,
  DocxRenderTargetResult,
  DocxSearchStructuredRequest,
  DocxSearchStructuredResult,
} from "./docx-p26-p28.js";
export type {
  DocxCloseDiffRequest,
  DocxCloseDiffResult,
  DocxCompareRequest,
  DocxCompareResult,
  DocxCompileTemplateRequest,
  DocxCompileTemplateResult,
  DocxDiffGeometryRequest,
  DocxDiffGeometryResult,
  DocxExecuteBatchRequest,
  DocxExecuteBatchResult,
  DocxGenerateTemplateRequest,
  DocxGenerateTemplateResult,
  DocxGetDiffPageRequest,
  DocxImportMarkupRequest,
  DocxImportMarkupResult,
  DocxPageGeometryIndexRequest,
} from "./docx-p31-p35.js";

export { DocumentError } from "@wasmoffice/wasm";
export {
  Docx,
  type DocxExportPdfOptions,
  type DocxReplaceOptions,
  type DocxReplaceResult,
} from "./docx.js";
export {
  Xlsx,
  type XlsxCellInput,
  type XlsxCellSnapshot,
  type XlsxExportPdfOptions,
  type XlsxRecalculateOptions,
  type XlsxSheetInfo,
} from "./xlsx.js";
export {
  Pptx,
  type PptxExportPdfOptions,
  type PptxReplaceImageInput,
  type PptxReplaceOptions,
  type PptxSlideSummary,
} from "./pptx.js";
export {
  Pdf,
  type PdfExtractTextOptions,
  type PdfPageInfo,
  type PdfSearchHit,
  type PdfSearchOptions,
} from "./pdf.js";
export type {
  NodeCallOptions,
  NodeCreateOptions,
  NodeFontSource,
  NodeOpenInput,
  NodeOpenOptions,
  NodeSaveBytesOptions,
  NodeSaveOptions,
  NodeSaveTarget,
  NodeStreamSaveOptions,
  RandomAccessReader,
} from "./io.js";

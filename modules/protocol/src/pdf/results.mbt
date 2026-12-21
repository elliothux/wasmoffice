///|
/// Input and geometry limits reported by the PDF bridge.
#derive(ToJson)
pub(all) struct PdfInputLimits {
  fontBytes : Int32
  exportBytes : Int32
  rgbaBytes : Int32
  importBytes : Int32
  inkStrokeCount : Int32
  inkCoordinates : Int32
  textUnits : Int32
}

///|
/// Result payload for one streamed incremental PDF save chunk.
pub(all) struct PdfStreamChunkResult {
  offset : @common.DecimalOffset64
  bytes : @common.OutputSlot
  more : Bool
  validated : Bool
}

///|
/// Result payload returned by `rasterHeaderPdf` (header window or decoded RGBA).
pub(all) struct PdfRasterHeaderResult {
  width : Int32?
  height : Int32?
  allowTranspose : Bool?
  coreVerified : Bool?
  nextOffset : Double?
  error : String?
  bytes : @common.OutputSlot?
}

///|
/// Result payload carrying an exported or redacted PDF buffer and warnings.
#derive(ToJson)
pub(all) struct PdfExportOutput {
  revision : Int32
  bytes : @common.OutputSlot
  warnings : Array[String]
}

///|
/// Single output file produced by `splitPdfFiles`.
#derive(ToJson)
pub(all) struct PdfSplitFileOutput {
  name : String
  bytes : @common.OutputSlot
}

///|
/// Result payload returned by `splitPdfFiles`.
#derive(ToJson)
pub(all) struct PdfSplitFilesResult {
  revision : Int32
  files : Array[PdfSplitFileOutput]
}

///|
/// Result payload returned by `selectedPdfText`.
#derive(ToJson)
pub(all) struct SelectedPdfTextResult {
  text : String
}

///|
/// Result payload returned by `imagePdf` and `decodedImagePdf`.
pub(all) struct PdfImageResult {
  kind : String
  bytes : @common.OutputSlot
  width : Int32
  height : Int32
  sourceSamples : Bool
  header : @common.RasterHeader?
}

///|
/// Summary of one page in `PdfQuery`.
pub(all) struct PdfPageInfo {
  id : String
  object : Int32
  generation : Int32
  width : Double
  height : Double
  rotate : Int32
}

///|
/// Summary of one annotation in `PdfQuery`.
pub(all) struct PdfAnnotationSummary {
  id : String
  page : String
  kind : String
  text : String
  readOnlyReason : String
}

///|
/// Primary PDF session snapshot returned by open/query/mutation commands.
pub(all) struct PdfQuery {
  revision : Int32
  contentRevision : Int32
  page : String
  pages : Array[PdfPageInfo]
  annotations : Array[PdfAnnotationSummary]
  fields : Array[Json]
  readOnlyReason : String
  pageOrderReason : String
  canRotatePages : Bool
  linearized : Bool
  rangeBacked : Bool
  canUndo : Bool
  canRedo : Bool
  historyBytes : Int32
  modified : Bool
  diagnostics : Array[String]
}

///|
/// Result payload returned by `renderPdfPage` (before client span expansion).
pub(all) struct PdfPageRender {
  id : Int32
  page : String
  revision : Int32
  text : String
  spans : Array[Json]
  textComplete : Bool
  displayComplete : Bool
  diagnostics : Array[String]
  reused : Bool?
  readOnlyReason : String?
  regions : Array[Json]
  outlines : Array[Json]
  images : Array[String]
}

///|
/// Result payload returned by `hitTestPdf`.
pub(all) struct PdfHit {
  page : String
  layoutId : Int32
  revision : Int32
  offset : Int32
  annotation : @common.RequiredNullable[String]
}

///|
/// Single search hit entry included in `PdfSearchResult`.
pub(all) struct PdfPageSearchHit {
  start : Int32
  end : Int32
  quads : Array[Array[Double]]
}

///|
/// Result payload returned by `searchPdfPage`.
pub(all) struct PdfSearchResult {
  page : String
  revision : Int32
  complete : Bool
  hits : Array[PdfPageSearchHit]
  diagnostics : Array[String]
}

///|
/// Result payload returned by `extractPdfText`.
pub(all) struct PdfTextExtraction {
  page : String
  revision : Int32
  text : String
  spans : Array[Json]
  complete : Bool
  diagnostics : Array[String]
}

///|
/// Selected range slice entry included in `PdfRangeSelectionResult`.
pub(all) struct PdfSelectedPageRange {
  page : String
  start : Int32
  end : Int32
  quads : Array[Array[Double]]
}

///|
/// Result payload returned by `selectPdfRange` and `selectedPdfRange`.
pub(all) struct PdfRangeSelectionResult {
  revision : Int32
  text : String
  pages : Array[PdfSelectedPageRange]
}

///|
/// Result payload returned by `selectPdf`.
pub(all) struct PdfSelectionResult {
  page : String
  layoutId : Int32
  revision : Int32
  anchor : Int32
  focus : Int32
  quads : Array[Array[Double]]
}

///|
/// Result payload returned by `pdfMetadata`.
pub(all) struct PdfMetadata {
  revision : Int32
  fields : Map[String, String]
  readOnlyReason : String
}

///|
/// Result payload returned by `pdfNavigation`.
pub(all) struct PdfNavigation {
  revision : Int32
  outlines : Array[Json]
  links : Array[Json]
}

///|
/// Result payload returned by `pdfObjects`.
pub(all) struct PdfObjectsResult {
  revision : Int32
  page : String
  objects : Array[Json]
}

///|
/// Result payload returned by `pdfAnnotation`.
pub(all) struct PdfAnnotationDetail {
  revision : Int32
  page : String
  annotation : String
  kind : String
  style : Json
  points : Array[Double]
  strokes : Array[Array[Double]]
  arrow : Bool
  appearance : @common.RequiredNullable[Json]
  replyTo : String
  signature : Bool
}

///|
/// Single entry in `PdfAnnotationThread`.
pub(all) struct PdfAnnotationThreadEntry {
  id : String
  page : String
  parent : String
  text : String
  author : String
}

///|
/// Result payload returned by `pdfAnnotationThread`.
pub(all) struct PdfAnnotationThread {
  revision : Int32
  entries : Array[PdfAnnotationThreadEntry]
}

///|
/// Result payload returned by `pdfFieldDesign`.
pub(all) struct PdfFieldDesignResult {
  revision : Int32
  field : String
  spec : @common.RequiredNullable[Json]
  widgets : Array[Json]
  readOnlyReason : String
}

///|
/// Affected item entry in `PdfRedactionPreview`.
pub(all) struct PdfRedactionAffected {
  page : String
  x : Double
  y : Double
  width : Double
  height : Double
  kind : String
}

///|
/// Output region summary in `PdfRedactionPreview`.
pub(all) struct PdfRedactionRegionOutput {
  page : String
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
/// Result payload returned by `previewPdfRedaction`.
pub(all) struct PdfRedactionPreview {
  revision : Int32
  regions : Array[PdfRedactionRegionOutput]
  affected : Array[PdfRedactionAffected]
  warnings : Array[String]
  readOnlyReason : String
}

///|
/// Page mapping entry produced by `convertPdfOffice`.
#derive(ToJson)
pub(all) struct PdfConvertedPage {
  source : String
  target : Int32
}

///|
/// Result payload returned by `convertPdfOffice`.
pub(all) struct PdfOfficeConversion {
  revision : Int32
  format : String
  status : String
  reason : String
  warnings : Array[String]
  diagnostics : Array[Json]
  pages : Array[PdfConvertedPage]
  bytes : @common.NullableOutputSlot
}

///|
/// Request payload for `inspectXlsxFull`.
#derive(@json.FromJson)
pub(all) struct InspectXlsxFullRequest {
  quickOnly : Bool?
  maxMetadataInflateBytes : @common.RequestInt?
  maxReadBytes : @common.RequestInt?
}

///|
pub extend InspectXlsxFullRequest with @json.FromJson::{from_json}

///|
/// Request payload for `renderXlsxTarget`.
#derive(@json.FromJson)
pub(all) struct RenderXlsxTargetRequest {
  sheetId : String?
  range : String?
  page : @common.RequestInt?
  allowHidden : Bool?
  transparent : Bool?
  strictFonts : Bool?
  maxRows : @common.RequestInt?
  maxCols : @common.RequestInt?
}

///|
pub extend RenderXlsxTargetRequest with @json.FromJson::{from_json}

///|
/// Request payload for `decodeXlsxImageRgba`.
#derive(@json.FromJson)
pub(all) struct DecodeXlsxImageRequest {
  key : String
  maxBytes : @common.RequestInt?
}

///|
pub extend DecodeXlsxImageRequest with @json.FromJson::{from_json}

///|
/// Request payload for `extractXlsxRows`.
#derive(@json.FromJson)
pub(all) struct ExtractXlsxRowsRequest {
  sheetId : String
  range : String?
  sparse : Bool?
  batchSize : @common.RequestInt?
  startRow : @common.RequestInt?
  startCol : @common.RequestInt?
  startSegmentIndex : @common.RequestInt?
  maxBytes : @common.RequestInt?
  allowHidden : Bool?
}

///|
pub extend ExtractXlsxRowsRequest with @json.FromJson::{from_json}

///|
/// Request payload for `extractXlsxBlocks`.
#derive(@json.FromJson)
pub(all) struct ExtractXlsxBlocksRequest {
  startSheetIndex : @common.RequestInt?
  startRow : @common.RequestInt?
  startCol : @common.RequestInt?
  startSegmentIndex : @common.RequestInt?
  limit : @common.RequestInt?
  maxBytes : @common.RequestInt?
  allowHidden : Bool?
}

///|
pub extend ExtractXlsxBlocksRequest with @json.FromJson::{from_json}

///|
/// Request payload for `searchXlsxStructured`.
#derive(@json.FromJson)
pub(all) struct SearchXlsxStructuredRequest {
  query : String
  matchCase : Bool?
  limit : @common.RequestInt?
  allowHidden : Bool?
}

///|
pub extend SearchXlsxStructuredRequest with @json.FromJson::{from_json}

///|
/// Sheet summary entry inside `InspectXlsxFullResult`.
#derive(ToJson(fields(is_protected(rename="protected"))))
pub(all) struct XlsxInspectSheetInfo {
  id : String
  name : String
  visibility : String
  is_protected : Bool
  protectionKnown : Bool?
  kind : String
  deferred : Bool
  sparse : Bool
  materialized : Bool
}

///|
/// Workbook protection summary inside `InspectXlsxFullResult`.
#derive(ToJson(fields(is_protected(rename="protected"))))
pub(all) struct XlsxInspectWorkbookProtection {
  is_protected : Bool
  passwordRequired : Bool
  reason : String
}

///|
/// Sparse indexing state summary inside `InspectXlsxFullResult`.
pub(all) struct XlsxInspectSparseState {
  activeSparseSheet : @common.RequiredNullable[String]
  rowBlocksComplete : Bool
  indexedRows : Int32
  maxIndexedRow : Int32
  deferredSheets : Array[String]
  materializedSheets : Array[String]
  hasSparseEdits : Bool
}

///|
/// Capability entry inside `InspectXlsxFullResult`.
pub(all) struct XlsxInspectCapability {
  action : String
  status : String
  reason : String
  scope : String
  requiredResources : Array[String]
}

///|
/// Fidelity risk entry inside `InspectXlsxFullResult`.
pub(all) struct XlsxInspectRisk {
  kind : String
  part : String
  severity : String
  message : String
}

///|
/// Diagnostic entry inside `InspectXlsxFullResult`.
pub(all) struct XlsxInspectDiagnostic {
  code : String
  part : String
  message : String
}

///|
/// Result payload returned by `inspectXlsxFull`.
pub(all) struct InspectXlsxFullResult {
  format : String
  status : String?
  closed : Bool
  revision : Int32
  contentRevision : Int32
  mainPart : String
  metadata : Json
  metadataInflatedBytes : Int32?
  missing : Array[String]?
  date1904 : Bool?
  normalFont : String?
  fontKeys : Array[String]?
  sheets : Array[XlsxInspectSheetInfo]
  workbookProtection : XlsxInspectWorkbookProtection
  sparseState : XlsxInspectSparseState
  capabilities : Array[XlsxInspectCapability]
  fidelityRisks : Array[XlsxInspectRisk]
  diagnostics : Array[XlsxInspectDiagnostic]
  diagnosticsTruncated : Bool
}

///|
/// 2D affine transform inside `XlsxRenderTargetMeta`.
pub(all) struct XlsxRenderTransform {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

///|
/// Font substitution record inside `XlsxRenderTargetMeta`.
pub(all) struct XlsxRenderFontSubstitution {
  requested : String
  resolved : String
  reason : String
}

///|
/// Target descriptor inside `XlsxRenderTargetMeta`.
pub(all) struct XlsxRenderTargetTarget {
  kind : String
  sheetId : String
  range : @common.RequiredNullable[String]
  thumbnail : Bool?
  page : Int32?
  pageCount : Int32?
}

///|
/// Image pixel dimensions inside `XlsxRenderTargetMeta`.
pub(all) struct XlsxRenderImageDimension {
  key : String
  width : Int32
  height : Int32
}

///|
/// Metadata payload returned by `renderXlsxTarget`.
pub(all) struct XlsxRenderTargetMeta {
  target : XlsxRenderTargetTarget
  revision : Int32
  width : Double
  height : Double
  transform : XlsxRenderTransform
  transparent : Bool
  fontSubstitutions : Array[XlsxRenderFontSubstitution]
  degradations : Array[String]
  images : Array[String]
  imageDimensions : Array[XlsxRenderImageDimension]?
  trailingMetadataComplete : Bool?
}

///|
/// Result payload returned by `renderXlsxTarget`.
pub(all) struct RenderXlsxTargetResult {
  sceneSlot : @common.SceneSlot
  meta : XlsxRenderTargetMeta
}

///|
/// Result payload returned by `decodeXlsxImageRgba`.
pub(all) struct XlsxImagePixels {
  width : Int32
  height : Int32
  bytes : @common.OutputSlot
}

///|
/// Extracted cell descriptor inside `XlsxExtractedRowSegment` and `XlsxExtractedBlock`.
pub(all) struct XlsxExtractedCell {
  a1 : String
  row : Int32
  col : Int32
  valueKind : String
  value : Json
  formula : @common.RequiredNullable[String]
  cachedValue : Json
  cacheStatus : String
  displayValue : String
  error : @common.RequiredNullable[String]
  mergeMaster : @common.RequiredNullable[String]
  styleOnly : Bool
}

///|
/// Row segment entry inside `ExtractXlsxRowsResult`.
pub(all) struct XlsxExtractedRowSegment {
  row : Int32
  segmentIndex : Int32
  hasMore : Bool
  startCol : Int32
  endCol : Int32
  cells : Array[XlsxExtractedCell]
}

///|
/// Result payload returned by `extractXlsxRows`.
pub(all) struct ExtractXlsxRowsResult {
  sheetId : String
  rows : Array[XlsxExtractedRowSegment]
  nextRow : @common.RequiredNullable[Int32]
  nextCol : @common.RequiredNullable[Int32]
  nextSegmentIndex : @common.RequiredNullable[Int32]
  done : Bool
  truncated : Bool
  endReason : String
  mergesComplete : Bool
  revision : Int32
}

///|
/// Block location descriptor inside `XlsxExtractedBlock`.
pub(all) struct XlsxExtractedBlockLocation {
  format : String
  sheetId : String
  row : Int32
  startCol : Int32
  endCol : Int32
  range : String
}

///|
/// Extracted row block entry inside `ExtractXlsxBlocksResult`.
pub(all) struct XlsxExtractedBlock {
  kind : String
  sheetId : String
  sheetName : String
  sheetIndex : Int32
  row : Int32
  segmentIndex : Int32
  hasMore : Bool
  startCol : Int32
  endCol : Int32
  text : String
  cells : Array[XlsxExtractedCell]
  location : XlsxExtractedBlockLocation
}

///|
/// Result payload returned by `extractXlsxBlocks`.
pub(all) struct ExtractXlsxBlocksResult {
  blocks : Array[XlsxExtractedBlock]
  nextSheetIndex : @common.RequiredNullable[Int32]
  nextRow : @common.RequiredNullable[Int32]
  nextCol : @common.RequiredNullable[Int32]
  nextSegmentIndex : @common.RequiredNullable[Int32]
  done : Bool
  truncated : Bool
  endReason : String
  mergesComplete : Bool
  revision : Int32
}

///|
/// Match location descriptor inside `XlsxStructuredSearchHit`.
pub(all) struct XlsxStructuredSearchLocation {
  format : String
  sheetId : String
  a1 : String
  row : Int32
  col : Int32
  matchStart : Int32
  matchEnd : Int32
}

///|
/// Structured search hit entry inside `SearchXlsxStructuredResult`.
pub(all) struct XlsxStructuredSearchHit {
  sheetId : String
  sheetName : String
  sheetIndex : Int32
  a1 : String
  row : Int32
  col : Int32
  hidden : Bool
  matchField : String
  matchStart : Int32
  matchEnd : Int32
  excerpt : String
  location : XlsxStructuredSearchLocation
}

///|
/// Result payload returned by `searchXlsxStructured`.
pub(all) struct SearchXlsxStructuredResult {
  hits : Array[XlsxStructuredSearchHit]
  truncated : Bool
  endReason : String
  revision : Int32
}

///|
/// Logical page rectangle for targeted PDF rendering.
#derive(@json.FromJson)
pub(all) struct PdfRenderRect {
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend PdfRenderRect with @json.FromJson::{from_json}

///|
/// Request payload for `renderPdfTarget`.
#derive(@json.FromJson)
pub(all) struct RenderPdfTargetRequest {
  page : @common.RequestInt?
  rect : PdfRenderRect?
  transparent : Bool?
  strictFonts : Bool?
  profile : @common.RequestProfile?
  maxImageBytes : @common.RequestInt?
  maxSceneBytes : @common.RequestInt?
  deferFlateDecode : Bool?
}

///|
pub extend RenderPdfTargetRequest with @json.FromJson::{from_json}

///|
/// Request payload for `extractPdfBlocks`.
#derive(@json.FromJson)
pub(all) struct ExtractPdfBlocksRequest {
  page : @common.RequestInt
  includeHidden : Bool?
  startIndex : @common.RequestInt?
  limit : @common.RequestInt?
  maxBytes : @common.RequestInt?
}

///|
pub extend ExtractPdfBlocksRequest with @json.FromJson::{from_json}

///|
/// Request payload for `searchPdfStructured`.
#derive(@json.FromJson)
pub(all) struct SearchPdfStructuredRequest {
  query : String
  matchCase : Bool?
  limit : @common.RequestInt?
  startPage : @common.RequestInt?
  endPage : @common.RequestInt?
}

///|
pub extend SearchPdfStructuredRequest with @json.FromJson::{from_json}

///|
/// Measured count entry in `InspectPdfFullResult`.
pub(all) struct PdfInspectCount {
  value : Int32
  source : String
}

///|
/// Page summary entry in `InspectPdfFullResult`.
pub(all) struct PdfInspectPageInfo {
  page : Int32
  id : String
  width : Double
  height : Double
  rotate : Int32
}

///|
/// Effective PDF permission flags in `InspectPdfFullResult`.
pub(all) struct PdfInspectPermissions {
  encrypted : Bool
  can_copy : Bool
  can_extract : Bool
  can_edit : Bool
  can_annotate : Bool
  can_fill_forms : Bool
  can_assemble : Bool
  certified : Bool
  signed : Bool
}

///|
/// Capability entry in `InspectPdfFullResult`.
pub(all) struct PdfInspectCapability {
  action : String
  status : String
  reason : String
  scope : String
  requiredResources : Array[String]
}

///|
/// Fidelity risk entry in `InspectPdfFullResult`.
pub(all) struct PdfInspectFidelityRisk {
  kind : String
  severity : String
  reason : String
  scope : String
}

///|
/// Diagnostic entry in `InspectPdfFullResult`.
pub(all) struct PdfInspectDiagnostic {
  code : String
  part : String
  message : String
  action : String
}

///|
/// Result payload returned by `inspectPdfFull`.
pub(all) struct InspectPdfFullResult {
  format : String
  status : String
  depth : String
  revision : Int32
  contentRevision : Int32
  modified : Bool
  rangeBacked : Bool
  linearized : Bool
  pageCount : PdfInspectCount
  pages : Array[PdfInspectPageInfo]
  metadata : Map[String, String]
  permissions : PdfInspectPermissions
  capabilities : Array[PdfInspectCapability]
  fidelityRisks : Array[PdfInspectFidelityRisk]
  diagnostics : Array[PdfInspectDiagnostic]
  diagnosticsTruncated : Bool
}

///|
/// 2D affine matrix serialized as `{ a, b, c, d, e, f }`.
pub(all) struct PdfMatrix {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

///|
/// Output rectangle inside `PdfRenderTargetTarget`.
pub(all) struct PdfRenderTargetRectOutput {
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
/// Target descriptor inside `PdfRenderTargetMeta`.
pub(all) struct PdfRenderTargetTarget {
  kind : String
  page : Int32
  pageId : String
  rect : @common.RequiredNullable[PdfRenderTargetRectOutput]
}

///|
/// Font substitution entry in `PdfRenderTargetMeta`.
pub(all) struct PdfFontSubstitution {
  font : String
  kind : String
  message : String
}

///|
/// Image metadata entry in `PdfRenderTargetMeta`.
pub(all) struct PdfRenderTargetImage {
  key : String
  width : Int32
  height : Int32
  encoding : String
  rawBytes : Int32?
}

///|
/// Metadata payload returned by `renderPdfTarget`.
pub(all) struct PdfRenderTargetMeta {
  target : PdfRenderTargetTarget
  revision : Int32
  layoutId : Int32?
  width : Double
  height : Double
  cropBox : Array[Double]
  rotation : Int32
  transform : PdfMatrix
  displayMatrix : PdfMatrix
  transparent : Bool
  fontSubstitutions : Array[PdfFontSubstitution]
  degradations : Array[String]
  images : Array[PdfRenderTargetImage]
  outlines : Array[Json]
}

///|
/// Result payload returned by `renderPdfTarget`.
pub(all) struct RenderPdfTargetResult {
  sceneSlot : @common.SceneSlot
  meta : PdfRenderTargetMeta
}

///|
/// Extracted glyph entry inside `PdfExtractedLine`.
pub(all) struct PdfExtractedGlyph {
  text : String
  startUtf16 : Int32
  endUtf16 : Int32
  displayStartUtf16 : Int32
  displayEndUtf16 : Int32
  quad : Array[Double]
  mapped : Bool
  invisible : Bool
}

///|
/// Extracted line entry inside `PdfExtractedBlock`.
pub(all) struct PdfExtractedLine {
  text : String
  startUtf16 : Int32
  endUtf16 : Int32
  quad : Array[Double]
  glyphs : Array[PdfExtractedGlyph]
}

///|
/// Extracted block entry inside `ExtractPdfBlocksResult`.
pub(all) struct PdfExtractedBlock {
  id : String
  kind : String
  text : String
  quad : Array[Double]
  lines : Array[PdfExtractedLine]
}

///|
/// Result payload returned by `extractPdfBlocks`.
pub(all) struct ExtractPdfBlocksResult {
  page : Int32
  pageId : String
  revision : Int32
  width : Double
  height : Double
  cropBox : Array[Double]
  rotation : Int32
  displayMatrix : PdfMatrix
  blocks : Array[PdfExtractedBlock]
  nextIndex : @common.RequiredNullable[Int32]
  hasMore : Bool
  truncated : Bool
  endReason : String
  reason : @common.RequiredNullable[String]
  uncertainColumns : Bool
  diagnostics : Array[String]
  textComplete : Bool
  displayComplete : Bool
}

///|
/// Structured search hit anchor in `PdfStructuredSearchHit`.
pub(all) struct PdfStructuredSearchAnchor {
  part : String
  page : Int32
  pageId : String
  blockId : String
  blockIndex : Int32
  startUtf16 : Int32
  endUtf16 : Int32
}

///|
/// Single hit entry returned by `searchPdfStructured`.
pub(all) struct PdfStructuredSearchHit {
  anchor : PdfStructuredSearchAnchor
  excerpt : String
  page : Int32
  pageId : String
  startUtf16 : Int32
  endUtf16 : Int32
  quads : Array[Array[Double]]
}

///|
/// Result payload returned by `searchPdfStructured`.
pub(all) struct SearchPdfStructuredResult {
  hits : Array[PdfStructuredSearchHit]
  truncated : Bool
  endReason : String
  revision : Int32
}

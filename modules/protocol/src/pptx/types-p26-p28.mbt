///|
/// Request payload for `inspectPptxFull`.
#derive(@json.FromJson)
pub(all) struct InspectPptxFullRequest {
  quickOnly : Bool?
  maxMetadataInflateBytes : @common.RequestInt?
  maxReadBytes : @common.RequestInt?
}

///|
pub extend InspectPptxFullRequest with @json.FromJson::{from_json}

///|
/// Logical-point crop rectangle for `renderPptxTarget`.
#derive(@json.FromJson)
pub(all) struct PptxRenderRect {
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend PptxRenderRect with @json.FromJson::{from_json}

///|
/// Request payload for `renderPptxTarget`.
#derive(@json.FromJson)
pub(all) struct RenderPptxTargetRequest {
  slide : @common.RequestInt?
  rect : PptxRenderRect?
  allowHidden : Bool?
  transparent : Bool?
  strictFonts : Bool?
  profile : @common.RequestProfile?
}

///|
pub extend RenderPptxTargetRequest with @json.FromJson::{from_json}

///|
/// Request payload for `decodePptxImageRgba`.
#derive(@json.FromJson)
pub(all) struct DecodePptxImageRequest {
  key : String
  maxBytes : @common.RequestInt?
}

///|
pub extend DecodePptxImageRequest with @json.FromJson::{from_json}

///|
/// Non-mutating text range geometry query inside `ExtractPptxBlocksRequest`.
#derive(@json.FromJson)
pub(all) struct PptxMeasureTextRange {
  slideIndex : @common.RequestInt
  objectPath : String
  startUtf16 : @common.RequestInt
  endUtf16 : @common.RequestInt
}

///|
pub extend PptxMeasureTextRange with @json.FromJson::{from_json}

///|
/// Request payload for `extractPptxBlocks`.
#derive(@json.FromJson)
pub(all) struct ExtractPptxBlocksRequest {
  startSlide : @common.RequestInt?
  limit : @common.RequestInt?
  maxBytes : @common.RequestInt?
  includeHidden : Bool?
  includeNotes : Bool?
  includeMaster : Bool?
  measureRange : PptxMeasureTextRange?
  profile : @common.RequestProfile?
}

///|
pub extend ExtractPptxBlocksRequest with @json.FromJson::{from_json}

///|
/// Request payload for `searchPptxStructured`.
#derive(@json.FromJson)
pub(all) struct SearchPptxStructuredRequest {
  query : String
  matchCase : Bool?
  limit : @common.RequestInt?
  includeHidden : Bool?
  includeNotes : Bool?
}

///|
pub extend SearchPptxStructuredRequest with @json.FromJson::{from_json}

///|
/// Slide inspection entry included in `PptxInspectFullResult`.
pub(all) struct PptxInspectSlideInfo {
  index : Int32
  part : String
  hidden : Bool
  hasNotes : Bool
  readOnly : Bool
  readOnlyReason : String
}

///|
/// Protection summary included in `PptxInspectFullResult`.
pub(all) struct PptxInspectProtection {
  readOnly : Bool
  modifyVerifier : Bool
  reason : String
  readOnlySlides : Int32
  readOnlyObjects : Int32
}

///|
/// Capability readiness entry included in `PptxInspectFullResult`.
pub(all) struct PptxInspectCapability {
  action : String
  status : String
  reason : String
  scope : String
  requiredResources : Array[String]
}

///|
/// Diagnostic entry included in `PptxInspectFullResult`.
pub(all) struct PptxInspectDiagnostic {
  code : String
  part : String
  object : String
  message : String
  suggestedAction : String
  approximation : Bool
}

///|
/// Result payload returned by `inspectPptxFull`.
pub(all) struct PptxInspectFullResult {
  format : String
  depth : String
  status : String
  source : String
  countSource : String
  revision : Int32
  contentRevision : Int32
  metadata : Json
  metadataInflatedBytes : Int32?
  missing : Array[String]?
  width : Double?
  height : Double?
  slideCount : Int32
  visibleSlideCount : Int32
  slides : Array[PptxInspectSlideInfo]
  protection : PptxInspectProtection
  readOnly : Bool
  readOnlyReason : String
  capabilities : Array[PptxInspectCapability]
  risks : Array[Json]
  diagnostics : Array[PptxInspectDiagnostic]
  diagnosticsTotal : Int32
  diagnosticsTruncated : Bool
}

///|
/// Logical-point bounds recorded in `renderPptxTarget` metadata.
pub(all) struct PptxRenderBounds {
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
/// Affine 2D transform recorded in `renderPptxTarget` metadata.
pub(all) struct PptxRenderTransform {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

///|
/// Font substitution record emitted by `renderPptxTarget`.
pub(all) struct PptxFontSubstitution {
  requested : String
  resolved : @common.RequiredNullable[String]
  reason : String
}

///|
/// Degradation notice emitted by `renderPptxTarget`.
pub(all) struct PptxRenderDegradation {
  code : String
  part : String
  object : String
  message : String
}

///|
/// Target slide descriptor emitted by `renderPptxTarget`.
pub(all) struct PptxRenderTargetInfo {
  kind : String
  slide : Int32
  part : String
  hidden : Bool
  rect : PptxRenderBounds?
}

///|
/// Image pixel dimensions inside `PptxRenderTargetMeta`.
pub(all) struct PptxRenderImageDimension {
  key : String
  width : Int32
  height : Int32
}

///|
/// Metadata payload returned alongside `flatScene` by `renderPptxTarget`.
pub(all) struct PptxRenderTargetMeta {
  target : PptxRenderTargetInfo
  revision : Int32
  slideCount : Int32
  width : Double
  height : Double
  transform : PptxRenderTransform
  transparent : Bool
  fontSubstitutions : Array[PptxFontSubstitution]
  degradations : Array[PptxRenderDegradation]
  images : Array[String]
  imageDimensions : Array[PptxRenderImageDimension]?
}

///|
/// Result payload returned by `renderPptxTarget`.
pub(all) struct RenderPptxTargetResult {
  sceneSlot : @common.SceneSlot
  meta : PptxRenderTargetMeta
}

///|
/// Result payload returned by `decodePptxImageRgba`.
#derive(ToJson)
pub(all) struct DecodePptxImageResult {
  width : Int32
  height : Int32
  bytes : @common.OutputSlot
}

///|
/// Stable PPTX anchor included in extracted blocks and structured search hits.
#derive(ToJson)
pub(all) struct PptxAnchor {
  kind : String
  slidePart : String
  slideIndex : Int32
  objectPath : String
  startUtf16 : Int32?
  endUtf16 : Int32?
}

///|
/// Extracted slide block returned in `ExtractPptxBlocksResult`.
pub(all) struct PptxExtractedSlideBlock {
  kind : String
  slideIndex : Int32
  slidePart : String
  hidden : Bool
  text : String
  objects : Array[Json]
  notes : @common.RequiredNullable[Json]
  deduplicatedSources : Array[String]
  unknownObjects : Array[Json]
  location : PptxAnchor
}

///|
/// Axis-aligned bounding rectangle in slide logical points for `measuredRects`.
pub(all) struct PptxMeasuredRect {
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
/// Result payload returned by `extractPptxBlocks`.
pub(all) struct ExtractPptxBlocksResult {
  blocks : Array[PptxExtractedSlideBlock]
  nextSlide : @common.RequiredNullable[Int32]
  done : Bool
  truncated : Bool
  endReason : String
  revision : Int32
  measuredRects : Array[PptxMeasuredRect]?
}

///|
/// Single hit entry returned in `SearchPptxStructuredResult`.
#derive(ToJson(fields(matched_text(rename="match"))))
pub(all) struct PptxStructuredSearchHit {
  kind : String
  slideIndex : Int32
  slidePart : String
  objectPath : String
  objectId : @common.RequiredNullable[String]
  startUtf16 : Int32
  endUtf16 : Int32
  matched_text : String
  excerpt : String
  location : PptxAnchor
}

///|
/// Result payload returned by `searchPptxStructured`.
pub(all) struct SearchPptxStructuredResult {
  hits : Array[PptxStructuredSearchHit]
  truncated : Bool
  endReason : String
  revision : Int32
}

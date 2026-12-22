///|
/// Request payload for `inspectDocxFull`.
#derive(@json.FromJson)
pub(all) struct InspectDocxFullRequest {
  profile : @common.RequestProfile?
  quickOnly : Bool?
  maxMetadataInflateBytes : @common.RequestInt?
  maxReadBytes : @common.RequestInt?
}

///|
pub extend InspectDocxFullRequest with @json.FromJson::{from_json}

///|
/// Opaque JSON report returned by `inspectDocxFull`.
pub type InspectDocxFullResult = Json

///|
/// Crop rectangle in page points for `renderDocxTarget`.
#derive(@json.FromJson)
pub(all) struct DocxRenderRect {
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend DocxRenderRect with @json.FromJson::{from_json}

///|
/// Request payload for `renderDocxTarget`.
#derive(@json.FromJson)
pub(all) struct RenderDocxTargetRequest {
  page : @common.RequestInt
  profile : @common.RequestProfile?
  rect : DocxRenderRect?
  transparent : Bool?
  strictFonts : Bool?
}

///|
pub extend RenderDocxTargetRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `renderDocxTarget`.
pub(all) struct RenderDocxTargetResult {
  sceneSlot : @common.SceneSlot
  meta : Json
}

///|
/// Request payload for `decodeDocxImageRgba`.
#derive(@json.FromJson)
pub(all) struct DecodeDocxImageRequest {
  key : String
  maxBytes : @common.RequestInt?
}

///|
pub extend DecodeDocxImageRequest with @json.FromJson::{from_json}

///|
/// Request payload for `extractDocxBlocks`.
#derive(@json.FromJson)
pub(all) struct ExtractDocxBlocksRequest {
  startIndex : @common.RequestInt?
  limit : @common.RequestInt?
  maxBytes : @common.RequestInt?
  includeHeadersFooters : Bool?
  includeFootnotes : Bool?
  includeComments : Bool?
  includeDeleted : Bool?
}

///|
pub extend ExtractDocxBlocksRequest with @json.FromJson::{from_json}

///|
/// Opaque JSON payload returned by `extractDocxBlocks`.
pub type ExtractDocxBlocksResult = Json

///|
/// Request payload for `searchDocxStructured`.
#derive(@json.FromJson)
pub(all) struct SearchDocxStructuredRequest {
  query : String
  matchCase : Bool?
  limit : @common.RequestInt?
  includeHeadersFooters : Bool?
  includeFootnotes : Bool?
}

///|
pub extend SearchDocxStructuredRequest with @json.FromJson::{from_json}

///|
/// Opaque JSON payload returned by `searchDocxStructured`.
pub type SearchDocxStructuredResult = Json

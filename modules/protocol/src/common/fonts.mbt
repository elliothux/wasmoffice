///|
/// Shared P55 font control and Pull transport protocol types.

///|
/// Request payload for `setFontCatalog`.
#derive(@json.FromJson)
pub(all) struct SetFontCatalogRequest {
  sourceKey : String
  kind : String
  trust : String?
  manifestJson : String
}

///|
pub extend SetFontCatalogRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `setFontCatalog`.
#derive(ToJson)
pub(all) struct SetFontCatalogResult {
  sourceKey : String
  catalogEpoch : Int32
  fileCount : Int32
  faceCount : Int32
}

///|
pub extend SetFontCatalogResult with ToJson::{to_json}

///|
/// Optional elastic font budget overrides accepted by `setFontPolicy`.
#derive(@json.FromJson, ToJson)
pub(all) struct FontBudgetRequest {
  maxActiveFacesPerDoc : RequestInt?
  maxResidentBytes : RequestInt?
  maxSingleFileBytes : RequestInt?
  maxDecompressedWoff2Bytes : RequestInt?
  maxInFlightDecodeBytes : RequestInt?
  maxCatalogFaces : RequestInt?
  maxBitmapPixels : RequestInt?
  maxBitmapBatchBytes : RequestInt?
  maxConcurrentFetches : RequestInt?
  maxFetchRoundsPerStage : RequestInt?
}

///|
pub extend FontBudgetRequest with @json.FromJson::{from_json}

///|
pub extend FontBudgetRequest with ToJson::{to_json}

///|
/// Request payload for `setFontPolicy`.
#derive(@json.FromJson)
pub(all) struct SetFontPolicyRequest {
  mode : String?
  allowSyntheticBold : Bool?
  allowFallback : Bool?
  allowedAliases : Array[String]?
  budget : FontBudgetRequest?
}

///|
pub extend SetFontPolicyRequest with @json.FromJson::{from_json}

///|
/// Loaded face metadata included in `FontSnapshotResult`.
#derive(ToJson)
pub(all) struct FontSnapshotFace {
  identity : String
  face : Int32
  variation : String
  sha256 : String
}

///|
pub extend FontSnapshotFace with ToJson::{to_json}

///|
/// Result payload returned by `getFontSnapshot` and `setFontPolicy`.
#derive(ToJson)
pub(all) struct FontSnapshotResult {
  snapshotId : String
  catalogEpoch : Int32
  fontEpoch : Int32
  residentFaces : Int32
  residentBytes : Int32
  catalogFaces : Int32
  pendingRequests : Int32
  loadedFaces : Array[FontSnapshotFace]
}

///|
pub extend FontSnapshotResult with ToJson::{to_json}

///|
/// Request payload for `supplyFontResource`.
#derive(@json.FromJson)
pub(all) struct SupplyFontResourceRequest {
  operationId : RequestInt
  requestId : RequestInt
  status : String
  bytes : AttachmentSlot?
  reason : String?
}

///|
pub extend SupplyFontResourceRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `supplyFontResource`.
#derive(ToJson)
pub(all) struct SupplyFontResourceResult {
  acknowledged : Bool
  operationId : Int32
  requestId : Int32
  pendingRequests : Int32
}

///|
pub extend SupplyFontResourceResult with ToJson::{to_json}

///|
/// Request payload for `resumeFontOperation` and `cancelFontOperation`.
#derive(@json.FromJson)
pub(all) struct FontOperationRequest {
  operationId : RequestInt
}

///|
pub extend FontOperationRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `cancelFontOperation`.
#derive(ToJson)
pub(all) struct CancelFontOperationResult {
  cancelled : Bool
  operationId : Int32
}

///|
pub extend CancelFontOperationResult with ToJson::{to_json}

///|
/// Dynamic result payload returned by `resumeFontOperation`.
pub type FontResumeResult = Json

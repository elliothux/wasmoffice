///|
/// Request payload for operations taking no parameters beyond `operation`.
#derive(@json.FromJson)
pub(all) struct EmptyRequest {
  placeholder : Unit?
}

///|
pub extend EmptyRequest with @json.FromJson::{from_json}

///|
/// Request payload selecting an existing layout snapshot by ID.
#derive(@json.FromJson)
pub(all) struct LayoutIdRequest {
  layoutId : RequestInt
}

///|
pub extend LayoutIdRequest with @json.FromJson::{from_json}

///|
/// Shared ranged-reader initialization request across office formats.
#derive(@json.FromJson)
pub(all) struct StartReaderRequest {
  size : RequestInt64
  budget : ArchiveBudget
  date : String?
  dateTime : String?
}

///|
pub extend StartReaderRequest with @json.FromJson::{from_json}

///|
/// Shared ranged-reader byte-slice supply request.
#derive(@json.FromJson)
pub(all) struct SupplyRangeRequest {
  bytes : AttachmentSlot
}

///|
pub extend SupplyRangeRequest with @json.FromJson::{from_json}

///|
/// Shared target-ready reader request with optional initial row limit.
#derive(@json.FromJson)
pub(all) struct TargetReaderRequest {
  row : RequestInt?
}

///|
pub extend TargetReaderRequest with @json.FromJson::{from_json}

///|
/// Shared image raster header inspection request across formats.
#derive(@json.FromJson)
pub(all) struct RasterHeaderRequest {
  bytes : AttachmentSlot
  offset : RequestNumber?
  total : RequestNumber?
  verify : Bool?
  decode : Bool?
}

///|
pub extend RasterHeaderRequest with @json.FromJson::{from_json}

///|
/// Result payload for operations returning JSON `null`.
pub(all) struct UnitResult {
  placeholder : Unit?
}

///|
/// Result payload carrying a single output byte slot.
pub(all) struct BytesOutput {
  bytes : OutputSlot
}

///|
/// Result payload returned when a streaming save starts.
pub(all) struct StreamBeginResult {
  started : Bool
}

///|
/// Result payload for one streamed save chunk.
pub(all) struct StreamChunkResult {
  offset : DecimalOffset64
  bytes : OutputSlot
  more : Bool
  validated : Bool
  host : Bool
  host_part : String
  host_at : DecimalOffset64
  host_bytes : Int32
}

///|
/// Result payload returned once a ranged reader finishes indexing.
pub(all) struct ReaderIndexResult {
  readiness : String
  indexedRows : Int32
  complete : Bool
}

///|
/// Result payload describing peak ranged-reader memory usage.
pub(all) struct ReaderMetricsResult {
  peakRangeBytes : Int32
  peakEntryCacheBytes : Int32
  peakInflateBufferBytes : Int32
  compressedReadBytes : Double
  inflatedBytes : Double
  rereadInflatedBytes : Double
  peakRowBlockBytes : Int32
  peakDictionaryBytes : Int32
  peakOutputBufferBytes : Int32
  scanBytes : Double
  residentBytes : Int32
  materializedSheet : Bool
  recoveryHits : Int32
}

///|
/// Result payload returned when inspecting upload raster headers.
pub(all) struct RasterHeader {
  width : Int32?
  height : Int32?
  allowTranspose : Bool?
  coreVerified : Bool?
  nextOffset : Double?
  error : String?
}

///|
/// Request payload for `recoveryCheck` and `recoveryAdvance`.
#derive(@json.FromJson)
pub(all) struct RecoveryStepRequest {
  sequence : RequestInt
  revision : RequestInt
}

///|
pub extend RecoveryStepRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `recoveryPoint`, `recoveryCheck`, and `recoveryAdvance`.
pub(all) struct RecoveryPointResult {
  sequence : Int32
  revision : Int32
}

///|
/// Result payload returned by `prepareImage*` operations (`rgba` or `encoded`).
pub(all) struct PreparedImageResult {
  kind : String
  key : String?
  width : Int32?
  height : Int32?
  bytes : OutputSlot
  header : RasterHeader?
}

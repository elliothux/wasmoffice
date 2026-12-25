///|
/// Result payload returned by `pptxPinnedImages`.
#derive(ToJson)
pub(all) struct PptxPinnedImagesResult {
  keys : Array[String]
}

///|
pub extend PptxPinnedImagesResult with ToJson::{to_json}

///|
/// Request payload for `pptxPageGeometryIndex`.
#derive(@json.FromJson)
pub(all) struct PptxPageGeometryIndexRequest {
  revision : @common.RequestInt
  slide : String?
  page : @common.RequestInt?
}

///|
pub extend PptxPageGeometryIndexRequest with @json.FromJson::{from_json}

///|
/// Request payload for `compilePptxTemplate`.
#derive(@json.FromJson)
pub(all) struct CompilePptxTemplateRequest {
  revision : @common.RequestInt
  missing : String?
  limits : @common.TemplateLimits?
  bindings : Json?
}

///|
pub extend CompilePptxTemplateRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `compilePptxTemplate`.
#derive(ToJson)
pub(all) struct CompilePptxTemplateResult {
  templateId : String
  revision : Int32
  schema : Array[@common.TemplateSchemaField]
  diagnostics : Array[@common.TemplateDiagnostic]
}

///|
pub extend CompilePptxTemplateResult with ToJson::{to_json}

///|
/// Request payload for `generatePptxTemplate`.
#derive(@json.FromJson)
pub(all) struct GeneratePptxTemplateRequest {
  templateId : String
  data : Json
  images : @common.AttachmentSlot?
  missing : String?
  timezoneOffsetMinutes : Int32?
  defaultDate : String?
  budget : @common.ArchiveBudget?
}

///|
pub extend GeneratePptxTemplateRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `generatePptxTemplate`.
#derive(ToJson)
pub(all) struct GeneratePptxTemplateResult {
  bytes : @common.OutputSlot
  diagnostics : Array[@common.TemplateDiagnostic]
}

///|
pub extend GeneratePptxTemplateResult with ToJson::{to_json}

///|
/// Request payload for `executeBatchPptx`.
#derive(@json.FromJson)
pub(all) struct ExecuteBatchPptxRequest {
  revision : @common.RequestInt
  label : String
  commands : Array[Json]
  profile : @common.RequestProfile?
  attachments : @common.AttachmentSlot?
  dryRun : Bool?
  candidateId : String?
}

///|
pub extend ExecuteBatchPptxRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `executeBatchPptx`.
#derive(ToJson)
pub(all) struct ExecuteBatchPptxResult {
  committed : Bool
  dryRun : Bool
  changed : Bool
  revision : Int32
  contentRevision : Int32
  appliedSteps : Int32
  candidateId : String?
  summary : Json
  state : Json
  error : @common.BatchStepError?
}

///|
pub extend ExecuteBatchPptxResult with ToJson::{to_json}

///|
/// Request payload for `comparePptx`.
#derive(@json.FromJson)
pub(all) struct ComparePptxRequest {
  revision : @common.RequestInt
  rightBytes : @common.AttachmentSlot?
  candidateId : String?
  sameOrigin : Bool?
  maxObjects : @common.RequestInt?
  maxDiffs : @common.RequestInt?
}

///|
pub extend ComparePptxRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `comparePptx`.
#derive(ToJson)
pub(all) struct ComparePptxResult {
  diffId : String
  total : Int32
  truncated : Bool
  unrefinedRanges : Array[Json]
  leftRevision : Int32
  rightRevision : Int32
}

///|
pub extend ComparePptxResult with ToJson::{to_json}

///|
/// Request payload for `getPptxDiffPage`.
#derive(@json.FromJson)
pub(all) struct GetPptxDiffPageRequest {
  diffId : String
  offset : @common.RequestInt
  limit : @common.RequestInt
}

///|
pub extend GetPptxDiffPageRequest with @json.FromJson::{from_json}

///|
/// Request payload for `closePptxDiff`.
#derive(@json.FromJson)
pub(all) struct ClosePptxDiffRequest {
  diffId : String
}

///|
pub extend ClosePptxDiffRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `closePptxDiff`.
#derive(ToJson)
pub(all) struct ClosePptxDiffResult {
  closed : Bool
}

///|
pub extend ClosePptxDiffResult with ToJson::{to_json}

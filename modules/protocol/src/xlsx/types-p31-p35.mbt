///|
/// Request payload for `xlsxPageGeometryIndex`.
#derive(@json.FromJson)
pub(all) struct XlsxPageGeometryIndexRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt?
  sheet : String?
  page : @common.RequestInt?
}

///|
pub extend XlsxPageGeometryIndexRequest with @json.FromJson::{from_json}

///|
/// Request payload for `compileXlsxTemplate`.
#derive(@json.FromJson)
pub(all) struct CompileXlsxTemplateRequest {
  revision : @common.RequestInt
  missing : String?
  limits : @common.TemplateLimits?
  bindings : Json?
}

///|
pub extend CompileXlsxTemplateRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `compileXlsxTemplate`.
#derive(ToJson)
pub(all) struct CompileXlsxTemplateResult {
  templateId : String
  revision : Int32
  schema : Array[@common.TemplateSchemaField]
  diagnostics : Array[@common.TemplateDiagnostic]
}

///|
pub extend CompileXlsxTemplateResult with ToJson::{to_json}

///|
/// Request payload for `generateXlsxTemplate`.
#derive(@json.FromJson)
pub(all) struct GenerateXlsxTemplateRequest {
  templateId : String
  data : Json
  images : @common.AttachmentSlot?
  missing : String?
  timezoneOffsetMinutes : @common.RequestNumber?
  defaultDate : String?
}

///|
pub extend GenerateXlsxTemplateRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `generateXlsxTemplate`.
#derive(ToJson)
pub(all) struct GenerateXlsxTemplateResult {
  bytes : @common.OutputSlot
  diagnostics : Array[@common.TemplateDiagnostic]
}

///|
pub extend GenerateXlsxTemplateResult with ToJson::{to_json}

///|
/// Request payload for `executeBatchXlsx`.
#derive(@json.FromJson)
pub(all) struct ExecuteBatchXlsxRequest {
  revision : @common.RequestInt
  label : String
  commands : Array[Json]
  attachments : @common.AttachmentSlot?
  dryRun : Bool?
  candidateId : String?
}

///|
pub extend ExecuteBatchXlsxRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `executeBatchXlsx`.
#derive(ToJson)
pub(all) struct ExecuteBatchXlsxResult {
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
pub extend ExecuteBatchXlsxResult with ToJson::{to_json}

///|
/// Request payload for `compareXlsx`.
#derive(@json.FromJson)
pub(all) struct CompareXlsxRequest {
  revision : @common.RequestInt
  rightBytes : @common.AttachmentSlot?
  candidateId : String?
  maxCells : @common.RequestInt?
  maxDiffs : @common.RequestInt?
}

///|
pub extend CompareXlsxRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `compareXlsx`.
#derive(ToJson)
pub(all) struct CompareXlsxResult {
  diffId : String
  total : Int32
  truncated : Bool
  unrefinedRanges : Array[Json]
  leftRevision : Int32
  rightRevision : Int32
}

///|
pub extend CompareXlsxResult with ToJson::{to_json}

///|
/// Request payload for `getXlsxDiffPage`.
#derive(@json.FromJson)
pub(all) struct GetXlsxDiffPageRequest {
  diffId : String
  offset : @common.RequestInt
  limit : @common.RequestInt
}

///|
pub extend GetXlsxDiffPageRequest with @json.FromJson::{from_json}

///|
/// Request payload for `closeXlsxDiff`.
#derive(@json.FromJson)
pub(all) struct CloseXlsxDiffRequest {
  diffId : String
}

///|
pub extend CloseXlsxDiffRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `closeXlsxDiff`.
#derive(ToJson)
pub(all) struct CloseXlsxDiffResult {
  closed : Bool
}

///|
pub extend CloseXlsxDiffResult with ToJson::{to_json}

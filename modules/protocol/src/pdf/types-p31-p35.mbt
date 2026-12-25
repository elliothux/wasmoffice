///|
/// Request payload for `pdfPageGeometryIndex` (1-based page index).
#derive(@json.FromJson)
pub(all) struct PdfPageGeometryIndexRequest {
  revision : @common.RequestInt
  page : @common.RequestInt
  layoutId : @common.RequestInt?
}

///|
pub extend PdfPageGeometryIndexRequest with @json.FromJson::{from_json}

///|
/// Request payload for `compilePdfTemplate`.
#derive(@json.FromJson)
pub(all) struct CompilePdfTemplateRequest {
  revision : @common.RequestInt
  missing : String?
  limits : @common.TemplateLimits?
  bindings : Json?
}

///|
pub extend CompilePdfTemplateRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `compilePdfTemplate`.
#derive(ToJson)
pub(all) struct CompilePdfTemplateResult {
  templateId : String
  revision : Int32
  schema : Array[@common.TemplateSchemaField]
  diagnostics : Array[@common.TemplateDiagnostic]
}

///|
pub extend CompilePdfTemplateResult with ToJson::{to_json}

///|
/// Request payload for `generatePdfTemplate`.
#derive(@json.FromJson)
pub(all) struct GeneratePdfTemplateRequest {
  templateId : String
  data : Json
  missing : String?
  timezoneOffsetMinutes : @common.RequestNumber?
  defaultDate : String?
  limits : @common.TemplateLimits?
}

///|
pub extend GeneratePdfTemplateRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `generatePdfTemplate`.
#derive(ToJson)
pub(all) struct GeneratePdfTemplateResult {
  bytes : @common.OutputSlot
  diagnostics : Array[@common.TemplateDiagnostic]
}

///|
pub extend GeneratePdfTemplateResult with ToJson::{to_json}

///|
/// Request payload for `executeBatchPdf`.
#derive(@json.FromJson)
pub(all) struct ExecuteBatchPdfRequest {
  revision : @common.RequestInt
  label : String
  commands : Array[Json]
  attachments : @common.AttachmentSlot?
  dryRun : Bool?
  candidateId : String?
}

///|
pub extend ExecuteBatchPdfRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `executeBatchPdf`.
#derive(ToJson)
pub(all) struct ExecuteBatchPdfResult {
  committed : Bool
  dryRun : Bool
  changed : Bool
  revision : Int32
  appliedSteps : Int32
  candidateId : @common.RequiredNullable[String]
  summary : Json
  state : Json
  error : @common.RequiredNullable[@common.BatchStepError]
}

///|
pub extend ExecuteBatchPdfResult with ToJson::{to_json}

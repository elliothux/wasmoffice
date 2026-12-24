///|
/// Request payload for `docxPageGeometryIndex`.
#derive(@json.FromJson)
pub(all) struct DocxPageGeometryIndexRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  page : @common.RequestInt
}

///|
pub extend DocxPageGeometryIndexRequest with @json.FromJson::{from_json}

///|
/// Request payload for `importDocxMarkup`.
#derive(@json.FromJson)
pub(all) struct ImportDocxMarkupRequest {
  budget : @common.ArchiveBudget
  bytes : @common.AttachmentSlot
  kind : String?
  filename : String?
  maxBytes : @common.RequestInt?
  maxChars : @common.RequestInt?
  maxDepth : @common.RequestInt?
  maxNodes : @common.RequestInt?
  maxParagraphs : @common.RequestInt?
  maxImages : @common.RequestInt?
  maxImageBytes : @common.RequestInt?
}

///|
pub extend ImportDocxMarkupRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `importDocxMarkup`.
pub(all) struct ImportDocxMarkupResult {
  query : DocxQuery
  diagnostics : Array[Json]
  imported : Bool
}

///|
/// Request payload for `compileDocxTemplate`.
#derive(@json.FromJson)
pub(all) struct CompileDocxTemplateRequest {
  revision : @common.RequestInt
  missing : String?
  limits : @common.TemplateLimits?
  bindings : Json?
}

///|
pub extend CompileDocxTemplateRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `compileDocxTemplate`.
#derive(ToJson)
pub(all) struct CompileDocxTemplateResult {
  templateId : String
  revision : Int32
  schema : Array[@common.TemplateSchemaField]
  diagnostics : Array[@common.TemplateDiagnostic]
}

///|
/// Request payload for `generateDocxTemplate`.
#derive(@json.FromJson)
pub(all) struct GenerateDocxTemplateRequest {
  templateId : String
  data : Json
  images : @common.AttachmentSlot?
  missing : String?
  timezoneOffsetMinutes : Int32?
  defaultDate : String?
}

///|
pub extend GenerateDocxTemplateRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `generateDocxTemplate`.
#derive(ToJson)
pub(all) struct GenerateDocxTemplateResult {
  bytes : @common.OutputSlot
  diagnostics : Array[@common.TemplateDiagnostic]
}

///|
/// Request payload for `executeBatchDocx`.
#derive(@json.FromJson)
pub(all) struct ExecuteBatchDocxRequest {
  revision : @common.RequestInt
  label : String
  commands : Array[Json]
  profile : @common.RequestProfile?
  attachments : @common.AttachmentSlot?
  dryRun : Bool?
  candidateId : String?
  trackingAuthor : String?
  trackingDate : String?
}

///|
pub extend ExecuteBatchDocxRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `executeBatchDocx`.
#derive(ToJson)
pub(all) struct ExecuteBatchDocxResult {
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
/// Request payload for `compareDocx`.
#derive(@json.FromJson)
pub(all) struct CompareDocxRequest {
  revision : @common.RequestInt
  rightBytes : @common.AttachmentSlot?
  candidateId : String?
  reviewView : String?
  maxBlocks : @common.RequestInt?
  maxGapLcs : @common.RequestInt?
  maxDiffs : @common.RequestInt?
}

///|
pub extend CompareDocxRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `compareDocx`.
#derive(ToJson)
pub(all) struct CompareDocxResult {
  diffId : String
  total : Int32
  truncated : Bool
  unrefinedRanges : Array[Json]
  leftRevision : Int32
  rightRevision : Int32
}

///|
/// Request payload for `getDocxDiffPage`.
#derive(@json.FromJson)
pub(all) struct GetDocxDiffPageRequest {
  diffId : String
  offset : @common.RequestInt
  limit : @common.RequestInt
}

///|
pub extend GetDocxDiffPageRequest with @json.FromJson::{from_json}

///|
/// Request payload for `docxDiffGeometry`.
#derive(@json.FromJson)
pub(all) struct DocxDiffGeometryRequest {
  diffId : String
  itemId : String
  revision : @common.RequestInt
  layoutId : @common.RequestInt
}

///|
pub extend DocxDiffGeometryRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `docxDiffGeometry`.
#derive(ToJson)
pub(all) struct DocxDiffGeometryResult {
  itemId : String
  leftPage : @common.RequiredNullable[Int32]
  leftRects : Array[DocxSelectionRect]
  rightPage : @common.RequiredNullable[Int32]
  rightRects : Array[DocxSelectionRect]
  locatable : Bool
}

///|
/// Request payload for `closeDocxDiff`.
#derive(@json.FromJson)
pub(all) struct CloseDocxDiffRequest {
  diffId : String
}

///|
pub extend CloseDocxDiffRequest with @json.FromJson::{from_json}

///|
/// Result payload returned by `closeDocxDiff`.
#derive(ToJson)
pub(all) struct CloseDocxDiffResult {
  closed : Bool
}

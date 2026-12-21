///|
#derive(@json.FromJson)
pub(all) struct OpenDocxRequest {
  bytes : @common.AttachmentSlot
  budget : @common.ArchiveBudget
  password : String?
}

///|
pub extend OpenDocxRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct CreateDocxRequest {
  budget : @common.ArchiveBudget
}

///|
pub extend CreateDocxRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct ExportDocxPdfRequest {
  layoutId : @common.RequestInt?
  outputBytes : @common.RequestInt
}

///|
pub extend ExportDocxPdfRequest with @json.FromJson::{from_json}

///|
pub(all) struct SaveDocxRequest {
  placeholder : Unit?
}

///|
pub(all) struct SaveDocxResult {
  bytes : @common.OutputSlot
}

///|
#derive(@json.FromJson)
pub(all) struct ReplaceAllDocxRequest {
  revision : @common.RequestInt
  query : String
  replacement : String
  matchCase : Bool?
  wholeWord : Bool?
}

///|
pub extend ReplaceAllDocxRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct FillDocxTemplateEntry {
  key : String
  value : String
}

///|
pub extend FillDocxTemplateEntry with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct FillDocxTemplateRequest {
  revision : @common.RequestInt
  entries : Array[FillDocxTemplateEntry]
}

///|
pub extend FillDocxTemplateRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct ExtractDocxTextRequest {
  placeholder : Unit?
}

///|
pub(all) struct ExtractDocxTextResult {
  text : String
}

///|
#derive(@json.FromJson)
pub(all) struct ExportDocxDocumentPdfRequest {
  profile : @common.RequestProfile?
  outputBytes : @common.RequestInt?
}

///|
pub extend ExportDocxDocumentPdfRequest with @json.FromJson::{from_json}

///|
pub(all) struct DocxPdfOutputResult {
  bytes : @common.OutputSlot
}

///|
fn dop(
  operation : String,
  request_type : String,
  result_type : String,
  wire_operation~ : String = "",
  visibility~ : @common.OperationVisibility = PublicCommand,
  access~ : @common.OperationAccess = ReadOnly,
  revision~ : @common.RevisionPolicy = NoRevision,
  batchable~ : Bool = false,
  attachments~ : Array[@common.AttachmentField] = [],
  decode~ : @common.DecodeStrategy = JsonValue,
) -> @common.OperationSpec {
  @common.op(
    Docx,
    operation,
    request_type,
    result_type,
    wire_operation~,
    visibility~,
    access~,
    revision~,
    batchable~,
    attachments~,
    decode~,
  )
}

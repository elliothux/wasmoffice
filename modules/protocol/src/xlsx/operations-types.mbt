///|
#derive(@json.FromJson)
pub(all) struct QueryXlsxRequest {
  sheet : String?
  range : String?
}

///|
pub extend QueryXlsxRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct ReplaceXlsxRichText {
  start : @common.RequestInt
  end : @common.RequestInt
  patch : Json?
}

///|
pub extend ReplaceXlsxRichText with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct ReplaceXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  range : String
  values : Array[Array[String]]
  literal : Bool
  acceptWarnings : Bool
  date : String?
  rich : ReplaceXlsxRichText?
  replayUdfInputs : Array[XlsxUdfReplayInput]?
}

///|
pub extend ReplaceXlsxRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct OpenXlsxRequest {
  bytes : @common.AttachmentSlot
  budget : @common.ArchiveBudget
  randomSeed : @common.AttachmentSlot
  date : String?
}

///|
pub extend OpenXlsxRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct CreateXlsxRequest {
  budget : @common.ArchiveBudget
  date : String?
  randomSeed : @common.AttachmentSlot
}

///|
pub extend CreateXlsxRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct RecalculateXlsxRequest {
  revision : @common.RequestInt
  date : String?
  replayUdfInputs : Array[XlsxUdfReplayInput]?
}

///|
pub extend RecalculateXlsxRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct ExportXlsxPdfRequest {
  layoutId : @common.RequestInt
  outputBytes : @common.RequestInt
}

///|
pub extend ExportXlsxPdfRequest with @json.FromJson::{from_json}

///|
pub(all) struct SaveXlsxRequest {
  placeholder : Unit?
}

///|
pub(all) struct SaveXlsxResult {
  bytes : @common.OutputSlot
}

///|
#derive(@json.FromJson)
pub(all) struct GetXlsxCellRequest {
  sheet : String
  address : String
}

///|
pub extend GetXlsxCellRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct SetXlsxCellRequest {
  revision : @common.RequestInt
  sheet : String
  address : String
  value : String
  literal : Bool
}

///|
pub extend SetXlsxCellRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct SetXlsxFormulaRequest {
  revision : @common.RequestInt
  sheet : String
  address : String
  formula : String
}

///|
pub extend SetXlsxFormulaRequest with @json.FromJson::{from_json}

///|
#derive(@json.FromJson)
pub(all) struct ExportXlsxDocumentPdfRequest {
  revision : @common.RequestInt?
  sheet : String?
  profile : @common.RequestProfile?
  outputBytes : @common.RequestInt?
}

///|
pub extend ExportXlsxDocumentPdfRequest with @json.FromJson::{from_json}

///|
pub(all) struct XlsxCellSnapshot {
  address : String
  kind : String
  value : Json
  formula : @common.RequiredNullable[String]
  display : String
}

///|
pub(all) struct XlsxCellEditResult {
  revision : Int32
  cell : XlsxCellSnapshot
}

///|
pub(all) struct XlsxPdfOutputResult {
  bytes : @common.OutputSlot
}

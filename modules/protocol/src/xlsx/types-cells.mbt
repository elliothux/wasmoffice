///|
/// Request payload initializing a ranged XLSX archive reader.
#derive(@json.FromJson)
pub(all) struct StartXlsxReaderRequest {
  size : @common.RequestInt64
  budget : @common.ArchiveBudget
  randomSeed : @common.AttachmentSlot
  date : String?
}

///|
pub extend StartXlsxReaderRequest with @json.FromJson::{from_json}

///|
/// Options controlling delimited CSV/TSV import coercion.
#derive(@json.FromJson)
pub(all) struct DelimitedOptions {
  numbers : Bool
  dates : Bool
  formulas : Bool
}

///|
pub extend DelimitedOptions with @json.FromJson::{from_json}

///|
/// Request payload importing CSV or TSV bytes into a new workbook session.
#derive(@json.FromJson)
pub(all) struct ImportXlsxDelimitedRequest {
  bytes : @common.AttachmentSlot
  budget : @common.ArchiveBudget
  randomSeed : @common.AttachmentSlot
  date : String?
  delimiter : String
  options : DelimitedOptions
}

///|
pub extend ImportXlsxDelimitedRequest with @json.FromJson::{from_json}

///|
/// Request payload changing the active worksheet cell selection.
#derive(@json.FromJson(fields(extend_flag(rename="extend"), append_flag(rename="append"))))
pub(all) struct SelectXlsxRequest {
  extend_flag : Bool?
  append_flag : Bool?
  revision : @common.RequestInt
  sheet : String
  range : String
  exactAreas : Array[String]?
  exactAnchor : String?
  exactFocus : String?
  exactEndpoints : Array[XlsxSelectionEndpoint]?
}

///|
pub extend SelectXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload moving the active cell selection along a direction.
#derive(@json.FromJson(fields(extend_flag(rename="extend"))))
pub(all) struct NavigateXlsxRequest {
  revision : @common.RequestInt
  direction : String
  extend_flag : Bool
}

///|
pub extend NavigateXlsxRequest with @json.FromJson::{from_json}

///|
/// Split-pane scroll coordinates supplied during viewport rendering.
#derive(@json.FromJson)
pub(all) struct SplitScroll {
  rightScroll : @common.RequestNumber
  bottomScroll : @common.RequestNumber
  activePane : String
}

///|
pub extend SplitScroll with @json.FromJson::{from_json}

///|
/// Active slicer member hover coordinate supplied during viewport rendering.
#derive(@json.FromJson)
pub(all) struct SlicerHover {
  object : String
  index : @common.RequestInt
}

///|
pub extend SlicerHover with @json.FromJson::{from_json}

///|
/// Request payload rendering a worksheet viewport into a compact scene batch.
#derive(@json.FromJson)
pub(all) struct ViewportXlsxRequest {
  sheet : String
  scrollX : @common.RequestNumber
  scrollY : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
  profile : @common.RequestProfile
  reveal : Bool
  screenScale : @common.RequestNumber?
  compactCells : Bool?
  editingShapeText : String?
  splitScroll : SplitScroll?
  slicerHover : SlicerHover?
}

///|
pub extend ViewportXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload hit-testing a coordinate inside an existing grid layout.
#derive(@json.FromJson)
pub(all) struct HitXlsxRequest {
  layoutId : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
}

///|
pub extend HitXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload computing autofill preview geometry for a drag target.
#derive(@json.FromJson)
pub(all) struct FillPreviewXlsxRequest {
  layoutId : @common.RequestInt
  target : Json
}

///|
pub extend FillPreviewXlsxRequest with @json.FromJson::{from_json}

///|
/// Search options shared by `findXlsx` and `replaceXlsxMatches`.
#derive(@json.FromJson)
pub(all) struct XlsxFindOptions {
  matchCase : Bool
  wholeCell : Bool
  formulas : Bool
  workbook : Bool
}

///|
pub extend XlsxFindOptions with @json.FromJson::{from_json}

///|
/// Request payload searching worksheet or workbook cells.
#derive(@json.FromJson)
pub(all) struct FindXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  text : String
  options : XlsxFindOptions
}

///|
pub extend FindXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload replacing one or all matches of a search query.
#derive(@json.FromJson)
pub(all) struct ReplaceXlsxMatchesRequest {
  revision : @common.RequestInt
  sheet : String
  text : String
  options : XlsxFindOptions
  replacement : String
  index : @common.RequiredNullable[@common.RequestInt]?
}

///|
pub extend ReplaceXlsxMatchesRequest with @json.FromJson::{from_json}

///|
/// Request payload pasting previously captured spreadsheet cells.
#derive(@json.FromJson)
pub(all) struct PasteXlsxCellsRequest {
  revision : @common.RequestInt
  copied : Json
  mode : String
  transpose : Bool
  acceptWarnings : Bool
}

///|
pub extend PasteXlsxCellsRequest with @json.FromJson::{from_json}

///|
/// Request payload pasting raw tab-delimited text into the active selection.
#derive(@json.FromJson)
pub(all) struct PasteXlsxRequest {
  revision : @common.RequestInt
  text : String
  acceptWarnings : Bool
}

///|
pub extend PasteXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload clearing cell values, formats, or both.
#derive(@json.FromJson)
pub(all) struct ClearXlsxRequest {
  revision : @common.RequestInt
  mode : String
}

///|
pub extend ClearXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload exporting the active sheet or selection as CSV bytes.
#derive(@json.FromJson)
pub(all) struct ExportXlsxCsvRequest {
  revision : @common.RequestInt
  selection : Bool
}

///|
pub extend ExportXlsxCsvRequest with @json.FromJson::{from_json}

///|
/// Request payload auto-fitting a range of worksheet rows or columns.
#derive(@json.FromJson)
pub(all) struct AutoFitXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  axis : String
  first : @common.RequestInt
  last : @common.RequestInt
  profile : @common.RequestProfile
}

///|
pub extend AutoFitXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload applying captured cell format patterns to the selection.
#derive(@json.FromJson)
pub(all) struct ApplyXlsxFormatRequest {
  revision : @common.RequestInt
  format : Json
}

///|
pub extend ApplyXlsxFormatRequest with @json.FromJson::{from_json}

///|
/// Request payload patching formatting on the active selection.
#derive(@json.FromJson)
pub(all) struct FormatXlsxCellsRequest {
  revision : @common.RequestInt
  patch : Json
}

///|
pub extend FormatXlsxCellsRequest with @json.FromJson::{from_json}

///|
/// Request payload computing formula completion and reference highlights.
#derive(@json.FromJson)
pub(all) struct FormulaAssistXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  source : String
  caret : @common.RequestInt
  layoutId : @common.RequestInt?
}

///|
pub extend FormulaAssistXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload rendering sample text for candidate Excel number formats.
#derive(@json.FromJson)
pub(all) struct NumberFormatSamplesXlsxRequest {
  formats : Array[String]
}

///|
pub extend NumberFormatSamplesXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload laying out worksheet pages for printing or PDF export.
#derive(@json.FromJson)
pub(all) struct PrintXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  options : @common.RequiredNullable[Json]
  profile : @common.RequestProfile
}

///|
pub extend PrintXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload running Goal Seek in one call or initializing step mode.
#derive(@json.FromJson)
pub(all) struct GoalSeekXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  targetCell : String
  targetValue : @common.RequestNumber
  variableCell : String
}

///|
pub extend GoalSeekXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload updating workbook iterative calculation settings.
#derive(@json.FromJson)
pub(all) struct SetIterationXlsxRequest {
  revision : @common.RequestInt
  iterate : Bool
  maxIterations : @common.RequestInt
  maxChange : @common.RequestNumber
}

///|
pub extend SetIterationXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload binding or clearing an external workbook reference.
#derive(@json.FromJson)
pub(all) struct BindExternalWorkbookXlsxRequest {
  revision : @common.RequestInt
  name : String
  bytes : @common.RequiredNullable[@common.AttachmentSlot]
}

///|
pub extend BindExternalWorkbookXlsxRequest with @json.FromJson::{from_json}

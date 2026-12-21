///|
/// Cover page title/subtitle payload inside `SetCoverPageRequest`.
#derive(@json.FromJson)
pub(all) struct DocxCoverPageInput {
  title : String
  subtitle : String
}

///|
pub extend DocxCoverPageInput with @json.FromJson::{from_json}

///|
/// Request payload for `setCoverPage`.
#derive(@json.FromJson)
pub(all) struct SetCoverPageRequest {
  revision : @common.RequestInt
  cover : @common.RequiredNullable[DocxCoverPageInput]
  profile : @common.RequestProfile
}

///|
pub extend SetCoverPageRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setDocumentProtection`.
#derive(@json.FromJson)
pub(all) struct SetDocumentProtectionRequest {
  revision : @common.RequestInt
  enabled : Bool
  password : String
  passwordSalt : @common.AttachmentSlot
}

///|
pub extend SetDocumentProtectionRequest with @json.FromJson::{from_json}

///|
/// Request payload shared by reference field edit commands (`TOC`, `bibliography`, `citation`, `index`).
#derive(@json.FromJson)
pub(all) struct DocxReferenceEditRequest {
  revision : @common.RequestInt
  change : Json
  profile : @common.RequestProfile
}

///|
pub extend DocxReferenceEditRequest with @json.FromJson::{from_json}

///|
/// Chapter numbering option inside `DocxCaptionInput`.
#derive(@json.FromJson)
pub(all) struct DocxCaptionChapter {
  level : @common.RequestInt
  separator : String
}

///|
pub extend DocxCaptionChapter with @json.FromJson::{from_json}

///|
/// Caption specification inside `InsertDocxCaptionRequest`.
#derive(@json.FromJson)
pub(all) struct DocxCaptionInput {
  label : String
  text : String
  position : String
  format : String?
  chapter : DocxCaptionChapter?
}

///|
pub extend DocxCaptionInput with @json.FromJson::{from_json}

///|
/// Request payload for `insertCaption` (wire `insertDocxCaption`).
#derive(@json.FromJson)
pub(all) struct InsertDocxCaptionRequest {
  revision : @common.RequestInt
  caption : DocxCaptionInput
  profile : @common.RequestProfile
}

///|
pub extend InsertDocxCaptionRequest with @json.FromJson::{from_json}

///|
/// Request payload for `insertSectionBreak`.
#derive(@json.FromJson)
pub(all) struct InsertSectionBreakRequest {
  revision : @common.RequestInt
  kind : String
  profile : @common.RequestProfile
}

///|
pub extend InsertSectionBreakRequest with @json.FromJson::{from_json}

///|
/// Request payload pairing revision and font profile (`updateBodyPageFields`).
#derive(@json.FromJson)
pub(all) struct DocxPageProfileRequest {
  revision : @common.RequestInt
  profile : @common.RequestProfile
}

///|
pub extend DocxPageProfileRequest with @json.FromJson::{from_json}

///|
/// Request payload for `insertBodyPageField`.
#derive(@json.FromJson)
pub(all) struct InsertBodyPageFieldRequest {
  revision : @common.RequestInt
  field : Json
  profile : @common.RequestProfile
}

///|
pub extend InsertBodyPageFieldRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editBodyPageField`.
#derive(@json.FromJson)
pub(all) struct EditBodyPageFieldRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  field : Json
  profile : @common.RequestProfile
}

///|
pub extend EditBodyPageFieldRequest with @json.FromJson::{from_json}

///|
/// Single custom column width/gap entry inside `DocxPageColumnsInput`.
#derive(@json.FromJson)
pub(all) struct DocxColumnInput {
  width : @common.RequestNumber
  gap : @common.RequestNumber
}

///|
pub extend DocxColumnInput with @json.FromJson::{from_json}

///|
/// Multi-column settings payload inside `SetPageColumnsRequest`.
#derive(@json.FromJson)
pub(all) struct DocxPageColumnsInput {
  count : @common.RequestInt
  gap : @common.RequestNumber
  separator : Bool
  custom : Array[DocxColumnInput]
}

///|
pub extend DocxPageColumnsInput with @json.FromJson::{from_json}

///|
/// Request payload for `setPageColumns`.
#derive(@json.FromJson)
pub(all) struct SetPageColumnsRequest {
  revision : @common.RequestInt
  section : @common.RequestInt
  columns : @common.RequiredNullable[DocxPageColumnsInput]
  profile : @common.RequestProfile
}

///|
pub extend SetPageColumnsRequest with @json.FromJson::{from_json}

///|
/// Page numbering settings inside `SetPageNumberingRequest`.
#derive(@json.FromJson)
pub(all) struct DocxPageNumberingInput {
  start : @common.RequiredNullable[@common.RequestNumber]
  format : String
}

///|
pub extend DocxPageNumberingInput with @json.FromJson::{from_json}

///|
/// Request payload for `setPageNumbering`.
#derive(@json.FromJson)
pub(all) struct SetPageNumberingRequest {
  revision : @common.RequestInt
  section : @common.RequestInt
  numbering : @common.RequiredNullable[DocxPageNumberingInput]
  profile : @common.RequestProfile
}

///|
pub extend SetPageNumberingRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setRunningLink`.
#derive(@json.FromJson)
pub(all) struct SetRunningLinkRequest {
  revision : @common.RequestInt
  section : @common.RequestInt
  kind : String
  variant : String
  linked : Bool
  profile : @common.RequestProfile
}

///|
pub extend SetRunningLinkRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setRunningOptions`.
#derive(@json.FromJson)
pub(all) struct SetRunningOptionsRequest {
  revision : @common.RequestInt
  section : @common.RequestInt
  first : Bool
  even : Bool
  profile : @common.RequestProfile
}

///|
pub extend SetRunningOptionsRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setRunningArea`.
#derive(@json.FromJson)
pub(all) struct SetRunningAreaRequest {
  revision : @common.RequestInt
  section : @common.RequestInt
  kind : String
  variant : String
  content : Array[Json]
  distance : @common.RequestNumber
  profile : @common.RequestProfile
}

///|
pub extend SetRunningAreaRequest with @json.FromJson::{from_json}

///|
/// Section page setup payload inside `SetPageSetupRequest`.
#derive(@json.FromJson)
pub(all) struct DocxPageSetupInput {
  section : @common.RequestInt
  width : @common.RequestNumber
  height : @common.RequestNumber
  top : @common.RequestNumber
  right : @common.RequestNumber
  bottom : @common.RequestNumber
  left : @common.RequestNumber
  orientation : String?
  startType : String?
  footnotesAt : String?
  lineNumbering : @common.RequiredNullable[Json]?
  documentGrid : @common.RequiredNullable[Json]?
}

///|
pub extend DocxPageSetupInput with @json.FromJson::{from_json}

///|
/// Request payload for `setPageSetup`.
#derive(@json.FromJson)
pub(all) struct SetPageSetupRequest {
  revision : @common.RequestInt
  page : DocxPageSetupInput
}

///|
pub extend SetPageSetupRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setPageBackground`.
#derive(@json.FromJson)
pub(all) struct SetPageBackgroundRequest {
  revision : @common.RequestInt
  color : @common.RequiredNullable[String]
}

///|
pub extend SetPageBackgroundRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setWatermark`.
#derive(@json.FromJson)
pub(all) struct SetWatermarkRequest {
  revision : @common.RequestInt
  section : @common.RequestInt
  value : Json
  profile : @common.RequestProfile
}

///|
pub extend SetWatermarkRequest with @json.FromJson::{from_json}

///|
/// Single page border side entry inside `DocxPageBordersInput`.
#derive(@json.FromJson)
pub(all) struct DocxPageBorderInput {
  side : String
  style : String
  color : String
  themeColor : @common.RequiredNullable[String]
  width : @common.RequestNumber
  space : @common.RequestNumber
}

///|
pub extend DocxPageBorderInput with @json.FromJson::{from_json}

///|
/// Page borders payload inside `SetPageBordersRequest`.
#derive(@json.FromJson)
pub(all) struct DocxPageBordersInput {
  offsetFrom : String
  display : String
  zOrder : String
  sides : Array[DocxPageBorderInput]
}

///|
pub extend DocxPageBordersInput with @json.FromJson::{from_json}

///|
/// Request payload for `setPageBorders`.
#derive(@json.FromJson)
pub(all) struct SetPageBordersRequest {
  revision : @common.RequestInt
  section : @common.RequestInt
  borders : @common.RequiredNullable[DocxPageBordersInput]
}

///|
pub extend SetPageBordersRequest with @json.FromJson::{from_json}

///|
/// Note numbering payload inside `SetNoteNumberingRequest`.
#derive(@json.FromJson)
pub(all) struct DocxNoteNumberingInput {
  format : String
  start : @common.RequestNumber
  restart : String
}

///|
pub extend DocxNoteNumberingInput with @json.FromJson::{from_json}

///|
/// Request payload for `setNoteNumbering`.
#derive(@json.FromJson)
pub(all) struct SetNoteNumberingRequest {
  revision : @common.RequestInt
  kind : String
  section : @common.RequestInt
  numbering : DocxNoteNumberingInput
  profile : @common.RequestProfile
}

///|
pub extend SetNoteNumberingRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setEndnotePosition`.
#derive(@json.FromJson)
pub(all) struct SetEndnotePositionRequest {
  revision : @common.RequestInt
  position : String
  profile : @common.RequestProfile
}

///|
pub extend SetEndnotePositionRequest with @json.FromJson::{from_json}

///|
/// Note creation payload inside `InsertDocxNoteRequest`.
#derive(@json.FromJson)
pub(all) struct DocxNoteInsertInput {
  kind : String
  text : String
}

///|
pub extend DocxNoteInsertInput with @json.FromJson::{from_json}

///|
/// Request payload for `insertNote` (wire `insertDocxNote`).
#derive(@json.FromJson)
pub(all) struct InsertDocxNoteRequest {
  revision : @common.RequestInt
  note : DocxNoteInsertInput
  profile : @common.RequestProfile
}

///|
pub extend InsertDocxNoteRequest with @json.FromJson::{from_json}

///|
/// Note identity payload inside `RemoveDocxNoteRequest`.
#derive(@json.FromJson)
pub(all) struct DocxNoteRemoveInput {
  kind : String
  id : String
}

///|
pub extend DocxNoteRemoveInput with @json.FromJson::{from_json}

///|
/// Request payload for `removeNote` (wire `removeDocxNote`).
#derive(@json.FromJson)
pub(all) struct RemoveDocxNoteRequest {
  revision : @common.RequestInt
  note : DocxNoteRemoveInput
  profile : @common.RequestProfile
}

///|
pub extend RemoveDocxNoteRequest with @json.FromJson::{from_json}

///|
/// Note text update payload inside `EditDocxNoteRequest`.
#derive(@json.FromJson)
pub(all) struct DocxNoteEditInput {
  kind : String
  id : String
  text : String
}

///|
pub extend DocxNoteEditInput with @json.FromJson::{from_json}

///|
/// Request payload for `editNote` (wire `editDocxNote`).
#derive(@json.FromJson)
pub(all) struct EditDocxNoteRequest {
  revision : @common.RequestInt
  note : DocxNoteEditInput
  profile : @common.RequestProfile
}

///|
pub extend EditDocxNoteRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editMathFraction`.
#derive(@json.FromJson)
pub(all) struct EditDocxMathFractionRequest {
  revision : @common.RequestInt
  fraction : Json
  profile : @common.RequestProfile?
}

///|
pub extend EditDocxMathFractionRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editMathScript`.
#derive(@json.FromJson)
pub(all) struct EditDocxMathScriptRequest {
  revision : @common.RequestInt
  script : Json
  profile : @common.RequestProfile?
}

///|
pub extend EditDocxMathScriptRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editMath`.
#derive(@json.FromJson)
pub(all) struct EditDocxMathRequest {
  revision : @common.RequestInt
  math : Json
  profile : @common.RequestProfile?
}

///|
pub extend EditDocxMathRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editChart`.
#derive(@json.FromJson)
pub(all) struct EditDocxChartRequest {
  revision : @common.RequestInt
  chart : Json
  profile : @common.RequestProfile?
}

///|
pub extend EditDocxChartRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editShape`.
#derive(@json.FromJson)
pub(all) struct EditDocxShapeRequest {
  revision : @common.RequestInt
  shape : Json
  profile : @common.RequestProfile?
}

///|
pub extend EditDocxShapeRequest with @json.FromJson::{from_json}

///|
/// Ink stroke payload inside `PreviewDocxInkRequest` and `InsertDocxInkRequest`.
#derive(@json.FromJson)
pub(all) struct DocxInkStroke {
  points : Array[Array[@common.RequestNumber]]
  color : String
  width : @common.RequestNumber
  highlighter : Bool
}

///|
pub extend DocxInkStroke with @json.FromJson::{from_json}

///|
/// Request payload for `previewInk` (wire `docxInk`).
#derive(@json.FromJson)
pub(all) struct PreviewDocxInkRequest {
  /// Fixed wire value: `"preview"`.
  action : String
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  page : @common.RequestInt
  stroke : DocxInkStroke
}

///|
pub extend PreviewDocxInkRequest with @json.FromJson::{from_json}

///|
/// Request payload for `insertInk` (wire `docxInk`).
#derive(@json.FromJson)
pub(all) struct InsertDocxInkRequest {
  /// Fixed wire value: `"insert"`.
  action : String
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  page : @common.RequestInt
  stroke : DocxInkStroke
  profile : @common.RequestProfile?
}

///|
pub extend InsertDocxInkRequest with @json.FromJson::{from_json}

///|
/// Request payload for `eraseInk` (wire `docxInk`).
#derive(@json.FromJson)
pub(all) struct EraseDocxInkRequest {
  /// Fixed wire value: `"erase"`.
  action : String
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  page : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
}

///|
pub extend EraseDocxInkRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editPicture`.
#derive(@json.FromJson)
pub(all) struct EditDocxPictureRequest {
  revision : @common.RequestInt
  picture : Json
  profile : @common.RequestProfile?
}

///|
pub extend EditDocxPictureRequest with @json.FromJson::{from_json}

///|
/// Request payload for `drawingGesture`.
#derive(@json.FromJson)
pub(all) struct DocxDrawingGestureRequest {
  revision : @common.RequestInt
  change : Json
  profile : @common.RequestProfile?
}

///|
pub extend DocxDrawingGestureRequest with @json.FromJson::{from_json}

///|
/// Request payload for `insertTable`.
#derive(@json.FromJson)
pub(all) struct InsertDocxTableRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  rows : @common.RequestInt
  columns : @common.RequestInt
  profile : @common.RequestProfile
}

///|
pub extend InsertDocxTableRequest with @json.FromJson::{from_json}

///|
/// Request payload for `editTable`.
#derive(@json.FromJson)
pub(all) struct EditDocxTableRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  change : Json
  profile : @common.RequestProfile?
}

///|
pub extend EditDocxTableRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setTableFormula`.
#derive(@json.FromJson)
pub(all) struct SetDocxTableFormulaRequest {
  revision : @common.RequestInt
  instruction : String
}

///|
pub extend SetDocxTableFormulaRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setTracking`.
#derive(@json.FromJson)
pub(all) struct SetDocxTrackingRequest {
  revision : @common.RequestInt
  author : @common.RequiredNullable[String]
  date : String
}

///|
pub extend SetDocxTrackingRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setReviewView`.
#derive(@json.FromJson)
pub(all) struct SetDocxReviewViewRequest {
  revision : @common.RequestInt
  mode : String
}

///|
pub extend SetDocxReviewViewRequest with @json.FromJson::{from_json}

///|
/// Request payload for `setContentControl` and `setBoundControlData`.
#derive(@json.FromJson)
pub(all) struct SetDocxContentControlRequest {
  revision : @common.RequestInt
  id : @common.RequestInt
  value : String
}

///|
pub extend SetDocxContentControlRequest with @json.FromJson::{from_json}

///|
/// Request payload for `removeContentControl`.
#derive(@json.FromJson)
pub(all) struct RemoveDocxContentControlRequest {
  revision : @common.RequestInt
  id : @common.RequestInt
}

///|
pub extend RemoveDocxContentControlRequest with @json.FromJson::{from_json}

///|
/// Accept/reject payload inside `ResolveDocxRevisionsRequest`.
#derive(@json.FromJson)
pub(all) struct DocxResolveRevisionChange {
  action : String
  ids : Array[String]
}

///|
pub extend DocxResolveRevisionChange with @json.FromJson::{from_json}

///|
/// Request payload for `resolveRevisions`.
#derive(@json.FromJson)
pub(all) struct ResolveDocxRevisionsRequest {
  revision : @common.RequestInt
  change : DocxResolveRevisionChange
}

///|
pub extend ResolveDocxRevisionsRequest with @json.FromJson::{from_json}

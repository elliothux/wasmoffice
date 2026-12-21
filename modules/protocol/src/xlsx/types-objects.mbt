///|
/// Request payload applying a structured worksheet or workbook edit.
#derive(@json.FromJson)
pub(all) struct EditXlsxSheetRequest {
  revision : @common.RequestInt
  sheet : String
  change : Json
  date : String?
  passwordSalt : Json?
}

///|
pub extend EditXlsxSheetRequest with @json.FromJson::{from_json}

///|
/// Request payload reading sheet-scoped data at a specific revision.
#derive(@json.FromJson)
pub(all) struct XlsxSheetRevisionRequest {
  revision : @common.RequestInt
  sheet : String
}

///|
pub extend XlsxSheetRevisionRequest with @json.FromJson::{from_json}

///|
/// Request payload reading sheet-scoped objects requiring a font profile.
#derive(@json.FromJson)
pub(all) struct XlsxSheetProfileRequest {
  revision : @common.RequestInt
  sheet : String
  profile : @common.RequestProfile
}

///|
pub extend XlsxSheetProfileRequest with @json.FromJson::{from_json}

///|
/// Request payload targeting a drawing object by sheet, ID, and font profile.
#derive(@json.FromJson)
pub(all) struct XlsxObjectIdRequest {
  revision : @common.RequestInt
  sheet : String
  id : String
  profile : @common.RequestProfile
}

///|
pub extend XlsxObjectIdRequest with @json.FromJson::{from_json}

///|
/// Request payload previewing text-to-columns, duplicates, consolidation, or subtotals.
#derive(@json.FromJson)
pub(all) struct XlsxDataPreviewRequest {
  revision : @common.RequestInt
  sheet : String
  settings : Json
}

///|
pub extend XlsxDataPreviewRequest with @json.FromJson::{from_json}

///|
/// Request payload previewing a pivot table configuration.
#derive(@json.FromJson)
pub(all) struct PivotPreviewXlsxRequest {
  revision : @common.RequestInt
  settings : Json
  part : String?
}

///|
pub extend PivotPreviewXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload capturing a drawing object for clipboard copy/cut.
#derive(@json.FromJson)
pub(all) struct CaptureDrawingXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  objectId : String
  profile : @common.RequestProfile
}

///|
pub extend CaptureDrawingXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload retrieving embedded image bytes from a drawing fragment.
#derive(@json.FromJson)
pub(all) struct DrawingFragmentImageXlsxRequest {
  revision : @common.RequestInt
  fragment : String
}

///|
pub extend DrawingFragmentImageXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload pasting a captured drawing fragment onto a worksheet.
#derive(@json.FromJson)
pub(all) struct PasteDrawingXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  fragment : String
  profile : @common.RequestProfile
}

///|
pub extend PasteDrawingXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload selecting or clearing the active worksheet drawing object.
#derive(@json.FromJson)
pub(all) struct SelectDrawingXlsxRequest {
  revision : @common.RequestInt
  layout : @common.RequestInt
  objectId : @common.RequiredNullable[String]
}

///|
pub extend SelectDrawingXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload hit-testing a chart series at viewport coordinates.
#derive(@json.FromJson)
pub(all) struct ChartSeriesAtXlsxRequest {
  revision : @common.RequestInt
  layout : @common.RequestInt
  objectId : String
  x : @common.RequestNumber
  y : @common.RequestNumber
}

///|
pub extend ChartSeriesAtXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload rotating a worksheet drawing object to an absolute angle.
#derive(@json.FromJson)
pub(all) struct RotateDrawingXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  id : String
  rotation : @common.RequestInt
  profile : @common.RequestProfile
}

///|
pub extend RotateDrawingXlsxRequest with @json.FromJson::{from_json}

///|
/// Optional viewport context passed during drawing pointer gestures.
#derive(@json.FromJson)
pub(all) struct XlsxDrawingViewport {
  originX : @common.RequestNumber
  originY : @common.RequestNumber
  scrollX : @common.RequestNumber
  scrollY : @common.RequestNumber
}

///|
pub extend XlsxDrawingViewport with @json.FromJson::{from_json}

///|
/// Request payload previewing or committing a drawing move/resize/rotate gesture.
#derive(@json.FromJson)
pub(all) struct DrawingGestureXlsxRequest {
  revision : @common.RequestInt
  layout : @common.RequestInt
  handle : @common.RequestInt
  dx : @common.RequestNumber
  dy : @common.RequestNumber
  rotation : @common.RequestInt?
  previewObjectId : String?
  commit : Bool
  viewport : XlsxDrawingViewport?
  profile : @common.RequestProfile
}

///|
pub extend DrawingGestureXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload previewing or committing a slicer pointer gesture.
#derive(@json.FromJson)
pub(all) struct SlicerGestureXlsxRequest {
  revision : @common.RequestInt
  layout : @common.RequestInt
  objectId : String
  first : @common.RequestInt
  position : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  additive : Bool
  commit : Bool
  profile : @common.RequestProfile
}

///|
pub extend SlicerGestureXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload previewing or committing a timeline pointer gesture.
#derive(@json.FromJson)
pub(all) struct TimelineGestureXlsxRequest {
  revision : @common.RequestInt
  layout : @common.RequestInt
  objectId : String
  handle : @common.RequestInt
  first : @common.RequestInt
  position : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  commit : Bool
  profile : @common.RequestProfile
}

///|
pub extend TimelineGestureXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload registering an uploaded worksheet picture resource.
#derive(@json.FromJson)
pub(all) struct PictureResourceXlsxRequest {
  revision : @common.RequestInt
  bytes : @common.AttachmentSlot
  preparePixels : Bool?
}

///|
pub extend PictureResourceXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload preparing an embedded picture resource for display.
#derive(@json.FromJson)
pub(all) struct PrepareImageXlsxRequest {
  revision : @common.RequestInt
  key : String
  encodedImages : Bool?
}

///|
pub extend PrepareImageXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload registering decoded RGBA pixels for an embedded picture.
#derive(@json.FromJson)
pub(all) struct ImageXlsxRequest {
  revision : @common.RequestInt
  key : String
  width : @common.RequestInt
  height : @common.RequestInt
  bytes : @common.AttachmentSlot
}

///|
pub extend ImageXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload inserting a picture onto a worksheet.
#derive(@json.FromJson)
pub(all) struct InsertPictureXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  width : @common.RequestNumber
  height : @common.RequestNumber
  name : String
  description : String
  bytes : @common.AttachmentSlot
  profile : @common.RequestProfile
}

///|
pub extend InsertPictureXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload replacing image bytes for an existing worksheet picture.
#derive(@json.FromJson)
pub(all) struct ReplacePictureXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  id : String
  bytes : @common.AttachmentSlot
  profile : @common.RequestProfile
}

///|
pub extend ReplacePictureXlsxRequest with @json.FromJson::{from_json}

///|
/// Geometry and metadata settings for updating a worksheet picture.
#derive(@json.FromJson)
pub(all) struct XlsxPictureSettingsInput {
  anchor : String
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
  name : String
  description : String
  crop : Array[@common.RequestNumber]
}

///|
pub extend XlsxPictureSettingsInput with @json.FromJson::{from_json}

///|
/// Request payload updating placement, metadata, or crop on a picture.
#derive(@json.FromJson)
pub(all) struct SetPictureXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  id : String
  settings : XlsxPictureSettingsInput
  profile : @common.RequestProfile
}

///|
pub extend SetPictureXlsxRequest with @json.FromJson::{from_json}

///|
/// Chart configuration payload for inserting or updating a worksheet chart.
#derive(@json.FromJson)
pub(all) struct XlsxChartSettingsInput {
  kind : String
  title : String
  label : String
  legend : String
  holeSize : @common.RequiredNullable[@common.RequestInt]
  categories : String
  names : Array[String]
  values : Array[String]
}

///|
pub extend XlsxChartSettingsInput with @json.FromJson::{from_json}

///|
/// Request payload inserting a chart from explicit series references.
#derive(@json.FromJson)
pub(all) struct InsertXlsxChartRequest {
  revision : @common.RequestInt
  sheet : String
  settings : XlsxChartSettingsInput
  width : @common.RequestNumber
  height : @common.RequestNumber
  profile : @common.RequestProfile
}

///|
pub extend InsertXlsxChartRequest with @json.FromJson::{from_json}

///|
/// Request payload inserting a chart inferred from a cell range.
#derive(@json.FromJson)
pub(all) struct InsertRangeXlsxChartRequest {
  revision : @common.RequestInt
  sheet : String
  range : String
  kind : String
  title : String
  width : @common.RequestNumber
  height : @common.RequestNumber
  profile : @common.RequestProfile
}

///|
pub extend InsertRangeXlsxChartRequest with @json.FromJson::{from_json}

///|
/// Request payload updating an existing worksheet chart definition.
#derive(@json.FromJson)
pub(all) struct SetXlsxChartRequest {
  revision : @common.RequestInt
  sheet : String
  id : String
  settings : XlsxChartSettingsInput
  profile : @common.RequestProfile
}

///|
pub extend SetXlsxChartRequest with @json.FromJson::{from_json}

///|
/// Request payload overriding color on a chart series or point.
#derive(@json.FromJson)
pub(all) struct SetXlsxChartColorRequest {
  revision : @common.RequestInt
  sheet : String
  id : String
  series : @common.RequestInt
  point : @common.RequiredNullable[@common.RequestInt]
  color : @common.RequiredNullable[String]
  profile : @common.RequestProfile
}

///|
pub extend SetXlsxChartColorRequest with @json.FromJson::{from_json}

///|
/// Frame and metadata settings for updating a worksheet chart frame.
#derive(@json.FromJson)
pub(all) struct XlsxObjectFrameInput {
  anchor : String
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
  name : String
  description : String
}

///|
pub extend XlsxObjectFrameInput with @json.FromJson::{from_json}

///|
/// Request payload updating placement and metadata on a worksheet chart.
#derive(@json.FromJson)
pub(all) struct FrameXlsxChartRequest {
  revision : @common.RequestInt
  sheet : String
  id : String
  settings : XlsxObjectFrameInput
  profile : @common.RequestProfile
}

///|
pub extend FrameXlsxChartRequest with @json.FromJson::{from_json}

///|
/// Request payload inserting a basic shape or text box onto a worksheet.
#derive(@json.FromJson)
pub(all) struct InsertShapeXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  kind : String
  width : @common.RequestNumber
  height : @common.RequestNumber
  text : String
  profile : @common.RequestProfile
}

///|
pub extend InsertShapeXlsxRequest with @json.FromJson::{from_json}

///|
/// Text-box inset padding values for worksheet shapes.
#derive(@json.FromJson)
pub(all) struct XlsxShapeInsetsInput {
  left : @common.RequestNumber
  top : @common.RequestNumber
  right : @common.RequestNumber
  bottom : @common.RequestNumber
}

///|
pub extend XlsxShapeInsetsInput with @json.FromJson::{from_json}

///|
/// Full visual and text settings for updating a worksheet shape.
#derive(@json.FromJson)
pub(all) struct XlsxShapeSettingsInput {
  kind : String
  anchor : String
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
  name : String
  description : String
  fill : @common.RequiredNullable[String]
  stroke : @common.RequiredNullable[String]
  lineWidth : @common.RequestNumber
  text : String
  font : String
  bold : Bool
  italic : Bool
  size : @common.RequestNumber
  color : String
  wrap : Bool
  align : String
  vertical : String
  insets : XlsxShapeInsetsInput
}

///|
pub extend XlsxShapeSettingsInput with @json.FromJson::{from_json}

///|
/// Request payload updating an existing worksheet shape.
#derive(@json.FromJson)
pub(all) struct SetShapeXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  id : String
  settings : XlsxShapeSettingsInput
  profile : @common.RequestProfile
}

///|
pub extend SetShapeXlsxRequest with @json.FromJson::{from_json}

///|
/// Configuration payload for inserting a native slicer or timeline.
#derive(@json.FromJson)
pub(all) struct XlsxAnalysisInsertSettings {
  pivot : String
  field : @common.RequestInt
  name : String
  caption : String
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend XlsxAnalysisInsertSettings with @json.FromJson::{from_json}

///|
/// Request payload inserting a native slicer or timeline bound to a pivot.
#derive(@json.FromJson)
pub(all) struct XlsxAnalysisInsertRequest {
  revision : @common.RequestInt
  sheet : String
  settings : XlsxAnalysisInsertSettings
  profile : @common.RequestProfile
}

///|
pub extend XlsxAnalysisInsertRequest with @json.FromJson::{from_json}

///|
/// Placement frame settings for native slicers and timelines.
#derive(@json.FromJson)
pub(all) struct XlsxAnalysisFrameSettings {
  anchor : String
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
}

///|
pub extend XlsxAnalysisFrameSettings with @json.FromJson::{from_json}

///|
/// Request payload updating placement frame of a native slicer or timeline.
#derive(@json.FromJson)
pub(all) struct XlsxAnalysisFrameRequest {
  revision : @common.RequestInt
  sheet : String
  objectId : String
  frame : XlsxAnalysisFrameSettings
  profile : @common.RequestProfile
}

///|
pub extend XlsxAnalysisFrameRequest with @json.FromJson::{from_json}

///|
/// Request payload listing threaded comments attached to a cell.
#derive(@json.FromJson)
pub(all) struct ThreadsXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  cell : String
}

///|
pub extend ThreadsXlsxRequest with @json.FromJson::{from_json}

///|
/// Request payload mutating threaded comments on a worksheet.
#derive(@json.FromJson)
pub(all) struct EditThreadXlsxRequest {
  revision : @common.RequestInt
  sheet : String
  change : Json
}

///|
pub extend EditThreadXlsxRequest with @json.FromJson::{from_json}

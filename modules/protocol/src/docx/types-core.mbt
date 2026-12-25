///|
/// Logical character position inside a DOCX story or frame.
#derive(@json.FromJson)
pub(all) struct DocxPosition {
  paragraph : @common.RequestInt
  offset : @common.RequestInt
  affinity : String
  bidiLevel : @common.RequestInt?
  frameStart : @common.RequestInt?
}

///|
pub extend DocxPosition with @json.FromJson::{from_json}

///|
/// Anchor/focus logical selection range in DOCX.
#derive(@json.FromJson)
pub(all) struct DocxSelection {
  anchor : DocxPosition
  focus : DocxPosition
}

///|
pub extend DocxSelection with @json.FromJson::{from_json}

///|
/// Request payload pairing an explicit revision with a logical selection.
#derive(@json.FromJson)
pub(all) struct RevisionSelectionRequest {
  revision : @common.RequestInt
  selection : DocxSelection
}

///|
pub extend RevisionSelectionRequest with @json.FromJson::{from_json}

///|
/// Request payload for `shape`.
#derive(@json.FromJson)
pub(all) struct ShapeRequest {
  text : String
  size : Json
  language : String
}

///|
pub extend ShapeRequest with @json.FromJson::{from_json}

///|
/// Request payload for `docxSelectionView` and nested `layout.selectionView`.
#derive(@json.FromJson)
pub(all) struct DocxSelectionViewRequest {
  revision : @common.RequestInt
  selection : DocxSelection
  formatTable : Bool
  describeText : Bool
}

///|
pub extend DocxSelectionViewRequest with @json.FromJson::{from_json}

///|
/// Request payload for `layout`.
#derive(@json.FromJson)
pub(all) struct LayoutRequest {
  profile : @common.RequestProfile
  prepareImages : Bool?
  encodedImages : Bool?
  unavailableImages : Array[String]?
  selectionView : DocxSelectionViewRequest?
  viewPage : @common.RequestInt?
  reuseLayoutId : @common.RequestInt?
  includeGeometryIndex : Bool?
}

///|
pub extend LayoutRequest with @json.FromJson::{from_json}

///|
/// Request payload for `hitTest`.
#derive(@json.FromJson)
pub(all) struct HitTestRequest {
  layoutId : @common.RequestInt
  page : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
}

///|
pub extend HitTestRequest with @json.FromJson::{from_json}

///|
/// Request payload for `caret`.
#derive(@json.FromJson)
pub(all) struct CaretRequest {
  layoutId : @common.RequestInt
  position : DocxPosition
}

///|
pub extend CaretRequest with @json.FromJson::{from_json}

///|
/// Request payload for `selectionGeometry`.
#derive(@json.FromJson)
pub(all) struct SelectionGeometryRequest {
  layoutId : @common.RequestInt
  selection : DocxSelection
}

///|
pub extend SelectionGeometryRequest with @json.FromJson::{from_json}

///|
/// Request payload for `navigateDocx` using wire field `extend`.
#derive(@json.FromJson(fields(extend_flag(rename="extend"))))
pub(all) struct NavigateDocxRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  direction : String
  extend_flag : Bool
  selectionView : Bool?
}

///|
pub extend NavigateDocxRequest with @json.FromJson::{from_json}

///|
/// Request payload addressing a prepared or embedded image by key.
#derive(@json.FromJson)
pub(all) struct ImageKeyRequest {
  key : String
}

///|
pub extend ImageKeyRequest with @json.FromJson::{from_json}

///|
/// Request payload for `imageBytes` and `imageSource`.
#derive(@json.FromJson)
pub(all) struct ImageSourceRequest {
  key : String
  header : Bool?
}

///|
pub extend ImageSourceRequest with @json.FromJson::{from_json}

///|
/// Request payload for `addImage` (wire `image`).
#derive(@json.FromJson)
pub(all) struct ImageRequest {
  key : String
  width : @common.RequestInt
  height : @common.RequestInt
  bytes : @common.AttachmentSlot
  preserveLayout : Bool?
}

///|
pub extend ImageRequest with @json.FromJson::{from_json}

///|
/// Request payload for `exportMarkup` (wire `exportDocxMarkup`).
#derive(@json.FromJson)
pub(all) struct ExportDocxMarkupRequest {
  revision : @common.RequestInt
  format : String
  outputBytes : @common.RequestInt
}

///|
pub extend ExportDocxMarkupRequest with @json.FromJson::{from_json}

///|
/// Request payload for `styles` (wire `styleCatalog`).
#derive(@json.FromJson)
pub(all) struct DocxStyleCatalogRequest {
  revision : @common.RequestInt
  kind : String
}

///|
pub extend DocxStyleCatalogRequest with @json.FromJson::{from_json}

///|
/// Request payload for `noteNumbering`.
#derive(@json.FromJson)
pub(all) struct DocxNoteNumberingRequest {
  revision : @common.RequestInt
  kind : String
  section : @common.RequestInt
}

///|
pub extend DocxNoteNumberingRequest with @json.FromJson::{from_json}

///|
/// Request payload for `pageSetup` and `watermark`.
#derive(@json.FromJson)
pub(all) struct DocxPageSectionRequest {
  revision : @common.RequestInt
  section : @common.RequestInt
}

///|
pub extend DocxPageSectionRequest with @json.FromJson::{from_json}

///|
/// Request payload for `runningArea`.
#derive(@json.FromJson)
pub(all) struct DocxRunningAreaRequest {
  revision : @common.RequestInt
  section : @common.RequestInt
  kind : String
  variant : String
}

///|
pub extend DocxRunningAreaRequest with @json.FromJson::{from_json}

///|
/// Request payload for `navigateComment` and `deleteDocx`.
#derive(@json.FromJson)
pub(all) struct DocxDirectionRequest {
  revision : @common.RequestInt
  direction : String
}

///|
pub extend DocxDirectionRequest with @json.FromJson::{from_json}

///|
/// Request payload for `revisionGeometry` (wire `docxRevisionGeometry`).
#derive(@json.FromJson)
pub(all) struct DocxRevisionGeometryRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  revisionId : String
}

///|
pub extend DocxRevisionGeometryRequest with @json.FromJson::{from_json}

///|
/// Request payload for `docxSelectionView` requiring `layoutId`.
#derive(@json.FromJson)
pub(all) struct DocxSelectionViewCommandRequest {
  layoutId : @common.RequestInt
  revision : @common.RequestInt
  selection : DocxSelection
  formatTable : Bool
  describeText : Bool
}

///|
pub extend DocxSelectionViewCommandRequest with @json.FromJson::{from_json}

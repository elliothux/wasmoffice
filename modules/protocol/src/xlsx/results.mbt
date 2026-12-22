///|
/// Input and output size limits reported by the XLSX bridge.
#derive(ToJson)
pub(all) struct XlsxInputLimits {
  fontBytes : Int32
  exportBytes : Int32
  drawingFragmentUnits : Int32
  imageBytes : Int32
  rgbaBytes : Int32
  delimitedBytes : Int32
  externalWorkbookBytes : Int32
}

///|
/// Axis-aligned rectangle shared by XLSX geometry and viewport results.
pub(all) struct XlsxDrawRect {
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
/// Sheet tab summary included in `XlsxQuery`.
#derive(@json.FromJson(fields(is_protected(rename="protected"))))
pub(all) struct XlsxSheetInfo {
  id : String
  name : String
  state : String
  kind : String
  is_protected : Bool
}

///|
pub extend XlsxSheetInfo with @json.FromJson::{from_json}

///|
/// Active cell range summary included in `XlsxQuery`.
pub(all) struct XlsxCellRange {
  top : Int32
  left : Int32
  bottom : Int32
  right : Int32
}

///|
/// Per-area anchor and focus cell addresses included in `XlsxSelectionSummary`.
#derive(@json.FromJson)
pub(all) struct XlsxSelectionEndpoint {
  anchor : String
  focus : String
}

///|
pub extend XlsxSelectionEndpoint with @json.FromJson::{from_json}

///|
/// Active worksheet selection summary included in `XlsxQuery`.
pub(all) struct XlsxSelectionSummary {
  sheet : String
  range : XlsxCellRange
  address : String
  anchor : String
  focus : String?
  areas : Array[XlsxCellRange]
  areaEndpoints : Array[XlsxSelectionEndpoint]?
}

///|
/// Merging state summary included in `XlsxQuery`.
pub(all) struct XlsxMergingInfo {
  range : String
  ranges : Array[String]
  merged : Bool
  discarded : Int32
  discardedNotes : Int32
  mergeReason : String
  unmergeReason : String
}

///|
/// Row height and column width state for the active cell.
pub(all) struct XlsxDimensionsInfo {
  rowHeight : @common.RequiredNullable[Double]
  columnWidth : @common.RequiredNullable[Double]
  readOnlyReason : String
}

///|
/// Frozen row and column counts for the active worksheet.
pub(all) struct XlsxFrozenInfo {
  rows : Int32
  columns : Int32
  readOnlyReason : String
}

///|
/// Worksheet view flags included in `XlsxQuery`.
pub(all) struct XlsxViewInfo {
  gridLines : Bool
  headings : Bool
  rtl : Bool
  formulas : Bool
  zoomScale : Int32
  readOnlyReason : String
}

///|
/// Iterative calculation configuration included in `XlsxQuery`.
pub(all) struct XlsxIterationInfo {
  iterate : Bool
  maxIterations : Int32
  maxChange : Double
}

///|
/// External workbook reference binding status included in `XlsxQuery`.
pub(all) struct XlsxExternalWorkbookInfo {
  name : String
  status : String
}

///|
/// Primary workbook query state returned by open/query/mutation commands.
pub(all) struct XlsxQuery {
  sparklines : Json
  protection : Json
  workbookProtection : Json
  tables : Array[Json]
  tableStyles : Array[Json]
  outline : Json
  hyperlink : Json
  note : Json
  names : Json
  statistics : Json
  filter : Json
  conditionalFormats : Json
  dataValidation : Json
  printSetup : Json
  printRange : Json
  headerFooter : Json
  revision : Int32
  contentRevision : Int32
  mainPart : String
  fontKeys : Array[String]
  normalFont : String
  merging : XlsxMergingInfo
  sheets : Array[XlsxSheetInfo]
  sheet : String
  hasDrawing : Bool
  cells : Array[Json]
  selection : XlsxSelectionSummary
  canUndo : Bool
  canRedo : Bool
  historyBytes : Int32
  readOnlyReason : String
  sheetEditReason : String
  sheetRenameReason : String
  sheetCopyReason : String
  sheetDeleteReason : String
  dimensions : XlsxDimensionsInfo
  frozen : XlsxFrozenInfo
  split : @common.RequiredNullable[Json]
  splitEditReason : String
  view : XlsxViewInfo
  formatting : Json
  diagnostics : Array[String]
  date1904 : Bool
  iteration : XlsxIterationInfo
  externalReferences : Array[XlsxExternalWorkbookInfo]
}

///|
/// Compact worksheet viewport returned on the wire before scene expansion.
pub(all) struct XlsxViewport {
  id : Int32
  revision : Int32
  sheet : String
  scrollX : Double
  scrollY : Double
  extentWidth : Double
  extentHeight : Double
  headerWidth : Double
  headerHeight : Double
  rtl : Bool
  cells : Array[Json]
  notes : Array[Json]
  objects : Array[Json]
  rows : Array[Json]
  columns : Array[Json]
  diagnostics : Array[String]
  split : Json?
  sceneSlot : @common.SceneSlot
  images : Array[String]
  outlines : Array[Json]
}

///|
/// Result payload returned by `hitXlsx`.
pub(all) struct XlsxHit {
  address : String
}

///|
/// Selection and spill overlay rectangles returned by `selectionXlsx`.
pub(all) struct XlsxSelectionGeometry {
  x : Double
  y : Double
  width : Double
  height : Double
  rects : Array[XlsxDrawRect]
  spillRects : Array[XlsxDrawRect]
}

///|
/// Result payload returned by `fillPreviewXlsx`.
pub(all) struct XlsxFillPreview {
  source : String
  range : String
  direction : String
  mode : String
  geometry : XlsxSelectionGeometry
  end : XlsxSelectionGeometry
}

///|
/// Single search hit included in `XlsxFindResult`.
pub(all) struct XlsxSearchMatch {
  sheet : String
  name : String
  address : String
  hidden : Bool
  snippet : String
  reason : String
}

///|
/// Result payload returned by `findXlsx`.
pub(all) struct XlsxFindResult {
  revision : Int32
  truncated : Bool
  matches : Array[XlsxSearchMatch]
}

///|
/// Result payload returned by `copyXlsx`.
pub(all) struct XlsxCopyResult {
  text : String
}

///|
/// Result payload returned by `captureXlsxCells`.
pub(all) struct XlsxCopiedCells {
  top : Int32
  left : Int32
  date1904 : Bool
  cells : Array[Array[Json]]
  merges : Array[XlsxCellRange]
  conditional : Array[Json]
  validations : Array[Json]
  hyperlinks : Array[Json]
  notes : @common.RequiredNullable[Json]
  sparklines : Array[Json]
}

///|
/// Result payload returned by `captureXlsxFormat`.
pub(all) struct XlsxCopiedFormat {
  cells : Array[Array[Json]]
  merges : Array[XlsxCellRange]
}

///|
/// Result payload returned by `captureDrawingXlsx`.
pub(all) struct XlsxCopiedDrawing {
  fragment : String
  text : String
}

///|
/// Result payload returned by `drawingFragmentImageXlsx`.
pub(all) struct XlsxDrawingImage {
  bytes : @common.NullableOutputSlot
}

///|
/// Formula signature metadata used by completion and call tips.
pub(all) struct XlsxFormulaSignature {
  name : String
  parameters : Array[String]
}

///|
/// Formula completion entry included in `XlsxFormulaAssist`.
pub(all) struct XlsxFormulaCompletion {
  start : Int32
  end : Int32
  appendParen : Bool
  functions : Array[XlsxFormulaSignature]
}

///|
/// Active formula call-tip entry included in `XlsxFormulaAssist`.
pub(all) struct XlsxFormulaCallTip {
  signature : XlsxFormulaSignature
  argument : Int32
}

///|
/// Referenced cell highlight included in `XlsxFormulaAssist`.
pub(all) struct XlsxFormulaReference {
  label : String
  sheet : String
  range : XlsxCellRange
  rects : Array[XlsxDrawRect]
}

///|
/// Result payload returned by `formulaAssistXlsx`.
pub(all) struct XlsxFormulaAssist {
  completion : @common.RequiredNullable[XlsxFormulaCompletion]
  call : @common.RequiredNullable[XlsxFormulaCallTip]
  references : Array[XlsxFormulaReference]
}

///|
/// Result payload returned by `numberFormatSamplesXlsx`.
pub type XlsxNumberFormatSamples = Array[String]

///|
/// Result payload returned by `textColumnsXlsx`.
pub(all) struct XlsxTextColumnsPreview {
  range : String
  delimiter : String?
  breaks : Array[Int32]?
  types : Array[String]
  formulas : Bool
  revision : Int32
  sheet : String
  resultRange : String
  columns : Int32
  overwrittenCells : Int32
  splitColumns : Int32
  preview : Array[Array[String]]
}

///|
/// Result payload returned by `duplicatesXlsx`.
pub(all) struct XlsxDuplicatesPreview {
  range : String
  header : Bool
  columns : Array[Int32]
  totalRow : Bool
  revision : Int32
  sheet : String
  keptRows : Array[Int32]
  removedRows : Array[Int32]
  resultRange : String
  preview : Array[Array[String]]
}

///|
/// Source rectangle entry included in `XlsxConsolidationPreview`.
pub(all) struct XlsxConsolidationSource {
  sheet : String
  range : String
}

///|
/// Result payload returned by `consolidationXlsx`.
pub(all) struct XlsxConsolidationPreview {
  sources : Array[XlsxConsolidationSource]
  target : String
  operation : String
  leftLabels : Bool
  revision : Int32
  sheet : String
  resultRange : String
  overwrittenCells : Int32
  preview : Array[Array[String]]
}

///|
/// Group row span summary included in `XlsxSubtotalsPreview`.
pub(all) struct XlsxSubtotalGroup {
  label : String
  firstRow : Int32
  lastRow : Int32
  totalRow : Int32
}

///|
/// Result payload returned by `subtotalsXlsx`.
pub(all) struct XlsxSubtotalsPreview {
  range : String
  groupColumn : Int32
  valueColumn : Int32
  operation : String
  revision : Int32
  sheet : String
  resultRange : String
  grandTotalRow : Int32
  groups : Array[XlsxSubtotalGroup]
  preview : Array[Array[String]]
}

///|
/// Result payload returned by `pivotPreviewXlsx`.
pub(all) struct XlsxPivotPreview {
  revision : Int32
  settings : Json
  fields : Array[String]
  rowFields : Array[Int32]
  columnFields : Array[Int32]
  recordCount : Int32
  filteredCount : Int32
  filterItems : Array[Array[Json]]
  baseItems : Array[Array[Json]]
  groups : Int32
  truncated : Bool
  columnMembers : Array[Json]
  columnTotals : Array[Array[Json]]
  rows : Array[Json]
  total : Array[Json]
}

///|
/// Result payload returned by `pivotsXlsx`.
pub(all) struct XlsxPivots {
  revision : Int32
  items : Array[Json]
}

///|
/// Result payload returned by `slicersXlsx`.
pub(all) struct XlsxSlicers {
  revision : Int32
  sheet : String
  reason : String
  items : Array[Json]
}

///|
/// Result payload returned by `timelinesXlsx`.
pub(all) struct XlsxTimelines {
  revision : Int32
  sheet : String
  reason : String
  items : Array[Json]
}

///|
/// Result payload returned by `picturesXlsx`.
pub(all) struct XlsxPictures {
  revision : Int32
  sheet : String
  reason : String
  items : Array[Json]
}

///|
/// Result payload returned by `pictureResourceXlsx`.
pub(all) struct XlsxPictureResource {
  revision : Int32
  key : String
  width : Int32
  height : Int32
  allowTranspose : Bool?
  bytes : @common.OutputSlot?
}

///|
/// Result payload returned by `imageXlsx`.
pub(all) struct XlsxImageResult {
  key : String
}

///|
/// Result payload returned by `shapesXlsx`.
pub(all) struct XlsxShapes {
  revision : Int32
  sheet : String
  reason : String
  items : Array[Json]
}

///|
/// Result payload returned by `getXlsxChart`.
pub(all) struct XlsxChartDetail {
  revision : Int32
  sheet : String
  reason : String
  items : Array[Json]
}

///|
/// Result payload returned by `chartSeriesAtXlsx` (`number | null`).
pub type XlsxChartSeriesHit = @common.RequiredNullable[Int32]

///|
/// Single threaded comment entry included in `XlsxThreads`.
pub(all) struct XlsxThreadItem {
  id : String
  parentId : @common.RequiredNullable[String]
  personId : String
  author : String
  date : String
  text : String
  resolved : Bool
}

///|
/// Result payload returned by `threadsXlsx`.
pub(all) struct XlsxThreads {
  revision : Int32
  sheet : String
  cell : String
  reason : String
  items : Array[XlsxThreadItem]
}

///|
/// Result payload returned by `printXlsx`.
pub(all) struct XlsxPrintLayout {
  id : Int32
  revision : Int32
  sheet : String
  sceneSlot : @common.SceneSlot
  images : Array[String]
  outlines : Array[Json]
}

///|
/// Result payload returned by `goalSeekXlsx`.
pub(all) struct XlsxGoalSeekResult {
  solution : Double
  reached : Double
  iterations : Int32
  query : XlsxQuery
}

///|
/// Result payload returned by `stepGoalSeekXlsx` (true when converged).
pub type XlsxGoalSeekStep = Bool

///|
/// Highlighted screen region for a selected drawing or analysis object.
pub(all) struct XlsxDrawingRegion {
  rect : XlsxDrawRect
  clip : XlsxDrawRect
  frame : XlsxDrawRect?
  pane : XlsxDrawRect?
}

///|
/// Selection payload returned by `selectDrawingXlsx`.
pub(all) struct XlsxDrawingSelection {
  revision : Int32
  sheet : String
  id : @common.RequiredNullable[String]
  regions : Array[XlsxDrawingRegion]
  rotation : Double?
  canRotate : Bool?
  canMove : Bool?
  canResize : Bool?
  shapeText : String?
}

///|
/// Result payload returned by `drawingGestureXlsx`.
pub(all) struct XlsxDrawingPreview {
  query : @common.RequiredNullable[XlsxQuery]
  drawing : @common.RequiredNullable[XlsxViewport]
  selection : XlsxDrawingSelection
}

///|
/// Result payload returned by `slicerGestureXlsx` and `timelineGestureXlsx`.
pub(all) struct XlsxAnalysisPreview {
  query : @common.RequiredNullable[XlsxQuery]
  drawing : @common.RequiredNullable[XlsxViewport]
}

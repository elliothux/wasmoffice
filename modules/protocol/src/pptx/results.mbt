///|
/// Input and geometry limits reported by the PPTX bridge.
#derive(ToJson)
pub(all) struct PptxInputLimits {
  fontBytes : Int32
  exportBytes : Int32
  textFragmentUnits : Int32
  objectFragmentUnits : Int32
  importBytes : Int32
  imageBytes : Int32
  mediaBytes : Int32
  rgbaBytes : Int32
  showInkBatchPoints : Int32
}

///|
/// Slide summary entry included in `PptxQuery`.
pub(all) struct PptxSlideInfo {
  id : String
  hidden : Bool
  title : String
}

///|
/// Active object/text selection included in `PptxQuery`.
pub(all) struct PptxSelectionInfo {
  slide : String
  object : String
  objects : Array[String]
  mode : String
  anchor : Int32
  focus : Int32
}

///|
/// Active object transform frame summary included in `PptxQuery`.
pub(all) struct PptxTransformFrame {
  x : Double
  y : Double
  width : Double
  height : Double
  line : Bool
}

///|
/// Primary presentation session snapshot returned by open/query/mutation commands.
pub(all) struct PptxQuery {
  mediaPlayback : Json
  editView : Json
  guides : Json
  snapping : Json
  table : @common.RequiredNullable[Json]
  themeColors : Array[Json]
  themeFonts : Array[Json]
  revision : Int32
  contentRevision : Int32
  formatting : Json
  paragraph : Json
  textHyperlink : Json
  groupReason : String
  ungroupReason : String
  width : Double
  height : Double
  slide : String
  slides : Array[PptxSlideInfo]
  objects : Array[Json]
  fontKeys : Array[String]
  imageKeys : Array[String]
  selection : PptxSelectionInfo
  transformFrame : @common.RequiredNullable[PptxTransformFrame]
  canUndo : Bool
  canRedo : Bool
  historyBytes : Int32
  candidateId : @common.RequiredNullable[Int32]
  readOnlyReason : String
  slideOrderReason : String
  slideSizeReason : String
  slideVisibilityReason : String
  firstSlideNumber : Int32
  sections : Json
  background : Json
  notes : Json
  footer : Json
  comments : Json
  slideLayout : Json
  diagnostics : Array[String]
  approximations : Array[String]
}

///|
/// Result payload returned by `layoutPptx`.
pub(all) struct PptxLayout {
  id : Int32
  revision : Int32
  slide : String
  diagnostics : Array[String]
  approximations : Array[String]
  reusedObjects : Int32
  sceneSlot : @common.SceneSlot
  images : Array[String]
  outlines : Array[Json]
}

///|
/// Result payload returned by `printLayoutPptx` and preview rendering commands.
pub(all) struct PptxPrintLayout {
  revision : Int32
  sceneSlot : @common.SceneSlot?
  images : Array[String]?
  outlines : Array[Json]?
}

///|
/// Result payload returned by `layoutShowPptx`.
pub(all) struct PptxShowLayout {
  id : Int32
  revision : Int32
  animating : Bool
  diagnostics : Array[String]
  links : Array[Json]
  media : Array[Json]
  regions : Array[Json]
  outlines : Array[Json]
  images : Array[String]
}

///|
/// Result payload returned by slideshow control/ink/media commands.
pub(all) struct PptxShowState {
  media : Array[Json]
  active : Bool
  external : @common.RequiredNullable[String]
  paused : Bool
  rehearsing : Bool
  rehearsalMs : Double
  step : Int32
  steps : Int32
  animationsSkipped : Bool
  revision : Int32
  slide : @common.RequiredNullable[String]
  index : Int32
  count : Int32
  order : Array[String]
  position : Int32
  custom : @common.RequiredNullable[String]
  text : String
  nextSlide : @common.RequiredNullable[String]
  notes : Json
  ink : Json
}

///|
/// Result payload returned by `hitPptx`.
pub(all) struct PptxHit {
  tableDivider : String?
  object : String
  offset : Int32
  readOnlyReason : String
  textReadOnlyReason : String
}

///|
/// Two-dimensional point returned in PPTX selection geometry.
pub(all) struct PptxPoint {
  x : Double
  y : Double
}

///|
/// Result payload returned by `selectionPptx`.
pub(all) struct PptxSelectionGeometry {
  snapSize : Array[Json]
  snapSpacing : Array[Json]
  snapLines : Array[Json]
  grid : @common.RequiredNullable[Json]
  layoutId : Int32
  revision : Int32
  outline : Array[PptxPoint]
  outlines : Array[Array[PptxPoint]]
  handles : Array[PptxPoint]
  rotationHandle : Bool
  adjustmentHandles : Array[Json]
  rects : Array[Array[PptxPoint]]
  caret : @common.RequiredNullable[Json]
}

///|
/// Single match entry included in `PptxFindResult`.
pub(all) struct PptxSearchMatch {
  slide : String
  object : String
  anchor : Int32
  focus : Int32
  hidden : Bool
  snippet : String
  reason : String
}

///|
/// Result payload returned by `findPptx`.
pub(all) struct PptxFindResult {
  revision : Int32
  truncated : Bool
  matches : Array[PptxSearchMatch]
}

///|
/// Result payload returned by `copyPptx`.
pub(all) struct PptxCopyResult {
  text : String
  fragment : @common.RequiredNullable[String]
  reason : String
}

///|
/// Result payload returned by `objectFragmentImagesPptx`.
pub type PptxFragmentImages = Array[Json]

///|
/// Result payload returned by `objectFragmentMediaPptx`.
pub type PptxFragmentMedia = Array[Json]

///|
/// Result payload returned by `objectFragmentResourcesPptx`.
pub(all) struct PptxFragmentResources {
  images : Array[Json]
  media : Array[Json]
}

///|
/// Byte span descriptor returned by `mediaSpanPptx` and `imageSpanPptx`.
pub(all) struct PptxResourceSpan {
  offset : @common.DecimalOffset64
  length : @common.DecimalOffset64
}

///|
/// Stored image dimensions returned by `imageHeaderPptx`.
pub(all) struct PptxImageHeader {
  width : Int32
  height : Int32
}

///|
/// Result payload returned by `imagePptx`.
pub(all) struct PptxImageResult {
  key : String
  recolored : @common.OutputSlot?
}

///|
/// Result payload returned by `imageKeysPptx`, `imageKeysShowPptx`, and `previewKeysPptx`.
pub type PptxStringList = Array[String]

///|
/// Result payload returned by `inspectPptxSlides`.
pub(all) struct PptxImportInfo {
  slides : Array[Json]
  fonts : Array[String]
  images : Array[Json]
  media : Array[Json]
}

///|
/// Polymorphic gesture response (`number` candidate ID or updated query/preview state).
pub type PptxGestureResult = Json

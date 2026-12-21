///|
/// Input and output limits reported by the DOCX bridge.
#derive(ToJson)
pub(all) struct DocxInputLimits {
  fontBytes : Int32
  exportBytes : Int32
  imageBytes : Int32
  rgbaBytes : Int32
  inkPoints : Int32
  markupSourceUnits : Int32
  clipboardFragmentUnits : Int32
  textCommandUnits : Int32
  revisionEntries : Int32
}

///|
/// Text run entry returned inside `DocxQuery`.
pub(all) struct DocxQueryText {
  id : Int32
  paragraph : Int32
  run : Int32
  text : String
}

///|
/// Package relationship entry returned inside `DocxQuery`.
#derive(ToJson(fields(rel_type(rename="type"))))
pub(all) struct DocxQueryRelationship {
  owner : String
  id : String
  rel_type : String
  target : String
  external : Bool
}

///|
/// Document snapshot returned by `createDocx`, `openDocx`, `query`, and `targetDocxReader`.
pub(all) struct DocxQuery {
  revision : Int32
  compositionId : @common.RequiredNullable[Int32]
  mainPart : String
  texts : Array[DocxQueryText]
  relationships : Array[DocxQueryRelationship]
  diagnostics : Array[String]
  decodedBytes : Int32
}

///|
/// Document flow payload returned by `flow`.
pub(all) struct DocxFlow {
  sectionBreaks : Array[Json]
  endnotesAt : String
  footnotesAt : String
  columns : Json
  pageNumbering : Json
  lineNumbering : Json?
  bookmarks : Map[String, Json]
  outlineLevels : Map[String, Int32]
  pageBorders : Json
  background : String
  additiveSpacing : Bool
  revision : Int32
  page : Json
  paragraphs : Array[Json]
  diagnostics : Array[String]
  headers : Map[String, Json]
  headerDistance : Double
  footers : Map[String, Json]
  footerDistance : Double
  notes : Array[Json]
  differentFirst : Bool
  differentEven : Bool
  tables : Array[Json]
}

///|
/// Result payload returned by `shape`.
pub(all) struct ShapeBatch {
  glyphs : Array[Json]
  fonts : Array[Json]
}

///|
/// Polymorphic layout result (`PageLayout` or `{ missingImages }`).
pub type DocxLayoutResult = Json

///|
/// Hit-test or caret result returned by `hitTest`, `caret`, and `navigateDocx`.
#derive(ToJson)
pub(all) struct DocxHit {
  layoutId : Int32
  revision : Int32
  page : Int32
  line : Int32
  position : Json
  drawing : Json
  editable : Bool
  reason : String
  x : Double
  y : Double
  height : Double
  horizontal : Bool
}

///|
/// Single selection highlight rectangle in page points.
#derive(ToJson)
pub(all) struct DocxSelectionRect {
  page : Int32
  line : Int32
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
/// Selection or revision geometry result returned by `selectionGeometry` and `revisionGeometry`.
#derive(ToJson)
pub(all) struct DocxSelectionGeometry {
  layoutId : Int32
  revision : Int32
  rects : Array[DocxSelectionRect]
}

///|
/// Combined caret, geometry, formatting, and selected text snapshot.
#derive(ToJson)
pub(all) struct DocxSelectionView {
  layoutId : Int32
  revision : Int32
  caret : DocxHit
  geometry : DocxSelectionGeometry
  drawingSelected : Bool
  formatting : Json
  selectedText : String
  selectionError : String
}

///|
/// Plain string result returned by `selectedText`.
pub type SelectedTextResult = String

///|
/// Formatting state snapshot returned by `queryFormatting`.
pub(all) struct DocxFormatting {
  revision : Int32
  reason : String
  inputReason : String
  fontReason : String
  paragraphReason : String
  cellSelection : Json
  hyperlink : Json
  table : @common.RequiredNullable[Json]
  list : Json
  character : Json
  paragraph : Json
}

///|
/// Core edit state snapshot returned by `editState` and mutating DOCX commands.
pub(all) struct DocxEditResult {
  revision : Int32
  contentRevision : Int32
  readOnlyReason : String?
  defaultTabStop : Double
  compositionId : @common.RequiredNullable[Int32]
  drawingGestureId : @common.RequiredNullable[Int32]
  selection : @common.RequiredNullable[Json]
  canUndo : Bool
  canRedo : Bool
  affectedParagraphs : Array[Int32]
  historyBytes : Int32
  historyEntries : Int32
  historyEntryLimit : Int32
  historyByteLimit : Int32
  commandLimit : Int32
  formatting : @common.RequiredNullable[DocxFormatting]
  selectionView : DocxSelectionView?
}

///|
/// Revision-only result returned by `replaceNode`.
pub(all) struct DocxRevisionResult {
  revision : Int32
}

///|
/// Batch replace/template result returned by `replaceAllDocx` and `fillDocxTemplate`.
pub(all) struct DocxBatchReplaceResult {
  replacements : Int32
  state : DocxEditResult
}

///|
/// Navigation result returned by `navigateDocx`.
pub(all) struct DocxNavigation {
  state : DocxEditResult
  caret : DocxHit
}

///|
/// Copied character/paragraph format bundle returned by `captureFormat`.
pub(all) struct CopiedFormat {
  character : Json
  paragraph : Json
}

///|
/// Result payload returned by `createStyle`.
pub(all) struct CreatedDocxStyle {
  id : String
  state : DocxEditResult
}

///|
/// Result payload returned by `styles`.
pub(all) struct DocxStyleCatalog {
  revision : Int32
  truncated : Bool
  styles : Array[Json]
}

///|
/// Result payload returned by `lists`.
pub(all) struct DocxListCatalog {
  revision : Int32
  truncated : Bool
  lists : Array[Json]
}

///|
/// Result payload returned by `themeColors`.
pub(all) struct DocxThemeColors {
  revision : Int32
  colors : Array[Json]
}

///|
/// Result payload returned by `themeFonts`.
pub(all) struct DocxThemeFonts {
  revision : Int32
  fonts : Array[Json]
}

///|
/// Result payload returned by `ruler`.
pub(all) struct DocxRuler {
  revision : Int32
  layoutId : Int32
  selection : Json
  page : Int32
  width : Double
  origin : Double
  extent : Double
  rtl : Bool
  markers : Array[Json]
  reason : String
}

///|
/// Result payload returned by `overview`.
pub(all) struct DocxOverview {
  revision : Int32
  bookmarks : Array[Json]
  bookmarkParagraphs : Array[Json]
  headings : Array[Json]
  truncated : Bool
  diagnostics : Array[String]
  statistics : Json
}

///|
/// Result payload returned by `comments`.
pub(all) struct DocxComments {
  revision : Int32
  reason : String
  items : Array[Json]
}

///|
/// Result payload returned by `navigateComment`.
pub(all) struct DocxCommentNavigation {
  comment : @common.RequiredNullable[String]
  state : DocxEditResult
}

///|
/// Result payload returned by `notes`.
pub(all) struct DocxNotes {
  revision : Int32
  endnotes : Json
  entries : Array[Json]
}

///|
/// Result payload returned by `noteNumbering`.
pub(all) struct DocxNoteNumbering {
  revision : Int32
  kind : String
  section : Int32
  value : @common.RequiredNullable[Json]
  reason : String
}

///|
/// Result payload returned by `sources`.
pub(all) struct DocxSources {
  revision : Int32
  bibliographies : Array[Json]
  sources : Array[Json]
}

///|
/// Result payload returned by `indexes`.
pub(all) struct DocxIndexes {
  revision : Int32
  entries : Array[Json]
  indexes : Array[Json]
}

///|
/// Result payload returned by `tableOfContents`.
pub(all) struct DocxTableOfContents {
  revision : Int32
  items : Array[Json]
}

///|
/// Result payload returned by `documentProtection` using wire field `protected`.
#derive(ToJson(fields(is_protected(rename="protected"))))
pub(all) struct DocxDocumentProtection {
  revision : Int32
  is_protected : Bool
  passwordRequired : Bool
  reason : String
}

///|
/// Result payload returned by `bodyPageField`.
pub(all) struct DocxBodyPageField {
  revision : Int32
  field : @common.RequiredNullable[Json]
  reason : String
}

///|
/// Result payload returned by `runningArea`.
pub(all) struct DocxRunningArea {
  revision : Int32
  section : Int32
  kind : String
  variant : String
  content : Array[Json]
  distance : Double
  linked : Bool
  differentFirst : Bool
  differentEven : Bool
  reason : String
}

///|
/// Result payload returned by `pageSetup`.
pub(all) struct DocxPageSetup {
  revision : Int32
  sectionCount : Int32
  page : @common.RequiredNullable[Json]
  reason : String
  background : Json
  borders : Json
  numbering : Json
  columns : Json
}

///|
/// Result payload returned by `watermark`.
pub(all) struct DocxWatermark {
  revision : Int32
  section : Int32
  value : @common.RequiredNullable[Json]
  mixed : Bool
  reason : String
  images : Array[String]
}

///|
/// Result payload returned by `mathFractions`.
pub(all) struct DocxMathFractions {
  revision : Int32
  fractions : Array[Json]
}

///|
/// Result payload returned by `mathScripts`.
pub(all) struct DocxMathScripts {
  revision : Int32
  scripts : Array[Json]
}

///|
/// Result payload returned by `mathExpressions`.
pub(all) struct DocxMathExpressions {
  revision : Int32
  expressions : Array[Json]
}

///|
/// Result payload returned by `charts`.
pub(all) struct DocxCharts {
  revision : Int32
  charts : Array[Json]
}

///|
/// Result payload returned by `shapes`.
pub(all) struct DocxShapes {
  revision : Int32
  shapes : Array[Json]
}

///|
/// Result payload returned by `pictures`.
pub(all) struct DocxPictures {
  revision : Int32
  pictures : Array[Json]
}

///|
/// Result payload returned by `tableFormula`.
pub(all) struct DocxTableFormula {
  revision : Int32
  instruction : @common.RequiredNullable[String]
  reason : String
}

///|
/// Result payload returned by `tracking`.
pub(all) struct DocxTracking {
  revision : Int32
  enabled : Bool
  author : String
  reason : String
}

///|
/// Result payload returned by `revisions`.
pub(all) struct DocxRevisions {
  revision : Int32
  reason : String
  items : Array[Json]
}

///|
/// Review markup view mode returned by `reviewView`.
pub type DocxReviewView = String

///|
/// Result payload returned by `contentControls`.
pub(all) struct DocxContentControls {
  revision : Int32
  items : Array[Json]
}

///|
/// Result payload returned by `findDocx`.
pub(all) struct DocxFindResult {
  revision : Int32
  truncated : Bool
  matches : Array[Json]
}

///|
/// Result payload returned by `clipboard`.
pub(all) struct DocxClipboard {
  kind : String
  text : String
  selection : Json
  fragment : @common.RequiredNullable[String]
  reason : String
}

///|
/// Result payload returned by `tableClipboard`.
pub(all) struct DocxTableClipboard {
  text : String
  selection : Json
  fragment : @common.RequiredNullable[String]
  reason : String
}

///|
/// Result payload returned by `addImage` (wire `image`).
pub(all) struct DocxImageKeyResult {
  key : String
}

///|
/// Result payload returned by `imagePixels`.
pub(all) struct DocxImagePixels {
  width : Int32
  height : Int32
  bytes : @common.OutputSlot
}

///|
/// Result payload returned by `markupImages`, `bodyFragmentImages`, and `tableFragmentImages`.
pub(all) struct DocxFragmentImages {
  revision : Int32
  images : Array[Json]
}

///|
/// Drawing batch preview result returned by `previewInk`.
pub(all) struct DocxDrawingBatch {
  sceneSlot : @common.SceneSlot
  images : Array[String]
  outlines : Array[Json]
}

///|
/// Maximum output for positioned PDF and semantic document exports.
pub const ExportBytes : Int32 = 67108864

///|
#derive(ToJson, Eq, Hash)
pub(all) struct TextStyle {
  font : String
  size : Double
  color : String
  underline : Bool
  strike : Bool
  caps : Bool
  highlight : String
  script : String
  spacing : Double
  kerning : String
  fontLeading : Bool
  language : String
}

///|
pub fn TextStyle::new(
  font : String,
  size : Double,
  color : String,
  language~ : String = "",
) -> TextStyle {
  {
    font,
    size,
    color,
    underline: false,
    strike: false,
    caps: false,
    highlight: "",
    script: "baseline",
    spacing: 0,
    kerning: "all",
    fontLeading: false,
    language,
  }
}

///|
fn TextStyle::render_size(self : TextStyle) -> Double {
  // Native CRunText.SetMetrics rounds scaled script fonts to half points.
  if self.script == "baseline" {
    self.size
  } else {
    (self.size * 0.65 * 2).round() / 2
  }
}

///|
fn capital_char(ch : Char) -> Char {
  // ONLYOFFICE TextShaper uses the first uppercase code point per source character.
  @casing.to_uppercase(ch).iter().next().unwrap_or(ch)
}

///|
fn TextStyle::display_text(self : TextStyle, text : String) -> String {
  if !self.caps {
    return text
  }
  let out = StringBuilder()
  for ch in text {
    out.write_string(capital_char(ch).to_string())
  }
  out.to_string()
}

///|
fn TextStyle::rise(self : TextStyle) -> Double {
  // ONLYOFFICE commonDefines.js: vaKSuper/vaKSub, in units of nominal font size.
  self.size *
  (match self.script {
    "superscript" => 0.35
    "subscript" => -0.141
    _ => 0.0
  })
}

///|
pub extend TextStyle with ToJson::{to_json}

///|
pub extend TextStyle with Eq::{equal, not_equal}

///|
pub extend TextStyle with Hash::{hash, hash_combine}

///|
pub(all) struct Span {
  node : Int32
  text : String
  style : TextStyle
  drawing : DrawingFrame?
  field : String
}

///|
pub impl ToJson for Span with fn to_json(self) {
  let image : Json = match self.drawing {
    None => Json::null()
    Some(image) => image.to_json()
  }
  {
    "node": self.node,
    "text": self.text,
    "style": self.style,
    "drawing": image,
    "field": self.field,
  }
}

///|
pub extend Span with ToJson::{to_json}

///|
pub(all) enum LineSpacing {
  Auto(Double)
  Exact(Double)
  AtLeast(Double)
}

///|
pub impl ToJson for LineSpacing with fn to_json(self) {
  let (rule, value) = match self {
    Auto(value) => ("auto", value)
    Exact(value) => ("exact", value)
    AtLeast(value) => ("atLeast", value)
  }
  { "rule": rule, "value": value }
}

///|
pub extend LineSpacing with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct ParagraphMarker {
  text : String
  image : PlacedImage?
  numbering : ParagraphNumbering?
  style : TextStyle
  align : String
  suffix : String
}

///|
pub extend ParagraphMarker with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct Paragraph {
  id : Int32
  container : Int32
  nominalSize : Double
  frame : ParagraphFrame?
  spans : Array[Span]
  defaultTab : Double
  tabs : Array[TabStop]
  decimalSymbol : String
  expandSoftBreak : Bool
  before : Double
  after : Double
  line : LineSpacing
  lineGrid : Double?
  eastAsian : EastAsianTypography?
  left : Double
  right : Double
  first : Double
  align : String
  rtl : Bool
  marker : ParagraphMarker?
  pageBreakBefore : Bool
  keepLines : Bool
  keepNext : Bool
  widowControl : Bool
  suppressLineNumbers : Bool
  readOnlyReason : String
}

///|
pub extend Paragraph with ToJson::{to_json}

///|
pub(all) struct NoteNumbering {
  format : String
  value : Int64
  restart : String
  marker : Int32
}

///|
pub impl ToJson for NoteNumbering with fn to_json(self) {
  {
    "format": self.format,
    "value": self.value.to_double(),
    "restart": self.restart,
    "marker": self.marker,
  }
}

///|
pub extend NoteNumbering with ToJson::{to_json}

///|
/// Formats a derived ordinal, which can exceed the native start by preceding notes.
pub fn NoteNumbering::text(
  self : NoteNumbering,
) -> String raise @failure.Failure {
  PageNumbering::new(format=self.format).validate()
  guard self.value >= 0L && self.value <= 4294975486L else {
    @failure.reject("invalid-numbering", "Invalid note ordinal")
  }
  numbering_text(self.format, self.value)
}

///|
#derive(ToJson)
pub(all) struct Note {
  kind : String
  key : String
  paragraph : Int32
  node : Int32
  numbering : NoteNumbering
  content : Array[Paragraph]
}

///|
pub extend Note with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct PageSetup {
  width : Double
  height : Double
  top : Double
  right : Double
  bottom : Double
  left : Double
}

///|
pub extend PageSetup with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct Flow {
  revision : Int32
  sectionBreaks : Array[SectionBreak]
  endnotesAt : String
  footnotesAt : String
  background : String
  pageBorders : PageBorders
  page : PageSetup
  pageNumbering : PageNumbering
  lineNumbering : LineNumbering?
  bookmarks : Map[String, (Int32, Int32, Int32, Int32)]
  outlineLevels : Map[Int32, Int32]
  columns : Columns
  paragraphs : Array[Paragraph]
  diagnostics : Array[String]
  tables : Array[Table]
  headers : Map[String, RunningStory]
  headerDistance : Double
  footers : Map[String, RunningStory]
  footerDistance : Double
  notes : Array[Note]
  differentFirst : Bool
  differentEven : Bool
  additiveSpacing : Bool
}

///|
pub extend Flow with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct PlacedRun {
  start : Int32
  sources : Array[SourceRange]
  color : String
  size : Double
  text : String
  glyphs : Array[Glyph]
  bidi : Array[GlyphRun]
  x : Double
  baseline : Double
  nominalSize : Double
  rise : Double
  decorations : Array[TextDecoration]
}

///|
#derive(ToJson)
pub(all) struct TextDecoration {
  x : Double
  width : Double
  underline : Bool
  strike : Bool
  highlight : String
}

///|
pub extend TextDecoration with ToJson::{to_json}

///|
pub extend PlacedRun with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct SourceRange {
  node : Int32
  start : Int32
  end : Int32
  offset : Int32
}

///|
pub extend SourceRange with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct Line {
  paragraph : Int32
  container : Int32
  baseLevel : Int32
  text : String
  start : Int32
  end : Int32
  caretOnly : Bool
  repeated : Bool
  x : Double
  areaX : Double
  areaWidth : Double
  y : Double
  width : Double
  height : Double
  clip : Bool
  cellClip : Border?
  justified : Bool
  bars : Array[Double]
  marker : Array[PlacedRun]
  markerImage : PlacedImage?
  markerText : String
  lineNumber : PlacedRun?
  runs : Array[PlacedRun]
  drawings : Array[PlacedDrawingFrame]
  carets : Array[Caret]
  caretPortions : Array[CaretPortion]
  vertical : Matrix?
  readOnlyReason : String
}

///|
pub extend Line with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct CellArea {
  x : Double
  y : Double
  width : Double
  height : Double
  paragraphs : Array[Int32]
}

///|
pub extend CellArea with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct PageFrame {
  width : Double
  height : Double
  lines : Array[Line]
  borders : Array[TableStroke]
  fills : Array[Fill]
  pageBorders : Array[Fill]
  cellAreas : Array[CellArea]
}

///|
pub extend PageFrame with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct Layout {
  background : String
  revision : Int32
  shapedParagraphs : Int32
  reusedParagraphs : Int32
  reflowedPages : Int32
  reusedPages : Int32
  comparedBlocks : Int32
  translatedPositions : Int32
  profile : Map[String, String]
  pages : Array[PageFrame]
  running : Array[PageFrame]
  sectionNumbering : Array[PageNumbering]
  /// Section ordinal and local page, or None for a parity spacer.
  pageSections : Array[(Int32, Int32)?]
  diagnostics : Array[String]
  outlines : Array[Outline]
  fonts : Array[FontInfo]
}

///|
pub extend Layout with ToJson::{to_json}

///|
fn PageSetup::validate(self : PageSetup) -> Unit raise @failure.Failure {
  guard self.width >= 36 &&
    self.width <= 14400 &&
    self.height >= 36 &&
    self.height <= 14400 &&
    self.left >= 0 &&
    self.right >= 0 &&
    self.top >= 0 &&
    self.bottom >= 0 &&
    self.width - self.left - self.right >= 12 &&
    self.height - self.top - self.bottom >= 12 else {
    @failure.reject(
      "invalid-page", "Page dimensions or margins leave no usable area",
    )
  }
}

///|
pub(all) struct PlacedImage {
  key : String
  // An absent source flag lets the drawing command select a sampling policy.
  interpolate : Bool?
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
pub impl ToJson for PlacedImage with fn to_json(self) {
  // Derived optional fields omit None, but the drawing ABI requires an explicit null.
  {
    "key": self.key,
    "interpolate": match self.interpolate {
      Some(value) => Json(value)
      None => Json::null()
    },
    "x": self.x,
    "y": self.y,
    "width": self.width,
    "height": self.height,
  }
}

///|
pub extend PlacedImage with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct Border {
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
pub extend Border with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct Fill {
  x : Double
  y : Double
  width : Double
  height : Double
  color : String
}

///|
pub extend Fill with ToJson::{to_json}

///|
#derive(ToJson, Eq)
pub(all) struct CellMargins {
  top : Double
  right : Double
  bottom : Double
  left : Double
}

///|
pub extend CellMargins with ToJson::{to_json}

///|
pub extend CellMargins with Eq::{not_equal, equal}

///|
#derive(ToJson, Eq, Debug)
pub(all) struct BorderStyle {
  style : String
  width : Double
  color : String
}

///|
pub extend BorderStyle with ToJson::{to_json}

///|
pub extend BorderStyle with Eq::{equal, not_equal}

///|
pub extend BorderStyle with Debug::{to_repr}

///|
#derive(ToJson)
pub(all) struct TableBorders {
  horizontal : Array[Array[BorderStyle]]
  vertical : Array[Array[BorderStyle]]
  diagonal : Array[Array[(BorderStyle?, BorderStyle?)]]?
}

///|
pub extend TableBorders with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct TableStroke {
  rect : Border
  color : String
  width : Double
  diagonal : (Bool, Array[Double], Border)?
}

///|
pub extend TableStroke with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct NestedTable {
  row : Int32
  column : Int32
  table : Table
}

///|
pub extend NestedTable with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct Table {
  id : Int32
  position : TablePosition?
  autoFit : Bool
  preferredWidth : PreferredWidth
  preferredWidths : Array[Array[PreferredWidth]]
  headerRows : Int32
  beforeParagraph : Int32
  rows : Array[Array[Array[Paragraph]]]
  nestedTables : Array[NestedTable]
  legacyCellAlignment : Bool
  columnSpans : Array[Array[Int32]]
  rowSpans : Array[Array[Int32]]
  widths : Array[Double]
  align : String
  indent : Double
  borders : TableBorders
  margins : Array[Array[CellMargins]]
  heights : Array[Double]
  exactHeights : Array[Bool]
  splitRows : Array[Bool]
  fills : Array[Array[String]]
  verticalAligns : Array[Array[String]]
  verticalCells : Array[Array[Bool]]?
}

///|
pub extend Table with ToJson::{to_json}

///|
#derive(ToJson(fields(flip_x(rename="flipX"), flip_y(rename="flipY"))))
priv struct Geometry {
  x : Double
  y : Double
  width : Double
  height : Double
  rotation : Double
  flip_x : Bool
  flip_y : Bool
  matrix : @layout.Matrix
}

///|
priv struct TextRun {
  source : Ref?
  date_field : (Int32, String)?
  math : @layout.MathFormula?
  text : String
  parts : Array[(@layout.TextStyle, String)]
  paint : TextPaint?
}

///|
fn TextRun::style(self : TextRun) -> @layout.TextStyle {
  self.parts[0].0
}

///|
/// Native presentation layout uses half points for DrawingML text.
fn drawingml_display_size(size : Double) -> Double {
  (size * 2).round() / 2
}

///|
fn TextRun::display_size(
  self : TextRun,
  size~ : Double = self.style().size,
) -> Double {
  if self.math is Some(_) {
    size
  } else {
    drawingml_display_size(size)
  }
}

///|
priv struct TextParagraph {
  source : Ref
  runs : Array[TextRun]
  empty_line_style : @layout.TextStyle?
  before : ParagraphGap
  after : ParagraphGap
  spacing : @layout.LineSpacing
  left : Double
  right : Double
  first : Double
  align : String
  rtl : Bool
  bullet : String
  picture : (String, Double)?
  bullet_style : @layout.TextStyle
  bullet_size : TextSpacing
  list : ListFormat
  level : Int32
  tabs : Array[ParagraphTab]
  inherited_tabs : Array[ParagraphTab]
  default_tab : Double
}

///|
priv enum ParagraphGap {
  Points(Double)
  Percent(Double)
}

///|
fn ParagraphGap::points(self : ParagraphGap, line_height : Double) -> Double {
  match self {
    Points(value) => value
    Percent(value) => line_height * value
  }
}

///|
priv struct Body {
  left : Double
  top : Double
  right : Double
  bottom : Double
  anchor : String
  wrap : Bool
  fit : String
  fontScale : Double?
  lineSpaceReduction : Double
  firstLastSpacing : Bool
  clipHorizontal : Bool
  clipVertical : Bool
  columns : Int32
  columnGap : Double
  rtlColumns : Bool
  direction : String
  rotation : Double
  upright : Bool
}

///|
priv enum DiagramFont {
  Layout(Double, Double, Double)
  Cached((Bool, Bool, Bool, Bool), Bool)
}

///|
priv struct Object {
  id : String
  parent : String
  name : String
  kind : String
  source : Ref
  hidden : Bool
  group_has_visible_member : Bool
  geometry : Geometry?
  geometry_missing : Bool
  default_placeholder_bounds : Bool
  may_have_placeholder : Bool
  // Cached SmartArt text-frame edges, normalized to the shape frame.
  text_rect : (Double, Double, Double, Double)?
  diagram_text_frame : Geometry?
  preset : String
  custom : CustomGeometry?
  polyline : Array[(Double, Double)]
  diagram_font : DiagramFont?
  adjustments : (Double, Double, Double)
  uturn_turn : (Double, Double)
  fill : String
  gradient : BackgroundFill?
  gradient_fixed : Bool
  stroke : String
  fill_alpha : Double
  stroke_alpha : Double
  fill_source : (Ref, Ref?)?
  stroke_source : (Ref, Ref?)?
  line_width : Double
  dash : LineDash
  cap : String
  join : String
  miter : Double
  ends : (LineEnd, LineEnd)
  image : String?
  media : Media?
  tile : ImageTile?
  crop : Array[Double]
  insets : Array[Double]
  opacity : Double
  paragraphs : Array[TextParagraph]
  table : DrawingTable?
  chart : @chart.Resource?
  metafile : @layout.Metafile?
  shadow : OuterShadow?
  effects : GraphicEffects?
  projection : ShapeProjection?
  body : Body
  read_only : String
  text_reason : String
  diagnostic : String
  approximate : Bool
}

///|
fn Object::is_canvas_target(self : Object) -> Bool {
  !self.hidden && (self.kind != "group" || self.group_has_visible_member)
}

///|
fn Object::missing_drawable(self : Object) -> Bool {
  if self.geometry_missing {
    return true
  }
  guard !self.diagnostic.is_empty() else { return false }
  match self.kind {
    "image" => self.image is None && self.metafile is None
    "chart" => self.chart is None
    "table" => self.table is None
    "group" | "diagram" => false
    _ =>
      !self.has_fill() && self.stroke.is_empty() && self.paragraphs.is_empty()
  }
}

///|
fn Object::text(self : Object) -> String {
  self.paragraphs
  .map(paragraph => paragraph.runs.map(run => run.text).join(""))
  .join("\n")
}

///|
fn Object::accessible_text(self : Object) -> String {
  if self.metafile is Some(file) {
    return file.text()
  }
  self.paragraphs
  .map(paragraph => {
    paragraph.runs
    .map(run => {
      run.math
      .map(formula => formula.expression.linear_text())
      .unwrap_or(run.text)
    })
    .join("")
  })
  .join("\n")
}

///|
priv struct Slide {
  tree : Tree
  date_time : String?
  hidden : Bool
  objects : Array[Object]
  reused_objects : Map[Int32, Object]
  mut object_index : SlideObjectIndex?
  background : BackgroundFill
  diagnostics : Array[String]
  approximations : Set[String]
  read_only : String
}

///|
fn Slide::title(self : Slide) -> String {
  for object in self.objects {
    if !object.hidden && !object.paragraphs.is_empty() {
      let text = object.text()
      if !text.is_empty() {
        return text
      }
    }
  }
  ""
}

///|
#derive(Eq, ToJson)
priv struct Selection {
  slide : String
  object : String
  objects : Array[String]
  mode : String
  anchor : Int32
  focus : Int32
}

///|
priv struct History {
  before_content_revision : Int32
  mut after_content_revision : Int32
  edits : Array[(String, @xml.Edit)]
  mut created : Array[(Slide, @xml.Document)]
  created_parts : Map[String, @xml.Document]
  created_media : Map[String, Bytes]
  created_external : Map[String, ExternalMedia]
  changed_workbooks : Map[String, (Bytes?, Bytes)]
  mut deleted : Array[Slide]
  removed : Map[String, @xml.Document]
  removed_media : Map[String, Bytes]
  before_removed : Array[String]
  after_removed : Array[String]
  before : Selection
  mut after : Selection
  mut bytes : Int32
  media_bytes : Int32
}

///|
priv struct Candidate {
  id : Int32
  revision : Int32
  selection : Selection
  slide : Slide
  edit : @xml.Edit?
  kind : String
  guide : GuideDrag?
  table_divider : TableDivider?
  snap_lines : Array[Guide]
  snap_spacing : (Bool, Bool)
  snap_size : (Bool, Bool)
}

///|
priv struct TextGeometry {
  object : String
  matrix : @layout.Matrix
  lines : Array[@layout.Line]
  transforms : Map[Int32, @layout.Matrix]
  table_preview : (DrawingTable, Geometry)?
}

///|
priv struct View {
  id : Int32
  key : String
  revision : Int32
  slide : String
  texts : Array[TextGeometry]
  result : Json
  scene : Bytes
}

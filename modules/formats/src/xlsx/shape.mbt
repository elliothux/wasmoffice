///|
#derive(Eq)
priv struct SheetShape {
  preset : String
  text_box : Bool
  fill : String
  stroke : String
  line_width : Double
  text : String
  font : String
  bold : Bool
  italic : Bool
  size : Double
  color : String
  left : Double
  top : Double
  right : Double
  bottom : Double
  wrap : Bool
  align : String
  vertical : String
}

///|
pub(all) struct ShapeSettings {
  kind : String
  anchor : String
  rect : @layout.Border
  name : String
  description : String
  fill : String?
  stroke : String?
  line_width : Double
  text : String
  font : String
  bold : Bool
  italic : Bool
  size : Double
  color : String
  wrap : Bool
  align : String
  vertical : String
  insets : Array[Double]
}

///|
fn SheetObject::kind(self : SheetObject) -> String {
  if self.timeline is Some(_) {
    return "timeline"
  }
  if self.slicer is Some(_) {
    return "slicer"
  }
  if self.chart is Some(_) {
    return "chart"
  }
  match self.shape {
    None => "picture"
    Some(shape) => if shape.text_box { "textBox" } else { shape.preset }
  }
}

///|
fn SheetObject::shape_settings(
  self : SheetObject,
  rect : @layout.Border,
) -> ShapeSettings {
  let shape = self.shape.unwrap()
  {
    kind: self.kind(),
    anchor: self.anchor,
    rect,
    name: self.name,
    description: self.description,
    fill: if shape.fill.is_empty() {
      None
    } else {
      Some(shape.fill)
    },
    stroke: if shape.stroke.is_empty() {
      None
    } else {
      Some(shape.stroke)
    },
    line_width: shape.line_width,
    text: shape.text,
    font: shape.font,
    bold: shape.bold,
    italic: shape.italic,
    size: shape.size,
    color: shape.color,
    wrap: shape.wrap,
    align: shape.align,
    vertical: shape.vertical,
    insets: [shape.left, shape.top, shape.right, shape.bottom],
  }
}

///|
#derive(ToJson(fields(insetLeft(rename="left"), insetTop(rename="top"), insetRight(rename="right"), insetBottom(rename="bottom"))))
priv struct ShapeInsetsQuery {
  insetLeft : Double
  insetTop : Double
  insetRight : Double
  insetBottom : Double
}

///|
#derive(ToJson)
priv struct ShapeQuery {
  id : String
  kind : String
  anchor : String
  x : Double
  y : Double
  width : Double
  height : Double
  name : String
  description : String
  fill : QueryNullable[String]
  stroke : QueryNullable[String]
  lineWidth : Double
  text : String
  font : String
  bold : Bool
  italic : Bool
  size : Double
  color : String
  wrap : Bool
  align : String
  vertical : String
  insets : ShapeInsetsQuery
  locks : Map[String, Bool]?
}

///|
fn SheetObject::shape_query(
  self : SheetObject,
) -> ShapeQuery raise @failure.Failure {
  let shape = self.shape.unwrap()
  let locks : Map[String, Bool] = Map([])
  for node in self.locks {
    for
      (attribute, key) in [
        ("noMove", "move"),
        ("noResize", "resize"),
        ("noChangeAspect", "aspect"),
        ("noSelect", "select"),
      ] {
      if flag(node, attribute) {
        locks[key] = true
      }
    }
    if node.name == "spLocks" {
      if flag(node, "noTextEdit") {
        locks["text"] = true
      }
      if flag(node, "noChangeShapeType") {
        locks["preset"] = true
      }
    }
  }
  {
    id: self.id,
    kind: self.kind(),
    anchor: self.anchor,
    x: self.rect.x,
    y: self.rect.y,
    width: self.rect.width,
    height: self.rect.height,
    name: self.name,
    description: self.description,
    fill: {
      value: if shape.fill.is_empty() {
        None
      } else {
        Some(shape.fill)
      },
    },
    stroke: {
      value: if shape.stroke.is_empty() {
        None
      } else {
        Some(shape.stroke)
      },
    },
    lineWidth: shape.line_width,
    text: shape.text,
    font: shape.font,
    bold: shape.bold,
    italic: shape.italic,
    size: shape.size,
    color: shape.color,
    wrap: shape.wrap,
    align: shape.align,
    vertical: shape.vertical,
    insets: {
      insetLeft: shape.left,
      insetTop: shape.top,
      insetRight: shape.right,
      insetBottom: shape.bottom,
    },
    locks: if locks.is_empty() {
      None
    } else {
      Some(locks)
    },
  }
}

///|
pub fn Session::shapes(
  self : Session,
  revision : Int32,
  sheet : String,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.font_context = Some((probe, profile.copy()))
  let current = self.sheets[self.sheet_index(sheet)]
  let mut reason = self.dimension_reason(current)
  let items = self
    .sheet_objects(current, self.resolved_dimensions(current, probe, profile))
    .filter(object => object.shape is Some(_))
    .map(SheetObject::shape_query) catch {
      @failure.Failure(code="limit-exceeded", ..) as error => raise error
      @failure.Failure(message~, ..) => {
        reason = message
        []
      }
    }
  let result : DrawingQuery[ShapeQuery] = {
    revision: self.revision,
    sheet,
    reason,
    items,
  }
  ToJson::to_json(result)
}

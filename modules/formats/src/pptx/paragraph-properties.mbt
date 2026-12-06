///|
#derive(Eq, ToJson)
pub(all) struct TextSpacing {
  unit : String
  value : Double
}

///|
pub extend TextSpacing with Eq::{equal, not_equal}

///|
pub extend TextSpacing with ToJson::{to_json}

///|
pub(all) struct ParagraphFormat {
  left : Double?
  right : Double?
  first : Double?
  before : TextSpacing?
  after : TextSpacing?
  line : TextSpacing?
  list : ListFormat?
  level : Int32?
  rtl : Bool?
  list_font : String??
  list_size : TextSpacing??
  list_color : String??
  tabs : Array[ParagraphTab]??
  default_tab : Double??
}

///|
pub fn ParagraphFormat::new(
  left? : Double,
  right? : Double,
  first? : Double,
  before? : TextSpacing,
  after? : TextSpacing,
  line? : TextSpacing,
  list? : ListFormat,
  level? : Int32,
  rtl? : Bool,
  list_font? : String?,
  list_size? : TextSpacing?,
  list_color? : String?,
  tabs? : Array[ParagraphTab]?,
  default_tab? : Double?,
) -> ParagraphFormat {
  {
    left,
    right,
    first,
    before,
    after,
    line,
    list,
    level,
    rtl,
    list_font,
    list_size,
    list_color,
    tabs,
    default_tab,
  }
}

///|
fn TextSpacing::normalized(
  self : TextSpacing,
  line~ : Bool = false,
) -> TextSpacing raise @failure.Failure {
  guard ["point", "percent"].contains(self.unit) &&
    !self.value.is_nan() &&
    !self.value.is_inf() else {
    @failure.reject("invalid-operation", "Invalid paragraph spacing")
  }
  let factor = if self.unit == "point" { 100.0 } else { 1000.0 }
  guard self.value >= (if line { 1 / factor } else { 0 }) &&
    self.value <= (if self.unit == "point" { 1584 } else { 1000 }) else {
    @failure.reject("invalid-operation", "Paragraph spacing exceeds its range")
  }
  { ..self, value: (self.value * factor).round() / factor, }
}

///|
fn ParagraphFormat::normalized(
  self : ParagraphFormat,
) -> ParagraphFormat raise @failure.Failure {
  guard self.left is Some(_) ||
    self.right is Some(_) ||
    self.first is Some(_) ||
    self.before is Some(_) ||
    self.after is Some(_) ||
    self.line is Some(_) ||
    self.list is Some(_) ||
    self.level is Some(_) ||
    self.rtl is Some(_) ||
    self.list_font is Some(_) ||
    self.list_size is Some(_) ||
    self.list_color is Some(_) ||
    self.tabs is Some(_) ||
    self.default_tab is Some(_) else {
    @failure.reject("invalid-operation", "Specify a paragraph property")
  }
  if self.list is Some(list) {
    list.check()
  }
  let font = self.list_font.bind(v => v)
  if self.tabs is Some(Some(tabs)) {
    paragraph_tabs_check(tabs)
  }
  if self.default_tab is Some(Some(value)) {
    guard !value.is_nan() && !value.is_inf() && value >= 0 && value <= 1584 else {
      @failure.reject(
        "invalid-operation", "Default tab size must be within 1584 points",
      )
    }
  }
  let color = self.list_color.bind(v => v)
  if font is Some(_) || color is Some(_) {
    ignore(TextFormat::new(font?, color?).normalized())
  }
  if self.level is Some(level) {
    guard level >= 0 && level <= 8 else {
      @failure.reject("invalid-operation", "List level must be 0..8")
    }
  }
  for
    (value, minimum) in [
      (self.left, 0.0),
      (self.right, 0.0),
      (self.first, -4032.0),
    ] {
    if value is Some(value) {
      guard !value.is_nan() &&
        !value.is_inf() &&
        value >= minimum &&
        value <= 4032 else {
        @failure.reject("invalid-operation", "Invalid paragraph indentation")
      }
    }
  }
  {
    left: self.left.map(v => (v * 12700).round() / 12700),
    right: self.right.map(v => (v * 12700).round() / 12700),
    first: self.first.map(v => (v * 12700).round() / 12700),
    before: self.before.map(v => v.normalized()),
    after: self.after.map(v => v.normalized()),
    line: self.line.map(v => v.normalized(line=true)),
    list: self.list,
    level: self.level,
    rtl: self.rtl,
    list_font: self.list_font,
    list_size: self.list_size.map(size => size.map(normalized_list_size)),
    list_color: self.list_color.map(color => color.map(v => v.to_lower())),
    tabs: self.tabs,
    default_tab: self.default_tab.map(v => {
      v.map(n => (n * 12700).round() / 12700)
    }),
  }
}

///|
fn spacing_value(value : ParagraphGap) -> TextSpacing {
  match value {
    Points(value) => { unit: "point", value, }
    Percent(value) =>
      { unit: "percent", value: (value * 100000).round() / 1000, }
  }
}

///|
fn paragraph_line_spacing(paragraph : TextParagraph) -> TextSpacing {
  match paragraph.spacing {
    Auto(value) =>
      { unit: "percent", value: (value * 100000 / 240).round() / 1000, }
    Exact(value) | AtLeast(value) =>
      { unit: "point", value: (value * 5).round() / 100, }
  }
}

///|
priv struct ParagraphValues {
  left : Double?
  right : Double?
  first : Double?
  before : TextSpacing?
  after : TextSpacing?
  line : TextSpacing?
  list : Json?
  level : Int32?
  rtl : Bool?
  listFont : String?
  listSize : TextSpacing?
  listColor : String?
  tabs : Array[ParagraphTab]?
  defaultTab : Double?
}

///|
fn[T : ToJson] nullable_json(value : T?) -> Json {
  value.map(item => ToJson::to_json(item)).unwrap_or(Json::null())
}

///|
impl ToJson for ParagraphValues with fn to_json(self) {
  {
    "left": nullable_json(self.left),
    "right": nullable_json(self.right),
    "first": nullable_json(self.first),
    "before": nullable_json(self.before),
    "after": nullable_json(self.after),
    "line": nullable_json(self.line),
    "list": nullable_json(self.list),
    "level": nullable_json(self.level),
    "rtl": nullable_json(self.rtl),
    "listFont": nullable_json(self.listFont),
    "listSize": nullable_json(self.listSize),
    "listColor": nullable_json(self.listColor),
    "tabs": nullable_json(self.tabs),
    "defaultTab": nullable_json(self.defaultTab),
  }
}

///|
fn paragraph_values(paragraph : TextParagraph?) -> Map[String, Json] {
  let values : ParagraphValues = {
    left: paragraph.map(p => p.left),
    right: paragraph.map(p => p.right),
    first: paragraph.map(p => p.first),
    before: paragraph.map(p => spacing_value(p.before)),
    after: paragraph.map(p => spacing_value(p.after)),
    line: paragraph.map(paragraph_line_spacing),
    list: paragraph.map(p => p.list.query()),
    level: paragraph.map(p => p.level),
    rtl: paragraph.map(p => p.rtl),
    listFont: paragraph.map(p => {
      p.bullet_style.font.split("|").to_array()[0].to_owned()
    }),
    listSize: paragraph.map(p => p.bullet_size),
    listColor: paragraph.map(p => p.bullet_style.color.to_lower()),
    tabs: paragraph.map(p => p.tabs),
    defaultTab: paragraph.map(p => p.default_tab),
  }
  guard ToJson::to_json(values) is Object(fields) else {
    abort("Expected paragraph values object")
  }
  fields
}

///|
fn paragraph_markup(
  paragraph : TextParagraph,
  properties : Ref?,
  format : ParagraphFormat?,
  name~ : String = "pPr",
  style~ : Bool = false,
  alignment~ : String? = None,
) -> String raise @failure.Failure {
  if format is None && alignment is None {
    return if properties is Some(p) &&
      has_direct_properties(Some(p), paragraph=true) {
      cleared_properties(p, paragraph=true)
    } else {
      ""
    }
  }
  let format = format.unwrap_or(ParagraphFormat::new())
  let attrs : Map[String, String] = Map([])
  let changes : Map[String, String] = Map([])
  list_style_changes(properties, format, changes)
  let removed = paragraph_tab_markup(
    paragraph,
    properties,
    format,
    attrs,
    changes,
    style~,
  )
  if format.rtl is Some(rtl) && (style || rtl != paragraph.rtl) {
    attrs["rtl"] = if rtl { "1" } else { "0" }
    // ONLYOFFICE mirrors left/right alignment when switching DrawingML direction.
    if rtl != paragraph.rtl && paragraph.align == "left" {
      attrs["algn"] = "r"
    } else if rtl != paragraph.rtl && paragraph.align == "right" {
      attrs["algn"] = "l"
    }
  }
  if alignment is Some(alignment) {
    attrs["algn"] = match alignment {
      "center" => "ctr"
      "right" => "r"
      "justify" => "just"
      _ => "l"
    }
  }
  let mut left = format.left
  let mut first = format.first
  if format.list is Some(list) && (style || list != paragraph.list) {
    if properties is Some(p) {
      check_list_properties(p)
    }
    for name in ["buNone", "buChar", "buAutoNum", "buBlip"] {
      changes[name] = ""
    }
    let (name, markup) = list_markup(list)
    changes[name] = markup
    // ONLYOFFICE anchors a new list at the old left edge with a font-sized hanging indent.
    let base = paragraph.left.min(paragraph.left + paragraph.first).max(0)
    if list is NoList {
      left = Some(left.unwrap_or(base))
      first = Some(first.unwrap_or(0))
    } else if paragraph.list is NoList {
      let indent = (
          paragraph.runs[0].display_size() * 0.305954545 + 2.378363636
        ) *
        72 /
        25.4
      left = Some(left.unwrap_or(base + indent))
      first = Some(first.unwrap_or(-indent))
    }
  }
  if format.level is Some(level) && level != paragraph.level {
    attrs["lvl"] = level.to_string()
  }
  for
    (name, value, effective) in [
      ("marL", left, paragraph.left),
      ("marR", format.right, paragraph.right),
      ("indent", first, paragraph.first),
    ] {
    if value is Some(value) && (style || value != effective) {
      attrs[name] = (value * 12700).round().to_int().to_string()
    }
  }
  for
    (name, value, effective) in [
      ("spcBef", format.before, spacing_value(paragraph.before)),
      ("spcAft", format.after, spacing_value(paragraph.after)),
      ("lnSpc", format.line, paragraph_line_spacing(paragraph)),
    ] {
    if value is Some(value) && (style || effective != value) {
      let kind = if value.unit == "point" { "spcPts" } else { "spcPct" }
      let number = (value.value *
        (if value.unit == "point" { 100 } else { 1000 }))
        .round()
        .to_int()
      changes[name] = "<a:\{name} xmlns:a=\"\{drawing_uri}\"><a:\{kind} val=\"\{number}\"/></a:\{name}>"
    }
  }
  if attrs.is_empty() && changes.is_empty() && removed.is_empty() {
    return ""
  }
  let output = StringBuilder()
  let order = [
    "lnSpc", "spcBef", "spcAft", "buClrTx", "buClr", "buSzTx", "buSzPct", "buSzPts",
    "buFontTx", "buFont", "buNone", "buChar", "buAutoNum", "tabLst", "defRPr", "extLst",
  ]
  let mut qualified = "a:" + name
  if properties is Some(p) {
    qualified = p.node.qualified
    output.write_string(frame_opening(p, attrs, removed~))
    if !p.node.empty {
      let source = p.tree.document.source()
      let mut offset = p.node.opening_end
      for child in p.tree.children.get(p.node.id).unwrap_or([]) {
        output.write_view(source[offset:child.start])
        for name in order[:order.search(child.name).unwrap_or(order.length())] {
          if changes.get(name) is Some(markup) {
            output.write_string(markup)
            ignore(changes.remove(name))
          }
        }
        if changes.get(child.name) is Some(markup) && child.uri == drawing_uri {
          output.write_string(markup)
          ignore(changes.remove(child.name))
        } else {
          output.write_view(source[child.start:child.end])
        }
        offset = child.end
      }
      output.write_view(source[offset:p.node.closing_start])
    }
  } else {
    output.write_string("<a:\{name} xmlns:a=\"\{drawing_uri}\"")
    for name, value in attrs {
      output.write_string(" \{name}=\"\{value}\"")
    }
    output.write_string(">")
  }
  for name in order {
    if changes.get(name) is Some(markup) {
      output.write_string(markup)
    }
  }
  output.write_string("</\{qualified}>")
  output.to_string()
}

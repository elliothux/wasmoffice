///|
priv struct WordTree {
  part : String
  source : WordSource
  nodes : WordNodes
  order : Array[Int32]
  children : Map[Int32, Array[Int32]]
  contents : Map[Int32, TableOfContents]
  field_spans : Set[Int32]
  story_field_markers : Set[Int32]
  index_entries : Map[Int32, IndexEntry]
  index_markers : Set[Int32]
  linked_metadata : Map[Int64, Array[Int32]]
  linked_text : Map[Int32, (Map[String, @xml.Document], @layout.DrawingTextBox)]
  review_run_origins : Map[Int32, Int32]
  review_ends : Map[Int32, Int32]
  has_footnotes : Bool
  has_endnotes : Bool
  has_headers : Bool
  has_comment_markers : Bool
  has_bookmark_markers : Bool
  has_alternate : Bool
  mut sections : Array[Int32?]?
}

///|
let compatibility_uri = "http://schemas.openxmlformats.org/markup-compatibility/2006"

///|
priv struct WordSource {
  document : @xml.Document
}

///|
#alias("_[_:_]")
fn WordSource::view(
  self : WordSource,
  start~ : Int32,
  end~ : Int32,
) -> StringView {
  self.document.source_view(start, end)
}

///|
priv struct WordNodes {
  document : @xml.Document
  overrides : Map[Int32, @xml.Node]
}

///|
fn WordNodes::get(self : WordNodes, id : Int32) -> @xml.Node? {
  match self.overrides.get(id) {
    Some(node) => Some(node)
    None => self.document.find_node(id)
  }
}

///|
#alias("_[_]")
fn WordNodes::at(self : WordNodes, id : Int32) -> @xml.Node {
  self.get(id).unwrap()
}

///|
fn WordNodes::contains(self : WordNodes, id : Int32) -> Bool {
  self.document.find_node(id) is Some(_)
}

///|
fn WordNodes::values(self : WordNodes) -> Iter[@xml.Node] {
  self.document
  .nodes()
  .iter()
  .map(node => self.overrides.get(node.id).unwrap_or(node))
}

///|
fn WordTree::new(document : @xml.Document) -> WordTree {
  let nodes : WordNodes = { document, overrides: Map([]), }
  let order : Array[Int32] = []
  let children : Map[Int32, Array[Int32]] = Map([])
  let mut has_footnotes = false
  let mut has_endnotes = false
  let mut has_headers = false
  let mut has_comment_markers = false
  let mut has_bookmark_markers = false
  let mut has_alternate = false
  let field_markers : Array[Int32] = []
  for node in document.nodes() {
    order.push(node.id)
    children[node.id] = []
    if node.uri == word_uri {
      match node.name {
        "footnoteReference" => has_footnotes = true
        "endnoteReference" => has_endnotes = true
        "headerReference" => has_headers = true
        "commentRangeStart" | "commentRangeEnd" | "commentReference" =>
          has_comment_markers = true
        "bookmarkStart" | "bookmarkEnd" => has_bookmark_markers = true
        "fldChar" | "instrText" => field_markers.push(node.id)
        _ => ()
      }
    } else if node.uri == compatibility_uri && node.name == "AlternateContent" {
      has_alternate = true
    }
  }
  for id in order {
    let node = nodes[id]
    if node.parent >= 0 {
      children[node.parent].push(id)
    }
  }
  let tree = {
    part: document.part(),
    source: { document, },
    nodes,
    order,
    children,
    contents: Map([]),
    field_spans: Set([]),
    story_field_markers: Set([]),
    index_entries: Map([]),
    index_markers: Set([]),
    linked_metadata: Map([]),
    linked_text: Map([]),
    review_run_origins: Map([]),
    review_ends: Map([]),
    has_footnotes,
    has_endnotes,
    has_headers,
    has_comment_markers,
    has_bookmark_markers,
    has_alternate,
    sections: None,
  }
  tree.select_alternate_content()
  tree.index_linked_text_boxes()
  let (contents, field_spans) : (Map[Int32, TableOfContents], Set[Int32]) = if field_markers.is_empty() {
    (Map([]), Set([]))
  } else {
    tree.read_contents()
  }
  let (story_field_markers, story_spans) = tree.story_field_markers(
    field_markers,
  )
  for id in story_spans {
    field_spans.insert(id)
  }
  let (index_entries, index_markers) = tree.read_index_entries()
  {
    ..tree,
    contents,
    field_spans,
    story_field_markers,
    index_entries,
    index_markers,
  }
}

///|
fn WordTree::descendants(self : WordTree, id : Int32) -> Array[Int32] {
  let stack = [id]
  let result : Array[Int32] = []
  while stack.pop() is Some(item) {
    result.push(item)
    let children = self.children[item]
    for i = children.length() - 1; i >= 0; i = i - 1 {
      stack.push(children[i])
    }
  }
  result
}

///|
fn WordTree::child(self : WordTree, parent : Int32, name : String) -> Int32? {
  for id in self.children[parent] {
    let node = self.nodes[id]
    if node.uri == word_uri && node.name == name {
      return Some(id)
    }
  }
  None
}

///|
fn WordTree::value(self : WordTree, parent : Int32, name : String) -> String? {
  self
  .child(parent, name)
  .bind(id => self.nodes[id].attribute("val", uri=word_uri))
}

///|
fn WordTree::number(
  self : WordTree,
  parent : Int32,
  name : String,
  attribute : String,
) -> Double? raise @failure.Failure {
  match
    self
    .child(parent, name)
    .bind(id => self.nodes[id].attribute(attribute, uri=word_uri)) {
    None => None
    Some(value) => {
      let number = @string.parse_int(value[:]).to_double() catch {
        _ =>
          @failure.reject(
            "invalid-style",
            "Invalid numeric Word property: " + name,
          )
      }
      Some(number)
    }
  }
}

///|
#derive(Eq)
priv struct RunStyle {
  family : String
  fonts : FontBindings
  language : String
  size : Double
  kerning : Double?
  spacing : Double
  color : String
  bold : Bool
  italic : Bool
  underline : Bool
  strike : Bool
  caps : Bool
  highlight : String
  vertAlign : String
}

///|
fn RunStyle::key(self : RunStyle) -> String {
  self.family +
  (if self.bold { "|bold" } else { "" }) +
  (if self.italic { "|italic" } else { "" })
}

///|
fn RunStyle::kerning_mode(self : RunStyle) -> String {
  if self.kerning is Some(minimum) && self.size >= minimum {
    "all"
  } else {
    "none"
  }
}

///|
fn RunStyle::text_color(
  self : RunStyle,
  background : String,
) -> String raise @failure.Failure {
  if self.color != "auto" {
    return self.color
  }
  fn channel(
    background : String,
    offset : Int32,
  ) -> Double raise @failure.Failure {
    let value = (@string.parse_int(background[offset:offset + 2], radix=16).to_double() /
    255) catch {
      _ =>
        @failure.reject("invalid-style", "Invalid automatic color background")
    }
    if value <= 0.04045 {
      value / 12.92
    } else {
      @math.pow((value + 0.055) / 1.055, 2.4)
    }
  }
  let luminance = channel(background, 0) * 0.2126 +
    channel(background, 2) * 0.7152 +
    channel(background, 4) * 0.0722
  // Automatic text uses the fixed reference profile's dark-background cutoff.
  if luminance * 255 < 88 {
    "ffffff"
  } else {
    "000000"
  }
}

///|
fn run_properties(
  tree : WordTree,
  id : Int32,
  base : RunStyle,
  themes : Map[String, String],
  inherited~ : Bool = false,
) -> RunStyle raise @failure.Failure {
  let fonts = font_bindings(tree, id, base.fonts, inherited)
  let family = font_family(fonts.slots, "ascii", base.family, themes)
  let size = tree
    .number(id, "sz", "val")
    .map(value => value / 2)
    .unwrap_or(base.size)
  let color = theme_text_color(tree, id, base.color, themes)
  let kerning = match tree.number(id, "kern", "val") {
    None => base.kerning
    Some(value) => {
      guard value >= 0 else {
        @failure.reject("invalid-style", "Negative kerning size threshold")
      }
      Some(value / 2)
    }
  }
  {
    family,
    fonts,
    language: base.language,
    size,
    kerning,
    spacing: tree
    .number(id, "spacing", "val")
    .map(value => value / 20)
    .unwrap_or(base.spacing),
    color,
    bold: tree.character_toggle(id, "b", base.bold, inherited),
    italic: tree.character_toggle(id, "i", base.italic, inherited),
    underline: match tree.value(id, "u") {
      None => if tree.child(id, "u") is Some(_) { true } else { base.underline }
      Some("none") => false
      Some("single") => true
      Some(_) => false
    },
    strike: tree.character_toggle(id, "strike", base.strike, inherited),
    caps: tree.character_toggle(id, "caps", base.caps, inherited),
    highlight: match tree.value(id, "highlight") {
      None => base.highlight
      Some(value) => {
        ignore(highlight_color(value))
        value
      }
    },
    vertAlign: match tree.value(id, "vertAlign") {
      None => base.vertAlign
      Some(value) => {
        guard ["baseline", "superscript", "subscript"].contains(value) else {
          @failure.reject("invalid-style", "Invalid vertical alignment")
        }
        value
      }
    },
  }
}

///|
fn WordTree::character_toggle(
  self : WordTree,
  id : Int32,
  name : String,
  fallback : Bool,
  inherited : Bool,
) -> Bool {
  match self.child(id, name) {
    None => fallback
    Some(item) => {
      let value = self.nodes[item]
        .attribute("val", uri=word_uri)
        .unwrap_or("true")
      let enabled = value != "0" && value != "false" && value != "off"
      if inherited {
        if enabled {
          !fallback
        } else {
          fallback
        }
      } else {
        enabled
      }
    }
  }
}

///|
fn paragraph_properties(
  tree : WordTree,
  id : Int32,
  base : @layout.Paragraph,
) -> @layout.Paragraph raise @failure.Failure {
  let (inherited_rule, inherited_value) = match base.line {
    @layout.Auto(value) => ("auto", value)
    @layout.Exact(value) => ("exact", value)
    @layout.AtLeast(value) => ("atLeast", value)
  }
  let rule = tree
    .child(id, "spacing")
    .bind(node => tree.nodes[node].attribute("lineRule", uri=word_uri))
    .unwrap_or(inherited_rule)
  let value = tree.number(id, "spacing", "line").unwrap_or(inherited_value)
  let line = match rule {
    "auto" => @layout.Auto(value)
    "exact" => @layout.Exact(value)
    "atLeast" => @layout.AtLeast(value)
    _ => @failure.reject("invalid-style", "Unknown line spacing rule")
  }
  {
    ..base,
    tabs: tree.paragraph_tabs(id, base.tabs),
    before: tree
    .number(id, "spacing", "before")
    .map(value => value / 20)
    .unwrap_or(base.before),
    after: tree
    .number(id, "spacing", "after")
    .map(value => value / 20)
    .unwrap_or(base.after),
    line,
    suppressLineNumbers: tree
    .east_asian_toggle(id, "suppressLineNumbers")
    .unwrap_or(base.suppressLineNumbers),
    eastAsian: tree.east_asian_paragraph(id, base.eastAsian),
    lineGrid: if tree.child(id, "snapToGrid") is Some(item) &&
      tree.valid_on_off_property(item) {
      match tree.nodes[item].attribute("val", uri=word_uri) {
        Some("0" | "false" | "off") => None
        _ => Some(0)
      }
    } else {
      base.lineGrid
    },
    left: tree
    .number(id, "ind", "left")
    .map(value => value / 20)
    .unwrap_or(base.left),
    right: tree
    .number(id, "ind", "right")
    .map(value => value / 20)
    .unwrap_or(base.right),
    first: tree
    .number(id, "ind", "firstLine")
    .map(value => value / 20)
    .unwrap_or(
      tree
      .number(id, "ind", "hanging")
      .map(value => -value / 20)
      .unwrap_or(base.first),
    ),
    align: tree.value(id, "jc").unwrap_or(base.align),
    rtl: if tree.child(id, "bidi") is Some(item) {
      guard tree.valid_on_off_property(item) else {
        @failure.reject("protected-content", "Unsupported paragraph direction")
      }
      !["0", "false", "off"].contains(
        tree.nodes[item].attribute("val", uri=word_uri).unwrap_or("1"),
      )
    } else {
      base.rtl
    },
    widowControl: if tree.child(id, "widowControl") is Some(item) {
      guard tree.valid_on_off_property(item) else {
        @failure.reject(
          "protected-content", "Unsupported widow-control property",
        )
      }
      !["0", "false", "off"].contains(
        tree.nodes[item].attribute("val", uri=word_uri).unwrap_or("1"),
      )
    } else {
      base.widowControl
    },
    keepNext: if tree.child(id, "keepNext") is Some(item) {
      guard tree.valid_on_off_property(item) else {
        @failure.reject("protected-content", "Unsupported keep-next property")
      }
      !["0", "false", "off"].contains(
        tree.nodes[item].attribute("val", uri=word_uri).unwrap_or("1"),
      )
    } else {
      base.keepNext
    },
    keepLines: if tree.child(id, "keepLines") is Some(item) {
      guard tree.valid_on_off_property(item) else {
        @failure.reject("protected-content", "Unsupported keep-lines property")
      }
      !["0", "false", "off"].contains(
        tree.nodes[item].attribute("val", uri=word_uri).unwrap_or("1"),
      )
    } else {
      base.keepLines
    },
    pageBreakBefore: if tree.child(id, "pageBreakBefore") is Some(item) {
      match tree.nodes[item].attribute("val", uri=word_uri) {
        Some("0" | "false" | "off") => false
        _ => true
      }
    } else {
      base.pageBreakBefore
    },
  }
}

///|
priv struct Styles {
  tree : WordTree?
  part : String
  ids : Map[String, Int32]
  defaults : RunStyle
  paragraph : @layout.Paragraph
  default_paragraph : String?
  default_table : String?
  themes : Map[String, String]
}

///|
fn Session::styles(
  self : Session,
  diagnostics : Array[String],
) -> Styles raise @failure.Failure {
  let themes = self.theme_values()
  let defaults : RunStyle = {
    family: "Times New Roman",
    fonts: {
      slots: Map([]),
      hint: "default",
      val_language: "",
      language: "",
      bidi_language: "",
      breakLanguage: "",
      complex: false,
      rtl: false,
      bold: false,
      italic: false,
      size: 10,
    },
    language: "",
    size: 10,
    kerning: None,
    color: "auto",
    bold: false,
    italic: false,
    underline: false,
    strike: false,
    caps: false,
    highlight: "none",
    vertAlign: "baseline",
    spacing: 0,
  }
  let paragraph : @layout.Paragraph = {
    id: -1,
    container: 0,
    nominalSize: defaults.size,
    frame: None,
    defaultTab: self.default_tab(),
    tabs: [],
    decimalSymbol: self.decimal_symbol(),
    expandSoftBreak: self.expand_soft_break(),
    spans: [],
    before: 0,
    after: 0,
    line: @layout.Auto(240),
    // Zero keeps inherited snapping enabled until the body section supplies a pitch.
    lineGrid: Some(0),
    eastAsian: self.east_asian_settings(),
    left: 0,
    right: 0,
    first: 0,
    align: "left",
    pageBreakBefore: false,
    keepLines: false,
    keepNext: false,
    widowControl: true,
    suppressLineNumbers: false,
    rtl: false,
    marker: None,
    readOnlyReason: "",
  }
  let path = for rel in self.relationships() {
    if rel.owner == self.main &&
      rel.kind ==
      "http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" {
      break Some(rel)
    }
  } nobreak {
    None
  }
  guard path is Some(path) else {
    return {
      tree: None,
      part: "",
      ids: Map([]),
      defaults,
      paragraph,
      default_paragraph: None,
      default_table: None,
      themes,
    }
  }
  guard !path.external else {
    @failure.reject("unsupported-layout", "External styles are unsupported")
  }
  let tree = WordTree::new(self.part_xml(path.target))
  guard tree.nodes[0].uri == word_uri && tree.nodes[0].name == "styles" else {
    @failure.reject("invalid-style", "Invalid styles root", part=path.target)
  }
  let ids : Map[String, Int32] = Map([])
  let mut default_paragraph = None
  let mut default_table = None
  for id in tree.children[0] {
    let node = tree.nodes[id]
    if node.uri == word_uri &&
      node.name == "style" &&
      node.attribute("styleId", uri=word_uri) is Some(key) {
      guard ids.get(key) is None else {
        @failure.reject("invalid-style", "Duplicate style ID")
      }
      ids[key] = id
      if node.attribute("default", uri=word_uri) is Some("1" | "true" | "on") {
        match node.attribute("type", uri=word_uri) {
          Some("paragraph") => default_paragraph = Some(key)
          Some("table") => default_table = Some(key)
          _ => ()
        }
      }
    }
  }
  let mut defaults = defaults
  let mut paragraph = paragraph
  if tree.child(0, "docDefaults") is Some(doc_defaults) {
    if tree.child(doc_defaults, "rPrDefault").bind(id => tree.child(id, "rPr"))
      is Some(id) {
      defaults = run_properties(tree, id, defaults, themes)
      tree.diagnose_properties(id, path.target, diagnostics)
    }
    if tree.child(doc_defaults, "pPrDefault").bind(id => tree.child(id, "pPr"))
      is Some(id) {
      paragraph = paragraph_properties(tree, id, paragraph)
      tree.diagnose_properties(id, path.target, diagnostics)
    }
  }
  {
    tree: Some(tree),
    part: path.target,
    ids,
    defaults,
    paragraph: {
      ..paragraph,
      readOnlyReason: diagnostics.get(0).unwrap_or(""),
    },
    default_paragraph,
    default_table,
    themes,
  }
}

///|
fn Styles::chain(
  self : Styles,
  key : String,
  diagnostics : Array[String],
) -> Array[Int32] raise @failure.Failure {
  let result = []
  let mut current = Some(key)
  while current is Some(key) {
    guard self.tree is Some(tree) && self.ids.get(key) is Some(id) else {
      @failure.reject("invalid-style", "Unknown style: " + key)
    }
    guard result.length() < 64 && !result.contains(id) else {
      @failure.reject("invalid-style", "Cyclic or over-deep style inheritance")
    }
    result.push(id)
    for child in tree.children[id] {
      tree.diagnose_properties(child, self.part, diagnostics)
    }
    current = tree.value(id, "basedOn")
  }
  result.rev()
}

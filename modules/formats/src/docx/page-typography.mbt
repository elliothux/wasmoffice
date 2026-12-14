///|
fn WordTree::page_document_grid(
  self : WordTree,
  section : Int32?,
) -> DocumentGrid? {
  section
  .bind(id => self.child(id, "docGrid"))
  .bind(id => self.document_grid(id))
}

///|
fn section_typography_change(
  document : @xml.Document,
  section : Int32,
  name : String,
  attributes : Map[String, String?]?,
) -> @xml.SourceChange? raise @failure.Failure {
  let tree = WordTree::new(document)
  let property = tree.child(section, name)
  let markup = property_markup(tree, document, property, name, attributes)
  let node = tree.nodes[section]
  if property is Some(_) || node.empty || markup.is_empty() {
    return properties_change(tree, document, section, name, markup)
  }
  let earlier : ReadOnlyArray[String] = [
    "headerReference", "footerReference", "footnotePr", "endnotePr", "type", "pgSz",
    "pgMar", "paperSrc", "pgBorders", "lnNumType", "pgNumType", "cols", "formProt",
    "vAlign", "noEndnote", "titlePg", "textDirection", "bidi", "rtlGutter",
  ]
  let count = if name == "lnNumType" { 9 } else { earlier.length() }
  let previous = tree.children[section]
    .filter(id => {
      tree.nodes[id].uri == word_uri &&
      earlier[:count].contains(tree.nodes[id].name)
    })
    .last()
  Some({
    node: section,
    offset: previous.map(id => tree.nodes[id].end).unwrap_or(node.opening_end) -
    node.start,
    length: 0,
    xml: markup,
  })
}

///|
fn section_line_number_markup(
  value : @layout.LineNumbering,
) -> Map[String, String?] {
  {
    "start": Some(value.start.to_string()),
    "countBy": Some(value.countBy.to_string()),
    "distance": value.distance.map(v => (v * 20).round().to_int().to_string()),
    "restart": Some(value.restart),
  }
}

///|
fn document_grid_markup(value : DocumentGrid) -> Map[String, String?] {
  {
    "type": Some(value.kind),
    "linePitch": value.linePitch.map(v => v.to_string()),
    "charSpace": value.charSpace.map(v => v.to_string()),
  }
}

///|
let spreadsheet_uri = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"

///|
let strict_spreadsheet_uri = "http://purl.oclc.org/ooxml/spreadsheetml/main"

///|
let relationship_uri = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"

///|
let strict_relationship_uri = "http://purl.oclc.org/ooxml/officeDocument/relationships/"

///|
priv struct Tree {
  document : @xml.Document
  spreadsheet : String
  nodes : Map[Int32, @xml.Node]
  children : Map[Int32, Array[@xml.Node]]
}

///|
fn Tree::new(
  document : @xml.Document,
  subset~ : Array[@xml.Node]? = None,
) -> Tree {
  let nodes : Map[Int32, @xml.Node] = Map([])
  let children : Map[Int32, Array[@xml.Node]] = Map([])
  fn add(node : @xml.Node) -> Unit {
    nodes[node.id] = node
    if children.get(node.parent) is Some(items) {
      items.push(node)
    } else {
      children[node.parent] = [node]
    }
  }
  if subset is Some(subset) {
    subset.each(add)
  } else {
    document.nodes().each(add)
  }
  let spreadsheet = if document.nodes()[0].uri == strict_spreadsheet_uri {
    strict_spreadsheet_uri
  } else {
    spreadsheet_uri
  }
  { document, spreadsheet, nodes, children, }
}

///|
fn Tree::sheet_metadata(
  document : @xml.Document,
  properties : Array[String],
  include_other_children~ : Bool = false,
) -> Tree raise @failure.Failure {
  let root = document.nodes()[0]
  let nodes = [root]
  for child in document.children(root.id) {
    if properties.contains(child.name) {
      nodes.append(document.subtree(child.id))
    } else if include_other_children {
      nodes.push(child)
    }
  }
  Tree::new(document, subset=Some(nodes))
}

///|
fn Tree::rows(
  document : @xml.Document,
  data : Int32,
  metadata~ : Bool = false,
) -> Tree raise @failure.Failure {
  let nodes = [document.node(data)]
  nodes.append(document.children(data))
  if metadata {
    let root = document.nodes()[0]
    nodes.push(root)
    for child in document.children(root.id) {
      if child.name is ("cols" | "sheetFormatPr") {
        nodes.append(document.subtree(child.id))
      }
    }
  }
  Tree::new(document, subset=Some(nodes))
}

///|
fn Tree::worksheet_properties(
  document : @xml.Document,
) -> Tree raise @failure.Failure {
  let root = document.nodes()[0]
  let nodes = [root]
  for child in document.children(root.id) {
    if child.uri == root.uri && child.name == "sheetData" {
      nodes.push(child)
      nodes.append(document.children(child.id))
    } else {
      nodes.append(document.subtree(child.id))
    }
  }
  Tree::new(document, subset=Some(nodes))
}

///|
fn Tree::drawing_subtree(self : Tree, root : @xml.Node) -> Array[@xml.Node] {
  let nodes : Array[@xml.Node] = []
  fn visit(node : @xml.Node) {
    nodes.push(node)
    if self.children.get(node.id) is Some(children) {
      for child in children {
        visit(child)
      }
    }
  }
  visit(root)
  nodes
}

///|
fn Tree::drawing_locks(self : Tree, source : @xml.Node) -> Array[@xml.Node] {
  self.drawing_subtree(source).filter(node => node.name.has_suffix("Locks"))
}

///|
fn Tree::all(self : Tree, parent : Int32, name : String) -> Array[@xml.Node] {
  self.children
  .get(parent)
  .unwrap_or([])
  .filter(node => node.uri == self.spreadsheet && node.name == name)
}

///|
fn Tree::one(
  self : Tree,
  parent : Int32,
  name : String,
) -> @xml.Node? raise @failure.Failure {
  guard self.children.get(parent) is Some(children) else { return None }
  let mut found = None
  for node in children {
    if node.uri != self.spreadsheet || node.name != name {
      continue
    }
    guard found is None else {
      @failure.reject("malformed-xlsx", "Duplicate " + name + " element")
    }
    found = Some(node)
  }
  found
}

///|
fn Tree::root(self : Tree, name : String) -> @xml.Node raise @failure.Failure {
  let root = self.document.nodes()[0]
  guard root.name == name && root.uri == self.spreadsheet else {
    @failure.reject("unsupported-xlsx", "Expected SpreadsheetML " + name)
  }
  root
}

///|
fn Tree::sheet_root(self : Tree) -> @xml.Node raise @failure.Failure {
  let root = self.document.nodes()[0]
  guard root.uri == self.spreadsheet &&
    ["worksheet", "chartsheet"].contains(root.name) else {
    @failure.reject(
      "unsupported-xlsx", "Expected SpreadsheetML worksheet or chartsheet",
    )
  }
  root
}

///|
const MaxEncodedCellTextUnits : Int32 = 229369

///|
fn Tree::text(self : Tree, id : Int32) -> (String, Bool) raise @failure.Failure {
  let runs = self.all(id, "r")
  let rich = !runs.is_empty() || !self.all(id, "rPh").is_empty()
  let text = if !runs.is_empty() {
    runs
    .map(run => self.one(run.id, "t").map(node => node.text).unwrap_or(""))
    .join("")
  } else {
    self.one(id, "t").map(node => node.text).unwrap_or("")
  }
  guard text.length() <= MaxEncodedCellTextUnits else {
    @failure.reject("limit-exceeded", "Cell string exceeds budget")
  }
  let decoded = decode_text(text)
  guard decoded.length() <= 32767 else {
    @failure.reject("limit-exceeded", "Cell string exceeds budget")
  }
  (decoded, rich)
}

///|
// SpreadsheetML escapes encode UTF-16 units; decode once so _x005F_ stays literal.
fn decode_text(text : String) -> String raise @failure.Failure {
  let output = StringBuilder()
  let mut index = 0
  while index < text.length() {
    if index + 7 <= text.length() &&
      text[index:index + 2] == "_x" &&
      text[index + 6] == 95 {
      let unit = @string.parse_int(text[index + 2:index + 6], radix=16) catch {
        _ => -1
      }
      if unit >= 0 {
        if unit >= 0xd800 && unit <= 0xdbff {
          guard index + 14 <= text.length() &&
            text[index + 7:index + 9] == "_x" &&
            text[index + 13] == 95 else {
            @failure.reject("malformed-xlsx", "Unpaired escaped surrogate")
          }
          let low = @string.parse_int(text[index + 9:index + 13], radix=16) catch {
            _ => -1
          }
          guard low >= 0xdc00 && low <= 0xdfff else {
            @failure.reject("malformed-xlsx", "Unpaired escaped surrogate")
          }
          output.write_char(
            (0x10000 + (unit - 0xd800) * 1024 + low - 0xdc00).to_char().unwrap(),
          )
          index += 14
        } else {
          guard unit < 0xdc00 || unit > 0xdfff else {
            @failure.reject("malformed-xlsx", "Unpaired escaped surrogate")
          }
          output.write_char(unit.to_char().unwrap())
          index += 7
        }
        continue
      }
    }
    let character = text.get_char(index).unwrap()
    output.write_char(character)
    index += if character.to_int() > 0xffff { 2 } else { 1 }
  }
  output.to_string()
}

///|
fn encode_text(text : String) -> String raise @failure.Failure {
  @xml.escape_text(encoded_text(text))
}

///|
fn encoded_text(text : String) -> String {
  // Protect escape-like literals before XML escaping.
  let output = StringBuilder()
  let mut index = 0
  while index < text.length() {
    if index + 7 <= text.length() &&
      text[index:index + 2] == "_x" &&
      text[index + 6] == 95 &&
      (@string.parse_int(text[index + 2:index + 6], radix=16) catch { _ => -1 }) >=
      0 {
      output.write_string("_x005F_")
      index += 1
    } else {
      let character = text.get_char(index).unwrap()
      output.write_char(character)
      index += if character.to_int() > 0xffff { 2 } else { 1 }
    }
  }
  output.to_string()
}

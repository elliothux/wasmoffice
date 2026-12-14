///|
priv struct SectionGrid {
  linePitch : Double
  characters : @layout.CharacterGrid?
}

///|
#derive(Eq)
pub(all) struct DocumentGrid {
  kind : String
  linePitch : Int32?
  charSpace : Int32?
}

///|
pub extend DocumentGrid with ToJson::{to_json}

///|
pub impl ToJson for DocumentGrid with fn to_json(self) {
  {
    "kind": self.kind,
    "linePitch": self.linePitch
    .map(value => Json(value))
    .unwrap_or(Json::null()),
    "charSpace": self.charSpace
    .map(value => Json(value))
    .unwrap_or(Json::null()),
  }
}

///|
fn WordTree::document_grid(self : WordTree, id : Int32) -> DocumentGrid? {
  let grid = self.nodes[id]
  guard self.children[id].is_empty() &&
    grid.text.trim().is_empty() &&
    grid.attributes.all(attribute => {
      attribute.uri == word_uri &&
      ["type", "linePitch", "charSpace"].contains(attribute.name)
    }) else {
    return None
  }
  let kind = grid.attribute("type", uri=word_uri).unwrap_or("default")
  let linePitch = grid
    .attribute("linePitch", uri=word_uri)
    .map(value => @string.parse_int(value[:])) catch {
      _ => return None
    }
  let charSpace = grid
    .attribute("charSpace", uri=word_uri)
    .map(value => @string.parse_int(value[:])) catch {
      _ => return None
    }
  let value = DocumentGrid::{ kind, linePitch, charSpace, }
  if value.valid() {
    Some(value)
  } else {
    None
  }
}

///|
fn DocumentGrid::valid(self : DocumentGrid) -> Bool {
  ["default", "lines", "linesAndChars", "snapToChars"].contains(self.kind) &&
  self.linePitch.map(p => p >= 0 && p <= 31680).unwrap_or(true) &&
  (self.kind == "default" || self.linePitch.unwrap_or(0) > 0)
}

///|
fn WordTree::section_grid(
  self : WordTree,
  id : Int32,
  character_size : Double,
) -> SectionGrid? {
  guard self.document_grid(id) is Some(grid) else { return None }
  if grid.kind == "default" {
    return Some({ linePitch: 0, characters: None, })
  }
  let pitch = grid.linePitch.unwrap()
  let char_space = grid.charSpace.unwrap_or(0)
  let characters : @layout.CharacterGrid? = if grid.kind == "lines" {
    None
  } else {
    // charSpace stores signed whole points in the high 20 bits and fractional twips in the low 12.
    let width = character_size +
      (char_space >> 12).to_double() +
      ((char_space & 4095) * 20 / 4095).to_double() / 20
    guard width > 0 && width <= 1584 else { return None }
    Some({ pitch: width, allScripts: grid.kind == "snapToChars", })
  }
  Some({ linePitch: pitch.to_double() / 20, characters, })
}

///|
fn Styles::grid_character_size(
  self : Styles,
  diagnostics : Array[String],
) -> Double raise @failure.Failure {
  guard self.tree is Some(tree) else { return 12 }
  let mut size = tree
    .child(0, "docDefaults")
    .bind(id => tree.child(id, "rPrDefault"))
    .bind(id => tree.child(id, "rPr"))
    .bind(id => tree.number(id, "sz", "val"))
    .map(value => value / 2)
    .unwrap_or(12)
  if self.default_paragraph is Some(key) {
    for id in self.chain(key, diagnostics) {
      if tree.child(id, "rPr").bind(id => tree.number(id, "sz", "val"))
        is Some(value) {
        size = value / 2
      }
    }
  }
  size
}

///|
fn SectionGrid::apply(
  self : SectionGrid,
  paragraph : @layout.Paragraph,
) -> @layout.Paragraph {
  if paragraph.lineGrid is None || self.linePitch == 0 {
    return paragraph
  }
  let typography = if self.characters is Some(_) {
    let base = paragraph.eastAsian.unwrap_or(@layout.EastAsianTypography::new())
    Some({ ..base, characterGrid: self.characters, })
  } else {
    paragraph.eastAsian
  }
  { ..paragraph, lineGrid: Some(self.linePitch), eastAsian: typography, }
}

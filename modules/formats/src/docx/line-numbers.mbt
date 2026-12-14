///|
fn WordTree::section_line_numbering(
  self : WordTree,
  section : Int32?,
) -> @layout.LineNumbering? {
  guard section is Some(section) &&
    self.table_children(section, "lnNumType") is [id] else {
    return None
  }
  let node = self.nodes[id]
  guard self.children[id].is_empty() &&
    node.text.trim().is_empty() &&
    node.attributes.all(attribute => {
      attribute.uri == word_uri &&
      ["start", "countBy", "distance", "restart"].contains(attribute.name)
    }) else {
    return None
  }
  let start = @string.parse_int(
    node.attribute("start", uri=word_uri).unwrap_or("0")[:],
  ) catch {
    _ => return None
  }
  let count = @string.parse_int(
    node.attribute("countBy", uri=word_uri).unwrap_or("1")[:],
  ) catch {
    _ => return None
  }
  let distance = if node.attribute("distance", uri=word_uri) is Some(value) {
    let twips = @string.parse_int(value[:]) catch { _ => return None }
    guard twips >= 0 && twips <= 31680 else { return None }
    Some(twips.to_double() / 20)
  } else {
    None
  }
  let restart = node.attribute("restart", uri=word_uri).unwrap_or("newPage")
  let value = @layout.LineNumbering::{
    start,
    countBy: count,
    distance,
    restart,
  }
  if value.valid() {
    Some(value)
  } else {
    None
  }
}

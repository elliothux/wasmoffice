///|
fn WordTree::table_row_header(
  self : WordTree,
  row : Int32,
) -> Bool? raise @failure.Failure {
  guard self.child(row, "trPr").bind(p => self.child(p, "tblHeader"))
    is Some(flag) else {
    return None
  }
  guard self.valid_on_off_property(flag) else {
    @failure.reject("unsupported-layout", "Invalid table header property")
  }
  Some(
    !["0", "false", "off"].contains(
      self.nodes[flag].attribute("val", uri=word_uri).unwrap_or("1"),
    ),
  )
}

///|
fn WordTree::table_row_split(
  self : WordTree,
  row : Int32,
) -> Bool? raise @failure.Failure {
  guard self.child(row, "trPr") is Some(props) else { return None }
  let flags = self.table_children(props, "cantSplit")
  guard flags.length() <= 1 && flags.all(id => self.valid_on_off_property(id)) else {
    @failure.reject(
      "unsupported-layout", "Invalid or duplicate row split property",
    )
  }
  flags
  .get(0)
  .map(id => {
    ["0", "false", "off"].contains(
      self.nodes[id].attribute("val", uri=word_uri).unwrap_or("1"),
    )
  })
}

///|
fn WordTree::row_grid_after(
  self : WordTree,
  row : Int32,
) -> Int32 raise @failure.Failure {
  guard self.child(row, "trPr") is Some(props) &&
    self.child(props, "gridAfter") is Some(id) else {
    return 0
  }
  let node = self.nodes[id]
  let value = @string.parse_int(
    node.attribute("val", uri=word_uri).unwrap_or(""),
  ) catch {
    _ => @failure.reject("invalid-table", "Invalid trailing table grid")
  }
  guard self.table_children(props, "gridAfter").length() == 1 &&
    node.attributes.all(a => a.uri == word_uri && a.name == "val") &&
    self.children[id].is_empty() &&
    node.text.trim().is_empty() &&
    value >= 0 &&
    value <= TableGridColumns else {
    @failure.reject("invalid-table", "Invalid trailing table grid")
  }
  value
}

///|
fn WordTree::table_row_height(
  self : WordTree,
  row : Int32,
) -> (Double, Bool) raise @failure.Failure {
  guard self.child(row, "trPr") is Some(props) &&
    self.child(props, "trHeight") is Some(id) else {
    return (0, false)
  }
  let node = self.nodes[id]
  guard self.table_children(props, "trHeight").length() == 1 &&
    self.children[id].is_empty() &&
    node.text.trim().is_empty() &&
    node.attributes.all(a => {
      a.uri == word_uri && ["val", "hRule"].contains(a.name)
    }) else {
    @failure.reject(
      "unsupported-layout", "Unknown or duplicate table row height",
    )
  }
  let rule = node.attribute("hRule", uri=word_uri).unwrap_or("atLeast")
  guard ["auto", "atLeast", "exact"].contains(rule) else {
    @failure.reject("unsupported-layout", "Unknown table row height rule")
  }
  let value = self.number(props, "trHeight", "val").unwrap_or(0)
  guard value >= 0 && value <= 288000 && value == value.floor() else {
    @failure.reject(
      "invalid-table", "Row height requires finite nonnegative integer twips",
    )
  }
  (if rule == "auto" { 0.0 } else { value / 20 }, rule == "exact")
}

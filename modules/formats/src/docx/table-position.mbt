///|
fn floating_table_position(
  properties : Array[(WordTree, Int32)],
  nesting : Int32,
  running : Bool,
) -> @layout.TablePosition? raise @failure.Failure {
  let mut position : @layout.TablePosition? = None
  let mut overlap = true
  for (tree, props) in properties {
    if tree.child(props, "tblOverlap") is Some(id) {
      let node = tree.nodes[id]
      guard tree.children[id].is_empty() &&
        node.text.trim().is_empty() &&
        node.attributes.length() == 1 else {
        @failure.reject("invalid-table", "Invalid floating table overlap")
      }
      overlap = match node.attribute("val", uri=word_uri) {
        Some("overlap") => true
        Some("never") => false
        _ => @failure.reject("invalid-table", "Invalid floating table overlap")
      }
    }
    if tree.child(props, "tblpPr") is Some(id) {
      let node = tree.nodes[id]
      guard tree.children[id].is_empty() &&
        node.text.trim().is_empty() &&
        node.attributes.all(a => {
          a.uri == word_uri &&
          [
            "horzAnchor", "vertAnchor", "tblpX", "tblpXSpec", "tblpY", "tblpYSpec",
            "leftFromText", "rightFromText", "topFromText", "bottomFromText",
          ].contains(a.name)
        }) else {
        @failure.reject(
          "unsupported-layout", "Unsupported floating table position",
        )
      }
      fn twips(name : String) -> Double raise @failure.Failure {
        let value = tree.number(props, "tblpPr", name).unwrap_or(0)
        guard value == value.floor() && value.abs() <= 288000 else {
          @failure.reject("invalid-table", "Invalid floating table position")
        }
        value / 20
      }
      let horizontal = node
        .attribute("horzAnchor", uri=word_uri)
        .unwrap_or("text")
      let vertical = node
        .attribute("vertAnchor", uri=word_uri)
        .unwrap_or("margin")
      let x = twips("tblpX")
      let y = twips("tblpY")
      let x_spec = node.attribute("tblpXSpec", uri=word_uri)
      let y_spec = node.attribute("tblpYSpec", uri=word_uri)
      position = Some({
        horizontal: match x_spec {
          Some(value) => @layout.Aligned(horizontal, value)
          None => @layout.Offset(horizontal, x)
        },
        vertical: match y_spec {
          Some(value) => @layout.Aligned(vertical, value)
          None => @layout.Offset(vertical, y)
        },
        allowOverlap: true,
        distance: {
          top: twips("topFromText"),
          right: twips("rightFromText"),
          bottom: twips("bottomFromText"),
          left: twips("leftFromText"),
        },
      })
    }
  }
  if position is Some(position) {
    guard nesting == 0 else {
      @failure.reject(
        "unsupported-layout", "Floating tables inside cells require anchored cell flow",
      )
    }
    guard !running else {
      @failure.reject(
        "unsupported-layout", "Floating tables in running stories require per-page anchor flow",
      )
    }
    let position = { ..position, allowOverlap: overlap, }
    position.validate()
    Some(position)
  } else {
    None
  }
}

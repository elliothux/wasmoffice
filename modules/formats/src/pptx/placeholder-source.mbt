///|
fn placeholder_node(source : Ref) -> Ref? raise @failure.Failure {
  let nv = match source.child("nvSpPr", uri=presentation_uri) {
    Some(value) => Some(value)
    None =>
      match source.child("nvPicPr", uri=presentation_uri) {
        Some(value) => Some(value)
        None => source.child("nvGraphicFramePr", uri=presentation_uri)
      }
  }
  nv
  .bind(item => item.child("nvPr", uri=presentation_uri))
  .bind(item => item.child("ph", uri=presentation_uri))
}

///|
fn placeholder(source : Ref) -> (String, String)? raise @failure.Failure {
  placeholder_node(source).map(item => {
    let index = item.node.attribute("idx").unwrap_or("0")
    guard !index.is_empty() && index.iter().all(c => c >= '0' && c <= '9') else {
      @failure.reject("malformed-pptx", "Invalid placeholder index")
    }
    (
      item.node.attribute("type").unwrap_or("body"),
      number(index, 0, 4294967295).to_int64().to_string(),
    )
  })
}

///|
fn matching(
  tree : Tree,
  ph : (String, String),
  master : Bool,
  allow_cross_type~ : Bool = false,
) -> Ref? raise @failure.Failure {
  let objects = tree.children.get(shape_tree(tree).id).unwrap_or([])
  let normalize = fn(kind : String) {
    if kind == "ctrTitle" {
      "title"
    } else {
      kind
    }
  }
  let candidates : Array[(Ref, (String, String))] = []
  for node in objects {
    let source : Ref = { tree, node, }
    if placeholder(source) is Some(value) {
      candidates.push((source, value))
    }
  }
  if candidates
    .iter()
    .find_first(item => {
      normalize(item.1.0) == normalize(ph.0) && item.1.1 == ph.1
    })
    is Some(item) {
    return Some(item.0)
  }
  if ["title", "ctrTitle", "sldNum", "dt", "ftr", "hdr"].contains(ph.0) {
    if candidates
      .iter()
      .find_first(item => normalize(item.1.0) == normalize(ph.0))
      is Some(item) {
      return Some(item.0)
    }
  }
  let bodies = candidates.filter(item => {
    item.1.0 == "body" &&
    (
      !master ||
      placeholder_node(item.0).bind(ph => ph.node.attribute("type")) ==
      Some("body")
    )
  })
  if ph.0 == "body" && bodies is [item] {
    return Some(item.0)
  }
  if !master &&
    allow_cross_type &&
    ph.1 != "0" &&
    candidates.filter(item => item.1.1 == ph.1) is [item] {
    return Some(item.0)
  }
  if master && allow_cross_type {
    // The master can supply a differently typed placeholder at the same index,
    // or its only body when no indexed source exists.
    if candidates.iter().find_first(item => item.1.1 == ph.1) is Some(item) {
      return Some(item.0)
    }
    if bodies is [item] {
      return Some(item.0)
    }
  }
  None
}

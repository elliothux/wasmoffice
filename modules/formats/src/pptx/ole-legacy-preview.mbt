///|
fn legacy_ole_picture_target(
  opc : @opc.Package,
  cache : SourceCache,
  frame : Object,
  object : Ref,
  parts : Map[String, @xml.Document],
) -> String raise @failure.Failure {
  let vml = "urn:schemas-microsoft-com:vml"
  let office = "urn:schemas-microsoft-com:office:office"
  let missing = @failure.Failure(
    code="unsupported-style",
    part=frame.source.tree.part,
    offset=-1,
    message="Missing stored OLE picture",
  )
  guard object.node.attribute("spid") is Some(id) &&
    relation(opc, frame.source.tree.part, "vmlDrawing", parts~) is Some(part) &&
    opc.names.contains(part.to_lower()) &&
    frame.source.child("xfrm", uri=presentation_uri) is Some(placement) else {
    raise missing
  }
  let tree = load_tree(opc, cache, part, parts~)
  let document = tree.document.nodes()
  guard document is [root, ..] else { raise missing }
  let nodes = tree.children.get(root.id).unwrap_or([])
  guard nodes.filter(node => {
      node.uri == vml &&
      node.name == "shape" &&
      node.attribute("id") == Some(id)
    })
    is [shape] &&
    shape.attribute("type") is Some(preset_id) &&
    nodes.filter(node => {
      node.uri == vml &&
      node.name == "shapetype" &&
      node.attribute("id").map(value => "#" + value) == Some(preset_id)
    })
    is [preset] &&
    legacy_picture_preset({ tree, node: preset, }, vml, office) &&
    shape.text.trim().is_empty() &&
    shape.attributes.all(a => {
      (
        a.uri.is_empty() &&
        ["id", "type", "style", "fillcolor", "strokecolor"].contains(a.name)
      ) ||
      (a.uri == office && ["bwpure", "bwnormal"].contains(a.name))
    }) &&
    legacy_ole_placement(shape, placement) else {
    raise missing
  }
  let picture_nodes = tree.children.get(shape.id).unwrap_or([])
  guard picture_nodes.length() <= 2 &&
    picture_nodes.filter(n => n.uri == vml && n.name == "imagedata") is [image] &&
    picture_nodes.all(n => {
      n.id == image.id ||
      (
        n.uri == vml &&
        n.name == "shadow" &&
        n.text.trim().is_empty() &&
        n.attributes.all(a => {
          a.uri.is_empty() &&
          (a.name == "color" || (a.name == "on" && a.value == "f"))
        }) &&
        tree.children.get(n.id).unwrap_or([]).is_empty()
      )
    }) &&
    image.attributes.all(a => {
      (a.uri == office && ["relid", "title"].contains(a.name)) ||
      (a.uri == relationship_uri && a.name == "id")
    }) &&
    image.text.trim().is_empty() &&
    tree.children.get(image.id).unwrap_or([]).is_empty() &&
    [
      image.attribute("relid", uri=office),
      image.attribute("id", uri=relationship_uri),
    ].filter_map(value => value)
    is [embed] else {
    raise missing
  }
  relationship_target(opc, part, embed, relationship_uri + "/image", parts).unwrap_or_error(
    missing,
  )
}

///|
fn legacy_picture_preset(preset : Ref, vml : String, office : String) -> Bool {
  let tree = preset.tree
  let node = preset.node
  guard node.attribute("spt", uri=office) == Some("75") &&
    node.attribute("filled") == Some("f") &&
    node.attribute("stroked") == Some("f") &&
    node.attribute("coordsize") == Some("21600,21600") &&
    node.attribute("path") == Some("m@4@5l@4@11@9@11@9@5xe") &&
    node.text.trim().is_empty() &&
    node.attributes.all(a => {
      (
        a.uri.is_empty() &&
        ["id", "filled", "stroked", "coordsize", "path"].contains(a.name)
      ) ||
      (
        a.uri == office &&
        (a.name == "spt" || (a.name == "preferrelative" && a.value == "t"))
      )
    }) &&
    tree.children.get(node.id) is Some([stroke, formulas, path, lock]) &&
    stroke.uri == vml &&
    stroke.name == "stroke" &&
    stroke.attributes.length() == 1 &&
    stroke.attribute("joinstyle") == Some("miter") &&
    formulas.uri == vml &&
    formulas.name == "formulas" &&
    formulas.attributes.is_empty() &&
    formulas.text.trim().is_empty() &&
    path.uri == vml &&
    path.name == "path" &&
    path.attributes.length() == 3 &&
    path.attribute("extrusionok", uri=office) == Some("f") &&
    path.attribute("gradientshapeok") == Some("t") &&
    path.attribute("connecttype", uri=office) == Some("rect") &&
    lock.uri == office &&
    lock.name == "lock" &&
    lock.attributes.length() == 2 &&
    lock.attribute("ext", uri=vml) == Some("edit") &&
    lock.attribute("aspectratio") == Some("t") &&
    [stroke, path, lock].all(child => {
      child.text.trim().is_empty() &&
      tree.children.get(child.id).unwrap_or([]).is_empty()
    }) else {
    return false
  }
  tree.children
  .get(formulas.id)
  .unwrap_or([])
  .map(child => {
    if child.uri == vml &&
      child.name == "f" &&
      child.attributes.length() == 1 &&
      child.text.trim().is_empty() &&
      tree.children.get(child.id).unwrap_or([]).is_empty() {
      child.attribute("eqn").unwrap_or("")
    } else {
      ""
    }
  }) ==
  [
    "if lineDrawn pixelLineWidth 0", "sum @0 1 0", "sum 0 0 @1", "prod @2 1 2", "prod @3 21600 pixelWidth",
    "prod @3 21600 pixelHeight", "sum @0 0 1", "prod @6 1 2", "prod @7 21600 pixelWidth",
    "sum @8 21600 0", "prod @7 21600 pixelHeight", "sum @10 21600 0",
  ]
}

///|
fn legacy_ole_placement(
  shape : @xml.Node,
  placement : Ref,
) -> Bool raise @failure.Failure {
  let styles : Map[String, String] = Map([])
  for declaration in shape.attribute("style").unwrap_or("").split(";") {
    if declaration.trim().is_empty() {
      continue
    }
    guard declaration.split(":").to_array() is [key, value] else {
      return false
    }
    let key = key.trim().to_owned()
    guard !styles.contains(key) &&
      [
        "position", "left", "top", "width", "height", "mso-wrap-style", "v-text-anchor",
      ].contains(key) else {
      return false
    }
    styles[key] = value.trim().to_owned()
  }
  guard styles.get("position") == Some("absolute") &&
    [None, Some("none")].contains(styles.get("mso-wrap-style")) &&
    [None, Some("middle")].contains(styles.get("v-text-anchor")) else {
    return false
  }
  for
    (key, element, attribute) in [
      ("left", "off", "x"),
      ("top", "off", "y"),
      ("width", "ext", "cx"),
      ("height", "ext", "cy"),
    ] {
    guard styles.get(key) is Some(length) &&
      placement.child(element).bind(n => n.node.attribute(attribute))
      is Some(raw) else {
      return false
    }
    let points = if length == "0" {
      0.0
    } else if length.has_suffix("pt") || length.has_suffix("in") {
      let value = @string.parse_double(length[:length.length() - 2]) catch {
        _ => return false
      }
      value * (if length.has_suffix("in") { 72.0 } else { 1.0 })
    } else {
      return false
    }
    let expected = number(raw, -182880000, 182880000) / 12700
    guard (points - expected).abs() <= 0.01 else { return false }
  }
  true
}

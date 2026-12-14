///|
fn check_text_effect(
  theme : Theme,
  source : Ref,
) -> Unit raise @failure.Failure {
  if source.node.name == "ln" {
    ignore(read_text_outline(theme, source))
    guard unpainted_text_outline(custom_geometry_children(source)) ||
      editable_text_outline(source) else {
      @failure.reject(
        "unsupported-text", "Unsupported text effect: ln is protected",
      )
    }
    return
  }
  let tree = source.tree
  let nodes = tree.children.get(source.node.id).unwrap_or([])
  let xml = source_xml(source)
  guard source.node.attributes.is_empty() &&
    source.node.text.trim().is_empty() &&
    !xml.contains("<!--") &&
    !xml.contains("<?") else {
    @failure.reject(
      "unsupported-text",
      "Unsupported text effect: " + source.node.name,
    )
  }
  guard source.node.name == "effectLst" else {
    @failure.reject(
      "unsupported-text",
      "Unsupported text effect: " + source.node.name,
    )
  }
  for node in nodes {
    if ["reflection", "softEdge"].contains(node.name) {
      continue
    }
    let colors = tree.children.get(node.id).unwrap_or([])
    guard colors is [color] &&
      color.uri == drawing_uri &&
      color.text.trim().is_empty() &&
      color.attributes.all(a => {
        a.uri.is_empty() &&
        (a.name == "val" || (color.name == "sysClr" && a.name == "lastClr"))
      }) else {
      @failure.reject(
        "unsupported-text", "Extended text shadow color is protected",
      )
    }
  }
  // ONLYOFFICE ReadRunProperties skips run-level outer shadow paint.
  ignore(outer_shadow(theme, source, None, "run"))
}

///|
fn editable_text_outline(line : Ref) -> Bool {
  guard line.node.attributes.length() == 1 &&
    line.node.attribute("w") is Some(_) &&
    custom_geometry_children(line) is [fill] &&
    fill.node.uri == drawing_uri &&
    fill.node.name == "solidFill" &&
    fill.node.attributes.is_empty() &&
    fill.node.text.trim().is_empty() &&
    custom_geometry_children(fill) is [color] &&
    color.node.uri == drawing_uri &&
    color.node.name == "srgbClr" &&
    color.node.text.trim().is_empty() &&
    color.node.attributes.length() == 1 &&
    color.node.attribute("val") is Some(_) else {
    return false
  }
  match custom_geometry_children(color) {
    [] => true
    [alpha] =>
      alpha.node.uri == drawing_uri &&
      alpha.node.name == "alpha" &&
      alpha.node.attributes.length() == 1 &&
      alpha.node.attribute("val") is Some(_) &&
      alpha.node.text.trim().is_empty() &&
      custom_geometry_children(alpha).is_empty()
    _ => false
  }
}

///|
fn check_highlight(source : Ref) -> Unit raise @failure.Failure {
  let tree = source.tree
  let children = tree.children.get(source.node.id).unwrap_or([])
  let xml = source_xml(source)
  guard source.node.attributes.is_empty() &&
    source.node.text.trim().is_empty() &&
    !xml.contains("<!--") &&
    !xml.contains("<?") &&
    children is [color] &&
    color.uri == drawing_uri &&
    ["srgbClr", "sysClr", "schemeClr"].contains(color.name) &&
    color.text.trim().is_empty() &&
    color.attributes.all(a => {
      a.uri.is_empty() &&
      (a.name == "val" || (color.name == "sysClr" && a.name == "lastClr"))
    }) else {
    @failure.reject("unsupported-text", "Extended text highlight is protected")
  }
  let modifiers = tree.children.get(color.id).unwrap_or([])
  guard modifiers.all(n => {
    n.uri == drawing_uri &&
    n.text.trim().is_empty() &&
    n.attributes.length() == 1 &&
    n.attribute("val") is Some(_) &&
    tree.children.get(n.id).unwrap_or([]).is_empty() &&
    (
      ["tint", "shade", "lumMod", "lumOff", "hueOff", "satMod", "satOff"].contains(
        n.name,
      ) ||
      (
        color.name == "srgbClr" &&
        modifiers.length() == 1 &&
        n.name == "alpha" &&
        n.attribute("val") == Some("0")
      )
    )
  }) else {
    @failure.reject("unsupported-text", "Unsupported highlight color transform")
  }
}

///|
fn check_run_decorations(
  theme : Theme,
  sources : Array[Ref],
  caps : String,
  underline : String,
  strike : String,
) -> Unit raise @failure.Failure {
  guard ["none", "all"].contains(caps) else {
    @failure.reject("unsupported-text", "Unsupported text decoration: cap")
  }
  guard ["none", "sng", "heavy", "0", "false"].contains(underline) &&
    ["noStrike", "sngStrike", "0", "false"].contains(strike) else {
    @failure.reject("unsupported-text", "Unsupported underline or strike style")
  }
  for source in sources {
    if source.node.attribute("cap") is Some(value) &&
      !["none", "all", "small"].contains(value) {
      @failure.reject("unsupported-text", "Unsupported text decoration: cap")
    }
    // ONLYOFFICE keeps drawing text when kumimoji is set.
    if source.node.attribute("kumimoji") is Some(value) &&
      !["0", "1", "false", "true"].contains(value) {
      @failure.reject("unsupported-text", "Invalid kumimoji flag")
    }
    for child in source.tree.children.get(source.node.id).unwrap_or([]) {
      if child.uri != drawing_uri {
        continue
      }
      match child.name {
        "uFillTx" | "uLnTx" => {
          guard child.attributes.is_empty() &&
            child.text.trim().is_empty() &&
            source.tree.children.get(child.id).unwrap_or([]).is_empty() else {
            @failure.reject(
              "unsupported-text", "Extended underline settings are protected",
            )
          }
        }
        "uFill" => {
          let reference = { tree: source.tree, node: child, }
          guard child.attributes.is_empty() &&
            child.text.trim().is_empty() &&
            source.tree.children.get(child.id).unwrap_or([]).length() == 1 &&
            !source_xml(reference).contains("<!--") &&
            !source_xml(reference).contains("<?") &&
            paint_fill(reference) is Some({ name: "solidFill", .. }) else {
            @failure.reject("unsupported-text", "Unsupported underline fill")
          }
          // ONLYOFFICE skips the uFill record and paints with the text color.
          ignore(fill_rgba(theme, [reference]))
        }
        "effectLst" | "effectDag" | "ln" | "uLn" =>
          check_text_effect(theme, { tree: source.tree, node: child, })
        _ => ()
      }
    }
  }
}

///|
fn text_highlight(
  theme : Theme,
  sources : Array[Ref],
) -> String raise @failure.Failure {
  for source in sources {
    if source.child("highlight") is Some(highlight) {
      check_highlight(highlight)
      if highlight.child("srgbClr") is Some(rgb) &&
        rgb.child("alpha") is Some(_) {
        ignore(hex_color(rgb.node.attribute("val").unwrap_or("")))
        return ""
      }
      return color(theme, highlight)
    }
  }
  ""
}

///|
priv struct ShapeTheme {
  tree : WordTree
  format : Int32
  colors : Map[String, String]
}

///|
priv struct ShapeThemeStyle {
  fill : String
  stroke : String
  lineWidth : Double
  font : String
  color : String
}

///|
fn Session::shape_theme(
  self : Session,
  tree : WordTree,
  shape : Int32,
) -> ShapeThemeStyle? raise @failure.Failure {
  guard tree.drawing_child(shape, "style", uri=word_shape_uri) is Some(id) else {
    return None
  }
  tree.shape_children(id, ["lnRef", "fillRef", "effectRef", "fontRef"])
  guard tree.nodes[id].attributes.is_empty() && self.theme_part() is Some(part) else {
    @failure.reject(
      "unsupported-layout", "Shape style requires a document theme",
    )
  }
  let theme_tree = WordTree::new(self.part_xml(part))
  let elements = theme_child(theme_tree, 0, "themeElements")
  let theme : ShapeTheme = {
    tree: theme_tree,
    format: theme_child(theme_tree, elements, "fmtScheme"),
    colors: self.theme_values(),
  }
  let properties = tree.drawing_child(shape, "spPr", uri=word_shape_uri)
  let direct_line = properties.bind(value => tree.drawing_child(value, "ln"))
  let direct_fill = properties
    .map(value => tree.has_shape_fill(value))
    .unwrap_or(false)
  let direct_stroke = direct_line
    .map(value => tree.has_shape_fill(value))
    .unwrap_or(false)
  let direct_width = direct_line.bind(value => tree.nodes[value].attribute("w"))
    is Some(_)
  let (fill, _) = if direct_fill {
    ("", 0.0)
  } else {
    theme.shape_matrix_value(tree, id, "fill")
  }
  let (stroke, line_width) = if direct_stroke && direct_width {
    ("", 0.0)
  } else {
    theme.shape_matrix_value(tree, id, "ln", direct_stroke~)
  }
  ignore(theme.shape_matrix_value(tree, id, "effect"))
  let (font, color) = if tree.drawing_child(id, "fontRef") is Some(reference) {
    let kind = tree.shape_reference_index(reference)
    guard ["major", "minor", "none"].contains(kind) else {
      @failure.reject("unsupported-layout", "Unknown shape theme font")
    }
    let color = if tree.children[reference].is_empty() {
      ""
    } else {
      theme.shape_color(tree, reference, "")
    }
    (if kind == "none" { "" } else { kind }, color)
  } else {
    ("", "")
  }
  Some({ fill, stroke, lineWidth: line_width, font, color, })
}

///|
fn WordTree::has_shape_fill(self : WordTree, parent : Int32) -> Bool {
  self.drawing_child(parent, "noFill") is Some(_) ||
  self.drawing_child(parent, "solidFill") is Some(_)
}

///|
fn WordTree::shape_reference_index(
  self : WordTree,
  reference : Int32,
) -> String raise @failure.Failure {
  let node = self.nodes[reference]
  guard node.text.trim().is_empty() &&
    node.attributes.length() == 1 &&
    node.attribute("idx") is Some(index) else {
    @failure.reject("unsupported-layout", "Invalid shape style reference")
  }
  index
}

///|
fn ShapeTheme::shape_matrix_value(
  self : ShapeTheme,
  source : WordTree,
  style : Int32,
  kind : String,
  direct_stroke~ : Bool = false,
) -> (String, Double) raise @failure.Failure {
  guard source.drawing_child(style, kind + "Ref") is Some(reference) else {
    return ("", 0)
  }
  let index = @string.parse_int(source.shape_reference_index(reference)[:]) catch {
    _ => @failure.reject("unsupported-layout", "Invalid shape style index")
  }
  if index == 0 || (kind == "fill" && index == 1000) {
    return ("", 0)
  }
  let (list, offset) = match kind {
    "ln" => ("lnStyleLst", index - 1)
    "effect" => ("effectStyleLst", index - 1)
    _ =>
      if index > 1000 {
        ("bgFillStyleLst", index - 1001)
      } else {
        ("fillStyleLst", index - 1)
      }
  }
  let tree = self.tree
  let list = theme_child(tree, self.format, list)
  guard tree.children[list].get(offset) is Some(id) &&
    tree.nodes[id].uri == theme_uri else {
    @failure.reject(
      "unsupported-layout", "Shape style index exceeds its theme matrix",
    )
  }
  if kind == "effect" {
    tree.shape_children(id, ["effectLst"])
    guard tree.nodes[id].name == "effectStyle" &&
      tree.children[id].all(child => tree.children[child].is_empty()) else {
      @failure.reject(
        "unsupported-layout", "Shape theme visual effects require support",
      )
    }
    return ("", 0)
  }
  let width = if kind == "ln" {
    let line = tree.nodes[id]
    guard line.name == "ln" &&
      line.attributes.all(attribute => {
        attribute.uri.is_empty() &&
        (match attribute.name {
          "w" => true
          "cap" => attribute.value == "flat"
          "cmpd" => attribute.value == "sng"
          "algn" => attribute.value == "ctr"
          _ => false
        })
      }) else {
      @failure.reject(
        "unsupported-layout", "Shape theme line properties require support",
      )
    }
    tree.shape_children(id, ["solidFill", "noFill", "prstDash", "miter"])
    if tree.drawing_child(id, "prstDash") is Some(dash) &&
      tree.nodes[dash].attribute("val") != Some("solid") {
      @failure.reject(
        "unsupported-layout", "Shape theme line dash requires support",
      )
    }
    drawing_number(line, "w")
  } else {
    0.0
  }
  if direct_stroke {
    return ("", width)
  }
  let fill = if kind == "ln" {
    tree
    .drawing_child(id, "solidFill")
    .unwrap_or_else(() => {
      if tree.drawing_child(id, "noFill") is Some(_) {
        return -1
      }
      @failure.reject("unsupported-layout", "Shape theme line requires paint")
    })
  } else if tree.nodes[id].name == "noFill" {
    -1
  } else {
    guard tree.nodes[id].name == "solidFill" else {
      @failure.reject(
        "unsupported-layout", "Shape theme fill type requires support",
      )
    }
    id
  }
  guard fill >= 0 else { return ("", width) }
  let placeholder = if tree.children[fill] is [color] &&
    tree.nodes[color].name == "schemeClr" &&
    tree.nodes[color].attribute("val") == Some("phClr") {
    self.shape_color(source, reference, "")
  } else {
    ""
  }
  (self.shape_color(tree, fill, placeholder), width)
}

///|
fn ShapeTheme::shape_color(
  self : ShapeTheme,
  tree : WordTree,
  parent : Int32,
  placeholder : String,
) -> String raise @failure.Failure {
  tree.shape_children(parent, ["srgbClr", "sysClr", "schemeClr"])
  guard tree.children[parent] is [id] else {
    @failure.reject("unsupported-layout", "One shape theme color is required")
  }
  let node = tree.nodes[id]
  let color = if node.name == "schemeClr" {
    match node.attribute("val").unwrap_or("") {
      "phClr" => placeholder
      "bg1" => self.colors.get("background1").unwrap_or("")
      "bg2" => self.colors.get("background2").unwrap_or("")
      "tx1" => self.colors.get("text1").unwrap_or("")
      "tx2" => self.colors.get("text2").unwrap_or("")
      name => self.colors.get(name).unwrap_or("")
    }
  } else if node.name == "srgbClr" {
    node.attribute("val").unwrap_or("")
  } else {
    node.attribute("lastClr").unwrap_or("")
  }
  guard color.length() == 6 && color.iter().all(ch => ch.is_ascii_hexdigit()) else {
    @failure.reject("unsupported-layout", "Unresolved shape theme color")
  }
  let rgb = [0, 2, 4].map(index => theme_hex(color[index:index + 2]))
  for id in tree.children[id] {
    let modifier = tree.nodes[id]
    let amount = @string.parse_int(modifier.attribute("val").unwrap_or("")[:]) catch {
      _ => -1
    }
    guard modifier.uri == theme_uri &&
      modifier.attributes.length() == 1 &&
      tree.children[id].is_empty() &&
      modifier.text.trim().is_empty() &&
      ["tint", "shade"].contains(modifier.name) &&
      amount >= 0 &&
      amount <= 100000 else {
      @failure.reject(
        "unsupported-layout", "Shape theme color transform requires support",
      )
    }
    let amount = amount.to_double() / 100000
    for i, channel in rgb {
      let linear = if channel <= 0.04045 {
        channel / 12.92
      } else {
        @math.pow((channel + 0.055) / 1.055, 2.4)
      }
      let mixed = if modifier.name == "tint" {
        1.0 - (1.0 - linear) * amount
      } else {
        linear * amount
      }
      rgb[i] = if mixed <= 0.0031308 {
        mixed * 12.92
      } else {
        1.055 * @math.pow(mixed, 1.0 / 2.4) - 0.055
      }
    }
  }
  let out = StringBuilder()
  for value in rgb {
    let byte = (value.clamp(min=0, max=1) * 255).round().to_int()
    out.write_char("0123456789abcdef"[byte >> 4].to_char().unwrap())
    out.write_char("0123456789abcdef"[byte & 15].to_char().unwrap())
  }
  out.to_string()
}

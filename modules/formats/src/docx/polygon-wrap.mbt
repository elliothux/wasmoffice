///|
fn WordTree::wrap_polygon(
  self : WordTree,
  id : Int32,
  drawing_data : Int32,
) -> @layout.WrapPolygon raise @failure.Failure {
  let node = self.nodes[id]
  let children = self.children[id]
  guard node.text.trim().is_empty() &&
    node.attributes.all(a => a.uri.is_empty() && a.name == "edited") &&
    children.length() >= 3 &&
    children.length() <= 256 else {
    @failure.reject("unsupported-layout", "Invalid wrap polygon")
  }
  let points = children.mapi((index, child) => {
    let vertex = self.nodes[child]
    guard [picture_inline_uri, picture_drawing_uri].contains(vertex.uri) &&
      vertex.name == (if index == 0 { "start" } else { "lineTo" }) &&
      self.children[child].is_empty() &&
      vertex.text.trim().is_empty() &&
      vertex.attributes.all(a => a.uri.is_empty() && ["x", "y"].contains(a.name)) else {
      @failure.reject("unsupported-layout", "Invalid wrap polygon vertex")
    }
    fn coordinate(name : String) -> Double raise @failure.Failure {
      let value = @string.parse_int(vertex.attribute(name).unwrap_or("")[:]) catch {
        _ => @failure.reject("invalid-image", "Invalid wrap polygon coordinate")
      }
      value.to_double() / 21600
    }
    (coordinate("x"), coordinate("y"))
  })
  {
    points,
    edited: anchor_flag(node, "edited", false),
    angle: self.drawing_rotation(drawing_data),
  }
}

///|
fn WordTree::drawing_rotation(
  self : WordTree,
  data : Int32,
) -> Double raise @failure.Failure {
  for property in self.children[data] {
    if self.nodes[property].name == "spPr" &&
      self.drawing_child(property, "xfrm") is Some(transform) {
      let value = @string.parse_int(
        self.nodes[transform].attribute("rot").unwrap_or("0")[:],
      ) catch {
        _ => @failure.reject("invalid-image", "Invalid wrap polygon rotation")
      }
      break value.to_double() / 60000
    }
  } nobreak {
    0
  }
}

///|
fn drawing_wrap_name(kind : String) -> String {
  match kind {
    "square" => "wrapSquare"
    "topBottom" => "wrapTopAndBottom"
    "tight" => "wrapTight"
    "through" => "wrapThrough"
    _ => "wrapNone"
  }
}

///|
fn drawing_wrap_markup(anchor : @layout.DrawingAnchor) -> String {
  let name = drawing_wrap_name(anchor.wrapping)
  let opening = "<wp:\{name} xmlns:wp=\"\{picture_inline_uri}\""
  if anchor.polygon is Some(polygon) {
    let out = StringBuilder()
    out.write_string(
      opening +
      " wrapText=\"\{anchor.wrapSide}\"><wp:wrapPolygon edited=\"\{if polygon.edited { "1" } else { "0" }}\">",
    )
    for i, (x, y) in polygon.points {
      let element = if i == 0 { "start" } else { "lineTo" }
      out.write_string(
        "<wp:\{element} x=\"\{(x * 21600).round().to_int()}\" y=\"\{(y * 21600).round().to_int()}\"/>",
      )
    }
    out.write_string("</wp:wrapPolygon></wp:\{name}>")
    out.to_string()
  } else if anchor.wrapping == "square" {
    opening + " wrapText=\"\{anchor.wrapSide}\"/>"
  } else {
    opening + "/>"
  }
}

///|
fn anchor_flag(
  node : @xml.Node,
  name : String,
  fallback : Bool,
) -> Bool raise @failure.Failure {
  match node.attribute(name) {
    None => fallback
    Some("1" | "true") => true
    Some("0" | "false") => false
    _ => @failure.reject("unsupported-layout", "Invalid floating image " + name)
  }
}

///|
fn WordTree::anchor_children(
  self : WordTree,
  id : Int32,
  names : Array[String],
) -> Unit raise @failure.Failure {
  let seen : Map[String, Unit] = Map([])
  for child in self.children[id] {
    let node = self.nodes[child]
    guard (
        (node.uri == picture_inline_uri && names.contains(node.name)) ||
        (
          node.uri == picture_drawing_uri &&
          node.name == "graphic" &&
          names.contains("graphic")
        ) ||
        (
          node.uri == drawing_2010_uri &&
          ["sizeRelH", "sizeRelV"].contains(node.name) &&
          names.contains(node.name)
        )
      ) &&
      !seen.contains(node.name) else {
      @failure.reject(
        "unsupported-layout", "Unknown or duplicate floating image content",
      )
    }
    seen[node.name] = ()
    if node.uri == drawing_2010_uri {
      self.zero_relative_size(child)
    }
  }
}

///|
fn WordTree::anchor_child(
  self : WordTree,
  id : Int32,
  name : String,
) -> Int32 raise @failure.Failure {
  let nodes = self.children[id].filter(child => {
    self.nodes[child].uri == picture_inline_uri &&
    self.nodes[child].name == name
  })
  guard nodes is [node] else {
    @failure.reject(
      "unsupported-layout",
      "Missing or duplicate floating image " + name,
    )
  }
  node
}

///|
fn WordTree::image_axis(
  self : WordTree,
  id : Int32,
) -> @layout.DrawingAxis raise @failure.Failure {
  let node = self.nodes[id]
  guard node.text.trim().is_empty() &&
    node.attributes.all(a => a.uri.is_empty() && a.name == "relativeFrom") else {
    @failure.reject("unsupported-layout", "Unknown floating image position")
  }
  self.anchor_children(id, ["posOffset", "align"])
  guard self.children[id] is [value] &&
    self.children[value].is_empty() &&
    self.nodes[value].attributes.is_empty() else {
    @failure.reject(
      "unsupported-layout", "Unsupported floating image position value",
    )
  }
  let reference = node.attribute("relativeFrom").unwrap_or("")
  if self.nodes[value].name == "align" {
    @layout.Aligned(reference, self.nodes[value].text.trim().to_owned())
  } else {
    let offset = @string.parse_int64(self.nodes[value].text.trim()) catch {
      _ => @failure.reject("invalid-image", "Invalid floating image offset")
    }
    @layout.Offset(reference, offset.to_double() / 12700)
  }
}

///|
fn WordTree::image_anchor(
  self : WordTree,
  drawing : Int32,
  id : Int32,
) -> @layout.DrawingAnchor raise @failure.Failure {
  let node = self.nodes[id]
  guard self.children[drawing] is [child] &&
    child == id &&
    node.attributes.all(a => {
      (
        a.uri.is_empty() &&
        [
          "distT", "distB", "distL", "distR", "simplePos", "relativeHeight", "behindDoc",
          "locked", "layoutInCell", "allowOverlap",
        ].contains(a.name)
      ) ||
      (
        a.uri ==
        "http://schemas.microsoft.com/office/word/2010/wordprocessingDrawing" &&
        ["anchorId", "editId"].contains(a.name)
      )
    }) else {
    @failure.reject(
      "unsupported-layout", "Unknown floating image frame attributes",
    )
  }
  guard !anchor_flag(node, "simplePos", false) else {
    @failure.reject(
      "unsupported-layout", "Simple floating image positioning requires support",
    )
  }
  ignore(anchor_flag(node, "layoutInCell", true))
  ignore(anchor_flag(node, "locked", false))
  let distances : Map[String, Double] = Map([])
  for key in ["distT", "distB", "distL", "distR"] {
    let distance = @string.parse_int64(
      node
      .attribute(key)
      .unwrap_or(if key == "distL" || key == "distR" { "115200" } else { "0" })[:],
    ) catch {
      _ =>
        @failure.reject("invalid-image", "Invalid floating image text distance")
    }
    guard distance >= 0 && distance <= 182880000L else {
      @failure.reject(
        "limit-exceeded", "Floating image text distance exceeds budget",
      )
    }
    distances[key] = distance.to_double() / 12700
  }
  self.anchor_children(id, [
    "simplePos", "positionH", "positionV", "extent", "effectExtent", "docPr", "cNvGraphicFramePr",
    "wrapNone", "wrapTopAndBottom", "wrapSquare", "wrapTight", "wrapThrough", "graphic",
    "sizeRelH", "sizeRelV",
  ])
  let graphics = self.children[id].filter(child => {
    self.nodes[child].uri == picture_drawing_uri &&
    self.nodes[child].name == "graphic"
  })
  guard graphics is [graphic] &&
    self.children[graphic] is [data] &&
    self.nodes[data].uri == picture_drawing_uri &&
    self.nodes[data].name == "graphicData" &&
    self.children[data] is [picture] &&
    (
      (
        self.nodes[data].attribute("uri") ==
        Some("http://schemas.openxmlformats.org/drawingml/2006/picture") &&
        self.nodes[picture].uri ==
        "http://schemas.openxmlformats.org/drawingml/2006/picture" &&
        self.nodes[picture].name == "pic"
      ) ||
      (
        self.nodes[data].attribute("uri") == Some(word_shape_uri) &&
        self.nodes[picture].uri == word_shape_uri &&
        self.nodes[picture].name == "wsp"
      ) ||
      (
        self.nodes[data].attribute("uri") == Some(chart_uri) &&
        self.nodes[picture].uri == chart_uri &&
        self.nodes[picture].name == "chart"
      )
    ) else {
    @failure.reject(
      "unsupported-layout", "Floating drawing requires ordinary picture, shape or chart data",
    )
  }
  let wrapping = self.children[id].filter(child => {
    ["wrapNone", "wrapTopAndBottom", "wrapSquare", "wrapTight", "wrapThrough"].contains(
      self.nodes[child].name,
    )
  })
  guard wrapping is [wrap] else {
    @failure.reject("unsupported-layout", "Picture requires one wrapping mode")
  }
  let wrap_kind = self.nodes[wrap].name
  let polygon_wrap = ["wrapTight", "wrapThrough"].contains(wrap_kind)
  let side = if wrap_kind == "wrapSquare" || polygon_wrap {
    self.nodes[wrap].attribute("wrapText").unwrap_or("")
  } else {
    "bothSides"
  }
  guard ["bothSides", "left", "right", "largest"].contains(side) else {
    @failure.reject("invalid-image", "Invalid wrapping text side")
  }
  guard self.nodes[wrap].text.trim().is_empty() &&
    (if self.nodes[wrap].name == "wrapNone" {
      self.children[wrap].is_empty() && self.nodes[wrap].attributes.is_empty()
    } else {
      self.nodes[wrap].attributes.all(a => {
        a.uri.is_empty() &&
        (if wrap_kind == "wrapSquare" || polygon_wrap {
          ["distT", "distB", "distL", "distR", "wrapText"].contains(a.name)
        } else {
          ["distT", "distB"].contains(a.name)
        })
      })
    }) else {
    @failure.reject("unsupported-layout", "Unknown floating image wrapping")
  }
  if self.nodes[wrap].name != "wrapNone" {
    self.anchor_children(
      wrap,
      if polygon_wrap {
        ["wrapPolygon"]
      } else {
        ["effectExtent"]
      },
    )
    for attr in self.nodes[wrap].attributes {
      if attr.name == "wrapText" {
        continue
      }
      let distance = @string.parse_int64(attr.value[:]) catch {
        _ => @failure.reject("invalid-image", "Invalid wrapping text distance")
      }
      guard distance >= 0 && distance <= 182880000L else {
        @failure.reject(
          "limit-exceeded", "Wrapping text distance exceeds budget",
        )
      }
      distances[attr.name] = distance.to_double() / 12700
    }
  }
  let simple = self.anchor_child(id, "simplePos")
  let coordinates = self.nodes[simple].attributes
  guard self.nodes[simple].text.trim().is_empty() &&
    self.children[simple].is_empty() &&
    coordinates.all(a => {
      a.uri.is_empty() &&
      ["x", "y"].contains(a.name) &&
      (Some(@string.parse_int64(a.value[:])) catch { _ => None }) is Some(_)
    }) else {
    @failure.reject(
      "unsupported-layout", "Unsupported floating image simple position",
    )
  }
  for child in self.children[id] + self.children[wrap] {
    if self.nodes[child].name == "effectExtent" {
      guard self.nodes[child].text.trim().is_empty() &&
        self.children[child].is_empty() &&
        self.nodes[child].attributes.all(a => {
          a.uri.is_empty() &&
          ["l", "t", "r", "b"].contains(a.name) &&
          (
            a.value == "0" ||
            (
              self.nodes[child].parent == id &&
              (
                wrap_kind == "wrapNone" ||
                polygon_wrap ||
                self.nodes[data].attribute("uri") == Some(word_shape_uri)
              )
            )
          )
        }) else {
        @failure.reject(
          "unsupported-layout", "Floating image effects require layout support",
        )
      }
    }
  }
  ignore(self.drawing_effect_extent(drawing))
  for parent = node.parent; parent >= 0; parent = self.nodes[parent].parent {
    guard self.nodes[parent].name != "tc" else {
      @failure.reject(
        "unsupported-layout", "Floating images in tables require layout support",
      )
    }
  }
  let order = @string.parse_int64(
    node.attribute("relativeHeight").unwrap_or("0")[:],
  ) catch {
    _ => @failure.reject("invalid-image", "Invalid floating image order")
  }
  let result : @layout.DrawingAnchor = {
    horizontal: self.image_axis(self.anchor_child(id, "positionH")),
    vertical: self.image_axis(self.anchor_child(id, "positionV")),
    behind: anchor_flag(node, "behindDoc", false),
    allowOverlap: anchor_flag(node, "allowOverlap", true),
    order,
    wrapping: match wrap_kind {
      "wrapNone" => "none"
      "wrapSquare" => "square"
      "wrapTight" => "tight"
      "wrapThrough" => "through"
      _ => "topBottom"
    },
    wrapSide: side,
    distance: {
      top: distances["distT"],
      right: distances["distR"],
      bottom: distances["distB"],
      left: distances["distL"],
    },
    polygon: if polygon_wrap {
      Some(self.wrap_polygon(self.anchor_child(wrap, "wrapPolygon"), picture))
    } else {
      None
    },
  }
  result.validate()
  result
}

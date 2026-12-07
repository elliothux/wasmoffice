///|
fn shape_image_source(
  fill : Ref,
  background~ : Bool = false,
  implicit_stretch~ : Bool = false,
  duotone~ : Bool = false,
  report? : (String) -> Unit,
) -> (String, Array[Double], Double, ImageTile?, Array[Double]) raise @failure.Failure {
  try {
    guard fill.node.attributes.all(a => {
        a.uri.is_empty() &&
        (
          a.name == "dpi" ||
          (
            a.name == "rotWithShape" &&
            (if background || !duotone {
              ["0", "1", "false", "true"]
            } else {
              ["1", "true"]
            }).contains(a.value)
          )
        )
      }) &&
      !source_xml(fill).contains("<!--") &&
      !source_xml(fill).contains("<?") else {
      @failure.reject(
        "unsupported-style", "Unsupported shape image fill metadata",
      )
    }
    if fill.node.attribute("dpi") is Some(dpi) {
      ignore(number(dpi, 0, 4294967295))
    }
    let entries = fill.tree.children.get(fill.node.id).unwrap_or([])
    let names = entries.map(n => n.name)
    guard (
        names == ["blip", "stretch"] ||
        names == ["blip", "srcRect", "stretch"] ||
        names == ["blip", "tile"] ||
        names == ["blip", "srcRect", "tile"] ||
        (
          implicit_stretch &&
          (names == ["blip"] || names == ["blip", "srcRect"])
        )
      ) &&
      entries.all(n => n.uri == drawing_uri && n.text.trim().is_empty()) &&
      fill.node.text.trim().is_empty() else {
      @failure.reject(
        "unsupported-style", "Shape image fills require an embedded image and known mode",
      )
    }
    let blip = fill.child("blip").unwrap()
    guard blip.node.attributes.all(a => {
        (a.uri == relationship_uri && a.name == "embed") ||
        (
          a.uri.is_empty() &&
          a.name == "cstate" &&
          ["none", "email", "screen", "print", "hqprint"].contains(a.value)
        )
      }) &&
      blip.node.attribute("embed", uri=relationship_uri) is Some(embed) &&
      !embed.is_empty() else {
      @failure.reject(
        "unsupported-style", "External or unknown image fill references are protected",
      )
    }
    let tile = fill.child("tile").map(read_image_tile)
    let insets = read_image_insets(fill)
    let crop = if fill.child("srcRect") is Some(rect) {
      guard rect.node.attributes.all(a => {
          a.uri.is_empty() && ["l", "t", "r", "b"].contains(a.name)
        }) &&
        rect.tree.children.get(rect.node.id).unwrap_or([]).is_empty() else {
        @failure.reject(
          "unsupported-style", "Unknown image fill crop is protected",
        )
      }
      read_image_crop(rect)
    } else {
      [0.0, 0.0, 0.0, 0.0]
    }
    (embed, crop, image_opacity(blip, duotone~, report?), tile, insets)
  } catch {
    @failure.Failure(code="malformed-pptx", message~, ..) =>
      @failure.reject("unsupported-style", message)
    error => raise error
  }
}

///|
fn read_shape_image(
  opc : @opc.Package,
  cache : SourceCache,
  fill : Ref,
  parts : Map[String, @xml.Document],
  media : Map[String, Bytes],
  background~ : Bool = false,
  effects? : (Theme, (String) -> Unit),
) -> (String, Array[Double], Double, ImageTile?, Array[Double]) raise @failure.Failure {
  let (embed, crop, opacity, tile, insets) = shape_image_source(
    fill,
    background~,
    report?=effects.map(item => item.1),
  )
  let target = relationship_target(
    opc,
    fill.tree.part,
    embed,
    relationship_uri + "/image",
    parts,
  )
  guard target is Some(key) else {
    @failure.reject(
      "unsupported-style", "Unsupported or external shape image fill",
    )
  }
  let reason = cache.embedded_raster_reason(
    opc,
    key,
    parts,
    media,
    unsupported="Unsupported or external shape image fill",
  )
  guard reason.is_empty() else { @failure.reject("unsupported-style", reason) }
  let rendered = if effects is Some((theme, report)) {
    raster_duotone_key(key, theme, fill.child("blip").unwrap(), report)
  } else {
    key
  }
  (rendered, crop, opacity, tile, insets)
}

///|
fn Session::image_fill_reason(self : Session, object : Object) -> String {
  let reason = self.paint_reason(object)
  if !reason.is_empty() {
    return reason
  }
  if line_shape(object.preset) ||
    object.geometry.map(g => g.width <= 0 || g.height <= 0).unwrap_or(true) {
    return "Image fills require a closed shape with positive bounds"
  }
  ""
}

///|
fn Session::image_fill_targets(
  self : Session,
) -> Array[Object] raise @failure.Failure {
  guard self.selection.mode == "object" && !self.selection.objects.is_empty() else {
    @failure.reject(
      "invalid-operation", "Select shapes before setting an image fill",
    )
  }
  self.selection.objects.map(id => {
    let object = self.current().object(id)
    let reason = self.image_fill_reason(object)
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
    object
  })
}

///|
fn image_fill_markup(
  link : String,
  opacity : Double,
  crop : Array[Double],
  tile : ImageTile?,
  insets~ : Array[Double] = [0, 0, 0, 0],
  rotation_attribute~ : String? = None,
) -> String raise @failure.Failure {
  let alpha = if opacity == 1 {
    ""
  } else {
    "<a:alphaModFix amt=\"\{(opacity * 100000).round().to_int()}\"/>"
  }
  let rect = if crop.all(v => v == 0) {
    ""
  } else {
    "<a:srcRect l=\"\{(crop[0] * 100000).round().to_int()}\" t=\"\{(crop[1] * 100000).round().to_int()}\" r=\"\{(crop[2] * 100000).round().to_int()}\" b=\"\{(crop[3] * 100000).round().to_int()}\"/>"
  }
  let mode = tile
    .map(t => t.markup())
    .unwrap_or(
      if insets.all(value => value == 0) {
        "<a:stretch><a:fillRect/></a:stretch>"
      } else {
        "<a:stretch>\{image_insets_markup(insets)}</a:stretch>"
      },
    )
  let rotation = rotation_attribute
    .map(value => " rotWithShape=\"\{xml_attribute(value)}\"")
    .unwrap_or("")
  "<a:blipFill xmlns:a=\"\{drawing_uri}\" xmlns:r=\"\{relationship_uri}\"\{rotation}><a:blip r:embed=\"\{xml_attribute(link)}\">\{alpha}</a:blip>\{rect}\{mode}</a:blipFill>"
}

///|
fn image_fill_opacity_markup(
  fill : Ref,
  amount : Int32,
) -> String raise @failure.Failure {
  let blip = fill.child("blip").unwrap()
  let (document, _) = fill.tree.document.edit_source([
    image_opacity_change(blip, amount),
  ])
  fill.tree.standalone_markup(document, fill.node.id)
}

///|
fn Object::has_fill(self : Object) -> Bool {
  if self.custom is Some({ fill: false, .. }) {
    return false
  }
  !self.fill.is_empty() || self.gradient is Some(_) || self.image is Some(_)
}

///|
fn effective_image_rotation_attribute(
  source : Ref,
  kind : String,
  fill_source : (Ref, Ref?)?,
) -> String? {
  if kind == "image" {
    source.tree
    .all(source.node.id, "blipFill", uri=presentation_uri)
    .get(0)
    .bind(node => node.attribute("rotWithShape"))
  } else {
    fill_source.bind(pair => {
      let node = pair.0.node
      if node.name == "blipFill" {
        node.attribute("rotWithShape")
      } else {
        None
      }
    })
  }
}

///|
fn Object::image_rotation_attribute(self : Object) -> String? {
  effective_image_rotation_attribute(self.source, self.kind, self.fill_source)
}

///|
fn Object::image_rotates_with_shape(self : Object) -> Bool {
  ![Some("0"), Some("false")].contains(self.image_rotation_attribute())
}

///|
fn Object::image_paint_frame(
  self : Object,
  geometry : Geometry,
) -> (@layout.Border, @layout.Matrix?) raise @failure.Failure {
  let bounds = self.fill_bounds(geometry)
  if self.image_rotates_with_shape() {
    return (bounds, None)
  }
  let matrix = geometry.matrix
  let inverse = matrix.inverse()
  let x1 = bounds.x + bounds.width
  let y1 = bounds.y + bounds.height
  let corners = [
    matrix.point(bounds.x, bounds.y),
    matrix.point(x1, bounds.y),
    matrix.point(bounds.x, y1),
    matrix.point(x1, y1),
  ]
  let (left, top, right, bottom) = corners.fold(
    init=(corners[0].0, corners[0].1, corners[0].0, corners[0].1),
    (box, point) => {
      (
        box.0.min(point.0),
        box.1.min(point.1),
        box.2.max(point.0),
        box.3.max(point.1),
      )
    },
  )
  let width = right - left
  let height = bottom - top
  guard bounds.width > 0 &&
    bounds.height > 0 &&
    corners.all(point => point.0.abs() <= 1.0e9 && point.1.abs() <= 1.0e9) &&
    width > 0 &&
    width <= 1.0e9 &&
    height > 0 &&
    height <= 1.0e9 else {
    @failure.reject(
      "invalid-transform", "Image fill exceeds the page coordinate budget",
    )
  }
  if self.tile is None {
    check_image_crop_bounds(width, height, self.crop, insets=self.insets)
    let w = width *
      (1 - self.insets[0] - self.insets[2]) /
      (1 - self.crop[0] - self.crop[2])
    let h = height *
      (1 - self.insets[1] - self.insets[3]) /
      (1 - self.crop[1] - self.crop[3])
    let x = left + width * self.insets[0] - self.crop[0] * w
    let y = top + height * self.insets[1] - self.crop[1] * h
    guard [x, y, x + w, y + h].all(value => value.abs() <= 1.0e9) else {
      @failure.reject(
        "limit-exceeded", "Cropped picture exceeds drawing bounds",
      )
    }
  }
  ({ x: left, y: top, width, height, }, Some(inverse))
}

///|
fn Object::image_primitives(
  self : Object,
  geometry : Geometry,
  tile_sizes : Map[String, (Int32, Int32)],
) -> Array[@layout.PositionedPrimitive] raise @failure.Failure {
  let (bounds, inverse) = self.image_paint_frame(geometry)
  let key = self.image.unwrap()
  let result = if self.tile is Some(tile) {
    // Transformed cells keep their local origin for consistent edge sampling.
    let m = geometry.matrix
    tile.paint(
      key,
      self.opacity,
      bounds.width,
      bounds.height,
      tile_sizes[key],
      direct_placement=m.a == 1 && m.b == 0 && m.c == 0 && m.d == 1,
    )
  } else {
    stretched_image(
      key,
      bounds.width,
      bounds.height,
      self.crop,
      self.insets,
      self.opacity,
    )
  }
  let positioned : Array[@layout.PositionedPrimitive] = if bounds.x != 0 ||
    bounds.y != 0 {
    [
      Transform({ ..@layout.Matrix::identity(), e: bounds.x, f: bounds.y, }),
      ..result,
      Restore,
    ]
  } else {
    result
  }
  if inverse is Some(matrix) {
    // The caller has already clipped under the shape transform.
    [Transform(matrix), ..positioned, Restore]
  } else {
    positioned
  }
}

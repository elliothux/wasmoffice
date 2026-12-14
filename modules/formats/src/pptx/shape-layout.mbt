///|
fn Object::path_style(
  self : Object,
) -> @layout.PathStyle raise @failure.Failure {
  {
    evenOdd: false,
    fillAlpha: self.fill_alpha,
    strokeAlpha: self.stroke_alpha,
    dash: self.dash.pattern().map(v => v * self.line_width),
    cap: line_cap_code(self.cap),
    join: match self.join {
      "round" => 1
      "bevel" => 2
      _ => 0
    },
    miter: self.miter,
  }
}

///|
fn path_shade(color : String, mode : String) -> String raise @failure.Failure {
  let (factor, shift) = match mode {
    "darken" => (0.6, 0.0)
    "darkenLess" => (0.8, 0.0)
    "lighten" => (0.6, 0.4)
    "lightenLess" => (0.8, 0.2)
    _ => return color
  }
  rgb_hex(hex_color(color).map(channel => channel * factor + shift))
}

///|
fn Object::paint_shape_path(
  self : Object,
  geometry : Geometry,
  path : Array[@layout.PathSegment],
  tile_sizes : Map[String, (Int32, Int32)],
  primitives : Array[@layout.PositionedPrimitive],
  style : @layout.PathStyle,
  fill~ : Bool,
  stroke~ : String,
  shade~ : String = "norm",
) -> Unit raise @failure.Failure {
  if fill && geometry.width > 0 && geometry.height > 0 {
    if self.image is Some(_) {
      primitives.push(ClipPath(path, false))
      primitives.append(self.image_primitives(geometry, tile_sizes))
      primitives.push(Restore)
    } else if self.gradient is Some(gradient) {
      primitives.push(ClipPath(path, false))
      let bounds = self.fill_bounds(geometry)
      if bounds.x != 0 || bounds.y != 0 {
        primitives.push(
          Transform({ ..@layout.Matrix::identity(), e: bounds.x, f: bounds.y, }),
        )
      }
      primitives.append(
        gradient.paint(
          bounds.width,
          bounds.height,
          world=if self.gradient_fixed { Some(geometry.matrix) } else { None },
        ),
      )
      if bounds.x != 0 || bounds.y != 0 {
        primitives.push(Restore)
      }
      primitives.push(Restore)
    }
  }
  // As in ONLYOFFICE ShapeDrawer, path shading changes a solid brush only.
  let color = if !fill || self.fill.is_empty() {
    ""
  } else {
    path_shade(self.fill, shade)
  }
  primitives.push(Path(path, color, stroke, self.line_width, style))
}

///|
fn Object::paint_custom_paths(
  self : Object,
  geometry : Geometry,
  paths : Array[CustomPath],
  tile_sizes : Map[String, (Int32, Int32)],
  primitives : Array[@layout.PositionedPrimitive],
) -> Unit raise @failure.Failure {
  let style = self.path_style()
  for path in paths {
    let fill = path.fill != "none" && self.has_fill()
    let stroke = if path.stroke { self.stroke } else { "" }
    if fill || !stroke.is_empty() {
      self.paint_shape_path(
        geometry,
        path.segments,
        tile_sizes,
        primitives,
        style,
        fill~,
        stroke~,
        shade=path.fill,
      )
    }
  }
}

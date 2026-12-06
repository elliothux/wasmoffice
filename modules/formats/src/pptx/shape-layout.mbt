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
fn path_shade(color : String) -> String raise @failure.Failure {
  rgb_hex(hex_color(color).map(channel => channel * 0.8))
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
  darken_less~ : Bool = false,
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
      primitives.append(gradient.paint(bounds.width, bounds.height))
      if bounds.x != 0 || bounds.y != 0 {
        primitives.push(Restore)
      }
      primitives.push(Restore)
    }
  }
  // As in ONLYOFFICE ShapeDrawer, path shading changes a solid brush only.
  let color = if !fill || self.fill.is_empty() {
    ""
  } else if darken_less {
    path_shade(self.fill)
  } else {
    self.fill
  }
  primitives.push(Path(path, color, stroke, self.line_width, style))
}

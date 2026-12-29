///|
priv struct OutlinePenCallbacks {
  move_to : (Double, Double) -> Unit
  line_to : (Double, Double) -> Unit
  quad_to : (Double, Double, Double, Double) -> Unit
  curve_to : (Double, Double, Double, Double, Double, Double) -> Unit
  close : () -> Unit
}

///|
priv struct SkrifaOutlineCallbackPen {
  callbacks : OutlinePenCallbacks
}

///|
impl @outline.OutlinePen for SkrifaOutlineCallbackPen with fn move_to(
  self,
  x,
  y,
) {
  (self.callbacks.move_to)(x, y)
}

///|
impl @outline.OutlinePen for SkrifaOutlineCallbackPen with fn line_to(
  self,
  x,
  y,
) {
  (self.callbacks.line_to)(x, y)
}

///|
impl @outline.OutlinePen for SkrifaOutlineCallbackPen with fn quad_to(
  self,
  cx0,
  cy0,
  x,
  y,
) {
  (self.callbacks.quad_to)(cx0, cy0, x, y)
}

///|
impl @outline.OutlinePen for SkrifaOutlineCallbackPen with fn curve_to(
  self,
  cx0,
  cy0,
  cx1,
  cy1,
  x,
  y,
) {
  (self.callbacks.curve_to)(cx0, cy0, cx1, cy1, x, y)
}

///|
impl @outline.OutlinePen for SkrifaOutlineCallbackPen with fn close(self) {
  (self.callbacks.close)()
}

///|
fn font_coords_key(
  axes : Array[@fonts.FvarAxis],
  effective : Array[@fonts.AxisCoord],
) -> String {
  if axes.is_empty() || effective.is_empty() {
    return "default"
  }
  let defaults : Map[String, Double] = Map([])
  for axis in axes {
    defaults[axis.tag] = axis.default_value
  }
  let overrides : Array[@fonts.AxisCoord] = []
  for coord in effective {
    if defaults.get(coord.tag) is Some(def) && coord.value != def {
      overrides.push(coord)
    }
  }
  if overrides.is_empty() {
    return "default"
  }
  overrides.sort_by((a, b) => a.tag.compare(b.tag))
  overrides.map(c => "\{c.tag}=\{c.value}").join(",")
}

///|
fn canonical_design_coords(
  axes : Array[@fonts.FvarAxis],
  requested : Array[@fonts.AxisCoord],
) -> (Array[@fonts.AxisCoord], String) {
  if axes.is_empty() || requested.is_empty() {
    return ([], "default")
  }
  let by_tag : Map[String, Double] = Map([])
  for coord in requested {
    by_tag[coord.tag] = coord.value
  }
  let effective : Array[@fonts.AxisCoord] = []
  for axis in axes {
    let raw = by_tag.get(axis.tag).unwrap_or(axis.default_value)
    let clamped = if raw.is_nan() {
      axis.default_value
    } else {
      raw.clamp(min=axis.min, max=axis.max)
    }
    effective.push({ tag: axis.tag, value: clamped, })
  }
  let key = font_coords_key(axes, effective)
  if key == "default" {
    ([], "default")
  } else {
    (effective, key)
  }
}

///|
fn draw_font_glyph_outline(
  font : Font,
  glyph : UInt32,
  callbacks : OutlinePenCallbacks,
) -> Result[Bool, String] {
  if font.is_cff {
    guard glyph <= 65535U else { return Ok(false) }
    guard font.skrifa_outlines is Some(outlines) else { return Ok(false) }
    guard outlines.get(@moon_skrifa.GlyphId(glyph.to_uint16())) is Some(shape) else {
      return Ok(false)
    }
    let location = if font.normalized_coords.is_empty() {
      @moon_skrifa.LocationRef::default()
    } else {
      @moon_skrifa.LocationRef(font.normalized_coords[:])
    }
    let settings = @outline.DrawSettings::unhinted(
      @moon_skrifa.Size::unscaled(),
      location,
    )
    let pen : SkrifaOutlineCallbackPen = { callbacks, }
    match
      (try {
        ignore(shape.draw(settings, pen))
        Ok(true)
      } catch {
        @outline.GlyphNotFound(_) => Ok(false)
        @outline.InsufficientMemory => Err("insufficient memory")
        @outline.RecursionLimitExceeded(_) => Err("recursion limit exceeded")
        @outline.TooManyPoints(_) => Err("too many points")
        @outline.PostScript => Err("postscript outline error")
        @outline.Read => Err("outline read error")
        _ => Err("outline draw error")
      }) {
      Ok(drawn) => Ok(drawn)
      Err(msg) => Err(msg)
    }
  } else {
    let funcs = @draw.DrawFuncs::new()
    funcs.set_move_to(
      Some((cb : OutlinePenCallbacks, _, x, y) => (cb.move_to)(x, y)),
    )
    funcs.set_line_to(
      Some((cb : OutlinePenCallbacks, _, x, y) => (cb.line_to)(x, y)),
    )
    funcs.set_quadratic_to(
      Some((cb : OutlinePenCallbacks, _, x1, y1, x, y) => {
        (cb.quad_to)(x1, y1, x, y)
      }),
    )
    funcs.set_cubic_to(
      Some((cb : OutlinePenCallbacks, _, x1, y1, x2, y2, x, y) => {
        (cb.curve_to)(x1, y1, x2, y2, x, y)
      }),
    )
    funcs.set_close_path(Some((cb : OutlinePenCallbacks, _) => (cb.close)()))
    match font.font.draw_glyph_or_fail(glyph, funcs, callbacks) {
      Ok(drawn) => Ok(drawn)
      Err(err) => Err("\{err}")
    }
  }
}

///|
fn font_outline_key(font : Font, glyph : UInt32) -> String {
  "\{font.sha256}:\{font.face_index}:\{font.coords_key}:\{glyph}"
}

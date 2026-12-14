///|
fn morph_segments(
  left : Array[@layout.PathSegment],
  right : Array[@layout.PathSegment],
  sw : Double,
  sh : Double,
  tw : Double,
  th : Double,
  t : Double,
) -> Array[@layout.PathSegment]? {
  guard left.length() == right.length() && left.length() <= 4096 else {
    return None
  }
  let x = (a, b) => morph_lerp(a / sw, b / tw, t)
  let y = (a, b) => morph_lerp(a / sh, b / th, t)
  let path : Array[@layout.PathSegment] = []
  for i, segment in left {
    match (segment, right[i]) {
      (Move(a, b), Move(c, d)) => path.push(Move(x(a, c), y(b, d)))
      (Line(a, b), Line(c, d)) => path.push(Line(x(a, c), y(b, d)))
      (Cubic(a, b, c, d, e, f), Cubic(g, h, i, j, k, l)) =>
        path.push(Cubic(x(a, g), y(b, h), x(c, i), y(d, j), x(e, k), y(f, l)))
      (Close, Close) => path.push(Close)
      _ => return None
    }
  }
  Some(path)
}

///|
fn morph_color(
  a : String,
  b : String,
  t : Double,
) -> String raise @failure.Failure {
  if a.is_empty() {
    return b
  }
  if b.is_empty() || a == b {
    return a
  }
  let left = hex_color(a)
  let right = hex_color(b)
  rgb_hex(left.mapi((i, v) => morph_lerp(v, right[i], t)))
}

///|
fn Object::simple_morph_shape(self : Object) -> Bool {
  self.kind == "shape" &&
  self.text().is_empty() &&
  self.image is None &&
  self.gradient is None &&
  self.effects is None &&
  self.shadow is None &&
  self.projection is None &&
  self.diagnostic.is_empty() &&
  (self.dash.pattern().is_empty() catch { _ => false }) &&
  !curved_arrow_shape(self.preset)
}

///|
fn morph_solid_paths(
  commands : Array[@layout.DrawCommand],
  a : Object,
  b : Object,
  pose : @layout.Matrix,
  t : Double,
  alpha : Double,
) -> Bool {
  let from = a.geometry.unwrap()
  let to = b.geometry.unwrap()
  guard a.simple_morph_shape() &&
    b.simple_morph_shape() &&
    from.width > 0 &&
    from.height > 0 &&
    to.width > 0 &&
    to.height > 0 else {
    return false
  }
  let left = a.shape_path(from) catch { _ => return false }
  let right = b.shape_path(to) catch { _ => return false }
  guard morph_segments(
      left,
      right,
      from.width,
      from.height,
      to.width,
      to.height,
      t,
    )
    is Some(path) &&
    !path.is_empty() else {
    return false
  }
  let fill = morph_color(a.fill, b.fill, t) catch { _ => return false }
  let stroke = morph_color(a.stroke, b.stroke, t) catch { _ => return false }
  let width = morph_lerp(a.line_width / from.width, b.line_width / to.width, t)
  let style : @layout.DrawStyle = {
    ..@layout.DrawStyle::default(),
    fillAlpha: morph_lerp(
      if a.fill.is_empty() {
        0
      } else {
        a.fill_alpha
      },
      if b.fill.is_empty() {
        0
      } else {
        b.fill_alpha
      },
      t,
    ) *
    alpha,
    strokeAlpha: morph_lerp(
      if a.stroke.is_empty() {
        0
      } else {
        a.stroke_alpha
      },
      if b.stroke.is_empty() {
        0
      } else {
        b.stroke_alpha
      },
      t,
    ) *
    alpha,
    cap: line_cap_code(b.cap) catch {
      _ => 0
    },
    join: if b.join == "round" {
      1
    } else if b.join == "bevel" {
      2
    } else {
      0
    },
    miter: b.miter,
  }
  commands.append([
    Transform(pose),
    Style(style),
    Path(path, fill, stroke, width),
    Style(@layout.DrawStyle::default()),
    Restore,
  ])
  true
}

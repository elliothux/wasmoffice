///|
priv struct SceneBounds {
  mut left : Double
  mut top : Double
  mut right : Double
  mut bottom : Double
}

///|
fn SceneBounds::empty() -> SceneBounds {
  { left: 1.0e30, top: 1.0e30, right: -1.0e30, bottom: -1.0e30, }
}

///|
fn SceneBounds::point(self : SceneBounds, x : Double, y : Double) -> Unit {
  self.left = self.left.min(x)
  self.top = self.top.min(y)
  self.right = self.right.max(x)
  self.bottom = self.bottom.max(y)
}

///|
fn SceneBounds::rect(
  matrix : Matrix,
  x : Double,
  y : Double,
  width : Double,
  height : Double,
) -> SceneBounds {
  let result = SceneBounds::empty()
  for dx in [0.0, width] {
    for dy in [0.0, height] {
      let (px, py) = matrix.point(x + dx, y + dy)
      result.point(px, py)
    }
  }
  result
}

///|
fn SceneBounds::path(matrix : Matrix, path : Array[PathSegment]) -> SceneBounds {
  let bounds = SceneBounds::empty()
  let add = (x, y) => {
    let (x, y) = matrix.point(x, y)
    bounds.point(x, y)
  }
  for segment in path {
    match segment {
      Move(x, y) | Line(x, y) => add(x, y)
      Cubic(x1, y1, x2, y2, x, y) => {
        add(x1, y1)
        add(x2, y2)
        add(x, y)
      }
      Close => ()
    }
  }
  bounds
}

///|
fn SceneBounds::intersect(
  self : SceneBounds,
  other : SceneBounds,
) -> SceneBounds {
  {
    left: self.left.max(other.left),
    top: self.top.max(other.top),
    right: self.right.min(other.right),
    bottom: self.bottom.min(other.bottom),
  }
}

///|
fn SceneBounds::add(
  self : SceneBounds,
  bounds : SceneBounds,
  clip : SceneBounds,
  padding~ : Double = 0,
) -> Unit {
  if bounds.left > bounds.right || bounds.top > bounds.bottom {
    return
  }
  let left = (bounds.left - padding).max(clip.left)
  let top = (bounds.top - padding).max(clip.top)
  let right = (bounds.right + padding).min(clip.right)
  let bottom = (bounds.bottom + padding).min(clip.bottom)
  if left <= right && top <= bottom {
    self.point(left, top)
    self.point(right, bottom)
  }
}

///|
fn scene_paint_bounds(
  region : DrawingRegion,
  start : Int32,
  end : Int32,
) -> Border {
  let bounds = SceneBounds::empty()
  let mut matrix = Matrix::identity()
  let mut clip = SceneBounds::rect(matrix, 0, 0, region.width, region.height)
  let mut miter = 10.0
  let scopes : Array[(Matrix, SceneBounds, Double)] = []
  for command in region.commands[start:end] {
    if command is OutlinedPath(_, _, stroke, _, outline) && !stroke.is_empty() {
      bounds.add(SceneBounds::path(matrix, outline), clip)
    }
    match command {
      Transform(transform) => {
        scopes.push((matrix, clip, miter))
        matrix = matrix.then(transform)
      }
      ClipRect(rect) | ImageFrame(rect) | GradientClipRect(rect, _) => {
        scopes.push((matrix, clip, miter))
        clip = clip.intersect(
          SceneBounds::rect(matrix, rect.x, rect.y, rect.width, rect.height),
        )
      }
      ClipPath(path, _) | GradientClipPath(path, _, _) => {
        scopes.push((matrix, clip, miter))
        clip = clip.intersect(SceneBounds::path(matrix, path))
      }
      Restore =>
        if scopes.pop() is Some((saved, clipping, limit)) {
          matrix = saved
          clip = clipping
          miter = limit
        }
      Style(style) => miter = if style.join == 0 { style.miter } else { 2 }
      FillRect(rect, ..) =>
        bounds.add(
          SceneBounds::rect(matrix, rect.x, rect.y, rect.width, rect.height),
          clip,
        )
      GradientRect(rect, _)
      | RadialGradientRect(rect, _, ..)
      | PatternRect(rect, _, _, _, _, ..) =>
        bounds.add(
          SceneBounds::rect(matrix, rect.x, rect.y, rect.width, rect.height),
          clip,
        )
      StrokeRect(rect, _, width, ..) => {
        let pad = width.abs() *
          (matrix.a.abs() + matrix.b.abs() + matrix.c.abs() + matrix.d.abs())
        bounds.add(
          SceneBounds::rect(matrix, rect.x, rect.y, rect.width, rect.height),
          clip,
          padding=pad,
        )
      }
      Image(image, crop~, ..) =>
        if crop is Some((_, rect)) {
          bounds.add(
            SceneBounds::rect(matrix, rect.x, rect.y, rect.width, rect.height),
            clip,
          )
        } else {
          bounds.add(
            SceneBounds::rect(
              matrix,
              image.x,
              image.y,
              image.width,
              image.height,
            ),
            clip,
          )
        }
      BitmapGlyph(image, ..) =>
        bounds.add(
          SceneBounds::rect(matrix, image.x, image.y, image.width, image.height),
          clip,
        )
      Path(path, _, stroke, width)
      | DashedPath(path, _, stroke, width, _)
      | RectangleDashedPath(path, _, stroke, width, _)
      | OutlinedPath(path, _, stroke, width, _) => {
        let pad = if stroke.is_empty() {
          0.0
        } else {
          width.abs() *
          miter *
          (matrix.a.abs() + matrix.b.abs() + matrix.c.abs() + matrix.d.abs()) /
          2
        }
        bounds.add(SceneBounds::path(matrix, path), clip, padding=pad)
      }
      FilledOutline(_, _, _, _, path) =>
        bounds.add(SceneBounds::path(matrix, path), clip)
      TextRule(path, _, width) => {
        let pad = width.abs() *
          miter *
          (matrix.a.abs() + matrix.b.abs() + matrix.c.abs() + matrix.d.abs()) /
          2
        bounds.add(SceneBounds::path(matrix, path), clip, padding=pad)
      }
      Glyphs(x, y, _, glyphs) =>
        for glyph in glyphs {
          if glyph.fontBounds is Some((left, top, right, bottom)) {
            let pad = glyph.strokeWidth.abs() *
              (
                matrix.a.abs() +
                matrix.b.abs() +
                matrix.c.abs() +
                matrix.d.abs()
              )
            bounds.add(
              SceneBounds::rect(
                matrix,
                x + glyph.x + left.to_double() * glyph.scaleX,
                y + glyph.y + top.to_double() * glyph.scaleY,
                (right - left).to_double() * glyph.scaleX,
                (bottom - top).to_double() * glyph.scaleY,
              ),
              clip,
              padding=pad,
            )
          } else {
            bounds.add(clip, clip)
          }
        }
      Layer(_, _)
      | Mask(_, _, ..)
      | Tile(_, _, _, _, _, _, _, _)
      | CachedDrawing(_, _) => bounds.add(clip, clip)
      PixelCenters | IntegerScreenGlyphs => ()
    }
  }
  if bounds.left > bounds.right || bounds.top > bounds.bottom {
    return { x: 0, y: 0, width: 0, height: 0, }
  }
  {
    x: bounds.left,
    y: bounds.top,
    width: bounds.right - bounds.left,
    height: bounds.bottom - bounds.top,
  }
}

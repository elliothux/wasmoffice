///|
fn pie_angles(adjustments : (Double, Double, Double)) -> (Double, Double) {
  let start = adjustments.0.clamp(min=0, max=21599999) * @math.PI / 10800000
  let end = adjustments.1.clamp(min=0, max=21599999) * @math.PI / 10800000
  (start, if end > start { end } else { end + 2 * @math.PI })
}

///|
fn pie_path(
  width : Double,
  height : Double,
  adjustments : (Double, Double, Double),
  chord~ : Bool = false,
) -> Array[@layout.PathSegment] {
  guard width > 0 && height > 0 else { return [] }
  let (start, end) = pie_angles(adjustments)
  let rx = width / 2
  let ry = height / 2
  let path : Array[@layout.PathSegment] = if end - start >=
    2 * @math.PI - 1.0e-12 {
    // ONLYOFFICE's complete arc starts at the left edge with fixed ellipse controls.
    let k = 0.552
    [
      Move(0, ry),
      Cubic(0, ry + k * ry, rx - k * rx, height, rx, height),
      Cubic(rx + k * rx, height, width, ry + k * ry, width, ry),
      Cubic(width, ry - k * ry, rx + k * rx, 0, rx, 0),
      Cubic(rx - k * rx, 0, 0, ry - k * ry, 0, ry),
    ]
  } else {
    let angle = @math.atan2(rx * @math.sin(start), ry * @math.cos(start))
    let first = (rx + rx * @math.cos(angle), ry + ry * @math.sin(angle))
    let units = 10800000.0 / @math.PI
    [
      Move(first.0, first.1),
      ..custom_arc(first, rx, ry, start * units, (end - start) * units, 1, 1),
    ]
  }
  if !chord {
    path.push(Line(rx, ry))
  }
  path.push(Close)
  path
}

///|
fn Object::pie_hit(
  self : Object,
  geometry : Geometry,
  x : Double,
  y : Double,
  margin : Double,
) -> Bool raise @failure.Failure {
  let (w, h) = (geometry.width, geometry.height)
  guard w > 0 && h > 0 else { return false }
  if !self.text().is_empty() {
    let body = self.shape_body(geometry)
    if x >= body.left &&
      x <= w - body.right &&
      y >= body.top &&
      y <= h - body.bottom {
      return true
    }
  }
  let (dx, dy) = (x - w / 2, y - h / 2)
  if self.has_fill() &&
    2.0 * dx / w * (2.0 * dx / w) + 2.0 * dy / h * (2.0 * dy / h) <= 1 {
    if dx == 0 && dy == 0 {
      return true
    }
    let (start, end) = pie_angles(self.adjustments)
    let angle = @math.atan2(dy, dx)
    let angle = if angle < start { angle + 2 * @math.PI } else { angle }
    if angle >= start && angle <= end {
      return true
    }
  }
  guard !self.stroke.is_empty() else { return false }
  let mut previous = (0.0, 0.0)
  let mut first = previous
  for segment in pie_path(w, h, self.adjustments) {
    match segment {
      Move(x, y) => {
        previous = (x, y)
        first = previous
      }
      Cubic(ax, ay, bx, by, cx, cy) => {
        if cubic_hit(previous, (ax, ay), (bx, by), (cx, cy), x, y, margin, 0) {
          return true
        }
        previous = (cx, cy)
      }
      Line(nx, ny) => {
        let next = (nx, ny)
        if cubic_hit(previous, previous, next, next, x, y, margin, 0) {
          return true
        }
        previous = next
      }
      Close =>
        if cubic_hit(previous, previous, first, first, x, y, margin, 0) {
          return true
        }
    }
  }
  false
}

///|
#derive(ToJson)
pub(all) struct WrapPolygon {
  points : Array[(Double, Double)]
  angle : Double
  edited : Bool
}

///|
pub extend WrapPolygon with ToJson::{to_json}

///|
fn WrapPolygon::validate(self : WrapPolygon) -> Unit raise @failure.Failure {
  guard self.points.length() >= 3 &&
    self.points.length() <= 256 &&
    self.angle.abs() <= 360 &&
    self.points.all(point => point.0.abs() <= 32 && point.1.abs() <= 32) else {
    @failure.reject("invalid-image", "Wrap polygon exceeds the geometry budget")
  }
}

///|
fn fragmented_wrap(kind : String) -> Bool {
  kind == "square" || kind == "tight" || kind == "through"
}

///|
fn WrapPolygon::placed(
  self : WrapPolygon,
  image : PlacedDrawingFrame,
) -> Array[(Double, Double)] {
  let center_x = image.x + image.width / 2
  let center_y = image.y + image.height / 2
  let pose = centered_rotation(self.angle, center_x, center_y)
  self.points.map(point => {
    let x = image.x + point.0 * image.width
    let y = image.y + point.1 * image.height
    (pose.a * x + pose.c * y + pose.e, pose.b * x + pose.d * y + pose.f)
  })
}

///|
fn centered_rotation(angle : Double, x : Double, y : Double) -> Matrix {
  let radians = angle * 0.017453292519943295
  let cos = @math.cos(radians)
  let sin = @math.sin(radians)
  {
    a: cos,
    b: sin,
    c: -sin,
    d: cos,
    e: x - x * cos + y * sin,
    f: y - x * sin - y * cos,
  }
}

///|
fn contour_ranges(
  polygon : Array[(Double, Double)],
  top : Double,
  bottom : Double,
) -> Array[(Double, Double)] {
  // Edge order is constant between vertex heights for a simple contour.
  let levels = [top, bottom]
  for (_, y) in polygon {
    if y > top && y < bottom {
      levels.push(y)
    }
  }
  levels.sort()
  let ranges : Array[(Double, Double)] = []
  for i in 1..<levels.length() {
    let a = levels[i - 1]
    let b = levels[i]
    if b - a < 0.000000001 {
      continue
    }
    let mid = (a + b) / 2
    let edges : Array[(Double, Double, Double)] = []
    for j, point in polygon {
      let next = polygon[(j + 1) % polygon.length()]
      if mid > point.1.min(next.1) && mid < point.1.max(next.1) {
        let slope = (next.0 - point.0) / (next.1 - point.1)
        let left = point.0 + (a - point.1) * slope
        let right = point.0 + (b - point.1) * slope
        edges.push(((left + right) / 2, left.min(right), left.max(right)))
      }
    }
    edges.sort_by_key(edge => edge.0)
    for j = 0; j + 1 < edges.length(); j = j + 2 {
      ranges.push((edges[j].1, edges[j + 1].2))
    }
  }
  ranges
}

///|
fn WrappingRect::exclusions(
  self : WrappingRect,
  y : Double,
  height : Double,
  left : Double,
  right : Double,
) -> Array[(Double, Double)] {
  let ranges = if self.contour.is_empty() {
    [(self.left, self.right)]
  } else {
    contour_ranges(
      self.contour,
      y - self.distance.bottom,
      y + height + self.distance.top,
    ).map(range => (range.0 - self.distance.left, range.1 + self.distance.right))
  }
  if ranges.is_empty() {
    return []
  }
  let (a, b) = ranges.fold(init=(right, left), (envelope, range) => {
    (envelope.0.min(range.0), envelope.1.max(range.1))
  })
  match self.side {
    "left" => if a > left { [(a, right)] } else { [] }
    "right" => if b < right { [(left, b)] } else { [] }
    "largest" =>
      if right - b > 0 && right - b > a - left {
        [(left, b)]
      } else if a > left && a - left > right - b {
        [(a, right)]
      } else {
        []
      }
    _ => if self.wrapping == "tight" { [(a, b)] } else { ranges }
  }
}

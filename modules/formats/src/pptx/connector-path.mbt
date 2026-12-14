///|
fn preset_polyline(
  preset : String,
  adjustments : (Double, Double, Double),
) -> Array[(Double, Double)] {
  match preset {
    "bentConnector2" => [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0)]
    "bentConnector3" =>
      [(0.0, 0.0), (adjustments.0, 0.0), (adjustments.0, 1.0), (1.0, 1.0)]
    "bentConnector4" =>
      [
        (0.0, 0.0),
        (adjustments.0, 0.0),
        (adjustments.0, adjustments.1),
        (1.0, adjustments.1),
        (1.0, 1.0),
      ]
    "bentConnector5" =>
      [
        (0.0, 0.0),
        (adjustments.0, 0.0),
        (adjustments.0, adjustments.1),
        (adjustments.2, adjustments.1),
        (adjustments.2, 1.0),
        (1.0, 1.0),
      ]
    _ => []
  }
}

///|
fn curved_connector(preset : String) -> Bool {
  [
    "curvedConnector2", "curvedConnector3", "curvedConnector4", "curvedConnector5",
  ].contains(preset)
}

///|
const ConnectorBendReason : String = "Connector bend lies outside its editable frame"

///|
fn signed_bend_within_bounds(
  geometry : Geometry,
  bends : (Double, Double, Double),
) -> Bool {
  let left = bends.0.min(bends.2).min(0) * geometry.width
  let right = bends.0.max(bends.2).max(1) * geometry.width
  let top = bends.1.min(0) * geometry.height
  let bottom = bends.1.max(1) * geometry.height
  [left, right].all(x => {
    x.abs() <= 1000000000 &&
    [top, bottom].all(y => {
      let (px, py) = geometry.matrix.point(x, y)
      y.abs() <= 1000000000 && px.abs() <= 1000000000 && py.abs() <= 1000000000
    })
  })
}

///|
fn Object::line_points(self : Object) -> Array[(Double, Double)] {
  if self.preset == "curvedConnector2" {
    [(0, 0), (0.5, 0), (1, 0.5), (1, 1)]
  } else if self.preset == "curvedConnector3" {
    let bend = self.adjustments.0
    [
      (0, 0),
      (bend / 2, 0),
      (bend, 0.25),
      (bend, 0.5),
      (bend, 0.75),
      ((1 + bend) / 2, 1),
      (1, 1),
    ]
  } else if self.preset == "curvedConnector4" {
    let (x, y) = (self.adjustments.0, self.adjustments.1)
    [
      (0, 0),
      (x / 2, 0),
      (x, y / 4),
      (x, y / 2),
      (x, 3 * y / 4),
      ((3 * x + 1) / 4, y),
      ((1 + x) / 2, y),
      ((3 + x) / 4, y),
      (1, (1 + y) / 2),
      (1, 1),
    ]
  } else if self.preset == "curvedConnector5" {
    let (x, y, end) = self.adjustments
    [
      (0, 0),
      (x / 2, 0),
      (x, y / 4),
      (x, y / 2),
      (x, 3 * y / 4),
      ((3 * x + end) / 4, y),
      ((x + end) / 2, y),
      ((x + 3 * end) / 4, y),
      (end, (1 + 3 * y) / 4),
      (end, (1 + y) / 2),
      (end, (3 + y) / 4),
      ((1 + end) / 2, 1),
      (1, 1),
    ]
  } else if self.polyline.is_empty() {
    [(0, 0), (1, 1)]
  } else {
    self.polyline
  }
}

///|
fn Object::line_path(
  self : Object,
  geometry : Geometry,
) -> Array[@layout.PathSegment] {
  let points = self
    .line_points()
    .map(p => (p.0 * geometry.width, p.1 * geometry.height))
  if curved_connector(self.preset) {
    let path : Array[@layout.PathSegment] = [Move(points[0].0, points[0].1)]
    for index = 1; index + 2 < points.length(); index = index + 3 {
      let (a, b, c) = (points[index], points[index + 1], points[index + 2])
      path.push(Cubic(a.0, a.1, b.0, b.1, c.0, c.1))
    }
    path
  } else {
    points.mapi((index, p) => {
      if index == 0 {
        Move(p.0, p.1)
      } else {
        Line(p.0, p.1)
      }
    })
  }
}

///|
fn Object::curve_hit(
  self : Object,
  geometry : Geometry,
  x : Double,
  y : Double,
  margin : Double,
) -> Bool {
  if self.stroke.is_empty() {
    return false
  }
  let points = self
    .line_points()
    .map(p => (p.0 * geometry.width, p.1 * geometry.height))
  for index = 0; index + 3 < points.length(); index = index + 3 {
    if cubic_hit(
        points[index],
        points[index + 1],
        points[index + 2],
        points[index + 3],
        x,
        y,
        margin,
        0,
      ) {
      return true
    }
  }
  false
}

///|
fn cubic_hit(
  a : (Double, Double),
  b : (Double, Double),
  c : (Double, Double),
  d : (Double, Double),
  x : Double,
  y : Double,
  margin : Double,
  depth : Int32,
) -> Bool {
  if x < a.0.min(b.0).min(c.0).min(d.0) - margin ||
    x > a.0.max(b.0).max(c.0).max(d.0) + margin ||
    y < a.1.min(b.1).min(c.1).min(d.1) - margin ||
    y > a.1.max(b.1).max(c.1).max(d.1) + margin {
    return false
  }
  let dx = d.0 - a.0
  let dy = d.1 - a.1
  let square = dx * dx + dy * dy
  let cross_b = (b.0 - a.0) * dy - (b.1 - a.1) * dx
  let cross_c = (c.0 - a.0) * dy - (c.1 - a.1) * dx
  // Subdivide only for hit testing; rendering retains the native cubic commands.
  if depth == 12 ||
    square == 0 ||
    (
      cross_b * cross_b <= 0.0001 * square &&
      cross_c * cross_c <= 0.0001 * square
    ) {
    let t = if square > 0 {
      (((x - a.0) * dx + (y - a.1) * dy) / square).max(0).min(1)
    } else {
      0.0
    }
    let gx = x - a.0 - t * dx
    let gy = y - a.1 - t * dy
    return gx * gx + gy * gy <= margin * margin
  }
  let ab = ((a.0 + b.0) / 2, (a.1 + b.1) / 2)
  let bc = ((b.0 + c.0) / 2, (b.1 + c.1) / 2)
  let cd = ((c.0 + d.0) / 2, (c.1 + d.1) / 2)
  let abc = ((ab.0 + bc.0) / 2, (ab.1 + bc.1) / 2)
  let bcd = ((bc.0 + cd.0) / 2, (bc.1 + cd.1) / 2)
  let middle = ((abc.0 + bcd.0) / 2, (abc.1 + bcd.1) / 2)
  cubic_hit(a, ab, abc, middle, x, y, margin, depth + 1) ||
  cubic_hit(middle, bcd, cd, d, x, y, margin, depth + 1)
}

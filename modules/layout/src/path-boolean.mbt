///|
pub(all) enum PathBoolean {
  Union
  Combine
  Fragment
  Intersect
  Subtract
}

///|
priv struct BooleanEdge {
  a : (Double, Double)
  b : (Double, Double)
  owner : Int32
  cuts : Array[Double]
}

///|
priv struct BooleanBoundary {
  from : (Int64, Int64)
  to : (Int64, Int64)
}

///|
const BooleanGrid : Double = 1000000

///|
fn boolean_key(point : (Double, Double)) -> (Int64, Int64) {
  (
    (point.0 * BooleanGrid).round().to_int64(),
    (point.1 * BooleanGrid).round().to_int64(),
  )
}

///|
fn boolean_point(point : (Int64, Int64)) -> (Double, Double) {
  (point.0.to_double() / BooleanGrid, point.1.to_double() / BooleanGrid)
}

///|
fn BooleanEdge::point(self : BooleanEdge, t : Double) -> (Double, Double) {
  (self.a.0 + t * (self.b.0 - self.a.0), self.a.1 + t * (self.b.1 - self.a.1))
}

///|
fn boolean_cross(a : (Double, Double), b : (Double, Double)) -> Double {
  a.0 * b.1 - a.1 * b.0
}

///|
fn boolean_delta(
  a : (Double, Double),
  b : (Double, Double),
) -> (Double, Double) {
  (a.0 - b.0, a.1 - b.1)
}

///|
fn BooleanEdge::project(self : BooleanEdge, p : (Double, Double)) -> Double {
  let (x, y) = boolean_delta(self.b, self.a)
  let (px, py) = boolean_delta(p, self.a)
  (px * x + py * y) / (x * x + y * y)
}

///|
fn boolean_cut(edge : BooleanEdge, t : Double) -> Unit {
  if t > 1.0e-10 && t < 1 - 1.0e-10 {
    edge.cuts.push(t)
  }
}

///|
fn boolean_intersect_edges(a : BooleanEdge, b : BooleanEdge) -> Unit {
  if a.a.0.min(a.b.0) > b.a.0.max(b.b.0) ||
    b.a.0.min(b.b.0) > a.a.0.max(a.b.0) ||
    a.a.1.min(a.b.1) > b.a.1.max(b.b.1) ||
    b.a.1.min(b.b.1) > a.a.1.max(a.b.1) {
    return
  }
  let av = boolean_delta(a.b, a.a)
  let bv = boolean_delta(b.b, b.a)
  let offset = boolean_delta(b.a, a.a)
  let determinant = boolean_cross(av, bv)
  let tolerance = 1.0e-12 *
    (av.0.abs() + av.1.abs()) *
    (bv.0.abs() + bv.1.abs())
  if determinant.abs() <= tolerance {
    if boolean_cross(offset, av).abs() <= (av.0.abs() + av.1.abs()) * 1.0e-8 {
      boolean_cut(a, a.project(b.a))
      boolean_cut(a, a.project(b.b))
      boolean_cut(b, b.project(a.a))
      boolean_cut(b, b.project(a.b))
    }
  } else {
    let t = boolean_cross(offset, bv) / determinant
    let u = boolean_cross(offset, av) / determinant
    if t >= -1.0e-10 && t <= 1 + 1.0e-10 && u >= -1.0e-10 && u <= 1 + 1.0e-10 {
      boolean_cut(a, t)
      boolean_cut(b, u)
    }
  }
}

///|
fn boolean_input_edges(
  paths : Array[Array[PathSegment]],
) -> Array[BooleanEdge] raise @failure.Failure {
  let edges : Array[BooleanEdge] = []
  for owner, path in paths {
    let mut contour : Array[(Double, Double)] = []
    let close = fn() raise @failure.Failure {
      if contour.length() >= 3 {
        for i, a in contour {
          let b = contour[(i + 1) % contour.length()]
          if boolean_key(a) != boolean_key(b) {
            guard edges.length() < 2048 else {
              @failure.reject(
                "limit-exceeded", "Shape boolean input exceeds 2048 edges",
              )
            }
            edges.push({ a, b, owner, cuts: [0, 1], })
          }
        }
      }
      contour = []
    }
    for segment in path {
      match segment {
        Move(x, y) => {
          close()
          contour.push((x, y))
        }
        Line(x, y) => contour.push((x, y))
        Cubic(a, b, c, d, x, y) =>
          if contour.last() is Some(current) {
            stroke_cubic(contour, current, (a, b), (c, d), (x, y), 0)
          }
        Close => close()
      }
      guard contour.length() <= 2048 else {
        @failure.reject(
          "limit-exceeded", "Shape boolean contour exceeds budget",
        )
      }
      if contour.last() is Some((x, y)) {
        guard !x.is_nan() && !y.is_nan() && x.abs() <= 1.0e9 && y.abs() <= 1.0e9 else {
          @failure.reject(
            "limit-exceeded", "Shape boolean coordinates exceed budget",
          )
        }
      }
    }
    close()
  }
  edges
}

///|
fn boolean_winding(
  a : (Double, Double),
  b : (Double, Double),
  p : (Double, Double),
) -> Int32 {
  if a.1 <= p.1 &&
    b.1 > p.1 &&
    boolean_cross(boolean_delta(b, a), boolean_delta(p, a)) > 0 {
    1
  } else if a.1 > p.1 &&
    b.1 <= p.1 &&
    boolean_cross(boolean_delta(b, a), boolean_delta(p, a)) < 0 {
    -1
  } else {
    0
  }
}

///|
fn boolean_region(
  operation : PathBoolean,
  point : (Double, Double),
  edges : Array[BooleanEdge],
  count : Int32,
) -> UInt64 {
  let winding = FixedArray::make(count, 0)
  for edge in edges {
    winding[edge.owner] += boolean_winding(edge.a, edge.b, point)
  }
  let mut mask = 0UL
  let mut n = 0
  for i, value in winding {
    if value != 0 {
      mask = mask | (1UL << i)
      n += 1
    }
  }
  match operation {
    Fragment => mask
    Union => if n > 0 { 1UL } else { 0UL }
    Combine => if n % 2 == 1 { 1UL } else { 0UL }
    Intersect => if n == count { 1UL } else { 0UL }
    Subtract => if mask == 1UL { 1UL } else { 0UL }
  }
}

///|
fn boolean_boundaries(
  edges : Array[BooleanEdge],
  operation : PathBoolean,
  count : Int32,
) -> Map[UInt64, Array[BooleanBoundary]] raise @failure.Failure {
  let boundaries = Map([])
  let pieces : Set[((Int64, Int64), (Int64, Int64))] = Set([])
  for edge in edges {
    edge.cuts.sort()
    for i in 0..<(edge.cuts.length() - 1) {
      let a = boolean_key(edge.point(edge.cuts[i]))
      let b = boolean_key(edge.point(edge.cuts[i + 1]))
      let key = if a < b { (a, b) } else { (b, a) }
      if a == b || pieces.contains(key) {
        continue
      }
      guard (pieces.length() + 1) * edges.length() <= 16000000 else {
        @failure.reject(
          "limit-exceeded", "Shape boolean intersection exceeds work budget",
        )
      }
      pieces.insert(key)
      let (x, y) = boolean_point(a)
      let (px, py) = boolean_point(b)
      let (dx, dy) = (px - x, py - y)
      let length = (dx * dx + dy * dy).sqrt()
      let reach = (length * 0.00001).clamp(min=0.000001, max=0.00001) / length
      let midpoint = ((x + px) / 2, (y + py) / 2)
      let left = boolean_region(
        operation,
        (midpoint.0 - dy * reach, midpoint.1 + dx * reach),
        edges,
        count,
      )
      let right = boolean_region(
        operation,
        (midpoint.0 + dy * reach, midpoint.1 - dx * reach),
        edges,
        count,
      )
      if left == right {
        continue
      }
      if left != 0UL {
        boundaries.get_or_init(left, () => []).push({ from: a, to: b, })
      }
      if right != 0UL {
        boundaries.get_or_init(right, () => []).push({ from: b, to: a, })
      }
    }
  }
  boundaries
}

///|
fn boolean_direction(from : (Int64, Int64), to : (Int64, Int64)) -> Double {
  @math.atan2((to.1 - from.1).to_double(), (to.0 - from.0).to_double())
}

///|
fn boolean_loops(
  edges : Array[BooleanBoundary],
) -> Array[Array[(Double, Double)]] raise @failure.Failure {
  let starts : Map[(Int64, Int64), Array[Int32]] = Map([])
  for i, edge in edges {
    starts.get_or_init(edge.from, () => []).push(i)
  }
  let used = FixedArray::make(edges.length(), false)
  let loops = []
  for start, edge in edges {
    if used[start] {
      continue
    }
    let contour = [boolean_point(edge.from)]
    let mut index = start
    while !used[index] {
      used[index] = true
      let edge = edges[index]
      if edge.to == edges[start].from {
        break
      }
      contour.push(boolean_point(edge.to))
      let reverse = boolean_direction(edge.to, edge.from)
      let mut next = -1
      let mut smallest = 7.0
      for candidate in starts.get(edge.to).unwrap_or([]) {
        if used[candidate] {
          continue
        }
        let angle = reverse - boolean_direction(edge.to, edges[candidate].to)
        let turn = if angle < 0 { angle + 2 * @math.PI } else { angle }
        if turn < smallest {
          smallest = turn
          next = candidate
        }
      }
      guard next >= 0 else {
        @failure.reject(
          "unsupported-geometry", "Shape boolean could not close a boundary",
        )
      }
      index = next
    }
    if contour.length() >= 3 {
      loops.push(contour)
    }
  }
  loops
}

///|
fn boolean_area(points : Array[(Double, Double)]) -> Double {
  let mut twice = 0.0
  let origin = points[0]
  for i in 1..<(points.length() - 1) {
    twice += boolean_cross(
      boolean_delta(points[i], origin),
      boolean_delta(points[i + 1], origin),
    )
  }
  twice / 2
}

///|
fn boolean_write_loop(
  points : Array[(Double, Double)],
  path : Array[PathSegment],
) -> Unit {
  for i, (x, y) in points {
    path.push(if i == 0 { Move(x, y) } else { Line(x, y) })
  }
  path.push(Close)
}

///|
/// Return closed nonzero-winding contours. Fragment returns a path per connected piece.
pub fn path_boolean(
  paths : Array[Array[PathSegment]],
  operation : PathBoolean,
) -> Array[Array[PathSegment]] raise @failure.Failure {
  guard paths.length() >= 2 && paths.length() <= 32 else {
    @failure.reject(
      "invalid-operation", "Shape boolean operations need 2 through 32 shapes",
    )
  }
  let edges = boolean_input_edges(paths)
  for i, edge in edges {
    for j in (i + 1)..<edges.length() {
      boolean_intersect_edges(edge, edges[j])
    }
  }
  let result : Array[Array[PathSegment]] = []
  for _, region in boolean_boundaries(edges, operation, paths.length()) {
    let loops = boolean_loops(region)
    if operation is Fragment {
      let outers = loops.filter(points => boolean_area(points) > 1.0e-12)
      let parts = outers.map(points => {
        let path = []
        boolean_write_loop(points, path)
        path
      })
      for hole in loops.filter(points => boolean_area(points) < -1.0e-12) {
        let mut owner = -1
        let mut area = 1.0e30
        for i, outer in outers {
          let mut winding = 0
          for j, point in outer {
            winding += boolean_winding(
              point,
              outer[(j + 1) % outer.length()],
              hole[0],
            )
          }
          if winding != 0 && boolean_area(outer) < area {
            owner = i
            area = boolean_area(outer)
          }
        }
        guard owner >= 0 else {
          @failure.reject(
            "unsupported-geometry", "Shape boolean hole has no outer boundary",
          )
        }
        boolean_write_loop(hole, parts[owner])
      }
      result.append(parts)
    } else {
      let path = []
      for loop_points in loops {
        if boolean_area(loop_points).abs() > 1.0e-12 {
          boolean_write_loop(loop_points, path)
        }
      }
      if !path.is_empty() {
        result.push(path)
      }
    }
  }
  guard result.length() <= 128 && result.all(path => path.length() <= 4097) else {
    @failure.reject("limit-exceeded", "Shape boolean output exceeds budget")
  }
  result
}

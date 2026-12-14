///|
fn boolean_test_area(path : Array[PathSegment]) -> Double {
  let mut area = 0.0
  let mut first = (0.0, 0.0)
  let mut last = first
  for segment in path {
    match segment {
      Move(x, y) => {
        first = (x, y)
        last = first
      }
      Line(x, y) => {
        area += last.0 * y - last.1 * x
        last = (x, y)
      }
      Close => area += last.0 * first.1 - last.1 * first.0
      Cubic(_, _, _, _, _, _) => abort("Expected a polygon")
    }
  }
  area / 2
}

///|
fn boolean_test_rectangle(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Array[PathSegment] {
  [Move(x, y), Line(x + w, y), Line(x + w, y + h), Line(x, y + h), Close]
}

///|
test "shape boolean overlap has the expected area in all five operations" {
  let paths = [
    boolean_test_rectangle(0, 0, 10, 10),
    boolean_test_rectangle(5, 0, 10, 10),
  ]
  for
    (operation, expected) in [
      (Union, [150.0]),
      (Combine, [100.0]),
      (Fragment, [50.0, 50.0, 50.0]),
      (Intersect, [50.0]),
      (Subtract, [50.0]),
    ] {
    let actual = path_boolean(paths, operation).map(boolean_test_area)
    actual.sort()
    assert_eq(actual, expected)
  }
}

///|
test "shape boolean keeps holes and handles shared sides and point tangency" {
  let outer = boolean_test_rectangle(0, 0, 12, 12)
  let inner = boolean_test_rectangle(3, 3, 6, 6)
  let ring = path_boolean([outer, inner], Subtract)[0]
  assert_eq(boolean_test_area(ring), 108.0)
  assert_eq(ring.filter(segment => segment is Close).length(), 2)
  let fragments = path_boolean([outer, inner], Fragment).map(boolean_test_area)
  fragments.sort()
  assert_eq(fragments, [36.0, 108.0])
  let tangency = boolean_test_rectangle(12, 12, 12, 12)
  assert_true(path_boolean([outer, tangency], Intersect).is_empty())
  assert_eq(boolean_test_area(path_boolean([outer, tangency], Union)[0]), 288.0)
  let shared = boolean_test_rectangle(12, 0, 12, 12)
  assert_eq(
    path_boolean([outer, shared], Union)[0]
    .filter(segment => segment is Close)
    .length(),
    1,
  )
  assert_true(path_boolean([outer, outer], Combine).is_empty())
}

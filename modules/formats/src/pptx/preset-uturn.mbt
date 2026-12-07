///|
fn uturn_adjustments(
  geometry : Ref?,
) -> ((Double, Double, Double), (Double, Double)) raise @failure.Failure {
  let a = read_preset_guides(geometry, [
    ("adj1", 25000),
    ("adj2", 25000),
    ("adj3", 25000),
    ("adj4", 43750),
    ("adj5", 75000),
  ])
  (
    (a["adj1"] / 100000, a["adj2"] / 100000, a["adj3"] / 100000),
    (a["adj4"] / 100000, a["adj5"] / 100000),
  )
}

///|
// ONLYOFFICE SDKJS CreateGeometry: scale the head and both bends by the short side.
fn uturn_path(
  w : Double,
  h : Double,
  a : (Double, Double, Double),
  turn : (Double, Double),
) -> Array[@layout.PathSegment] {
  let s = w.min(h)
  guard s > 0 else { return [] }
  let head = s * a.1.clamp(min=0, max=0.25)
  let th = (s * a.0).clamp(min=0, max=2 * head)
  let arrow_height = (s * a.2).clamp(min=0, max=h - th)
  let tip = (h * turn.1).clamp(min=th + arrow_height, max=h)
  let y = tip - arrow_height
  let x = w - head + th / 2
  let outer = (s * turn.0).clamp(min=0, max=(x / 2).min(y))
  let inner = (outer - th).max(0)
  let stem = w - head * 2 + head - th / 2
  [
    Move(0, h),
    Line(0, outer),
    ..custom_arc((0, outer), outer, outer, 10800000, 5400000, 1, 1),
    Line(x - outer, 0),
    ..custom_arc((x - outer, 0), outer, outer, 16200000, 5400000, 1, 1),
    Line(x, y),
    Line(w, y),
    Line(w - head, tip),
    Line(w - 2 * head, y),
    Line(stem, y),
    Line(stem, th + inner),
    ..custom_arc((stem, th + inner), inner, inner, 0, -5400000, 1, 1),
    Line(th + inner, th),
    ..custom_arc((th + inner, th), inner, inner, 16200000, -5400000, 1, 1),
    Line(th, h),
    Close,
  ]
}

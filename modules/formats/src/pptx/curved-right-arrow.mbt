///|
priv struct CurvedRightArrowGuides {
  handles : Array[(Double, Double)]
  sites : Array[(Double, Double)]
  limits : (Double, Double, Double)
  radius_y : Double
  thickness : Double
  head : Double
  head_sine : Double
  intersection_x : Double
  intersection_y : Double
}

///|
priv struct CurvedRightArrow {
  main_path : Array[@layout.PathSegment]
  shade_path : Array[@layout.PathSegment]
  outline : Array[@layout.PathSegment]
}

///|
fn curved_arrow_shape(preset : String) -> Bool {
  match preset {
    "curvedRightArrow"
    | "curvedLeftArrow"
    | "curvedDownArrow"
    | "curvedUpArrow" => true
    _ => false
  }
}

///|
fn map_preset_path(
  path : Array[@layout.PathSegment],
  point : (Double, Double) -> (Double, Double),
) -> Array[@layout.PathSegment] {
  path.map(segment => {
    match segment {
      Move(x, y) => {
        let (x, y) = point(x, y)
        Move(x, y)
      }
      Line(x, y) => {
        let (x, y) = point(x, y)
        Line(x, y)
      }
      Cubic(ax, ay, bx, by, x, y) => {
        let (ax, ay) = point(ax, ay)
        let (bx, by) = point(bx, by)
        let (x, y) = point(x, y)
        Cubic(ax, ay, bx, by, x, y)
      }
      Close => Close
    }
  })
}

///|
fn curved_arrow(
  preset : String,
  w : Double,
  h : Double,
  adjustments : (Double, Double, Double),
) -> CurvedRightArrow {
  let vertical = preset == "curvedDownArrow" || preset == "curvedUpArrow"
  let full_shade = preset == "curvedLeftArrow" || preset == "curvedUpArrow"
  let arrow = if vertical {
    curved_right_arrow(h, w, adjustments, full_shade~)
  } else {
    curved_right_arrow(w, h, adjustments, full_shade~)
  }
  if preset == "curvedRightArrow" {
    return arrow
  }
  let point = fn(x, y) {
    match preset {
      "curvedLeftArrow" => (w - x, y)
      "curvedDownArrow" => (y, x)
      _ => (y, h - x)
    }
  }
  {
    main_path: map_preset_path(arrow.main_path, point),
    shade_path: map_preset_path(arrow.shade_path, point),
    outline: map_preset_path(arrow.outline, point),
  }
}

///|
fn curved_right_arrow_guides(
  w : Double,
  h : Double,
  adjustments : (Double, Double, Double),
) -> CurvedRightArrowGuides {
  let w = if w > 0 && !w.is_inf() { w } else { 0.0 }
  let h = if h > 0 && !h.is_inf() { h } else { 0.0 }
  let shortest = w.min(h)
  guard shortest > 0 else {
    return {
      handles: [(w, h), (w, h), (w, h)],
      sites: [(0, h / 2), (w, h), (w, h), (w, h), (w, 0)],
      limits: (0, 0, 0),
      radius_y: 0,
      thickness: 0,
      head: 0,
      head_sine: 0,
      intersection_x: 0,
      intersection_y: 0,
    }
  }
  let pin = fn(value : Double, limit : Double) {
    if value > 0 {
      value.min(limit)
    } else {
      0.0
    }
  }
  // presetShapeDefinitions.xml, curvedRightArrow. Length guides use fractions of their axes.
  let short_x = shortest / w
  let short_y = shortest / h
  let max_a2 = 0.5 / short_y
  let a2 = pin(adjustments.1, max_a2)
  let a1 = pin(adjustments.0, a2)
  let aw = (short_y * a2).min(0.5)
  let th = (short_y * a1).min(aw)
  let ry = 0.5 - (th + aw) * 0.25
  let intersection_y = (th / (2 * ry)).min(1)
  let idx = ((1.0 - intersection_y) * (1.0 + intersection_y)).sqrt()
  let max_a3 = idx / short_x
  let head = (short_x * pin(adjustments.2, max_a3)).min(idx)
  let head_sine = ((1.0 - head) * (1.0 + head)).sqrt()
  let dy = ry * head_sine
  let dh = (aw - th) / 2
  let x1 = (1.0 - head) * w
  let y5 = (ry + dy) * h
  let y4 = (ry + dy - dh).max(0) * h
  let y8 = (ry + th + dy + dh).min(1) * h
  let y6 = (1.0 - aw / 2) * h
  let q12 = th / 2
  {
    handles: [(x1, y5), (w, y4), (x1, h)],
    sites: [(0, (ry + q12) * h), (x1, y8), (w, y6), (x1, y4), (w, q12 * h)],
    limits: (a2, max_a2, max_a3),
    radius_y: ry,
    thickness: th,
    head,
    head_sine,
    intersection_x: idx,
    intersection_y,
  }
}

///|
fn curved_right_arrow_arc(
  angle : Double,
  point : (Double, Double) -> (Double, Double),
  end : (Double, Double),
  reverse~ : Bool = false,
) -> Array[@layout.PathSegment] {
  // Draw one quadrant at a time in its unit-circle parameter space.
  let arc = custom_arc((1, 0), 1, 1, 0, angle * (10800000 / @math.PI), 1, 1)
  guard arc.get(0) is Some(Cubic(ax, ay, bx, by, _, _)) else { return [] }
  let (ax, ay) = point(ax, ay)
  let (bx, by) = point(bx, by)
  if reverse {
    [Cubic(bx, by, ax, ay, end.0, end.1)]
  } else {
    [Cubic(ax, ay, bx, by, end.0, end.1)]
  }
}

///|
fn curved_right_arrow(
  w : Double,
  h : Double,
  adjustments : (Double, Double, Double),
  full_shade~ : Bool = false,
) -> CurvedRightArrow {
  let guides = curved_right_arrow_guides(w, h, adjustments)
  let { handles, sites, radius_y: ry, thickness: th, .. } = guides
  guard ry > 0 else { return { main_path: [], shade_path: [], outline: [], } }
  let scale = fn(x : Double, y : Double) {
    (x.clamp(min=0, max=1) * w, y.clamp(min=0, max=1) * h)
  }
  // Convert DrawingML polar rays to ellipse parameters by dividing their
  // components by the radii. The guides already give these component ratios.
  let head_angle = @math.atan2(guides.head_sine, guides.head)
  let left_y = ry * h
  let head_outer = curved_right_arrow_arc(
    head_angle,
    (c, s) => scale(1.0 - c, ry * (1.0 + s)),
    handles[0],
  )
  if full_shade {
    // Left and up close the shaded band at the tail's full thickness.
    let join_x = guides.intersection_x
    let join_y = guides.intersection_y
    let join_angle = @math.atan2(join_y, join_x)
    let join = ((1.0 - join_x) * w, sites[0].1)
    let inner_tail = (ry + th) * h
    let inner_join_to_tail = curved_right_arrow_arc(
      join_angle,
      (c, s) => scale(1 - c, th + ry * (1 - s)),
      (0, inner_tail),
      reverse=true,
    )
    let head_to_join = curved_right_arrow_arc(
      head_angle - join_angle,
      (c, s) => {
        scale(1 - join_x * c + join_y * s, ry * (1 + join_y * c + join_x * s))
      },
      join,
      reverse=true,
    )
    let x = handles[0].0
    let inner_head = curved_right_arrow_arc(
      head_angle,
      (c, s) => scale(1 - c, th + ry * (1 + s)),
      (x, (th + ry * (1 + guides.head_sine)).min(1) * h),
    )
    let tail_band : Array[@layout.PathSegment] = [
      Move(0, inner_tail),
      ..curved_right_arrow_arc(
        @math.PI / 2,
        (c, s) => scale(1 - c, th + ry * (1 - s)),
        (w, th * h),
      ),
      Line(w, 0),
      ..curved_right_arrow_arc(
        @math.PI / 2,
        (c, s) => scale(1 - c, ry * (1 - s)),
        (0, left_y),
        reverse=true,
      ),
    ]
    let head : Array[@layout.PathSegment] = [
      Line(x, sites[1].1),
      Line(w, sites[2].1),
      Line(x, handles[1].1),
      Line(x, handles[0].1),
      ..head_to_join,
    ]
    return {
      main_path: [
        Move(join.0, join.1),
        ..inner_join_to_tail,
        ..inner_head,
        ..head,
        Close,
      ],
      shade_path: [..tail_band, Close],
      outline: [..tail_band, Line(0, inner_tail), ..inner_head, ..head],
    }
  }
  let head_inner = curved_right_arrow_arc(
    head_angle,
    (c, s) => scale(1.0 - c, th + ry * (1.0 + s)),
    (0, (ry + th) * h),
    reverse=true,
  )
  let x1 = handles[0].0
  let body : Array[@layout.PathSegment] = [
    Move(0, left_y),
    ..head_outer,
    Line(x1, handles[1].1),
    Line(w, sites[2].1),
    Line(x1, sites[1].1),
    Line(x1, (th + ry * (1.0 + guides.head_sine)).min(1) * h),
    ..head_inner,
  ]
  let shade_start = th * h
  let shade_to_join = curved_right_arrow_arc(
    @math.atan2(guides.intersection_x, guides.intersection_y),
    (c, s) => scale(1.0 - s, th + ry * (1.0 - c)),
    ((1.0 - guides.intersection_x) * w, sites[0].1),
  )
  let shade_to_left = curved_right_arrow_arc(
    @math.atan2(guides.intersection_y, guides.intersection_x),
    (c, s) => scale(1.0 - c, ry * (1.0 + s)),
    (0, left_y),
    reverse=true,
  )
  let left_to_top = curved_right_arrow_arc(
    @math.PI / 2,
    (c, s) => scale(1.0 - c, ry * (1.0 - s)),
    (w, 0),
  )
  {
    main_path: [..body, Close],
    shade_path: [
      Move(w, shade_start),
      ..shade_to_join,
      ..shade_to_left,
      ..left_to_top,
      Close,
    ],
    outline: [
      ..body,
      Line(0, left_y),
      ..left_to_top,
      Line(w, shade_start),
      ..shade_to_join,
    ],
  }
}

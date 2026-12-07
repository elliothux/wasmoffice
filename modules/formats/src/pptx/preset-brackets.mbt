///|
fn bracket_defaults(preset : String) -> Array[(String, Double)] {
  match preset {
    "leftBrace" | "rightBrace" => [("adj1", 8333), ("adj2", 50000)]
    "leftBracket" | "rightBracket" | "bracePair" => [("adj", 8333)]
    "bracketPair" => [("adj", 16667)]
    _ => []
  }
}

///|
// DrawingML bracket and brace presets (ONLYOFFICE SDKJS CreateGeometry).
fn bracket_geometry(
  preset : String,
  w : Double,
  h : Double,
  a : (Double, Double, Double),
  stroke~ : Bool = false,
) -> (Array[@layout.PathSegment], (Double, Double, Double, Double)) {
  let pair = preset == "bracePair" || preset == "bracketPair"
  let brace = preset == "bracePair" || preset.has_suffix("Brace")
  let right = preset.has_prefix("right")
  let center = if pair { h / 2 } else { h * a.1.clamp(min=0, max=1) }
  let limit = if pair {
    w.min(h) * (if brace { 0.25 } else { 0.5 })
  } else if brace {
    center.min(h - center) / 2
  } else {
    h / 2
  }
  let ry = (w.min(h) * a.0).clamp(min=0, max=limit)
  let rx = if pair { ry } else if brace { w / 2 } else { w }
  let stem = if brace { rx } else { 0.0 }
  let end = stem + rx
  let from_bottom : Array[@layout.PathSegment] = [
    Move(end, h),
    ..custom_arc((end, h), rx, ry, 5400000, 5400000, 1, 1),
  ]
  if ry == 0 {
    from_bottom.push(Line(stem, h))
  }
  if brace {
    from_bottom.push(Line(stem, center + ry))
    if ry > 0 {
      from_bottom.append(
        custom_arc((stem, center + ry), rx, ry, 0, -5400000, 1, 1),
      )
      from_bottom.append(
        custom_arc((0, center), rx, ry, 5400000, -5400000, 1, 1),
      )
    } else {
      from_bottom.append([Line(0, center), Line(stem, center)])
    }
  }
  from_bottom.push(Line(stem, ry))
  if ry > 0 {
    from_bottom.append(custom_arc((stem, ry), rx, ry, 10800000, 5400000, 1, 1))
  } else {
    from_bottom.push(Line(end, 0))
  }
  let inset = ry * (1 - 0.7071067811865476)
  let path = if pair {
    let other = map_preset_path(from_bottom, (x, y) => (w - x, h - y))
    if !stroke {
      other[0] = Line(w - end, 0)
      other.push(Close)
    }
    from_bottom + other
  } else {
    let path = if right {
      map_preset_path(from_bottom, (x, y) => (w - x, y))
    } else {
      from_bottom
    }
    if !stroke {
      path.push(Close)
    }
    path
  }
  let text = if pair {
    let left = stem + inset
    (left, if brace { left } else { inset }, w - left, h - inset)
  } else {
    let inner = rx * 0.7071067811865476
    if right {
      (0, inset, inner, h - inset)
    } else {
      (w - inner, inset, w, h - inset)
    }
  }
  (path, text)
}

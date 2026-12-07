///|
fn symbol_defaults(preset : String) -> Array[(String, Double)] {
  match preset {
    "mathMinus" | "mathMultiply" => [("adj1", 23520)]
    "mathDivide" => [("adj1", 23520), ("adj2", 5880), ("adj3", 11760)]
    "mathNotEqual" => [("adj1", 23520), ("adj2", 6600000), ("adj3", 11760)]
    "stripedRightArrow" => [("adj1", 50000), ("adj2", 50000)]
    _ => []
  }
}

///|
fn closed_preset(
  points : Array[(Double, Double)],
) -> Array[@layout.PathSegment] {
  let path = points.mapi((i, p) => {
    if i == 0 {
      @layout.Move(p.0, p.1)
    } else {
      @layout.Line(p.0, p.1)
    }
  })
  path.push(Close)
  path
}

///|
fn preset_rectangle(
  l : Double,
  t : Double,
  r : Double,
  b : Double,
) -> Array[@layout.PathSegment] {
  [Move(l, t), Line(r, t), Line(r, b), Line(l, b), Close]
}

///|
// Formulas from the DrawingML presets in ONLYOFFICE SDKJS CreateGeometry.
fn symbol_geometry(
  preset : String,
  w : Double,
  h : Double,
  a : (Double, Double, Double),
) -> (Array[@layout.PathSegment], (Double, Double, Double, Double)) {
  guard w > 0 && h > 0 else { return ([], (0, 0, w, h)) }
  let cx = w / 2
  let cy = h / 2
  let s = w.min(h)
  let l = cx * (1 - MathPlusSpan)
  let r = w - l
  match preset {
    "mathMultiply" => {
      let half = s * a.0.clamp(min=0, max=0.51965) / 2
      let diagonal = (w * w + h * h).sqrt()
      let dx = half * h / diagonal
      let dy = half * w / diagonal
      let xa = w * 0.240175 - dx
      let xb = xa + 2 * dx
      let yb = h * 0.240175 - dy
      let ya = yb + 2 * dy
      let yc = yb + (cx - xb) * h / w
      let xl = xa + (cy - ya) * w / h
      (
        closed_preset([
          (xa, ya),
          (xb, yb),
          (cx, yc),
          (w - xb, yb),
          (w - xa, ya),
          (w - xl, cy),
          (w - xa, h - ya),
          (w - xb, h - yb),
          (cx, h - yc),
          (xb, h - yb),
          (xa, h - ya),
          (xl, cy),
        ]),
        (xa, yb, w - xa, h - yb),
      )
    }
    "mathNotEqual" => {
      let th = h * a.0.clamp(min=0, max=0.5)
      let gap = (h * a.2).clamp(min=0, max=h - 2 * th) / 2
      let y2 = cy - gap
      let y1 = y2 - th
      let y3 = h - y2
      let y4 = h - y1
      let slope = @math.tan((a.1.clamp(min=42, max=66) - 54) * @math.PI / 108)
      let normal = (1.0 + slope * slope).sqrt()
      let half = th * normal / 2
      let base = fn(y) { cx + (cy - y) * slope }
      let xt = base(0) - half
      let shift = th / normal
      let left = if slope > 0 {
        (xt, 0.0)
      } else {
        (xt + 2 * half - shift, -shift * slope)
      }
      let right = if slope > 0 {
        (xt + shift, shift * slope)
      } else {
        (xt + 2 * half, 0.0)
      }
      (
        closed_preset([
          (l, y1),
          (base(y1) - half, y1),
          left,
          right,
          (base(y1) + half, y1),
          (r, y1),
          (r, y2),
          (base(y2) + half, y2),
          (base(y3) + half, y3),
          (r, y3),
          (r, y4),
          (base(y4) + half, y4),
          (w - right.0, h - right.1),
          (w - left.0, h - left.1),
          (base(y4) - half, y4),
          (l, y4),
          (l, y3),
          (base(y3) - half, y3),
          (base(y2) - half, y2),
          (l, y2),
        ]),
        (l, y1, r, y4),
      )
    }
    "stripedRightArrow" => {
      let head = (s * a.1).clamp(min=0, max=w * 0.84375)
      let x = w - head
      let t = cy * (1 - a.0.clamp(min=0, max=1))
      let b = h - t
      let x4 = s * 5 / 32
      (
        [
          ..preset_rectangle(0, t, s / 32, b),
          ..preset_rectangle(s / 16, t, s / 8, b),
          ..closed_preset([
            (x4, t),
            (x, t),
            (x, 0),
            (w, cy),
            (x, h),
            (x, b),
            (x4, b),
          ]),
        ],
        (x4, t, w - head * (cy - t) / cy, b),
      )
    }
    _ => {
      let divide = preset == "mathDivide"
      let thickness = if divide {
        a.0.clamp(min=0.01, max=0.36745)
      } else {
        a.0.clamp(min=0, max=1)
      }
      let t = cy * (1 - thickness)
      let b = h - t
      let path = preset_rectangle(l, t, r, b)
      if divide {
        let max_radius = ((MathPlusSpan - thickness) / 4).min(0.36745 * w / h)
        let radius = a.2.clamp(min=0.01, max=max_radius)
        let gap = a.1.clamp(min=0, max=MathPlusSpan - 4 * radius - thickness)
        let dot = @layout.basic_shape_path(
          "ellipse",
          2 * h * radius,
          2 * h * radius,
        )
        path.append(
          map_preset_path(dot, (x, y) => {
            (x + cx - h * radius, y + t - h * (gap + 2 * radius))
          }),
        )
        path.append(
          map_preset_path(dot, (x, y) => (x + cx - h * radius, y + b + h * gap)),
        )
      }
      (path, (l, t, r, b))
    }
  }
}

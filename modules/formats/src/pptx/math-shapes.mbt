///|
const MathPlusSpan : Double = 0.7349

///|
const MathEqualThicknessMax : Double = 0.36745

///|
fn math_symbol_shape(preset : String) -> Bool {
  preset == "mathPlus" || preset == "mathEqual"
}

///|
fn math_equal_adjustments(
  adjustments : (Double, Double, Double),
) -> (Double, Double, Double) {
  let thickness = adjustments.0.clamp(min=0, max=MathEqualThicknessMax)
  // mAdj2 is an integer in DrawingML guide units.
  let gap_limit = (100000L - 2L * adjustment_units(thickness)).to_double() /
    100000
  (thickness, adjustments.1.clamp(min=0, max=gap_limit), gap_limit)
}

///|
priv struct MathSymbolGuides {
  left : Double
  right : Double
  y1 : Double
  y2 : Double
  y3 : Double
  y4 : Double
  half_stem : Double
}

///|
fn math_symbol_guides(
  preset : String,
  w : Double,
  h : Double,
  adjustments : (Double, Double, Double),
) -> MathSymbolGuides {
  // The preset XML and ONLYOFFICE CreateGeometry use the full axes for the
  // outer spans. The plus stem alone uses the shortest side.
  let hc = w / 2
  let vc = h / 2
  let dx = hc * MathPlusSpan
  let left = hc - dx
  let right = hc + dx
  if preset == "mathPlus" {
    let dy = vc * MathPlusSpan
    let half_stem = w.min(h) * adjustments.0.clamp(min=0, max=MathPlusSpan) / 2
    {
      left,
      right,
      y1: vc - dy,
      y2: vc - half_stem,
      y3: vc + half_stem,
      y4: vc + dy,
      half_stem,
    }
  } else {
    let (thickness, gap, limit) = math_equal_adjustments(adjustments)
    let half_gap = vc * gap
    let y2 = vc - half_gap
    let y3 = vc + half_gap
    {
      left,
      right,
      y1: if gap == limit {
        0.0
      } else {
        y2 - h * thickness
      },
      y2,
      y3,
      y4: if gap == limit {
        h
      } else {
        y3 + h * thickness
      },
      half_stem: 0.0,
    }
  }
}

///|
fn math_symbol_path(
  preset : String,
  w : Double,
  h : Double,
  adjustments : (Double, Double, Double),
) -> Array[@layout.PathSegment] {
  let g = math_symbol_guides(preset, w, h, adjustments)
  if preset == "mathPlus" {
    let x2 = w / 2 - g.half_stem
    let x3 = w / 2 + g.half_stem
    [
      Move(g.left, g.y2),
      Line(x2, g.y2),
      Line(x2, g.y1),
      Line(x3, g.y1),
      Line(x3, g.y2),
      Line(g.right, g.y2),
      Line(g.right, g.y3),
      Line(x3, g.y3),
      Line(x3, g.y4),
      Line(x2, g.y4),
      Line(x2, g.y3),
      Line(g.left, g.y3),
      Close,
    ]
  } else {
    [
      Move(g.left, g.y1),
      Line(g.right, g.y1),
      Line(g.right, g.y2),
      Line(g.left, g.y2),
      Close,
      Move(g.left, g.y3),
      Line(g.right, g.y3),
      Line(g.right, g.y4),
      Line(g.left, g.y4),
      Close,
    ]
  }
}

///|
fn math_symbol_sites(
  preset : String,
  w : Double,
  h : Double,
  adjustments : (Double, Double, Double),
) -> Array[(Double, Double)] {
  let g = math_symbol_guides(preset, w, h, adjustments)
  let hc = w / 2
  if preset == "mathPlus" {
    [(g.right, h / 2), (hc, g.y4), (g.left, h / 2), (hc, g.y1)]
  } else {
    let upper = (g.y1 + g.y2) / 2
    let lower = (g.y3 + g.y4) / 2
    [
      (g.right, upper),
      (g.right, lower),
      (hc, g.y4),
      (g.left, upper),
      (g.left, lower),
      (hc, g.y1),
    ]
  }
}

///|
fn math_equal_thickness_at(
  height : Double,
  raw_gap : Double,
  thickness : Double,
  y : Double,
) -> Double {
  let plateau = (1.0 - raw_gap.clamp(min=0, max=1)) / 2
  if plateau == 0 {
    // The upper edge stays at zero throughout the guide's range.
    return thickness
  }
  // Once the gap is pinned, all thicknesses on the plateau share y1 = 0.
  // Choose the closest thickness to the starting value on that interval.
  (if y <= 0 { plateau.max(thickness) } else { plateau - y / height }).clamp(
    min=0,
    max=MathEqualThicknessMax,
  )
}

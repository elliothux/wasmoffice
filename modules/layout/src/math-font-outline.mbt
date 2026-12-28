///|
fn TextProbe::math_delimiter(
  self : TextProbe,
  index : Int32,
  character : String,
  target : Double,
  style : TextStyle,
  budget : Ref[Int32],
) -> MathBox raise @failure.Failure {
  if character.is_empty() {
    return { width: 0, height: 0, ascent: 0, primitives: [], textAscent: None, }
  }
  let font = self.fonts[index]
  guard font.font.glyph_for_codepoint(
      character.iter().next().unwrap().to_int().reinterpret_as_uint(),
    )
    is Ok(Some(glyph)) else {
    @failure.reject("missing-font", "Missing delimiter glyph")
  }
  let scale = style.size / font.upem.to_double()
  guard font.font.glyph_bounds(glyph) is Ok(Some(bounds)) else {
    @failure.reject("malformed-font", "Missing delimiter glyph bounds")
  }
  let positions = if (bounds.y_max - bounds.y_min).to_double() * scale >= target {
    [(glyph, 0.0)]
  } else {
    self.math_variant(index, glyph, target / scale)
  }
  let path : Array[PathSegment] = []
  let mut left = 0.0
  let mut right = 0.0
  let mut bottom = 0.0
  let mut top = 0.0
  for (glyph, offset) in positions {
    guard font.font.glyph_bounds(glyph) is Ok(Some(bounds)) &&
      font.font.glyph_h_advance(glyph) is Ok(advance) else {
      @failure.reject("malformed-font", "Invalid delimiter part metrics")
    }
    left = left.min(bounds.x_min.to_double() * scale)
    right = right.max(bounds.x_max.max(advance).to_double() * scale)
    bottom = bottom.min((offset + bounds.y_min.to_double()) * scale)
    top = top.max((offset + bounds.y_max.to_double()) * scale)
    let append = segment => {
      budget.val += 1
      if path.length() < 8192 && budget.val <= 65536 {
        path.push(segment)
      }
    }
    let current : Ref[(Double, Double)] = Ref((0.0, 0.0))
    let callbacks : OutlinePenCallbacks = {
      move_to: (x, y) => {
        current.val = (x, y)
        append(Move(x * scale, -(y + offset) * scale))
      },
      line_to: (x, y) => {
        current.val = (x, y)
        append(Line(x * scale, -(y + offset) * scale))
      },
      quad_to: (a, b, x, y) => {
        let (p, q) = current.val
        current.val = (x, y)
        append(
          Cubic(
            (p + 2.0 * a) / 3 * scale,
            -((q + 2.0 * b) / 3 + offset) * scale,
            (x + 2.0 * a) / 3 * scale,
            -((y + 2.0 * b) / 3 + offset) * scale,
            x * scale,
            -(y + offset) * scale,
          ),
        )
      },
      curve_to: (x1, y1, x2, y2, x, y) => {
        current.val = (x, y)
        append(
          Cubic(
            x1 * scale,
            -(y1 + offset) * scale,
            x2 * scale,
            -(y2 + offset) * scale,
            x * scale,
            -(y + offset) * scale,
          ),
        )
      },
      close: () => append(Close),
    }
    guard draw_font_glyph_outline(font, glyph, callbacks) is Ok(true) else {
      @failure.reject("malformed-font", "Invalid delimiter glyph outline")
    }
    guard path.length() < 8192 && budget.val <= 65536 else {
      @failure.reject(
        "limit-exceeded", "Delimiter outline exceeds mathematical path budget",
      )
    }
  }
  let primitives : Array[PositionedPrimitive] = [
    Transform({ a: 1, b: 0, c: 0, d: 1, e: -left, f: top, }),
    Path(path, style.color, "", 0, {
      evenOdd: false,
      fillAlpha: 1,
      strokeAlpha: 1,
      dash: [],
      cap: 0,
      join: 0,
      miter: 10,
    }),
    Restore,
  ]
  {
    width: right - left,
    height: top - bottom,
    ascent: top,
    primitives,
    textAscent: None,
  }
}

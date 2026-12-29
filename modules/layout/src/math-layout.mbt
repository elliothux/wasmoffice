///|
priv struct MathBox {
  width : Double
  height : Double
  ascent : Double
  primitives : Array[PositionedPrimitive]
  textAscent : Double?
}

///|
fn MathBox::place(
  self : MathBox,
  into : Array[PositionedPrimitive],
  x : Double,
  y : Double,
) -> Unit {
  into.push(Transform({ a: 1, b: 0, c: 0, d: 1, e: x, f: y, }))
  into.append(self.primitives)
  into.push(Restore)
}

///|
fn MathExpression::measure(
  self : MathExpression,
  style : TextStyle,
  probe : TextProbe,
  paths : Ref[Int32],
  display~ : Bool = false,
) -> MathBox raise @failure.Failure {
  let box = match self {
    EquationArray(base, rows) =>
      measure_math_equation_array(base, rows, style, probe, paths, display~)
    Matrix(base, columns, rows) =>
      measure_math_matrix(
        base,
        columns,
        rows.map(row => {
          row.map(value => {
            value.map(value => value.measure(style, probe, paths, display~))
          })
        }),
        style,
        probe,
        paths,
      )
    Nary(operator, location, lower, upper, body) => {
      let sign = probe.math_nary_sign(operator, style, paths, display~)
      let argument = { ..style, size: style.size * 0.76, }
      let lower = lower.map(value => value.measure(argument, probe, paths))
      let upper = upper.map(value => value.measure(argument, probe, paths))
      let operator = if lower is None && upper is None {
        sign
      } else if display && location == "undOvr" {
        measure_math_limits(sign, lower, upper, style.size)
      } else {
        measure_math_scripts(sign, lower, upper, style, probe)
      }
      measure_math_nary(
        operator,
        body.measure(style, probe, paths, display~),
        style.size,
      )
    }
    Delimited(open, close, separator, arguments) =>
      measure_math_delimited(
        open,
        close,
        separator,
        arguments.map(value => value.measure(style, probe, paths, display~)),
        style,
        probe,
        paths,
      )
    Text(text) => {
      let block = probe.text_block(text, style, 14400, false)
      let (ascent, _) = probe.line_metrics(
        probe.math_font_index(style),
        style.size,
        leading=style.fontLeading,
      )
      {
        width: block.widths[0],
        height: block.height,
        ascent,
        primitives: block.lines[0],
        textAscent: Some(ascent),
      }
    }
    Row(children) => {
      let boxes = children.map(child => {
        child.measure(style, probe, paths, display~)
      })
      let ascent = boxes.fold(init=0.0, (value, box) => value.max(box.ascent))
      let descent = boxes.fold(init=0.0, (value, box) => {
        value.max(box.height - box.ascent)
      })
      let mut width = 0.0
      let primitives : Array[PositionedPrimitive] = []
      for box in boxes {
        box.place(primitives, width, ascent - box.ascent)
        width += box.width
      }
      {
        width,
        height: ascent + descent,
        ascent,
        primitives,
        textAscent: boxes.last().bind(box => box.textAscent),
      }
    }
    Fraction(num, den) => {
      let argument = { ..style, size: style.size * 0.76, }
      measure_math_fraction(
        num.measure(argument, probe, paths),
        den.measure(argument, probe, paths),
        argument,
        probe,
      )
    }
    Scripts(base, sub, sup) => {
      let argument = { ..style, size: style.size * 0.76, }
      measure_math_scripts(
        base.measure(style, probe, paths, display~),
        sub.map(value => value.measure(argument, probe, paths)),
        sup.map(value => value.measure(argument, probe, paths)),
        style,
        probe,
      )
    }
    Root(degree, radicand) => {
      let index_style = { ..style, size: style.size * 0.6498, }
      measure_math_root(
        degree.map(value => value.measure(index_style, probe, paths)),
        radicand.measure(style, probe, paths, display~),
        style,
        probe,
      )
    }
  }
  guard [box.width, box.height, box.ascent].all(value => {
      !value.is_nan() && !value.is_inf() && value >= 0 && value <= 14400
    }) &&
    box.width > 0 &&
    box.height > 0 &&
    box.ascent <= box.height else {
    @failure.reject(
      "limit-exceeded", "Mathematical expression exceeds drawing dimensions",
    )
  }
  box
}

///|
fn MathFormula::prepare(
  self : MathFormula,
  probe : TextProbe,
) -> DrawingFrame raise @failure.Failure {
  self.validate()
  let box = self.expression.measure(
    self.style,
    probe,
    Ref(0),
    display=self.display,
  )
  {
    width: box.width,
    height: box.height,
    effectExtent: (0, 0, 0, 0),
    anchor: None,
    content: Math({ ..self, ascent: box.ascent, primitives: box.primitives, }),
  }
}

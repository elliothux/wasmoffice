///|
pub fn drawingml_geometry_variables(
  width : Double,
  height : Double,
) -> Map[String, Double] {
  let short = width.min(height)
  let variables : Map[String, Double] = {
    "w": width,
    "h": height,
    "l": 0,
    "t": 0,
    "r": width,
    "b": height,
    "hc": width / 2,
    "vc": height / 2,
    "ss": short,
    "ls": width.max(height),
    "cd": 21600000,
    "cd2": 10800000,
    "cd3": 7200000,
    "cd4": 5400000,
    "cd8": 2700000,
    "3cd4": 16200000,
    "3cd8": 8100000,
    "5cd8": 13500000,
    "7cd8": 18900000,
  }
  for divisor in [2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24, 32] {
    let d = divisor.to_double()
    variables["wd\{divisor}"] = width / d
    variables["hd\{divisor}"] = height / d
    variables["ssd\{divisor}"] = short / d
  }
  variables
}

///|
pub fn drawingml_guide_value(
  expression : String,
  guides : Map[String, Double],
) -> Double raise @failure.Failure {
  if guides.get(expression) is Some(value) {
    return value
  }
  let value = @string.parse_int64(expression) catch {
    _ =>
      @failure.reject(
        "unsupported-geometry",
        "Unknown geometry guide: " + expression,
      )
  }
  guard value >= -2147483648L && value <= 2147483647L else {
    @failure.reject(
      "limit-exceeded", "Geometry literal exceeds its signed 32-bit range",
    )
  }
  value.to_double()
}

///|
pub fn drawingml_guide_formula(
  formula : String,
  guides : Map[String, Double],
  preset~ : Bool = false,
) -> Double raise @failure.Failure {
  let raw = formula.split(" ").filter(part => !part.is_empty()).to_array()
  // The standard circular-arrow tables include a trailing zero after a three-operand guide.
  let args = if preset && raw is ["+-", _, _, _, "0"] {
    raw[:4]
  } else {
    raw[:]
  }
  let resolve = (arg : StringView) => {
    drawingml_guide_value(arg.to_owned(), guides)
  }
  let radians = @math.PI / 10800000
  let value = match args {
    ["val", x] => resolve(x)
    ["abs", x] => resolve(x).abs()
    ["sqrt", x] => resolve(x).sqrt()
    ["max", x, y] => resolve(x).max(resolve(y))
    ["min", x, y] => resolve(x).min(resolve(y))
    ["at2", x, y] => @math.atan2(resolve(y), resolve(x)) / radians
    ["cos", x, y] => resolve(x) * @math.cos(resolve(y) * radians)
    ["sin", x, y] => resolve(x) * @math.sin(resolve(y) * radians)
    ["tan", x, y] => resolve(x) * @math.tan(resolve(y) * radians)
    ["cat2", x, y, z] =>
      resolve(x) * @math.cos(@math.atan2(resolve(z), resolve(y)))
    ["sat2", x, y, z] =>
      resolve(x) * @math.sin(@math.atan2(resolve(z), resolve(y)))
    ["+-", x, y, z] => resolve(x) + resolve(y) - resolve(z)
    ["*/" | "+/" as op, x, y, z] => {
      let a = resolve(x)
      let b = resolve(y)
      let divisor = resolve(z)
      if preset && divisor == 0 {
        // Several standard guides have redundant branches at a handle's limit.
        0
      } else {
        guard divisor != 0 else {
          @failure.reject(
            "unsupported-geometry", "Geometry guide divides by zero",
          )
        }
        (if op == "*/" { a * b } else { a + b }) / divisor
      }
    }
    ["?:", x, y, z] => {
      let a = resolve(x)
      let b = resolve(y)
      let c = resolve(z)
      if a > 0 {
        b
      } else {
        c
      }
    }
    ["mod", x, y, z] => {
      let a = resolve(x)
      let b = resolve(y)
      let c = resolve(z)
      (a * a + b * b + c * c).sqrt()
    }
    ["pin", x, y, z] => {
      let low = resolve(x)
      let v = resolve(y)
      let high = resolve(z)
      if v < low {
        low
      } else {
        v.min(high)
      }
    }
    _ =>
      @failure.reject(
        "unsupported-geometry",
        "Unknown geometry guide formula: " + formula,
      )
  }
  guard !value.is_nan() && !value.is_inf() && value.abs() <= 1.0e15 else {
    @failure.reject("limit-exceeded", "Geometry guide value exceeds budget")
  }
  value
}

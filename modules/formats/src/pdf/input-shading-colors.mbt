///|
const PdfShadingStopCount : Int32 = 128

///|
fn pdf_shading_color_stops(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  domain : (Double, Double),
  space : InputColorSpace,
) -> Array[(Double, String)] raise {
  let source = get(document, object, "Function")
  let single = match source {
    PdfArray([value]) => resolve(document, value)
    _ => source
  }
  let legacy = !(source is PdfArray(values) && values.length() != 1) &&
    space is (GrayColor | RgbColor | IccColor(_)) &&
    get(document, single, "FunctionType") != @syntax.PdfInteger(4)
  if legacy {
    try {
      let (_, prepared) = shading_function_work(document, single, 0)
      let function = document.parse_function(prepared)
      let knots = shading_function_points(function, space.components())
      return shading_color_points(
        [
          (domain.0, function.eval([domain.0])),
          ..knots.filter(p => p.0 >= domain.0 && p.0 <= domain.1),
          (domain.1, function.eval([domain.1])),
        ],
        space,
      )
    } catch {
      @failure.Failure(code="unsupported-pdf", ..) => ()
      error => raise error
    }
  }
  let function = pdf_shading_function(document, object, 1, space.components())
  let points = adaptive_shading_colors(domain, value => {
    packed_pdf_color(space, function([value]))
  })
  points.map(p => (p.0, p.1.to_string(radix=16).pad_start(6, '0')))
}

///|
fn adaptive_shading_colors(
  domain : (Double, Double),
  evaluate : (Double) -> Int32 raise,
) -> Array[(Double, Int32)] raise {
  let points = [(domain.0, evaluate(domain.0))]
  fn subdivide(
    a : Double,
    ca : Int32,
    b : Double,
    cb : Int32,
    depth : Int32,
  ) -> Unit raise {
    let probes = [0.25, 0.5, 0.75].map(t => evaluate(a + t * (b - a)))
    let curved = probes
      .mapi((i, color) => {
        [16, 8, 0].any(shift => {
          let first = ((ca >> shift) & 255).to_double()
          let last = ((cb >> shift) & 255).to_double()
          let expected = first + (last - first) * (i + 1).to_double() / 4.0
          (((color >> shift) & 255).to_double() - expected).abs() > 1.0
        })
      })
      .any(value => value)
    if curved && depth < 12 {
      let middle = (a + b) / 2.0
      subdivide(a, ca, middle, probes[1], depth + 1)
      subdivide(middle, probes[1], b, cb, depth + 1)
    } else {
      guard points.length() < PdfShadingStopCount else {
        @failure.reject(
          "limit-exceeded", "PDF adaptive shading stops exceed budget",
        )
      }
      points.push((b, cb))
    }
  }
  for i in 1..<=8 {
    let (a, ca) = points.last().unwrap()
    let b = domain.0 + (domain.1 - domain.0) * i.to_double() / 8.0
    subdivide(a, ca, b, evaluate(b), 0)
  }
  points
}

///|
fn shading_color_points(
  points : Array[(Double, Array[Double])],
  space : InputColorSpace,
) -> Array[(Double, String)] raise {
  if !(space is IccColor(_)) && points.length() <= PdfShadingStopCount {
    return points.map(p => (p.0, space.color(p.1)))
  }
  let samples : Array[(Double, String)] = []
  let mut previous : Array[Double] = []
  let mut color = ""
  fn append(position : Double, values : Array[Double]) -> Unit raise {
    @pdfcore.sdk_check(1)
    if values != previous {
      @pdfcore.sdk_check(16)
      color = space.color(values)
      previous = values
    }
    let point = (position, color)
    let length = samples.length()
    if length >= 2 &&
      samples[length - 1].1 == color &&
      samples[length - 2].1 == color {
      samples[length - 1] = point
    } else {
      samples.push(point)
    }
    guard samples.length() <= 8192 else {
      @failure.reject(
        "limit-exceeded", "PDF shading color samples exceed budget",
      )
    }
  }
  for i, point in points {
    if i > 0 && space is IccColor(_) {
      let before = points[i - 1]
      let steps = point.1
        .mapi((c, value) => (value - before.1[c]).abs())
        .fold(init=0.0, (a, b) => a.max(b)) *
        256
      for step in 1..<steps.ceil().to_int() {
        let t = step.to_double() / steps.ceil()
        append(
          before.0 + (point.0 - before.0) * t,
          point.1.mapi((c, value) => before.1[c] + (value - before.1[c]) * t),
        )
      }
    }
    append(point.0, point.1)
  }
  let colors = samples.map(p => @string.parse_int(p.1, radix=16))
  let result : Array[(Double, String)] = []
  fn reduce(first : Int32, last : Int32, depth : Int32) -> Unit raise {
    guard depth < 32 else {
      @failure.reject(
        "limit-exceeded", "PDF shading subdivision exceeds budget",
      )
    }
    @pdfcore.sdk_check(last - first + 1)
    let left = samples[first].0
    let span = samples[last].0 - left
    let mut split = first
    let mut error = 1.0
    for i in (first + 1)..<last {
      let t = if span == 0 { 0.0 } else { (samples[i].0 - left) / span }
      for shift in [16, 8, 0] {
        let a = ((colors[first] >> shift) & 255).to_double()
        let b = ((colors[last] >> shift) & 255).to_double()
        let delta = (((colors[i] >> shift) & 255).to_double() -
        (a + (b - a) * t)).abs()
        if delta > error {
          error = delta
          split = i
        }
      }
    }
    if split != first {
      reduce(first, split, depth + 1)
      reduce(split, last, depth + 1)
    } else {
      result.push(samples[first])
      guard result.length() < PdfShadingStopCount else {
        @failure.reject("limit-exceeded", "PDF shading stops exceed budget")
      }
    }
  }
  reduce(0, samples.length() - 1, 0)
  result.push(samples.last().unwrap())
  result
}

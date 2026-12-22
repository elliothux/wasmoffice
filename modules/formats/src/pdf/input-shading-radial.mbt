///|
fn radial_parameter(
  circles : Array[Double],
  x : Double,
  y : Double,
  first : Bool,
  last : Bool,
) -> Double? {
  let dx = circles[3] - circles[0]
  let dy = circles[4] - circles[1]
  let dr = circles[5] - circles[2]
  let px = x - circles[0]
  let py = y - circles[1]
  let r = circles[2]
  let a = dx * dx + dy * dy - dr * dr
  let b = -2.0 * (px * dx + py * dy + r * dr)
  let c = px * px + py * py - r * r
  let roots = if a.abs() <= 1.0e-12 * (dx * dx + dy * dy + dr * dr) {
    if b == 0 {
      []
    } else {
      [-c / b]
    }
  } else {
    let square = b * b - 4.0 * a * c
    if square < 0 {
      []
    } else {
      let s = square.sqrt()
      let q = -(b + (if b < 0 { -s } else { s })) / 2
      if q == 0 {
        [-b / (2 * a)]
      } else {
        [q / a, c / q]
      }
    }
  }
  let mut chosen : Double? = None
  for value in roots {
    if r + value * dr >= 0 &&
      (value >= 0 || first) &&
      (value <= 1 || last) &&
      (chosen is None || value > chosen.unwrap()) {
      chosen = Some(value)
    }
  }
  chosen.map(value => value.max(0).min(1))
}

///|
fn ContentContext::general_radial_shading(
  self : ContentContext,
  object : @syntax.PdfObject,
  space : InputColorSpace,
  state : GraphicsState,
  circles : Array[Double],
  domain : (Double, Double),
  first : Bool,
  last : Bool,
) -> Unit raise {
  let document = self.session.document
  let bbox = pdf_shading_bbox(document, object)
  guard shading_raster(self.page, state.matrix, bbox) is Some(raster) else {
    return
  }
  self.reserve_image_bytes(
    raster.width.to_int64() * raster.height.to_int64() * 4L,
  )
  let transform = state.matrix.inverse()
  let function = pdf_shading_function(document, object, 1, space.components())
  let ramp = Array::makei(1025, i => {
    let t = i.to_double() / 1024
    packed_pdf_color(space, function([domain.0 + (domain.1 - domain.0) * t]))
  })
  let bytes = raster.sample((x, y) => {
    let (x, y) = transform.point(x, y)
    if inside_shading_bbox(bbox, x, y) {
      radial_parameter(circles, x, y, first, last).map(t => {
        ramp[(t * 1024).round().to_int()]
      })
    } else {
      None
    }
  })
  self.paint_shading_raster(raster, bytes, state)
}

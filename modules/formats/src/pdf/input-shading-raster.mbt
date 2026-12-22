///|
priv struct ShadingRaster {
  left : Double
  top : Double
  step : Double
  width : Int32
  height : Int32
}

///|
fn shading_raster(
  page : SourcePage,
  transform : @layout.Matrix,
  bounds : (Double, Double, Double, Double)?,
) -> ShadingRaster? {
  let (left, top, right, bottom) = if bounds is Some((left, top, right, bottom)) {
    let points = [(left, top), (left, bottom), (right, top), (right, bottom)].map(p => {
        transform.point(p.0, p.1)
      },
    )
    (
      points.fold(init=page.width, (v, p) => v.min(p.0)).max(0.0),
      points.fold(init=page.height, (v, p) => v.min(p.1)).max(0.0),
      points.fold(init=0.0, (v, p) => v.max(p.0)).min(page.width),
      points.fold(init=0.0, (v, p) => v.max(p.1)).min(page.height),
    )
  } else {
    (0.0, 0.0, page.width, page.height)
  }
  let (left, top, right, bottom) = (
    left.floor(),
    top.floor(),
    right.ceil(),
    bottom.ceil(),
  )
  guard right > left && bottom > top else { return None }
  let width = right - left
  let height = bottom - top
  let step = 1.0
    .max(width.max(height) / 768)
    .max((width * height / 262144).sqrt())
  Some({
    left,
    top,
    step,
    width: (width / step).ceil().to_int(),
    height: (height / step).ceil().to_int(),
  })
}

///|
fn ContentContext::paint_shading_raster(
  self : ContentContext,
  raster : ShadingRaster,
  bytes : Bytes,
  state : GraphicsState,
) -> Unit raise {
  @pdfcore.sdk_check(bytes.length() / 4)
  let digest = StringBuilder()
  digest <+ "pdf-shading:\{raster.width}:\{raster.height}:"
  for byte in @crypto.sha256(bytes) {
    digest.write_string(byte.to_int().to_string(radix=16).pad_start(2, '0'))
  }
  let key = digest.to_string()
  if !self.imageKeys.contains(key) {
    self.images.add(key, raster.width, raster.height, bytes)
    self.imageKeys.push(key)
  } else {
    self.decoded_image_bytes -= raster.width.to_int64() *
      raster.height.to_int64() *
      4L
  }
  self.commands.push(@layout.Style(state.style))
  self.commands.push(
    @layout.Image(
      {
        key,
        x: raster.left,
        y: raster.top,
        width: raster.width.to_double() * raster.step,
        height: raster.height.to_double() * raster.step,
        interpolate: Some(true),
      },
      crop=None,
      preserve_pixels=false,
    ),
  )
}

///|
fn ShadingRaster::sample(
  self : ShadingRaster,
  color : (Double, Double) -> Int32? raise,
) -> Bytes raise {
  let pixels = self.width * self.height
  @pdfcore.sdk_decoded(pixels * 4)
  @pdfcore.sdk_check(pixels)
  let mut pixel : Int32? = None
  Bytes::makei(pixels * 4, i => {
    let channel = i % 4
    if channel == 0 {
      let index = i / 4
      let x = self.left + ((index % self.width).to_double() + 0.5) * self.step
      let y = self.top + ((index / self.width).to_double() + 0.5) * self.step
      pixel = color(x, y)
    }
    match pixel {
      Some(_) if channel == 3 => b'\xff'
      Some(rgb) => (rgb >> (16 - channel * 8)).to_byte()
      None => 0
    }
  })
}

///|
fn pdf_shading_bbox(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
) -> (Double, Double, Double, Double)? raise {
  match get(document, object, "BBox") {
    PdfNull => None
    value => Some(rectangle(value))
  }
}

///|
fn inside_shading_bbox(
  bbox : (Double, Double, Double, Double)?,
  x : Double,
  y : Double,
) -> Bool {
  bbox is None ||
  (
    bbox is Some((left, top, right, bottom)) &&
    x >= left &&
    x <= right &&
    y >= top &&
    y <= bottom
  )
}

///|
fn pdf_shading_function(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  inputs : Int32,
  outputs : Int32,
) -> PdfFunctionEvaluation raise {
  let function = get(document, object, "Function")
  if function is PdfArray(children) {
    guard children.length() == outputs else {
      @failure.reject(
        "invalid-pdf", "PDF shading functions do not match color space",
      )
    }
    let functions = children.map(child => {
      pdf_input_function(document, child, inputs, 1)
    })
    return values => functions.map(function => function.eval(values)[0])
  }
  let function = pdf_input_function(document, function, inputs, outputs)
  values => function.eval(values)
}

///|
fn ContentContext::function_shading(
  self : ContentContext,
  object : @syntax.PdfObject,
  space : InputColorSpace,
  state : GraphicsState,
) -> Unit raise {
  let document = self.session.document
  let domain = pdf_function_numbers(
    document,
    object,
    "Domain",
    4,
    fallback=Some([0, 1, 0, 1]),
  )
  guard pdf_function_pairs(domain, true) else {
    @failure.reject("invalid-pdf", "Unordered PDF function shading domain")
  }
  let function = pdf_shading_function(document, object, 2, space.components())
  let transform = state.matrix.then(
    pdf_object_matrix(get(document, object, "Matrix")),
  )
  let bounds = (domain[0], domain[2], domain[1], domain[3])
  guard shading_raster(self.page, transform, Some(bounds)) is Some(raster) else {
    return
  }
  self.reserve_image_bytes(
    raster.width.to_int64() * raster.height.to_int64() * 4L,
  )
  let inverse = transform.inverse()
  let bbox = pdf_shading_bbox(document, object)
  let bbox_inverse = state.matrix.inverse()
  let bytes = raster.sample((x, y) => {
    let (bx, by) = bbox_inverse.point(x, y)
    if !inside_shading_bbox(bbox, bx, by) {
      return None
    }
    let (x, y) = inverse.point(x, y)
    if inside_shading_bbox(Some(bounds), x, y) {
      Some(packed_pdf_color(space, function([x, y])))
    } else {
      None
    }
  })
  self.paint_shading_raster(raster, bytes, state)
}

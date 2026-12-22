///|
priv struct PdfMeshReader {
  bytes : Bytes
  mut offset : Int32
  coord_bits : Int32
  color_bits : Int32
  flag_bits : Int32
  decode : Array[Double]
  transform : @layout.Matrix
}

///|
priv struct PdfMeshVertex {
  x : Double
  y : Double
  samples : Array[Double]
}

///|
priv struct PdfMeshTriangle(PdfMeshVertex, PdfMeshVertex, PdfMeshVertex)

///|
fn PdfMeshReader::read(self : PdfMeshReader, width : Int32) -> Int32 raise {
  guard self.offset <= self.bytes.length() * 8 - width else {
    @failure.reject("invalid-pdf", "Truncated PDF shading mesh")
  }
  let value = pdf_packed_value(self.bytes, self.offset, width)
  self.offset += width
  value.to_int()
}

///|
fn PdfMeshReader::number(
  self : PdfMeshReader,
  width : Int32,
  index : Int32,
) -> Double raise {
  let fraction = self.read(width).reinterpret_as_uint().to_double() /
    ((1L << width) - 1).to_double()
  let a = self.decode[index]
  a + fraction * (self.decode[index + 1] - a)
}

///|
fn PdfMeshReader::point(self : PdfMeshReader) -> (Double, Double) raise {
  @pdfcore.sdk_check(1)
  let x = self.number(self.coord_bits, 0)
  let y = self.number(self.coord_bits, 2)
  checked_point(self.transform, x, y)
}

///|
fn PdfMeshReader::samples(self : PdfMeshReader) -> Array[Double] raise {
  let count = (self.decode.length() - 4) / 2
  @pdfcore.sdk_check(count)
  Array::makei(count, i => self.number(self.color_bits, 4 + i * 2))
}

///|
fn PdfMeshReader::vertex(self : PdfMeshReader) -> PdfMeshVertex raise {
  let (x, y) = self.point()
  let samples = self.samples()
  self.offset = (self.offset + 7) & -8
  { x, y, samples, }
}

///|
fn PdfMeshReader::free_triangles(
  self : PdfMeshReader,
) -> Array[PdfMeshTriangle] raise {
  let triangles : Array[PdfMeshTriangle] = []
  while self.offset < self.bytes.length() * 8 {
    guard triangles.length() < 16384 else {
      @failure.reject(
        "limit-exceeded", "PDF mesh triangle count exceeds budget",
      )
    }
    let flag = self.read(self.flag_bits)
    let point = self.vertex()
    match (flag, triangles.last()) {
      (0, _) => {
        ignore(self.read(self.flag_bits))
        let second = self.vertex()
        ignore(self.read(self.flag_bits))
        triangles.push(PdfMeshTriangle(point, second, self.vertex()))
      }
      (1, Some(PdfMeshTriangle(_, b, c))) =>
        triangles.push(PdfMeshTriangle(b, c, point))
      (2, Some(PdfMeshTriangle(a, _, c))) =>
        triangles.push(PdfMeshTriangle(a, c, point))
      _ =>
        @failure.reject(
          "invalid-pdf", "Invalid PDF free mesh continuation flag",
        )
    }
  }
  triangles
}

///|
fn PdfMeshReader::lattice_triangles(
  self : PdfMeshReader,
  columns : Int32,
) -> Array[PdfMeshTriangle] raise {
  guard columns >= 2 && columns <= 1024 else {
    @failure.reject("invalid-pdf", "Invalid PDF lattice mesh row width")
  }
  let triangles : Array[PdfMeshTriangle] = []
  let mut prior : Array[PdfMeshVertex] = []
  while self.offset < self.bytes.length() * 8 {
    let row = Array::makei(columns, _ => self.vertex())
    if !prior.is_empty() {
      guard triangles.length() + (columns - 1) * 2 <= 16384 else {
        @failure.reject(
          "limit-exceeded", "PDF mesh triangle count exceeds budget",
        )
      }
      for i in 0..<(columns - 1) {
        triangles.push(PdfMeshTriangle(prior[i], row[i], prior[i + 1]))
        triangles.push(PdfMeshTriangle(row[i], prior[i + 1], row[i + 1]))
      }
    }
    prior = row
  }
  triangles
}

///|
fn ContentContext::mesh_shading(
  self : ContentContext,
  object : @syntax.PdfObject,
  kind : Int32,
  space : InputColorSpace,
  state : GraphicsState,
) -> Unit raise {
  let document = self.session.document
  let coord_bits = integer(get(document, object, "BitsPerCoordinate"))
  let color_bits = integer(get(document, object, "BitsPerComponent"))
  let flag_bits = if kind == 5 {
    0
  } else {
    integer(get(document, object, "BitsPerFlag"))
  }
  guard [1, 2, 4, 8, 12, 16, 24, 32].contains(coord_bits) &&
    [1, 2, 4, 8, 12, 16].contains(color_bits) &&
    (kind == 5 || [2, 4, 8].contains(flag_bits)) else {
    @failure.reject("invalid-pdf", "Invalid PDF mesh field widths")
  }
  let function = get(document, object, "Function") != @syntax.PdfNull
  let components = if function { 1 } else { space.components() }
  let decode = pdf_function_numbers(
    document,
    object,
    "Decode",
    4 + components * 2,
  )
  let bbox = pdf_shading_bbox(document, object)
  let position_bounds = (
    decode[0].min(decode[1]),
    decode[2].min(decode[3]),
    decode[0].max(decode[1]),
    decode[2].max(decode[3]),
  )
  guard shading_raster(self.page, state.matrix, Some(position_bounds))
    is Some(raster) else {
    return
  }
  self.reserve_image_bytes(
    raster.width.to_int64() * raster.height.to_int64() * 4L,
  )
  let reader : PdfMeshReader = {
    bytes: stream_bytes(document, object),
    offset: 0,
    coord_bits,
    color_bits,
    flag_bits,
    decode,
    transform: state.matrix,
  }
  let triangles = match kind {
    4 => reader.free_triangles()
    5 =>
      reader.lattice_triangles(integer(get(document, object, "VerticesPerRow")))
    _ => reader.patch_triangles(kind == 7, raster.step)
  }
  @pdfcore.sdk_decoded(triangles.length() * (3 * components + 6) * 8)
  let color : (Array[Double]) -> Int32 raise = if function {
    let evaluate = pdf_shading_function(document, object, 1, space.components())
    sample => packed_pdf_color(space, evaluate(sample))
  } else {
    sample => packed_pdf_color(space, sample)
  }
  let bytes = raster.shade_triangles(
    triangles,
    bbox,
    state.matrix.inverse(),
    color,
  )
  self.paint_shading_raster(raster, bytes, state)
}

///|
fn ShadingRaster::shade_triangles(
  self : ShadingRaster,
  triangles : Array[PdfMeshTriangle],
  bbox : (Double, Double, Double, Double)?,
  inverse : @layout.Matrix,
  color : (Array[Double]) -> Int32 raise,
) -> Bytes raise {
  let pixels = self.width * self.height
  @pdfcore.sdk_decoded(pixels * 8)
  let data : Array[Byte] = Array::make(pixels * 4, 0)
  let samples : Array[Double] = []
  for PdfMeshTriangle(a, b, c) in triangles {
    let vx = b.x - a.x
    let vy = b.y - a.y
    let wx = c.x - a.x
    let wy = c.y - a.y
    let determinant = vx * wy - vy * wx
    if determinant.abs() < 1.0e-9 {
      continue
    }
    let x0 = ((a.x.min(b.x).min(c.x) - self.left) / self.step - 0.5)
      .ceil()
      .max(0)
      .to_int()
    let y0 = ((a.y.min(b.y).min(c.y) - self.top) / self.step - 0.5)
      .ceil()
      .max(0)
      .to_int()
    let x1 = ((a.x.max(b.x).max(c.x) - self.left) / self.step + 0.5)
      .floor()
      .min(self.width.to_double())
      .to_int()
    let y1 = ((a.y.max(b.y).max(c.y) - self.top) / self.step + 0.5)
      .floor()
      .min(self.height.to_double())
      .to_int()
    @pdfcore.sdk_check((x1 - x0).max(0) * (y1 - y0).max(0) + 1)
    for row in y0..<y1 {
      let y = self.top + (row.to_double() + 0.5) * self.step
      let dy = y - a.y
      for column in x0..<x1 {
        let x = self.left + (column.to_double() + 0.5) * self.step
        let dx = x - a.x
        let second = (dx * wy - dy * wx) / determinant
        let third = (vx * dy - vy * dx) / determinant
        let first = 1.0 - second - third
        if first < -1.0e-8 || second < -1.0e-8 || third < -1.0e-8 {
          continue
        }
        let (sx, sy) = inverse.point(x, y)
        if !inside_shading_bbox(bbox, sx, sy) {
          continue
        }
        samples.clear()
        for i in 0..<a.samples.length() {
          samples.push(
            first * a.samples[i] + second * b.samples[i] + third * c.samples[i],
          )
        }
        let rgb = color(samples)
        let pixel = (row * self.width + column) * 4
        data[pixel] = (rgb >> 16).to_byte()
        data[pixel + 1] = (rgb >> 8).to_byte()
        data[pixel + 2] = rgb.to_byte()
        data[pixel + 3] = 255
      }
    }
  }
  Bytes::from_array(data)
}

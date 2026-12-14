///|
priv struct IccCmykTransform {
  input : Array[IccCurve]
  grid : Array[Int32]
  table : Bytes
  table_start : Int32
  precision : Int32
  middle : Array[IccCurve]
  matrix : Array[Double]
  output : Array[IccCurve]
  lab : Bool
  pcs_scale : Double
}

///|
fn ContentContext::icc_cmyk_space(
  self : ContentContext,
  resources : @syntax.PdfObject,
  object : @syntax.PdfObject,
  depth : Int32,
) -> InputColorSpace raise {
  let document = self.session.document
  let range = pdf_function_numbers(
    document,
    object,
    "Range",
    8,
    fallback=Some([0, 1, 0, 1, 0, 1, 0, 1]),
  )
  guard pdf_function_pairs(range, true) else {
    @failure.reject("invalid-pdf", "Unordered PDF ICC Range")
  }
  IccCmykColor(icc_cmyk(stream_bytes(document, object)), range) catch {
    error if @pdfcore.sdk_exhausted() => raise error
    @failure.Failure(code="limit-exceeded", ..) as error => raise error
    _ => {
      let alternate = get(document, object, "Alternate")
      let alternate = if alternate == @syntax.PdfNull {
        CmykColor
      } else {
        self.color_space(resources, alternate, depth=depth + 1)
      }
      guard alternate.components() == 4 &&
        !(alternate is (PatternColor(_) | IndexedColor(_))) else {
        @failure.reject(
          "invalid-pdf", "CMYK ICC alternate requires four components",
        )
      }
      let diagnostic = "CMYK ICC transform unavailable; used alternate PDF color space"
      if !self.diagnostics.contains(diagnostic) {
        self.diagnostics.push(diagnostic)
      }
      alternate
    }
  }
}

///|
fn icc_cmyk(data : Bytes) -> IccCmykTransform raise {
  let tags = icc_tags(data, 0x434d594bL, lookup=true)
  guard tags.get(0x41324230L) is Some((offset, length)) && length >= 12 else {
    @failure.reject("unsupported-pdf", "CMYK ICC profile has no A2B0 transform")
  }
  let lab = icc_word(data, 20) == 0x4c616220L
  let tag = data[offset:offset + length].to_owned()
  @pdfcore.sdk_decoded(length)
  guard tag[8] == 4 && tag[9] == 3 && icc_word(tag, 4) == 0 else {
    @failure.reject(
      "invalid-pdf", "CMYK ICC transform requires four inputs and three PCS outputs",
    )
  }
  match icc_word(tag, 0) {
    0x6d667431L => icc_legacy_cmyk(tag, 1, lab, false)
    0x6d667432L => icc_legacy_cmyk(tag, 2, lab, data[8] == 2)
    0x6d414220L => icc_mab_cmyk(tag, lab)
    _ =>
      @failure.reject("unsupported-pdf", "Unsupported CMYK ICC transform type")
  }
}

///|
fn icc_cmyk_table_bytes(grid : Array[Int32], precision : Int32) -> Int32 raise {
  let mut count = 3 * precision
  for dimension in grid {
    guard dimension >= 2 && count <= 1048576 / dimension else {
      @failure.reject("invalid-pdf", "Invalid CMYK ICC grid size")
    }
    count *= dimension
  }
  count
}

///|
fn icc_legacy_cmyk(
  tag : Bytes,
  precision : Int32,
  lab : Bool,
  legacy_lab : Bool,
) -> IccCmykTransform raise {
  let table_values = if precision == 1 { 48 } else { 52 }
  guard tag.length() >= table_values && tag[11] == 0 else {
    @failure.reject("invalid-pdf", "Truncated CMYK ICC lookup table")
  }
  let grid = Array::make(4, tag[10].to_int())
  let input_count = if precision == 1 {
    256
  } else {
    icc_word(tag, 48, bytes=2).to_int()
  }
  let output_count = if precision == 1 {
    256
  } else {
    icc_word(tag, 50, bytes=2).to_int()
  }
  guard input_count >= 2 &&
    input_count <= 4096 &&
    output_count >= 2 &&
    output_count <= 4096 else {
    @failure.reject("invalid-pdf", "Invalid CMYK ICC lookup table counts")
  }
  let table_start = table_values + 4 * input_count * precision
  let table_end = table_start + icc_cmyk_table_bytes(grid, precision)
  guard table_end + 3 * output_count * precision <= tag.length() else {
    @failure.reject("invalid-pdf", "Truncated CMYK ICC lookup table data")
  }
  fn curves(
    offset : Int32,
    channels : Int32,
    count : Int32,
  ) -> Array[IccCurve] raise {
    @pdfcore.sdk_check(channels * count)
    @pdfcore.sdk_decoded(channels * count * 8)
    let scale = if precision == 1 { 255.0 } else { 65535.0 }
    Array::makei(channels, channel => {
      SampleCurve(
        Array::makei(count, i => {
          icc_word(
            tag,
            offset + (channel * count + i) * precision,
            bytes=precision,
          ).to_double() /
          scale
        }),
      )
    })
  }
  {
    input: curves(table_values, 4, input_count),
    grid,
    table: tag,
    table_start,
    precision,
    middle: [],
    matrix: [],
    output: curves(table_end, 3, output_count),
    lab,
    pcs_scale: if lab {
      if legacy_lab {
        65535.0 / 65280
      } else {
        1.0
      }
    } else if precision == 1 {
      255.0 / 128
    } else {
      65535.0 / 32768
    },
  }
}

///|
fn icc_mab_curves(
  tag : Bytes,
  offset : Int32,
  count : Int32,
) -> Array[IccCurve] raise {
  if offset == 0 {
    return []
  }
  let mut offset = offset
  let curves : Array[IccCurve] = []
  for _ in 0..<count {
    let length = match icc_word(tag, offset) {
      0x63757276L => {
        let samples = icc_word(tag, offset + 8)
        guard samples <= 4096 else {
          @failure.reject("invalid-pdf", "ICC curve table exceeds bounds")
        }
        12 + samples.to_int() * 2
      }
      0x70617261L =>
        match icc_word(tag, offset + 8, bytes=2) {
          0L => 16
          1L => 24
          2L => 28
          3L => 32
          4L => 40
          _ =>
            @failure.reject(
              "unsupported-pdf", "Unsupported ICC parametric curve",
            )
        }
      _ => @failure.reject("invalid-pdf", "Invalid CMYK ICC mAB curve")
    }
    guard length <= tag.length() - offset else {
      @failure.reject("invalid-pdf", "Truncated CMYK ICC mAB curve")
    }
    curves.push(icc_curve(tag, offset, length))
    offset += (length + 3) & -4
  }
  curves
}

///|
fn icc_mab_cmyk(tag : Bytes, lab : Bool) -> IccCmykTransform raise {
  guard tag.length() >= 32 && tag[10] == 0 && tag[11] == 0 else {
    @failure.reject("invalid-pdf", "Truncated CMYK ICC mAB header")
  }
  let positions = Array::makei(5, i => icc_word(tag, 12 + i * 4))
  guard positions.all(at => {
    at == 0 || (at >= 32 && at % 4 == 0 && at < tag.length().to_int64())
  }) else {
    @failure.reject("invalid-pdf", "Invalid CMYK ICC mAB offsets")
  }
  let positions = positions.map(Int64::to_int)
  let clut = positions[3]
  guard clut >= 32 && clut + 20 <= tag.length() else {
    @failure.reject("invalid-pdf", "Missing CMYK ICC mAB color lookup table")
  }
  let grid = Array::makei(4, i => tag[clut + i].to_int())
  let precision = tag[clut + 16].to_int()
  guard (precision == 1 || precision == 2) &&
    clut + 20 + icc_cmyk_table_bytes(grid, precision) <= tag.length() else {
    @failure.reject("invalid-pdf", "Truncated CMYK ICC mAB color lookup table")
  }
  let matrix = if positions[1] == 0 {
    []
  } else {
    Array::makei(12, i => icc_fixed(tag, positions[1] + 4 * i))
  }
  {
    input: icc_mab_curves(tag, positions[4], 4),
    grid,
    table: tag,
    table_start: clut + 20,
    precision,
    middle: icc_mab_curves(tag, positions[2], 3),
    matrix,
    output: icc_mab_curves(tag, positions[0], 3),
    lab,
    pcs_scale: if lab {
      1.0
    } else {
      65535.0 / 32768
    },
  }
}

///|
fn icc_apply_curves(
  curves : Array[IccCurve],
  values : Array[Double],
) -> Array[Double] {
  if curves.is_empty() {
    return values
  }
  values.mapi((i, value) => curves[i].apply(value.max(0).min(1)))
}

///|
fn IccCmykTransform::rgb(
  self : IccCmykTransform,
  values : Array[Double],
) -> Array[Double] {
  let values = icc_apply_curves(self.input, values)
  let positions = values.mapi((i, value) => {
    value.max(0).min(1) * (self.grid[i] - 1).to_double()
  })
  let pcs = [0.0, 0.0, 0.0]
  let scale = if self.precision == 1 { 255.0 } else { 65535.0 }
  for corner in 0..<16 {
    let mut at = 0
    let mut weight = 1.0
    for channel in 0..<4 {
      let low = positions[channel].floor().to_int()
      let fraction = positions[channel] - low.to_double()
      let high = (low + 1).min(self.grid[channel] - 1)
      let upper = (corner & (1 << channel)) != 0
      at = at * self.grid[channel] + (if upper { high } else { low })
      weight *= if upper { fraction } else { 1 - fraction }
    }
    if weight > 0 {
      for channel in 0..<3 {
        let offset = self.table_start + (at * 3 + channel) * self.precision
        let sample = if self.precision == 1 {
          self.table[offset].to_int()
        } else {
          self.table.unsafe_read_uint16_be(offset).to_int()
        }
        pcs[channel] += weight * sample.to_double() / scale
      }
    }
  }
  let pcs = icc_apply_curves(self.middle, pcs)
  let pcs = if self.matrix.is_empty() {
    pcs
  } else {
    Array::makei(3, i => {
      let row = i * 3
      self.matrix[row] * pcs[0] +
      self.matrix[row + 1] * pcs[1] +
      self.matrix[row + 2] * pcs[2] +
      self.matrix[9 + i]
    })
  }
  let pcs = icc_apply_curves(self.output, pcs).map(v => v * self.pcs_scale)
  let (x, y, z) = if self.lab {
    let l = (pcs[0] * 100 + 16) / 116
    let a = (pcs[1] * 255 - 128) / 500
    let b = (pcs[2] * 255 - 128) / 200
    (
      0.9642 * icc_lab_axis(l + a),
      icc_lab_axis(l),
      0.8249 * icc_lab_axis(l - b),
    )
  } else {
    (pcs[0], pcs[1], pcs[2])
  }
  let (r, g, b) = icc_xyz_to_linear_srgb(x, y, z)
  [r, g, b].map(value => {
    let value = value.max(0).min(1)
    if value <= 0.0031308 {
      value * 12.92
    } else {
      1.055 * @math.pow(value, 1.0 / 2.4) - 0.055
    }
  })
}

///|
fn icc_lab_axis(value : Double) -> Double {
  let limit = 6.0 / 29
  if value > limit {
    value * value * value
  } else {
    3 * limit * limit * (value - 4.0 / 29)
  }
}

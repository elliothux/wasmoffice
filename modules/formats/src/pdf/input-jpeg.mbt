///|
fn JpegImage::has_identity_decode(self : JpegImage) -> Bool {
  self.decode
  .mapi((index, value) => value == (index % 2).to_double())
  .all(value => value)
}

///|
fn JpegImage::raw_bytes(self : JpegImage) -> Int64 raise @failure.Failure {
  let (width, height) = self.display_size()
  if width <= 0 || height <= 0 {
    return 0L
  }
  let pixels = width.to_int64() * height.to_int64()
  let scaled = fn(factor : Int64) -> Int64 raise @failure.Failure {
    if pixels > 9223372036854775807L / factor {
      @failure.reject("limit-exceeded", "Decoded PDF image size overflow")
    }
    pixels * factor
  }
  if self.flateMask is Some(_) {
    let samples = scaled(if self.needs_source_samples() { 12L } else { 4L })
    let rows = self.width.to_int64() * 2L
    let scratch = checked_image_sum(samples, rows)
    return if self.profile is Some(_) {
      checked_image_sum(scratch, scaled(4L))
    } else {
      scratch
    }
  }
  if self.alpha is Some(_) || !self.has_identity_decode() {
    let rgba = scaled(4L)
    return if self.profile is Some(_) {
      checked_image_sum(rgba, rgba)
    } else {
      rgba
    }
  }
  if self.profile is Some(_) {
    return scaled(4L)
  }
  0L
}

///|
fn JpegImage::pixels(self : JpegImage, rgba : Bytes) -> Bytes raise {
  if self.flateMask is Some((source, decode)) {
    return self.masked_pixels(source, decode, rgba)
  }
  if self.alpha is None && self.has_identity_decode() {
    return icc_rgba(rgba, self.profile)
  }
  let channels = self.decode.length() / 2
  let output = Bytes::makei(rgba.length(), i => {
    let channel = i % 4
    if channel == 3 {
      self.alpha.map(mask => mask[i / 4]).unwrap_or(rgba[i])
    } else {
      let c = if channels == 1 { 0 } else { channel }
      let value = decoded_sample(
        rgba[i],
        self.decode[c * 2],
        self.decode[c * 2 + 1],
      )
      if self.matte is Some(matte) && self.alpha is Some(alpha) {
        unblend_sample(value, alpha[i / 4], matte[c])
      } else {
        value
      }
    }
  })
  icc_rgba(output, self.profile)
}

///|
fn sample_jpeg_rgba_neighbors(
  source_width : Int32,
  source_height : Int32,
  rgba : Bytes,
  width : Int32,
  height : Int32,
) -> Bytes {
  let out = FixedArray::make(width * height * 12, b'\x00')
  let xs = Array::makei(width, x => image_sample(x, source_width, width))
  let mut at = 0
  for y in 0..<height {
    let (y0, y1, _) = image_sample(y, source_height, height)
    let row0 = y0 * source_width * 4
    let row1 = y1 * source_width * 4
    for pair in xs {
      let left = pair.0 * 4
      let right = pair.1 * 4
      for channel in 0..<3 {
        out[at + channel] = rgba[row0 + left + channel]
        out[at + 3 + channel] = rgba[row0 + right + channel]
        out[at + 6 + channel] = rgba[row1 + left + channel]
        out[at + 9 + channel] = rgba[row1 + right + channel]
      }
      at += 12
    }
  }
  Bytes::from_array(out)
}

///|
fn JpegImage::core_pixels(
  self : JpegImage,
  budget : PdfBudget,
  force_core~ : Bool = false,
) -> Bytes? raise @failure.Failure {
  if !force_core {
    guard self.preview is None else { return None }
    let pixels = self.width.to_int64() * self.height.to_int64()
    let compressed = self.bytes.length().to_int64()
    let blocks = self.blocks.to_int64()
    let work = compressed * 2 + blocks * 2048 + pixels * 4
    let allocation = compressed * 2 + blocks * 256 + pixels * 12
    // Leave the source available to the host when the PDF budget cannot admit the codec.
    guard !@pdfcore.sdk_active() &&
      work <= budget.steps.to_int64() &&
      allocation <= budget.streamBytes.min(budget.decodedBytes).to_int64() else {
      return None
    }
    return pdf_bound(budget, () => {
      @pdfcore.sdk_check(work.to_int())
      @pdfcore.sdk_decoded(allocation.to_int())
      guard @image.decode_plain_raster(self.bytes)
        is Some((width, height, rgba)) &&
        width == self.width &&
        height == self.height else {
        return None
      }
      Some(self.pixels(rgba))
    }) catch {
      @failure.Failure(code="limit-exceeded", ..) => None
      error => raise error
    }
  }
  guard self.width > 0 &&
    self.height > 0 &&
    self.width <= 16384 &&
    self.height <= 16384 &&
    self.width.to_int64() * self.height.to_int64() <= 67_108_864L else {
    @failure.reject(
      "limit-exceeded", "PDF JPEG dimensions exceed core decode safety cap",
    )
  }
  guard @image.decode_pdf_jpeg_rgba(self.bytes) is Some((width, height, rgba)) &&
    width == self.width &&
    height == self.height else {
    return None
  }
  let prepared = match self.preview {
    None => rgba
    Some((pw, ph)) =>
      if self.needs_source_samples() {
        sample_jpeg_rgba_neighbors(self.width, self.height, rgba, pw, ph)
      } else {
        @image.downsample_rgba(self.width, self.height, rgba, pw, ph)
      }
  }
  Some(pdf_bound(budget, () => self.pixels(prepared)))
}

///|
fn JpegImage::display_size(self : JpegImage) -> (Int32, Int32) {
  self.preview.unwrap_or((self.width, self.height))
}

///|
fn JpegImage::needs_source_samples(self : JpegImage) -> Bool {
  self.flateMask is Some(_) && self.preview is Some(_)
}

///|
fn indexed_palette(
  document : @pdflite.PdfDocument,
  base : InputColorSpace,
  high : Int32,
  lookup : @syntax.PdfObject,
) -> Array[Int32] raise {
  guard high >= 0 &&
    high <= 255 &&
    base is (GrayColor | RgbColor | CmykColor | IccColor(_)) else {
    @failure.reject("invalid-pdf", "Invalid PDF indexed palette")
  }
  let bytes = match resolve(document, lookup) {
    PdfString(bytes) => bytes
    PdfStreamObject(_) as stream => stream_bytes(document, stream)
    _ => @failure.reject("invalid-pdf", "Invalid PDF indexed lookup")
  }
  let channels = base.components()
  guard bytes.length() >= (high + 1) * channels else {
    @failure.reject("invalid-pdf", "Truncated PDF indexed lookup")
  }
  @pdfcore.sdk_check((high + 1) * 96)
  @pdfcore.sdk_decoded((high + 1) * 4)
  Array::makei(high + 1, index => {
    let values = Array::makei(channels, channel => {
      bytes[index * channels + channel].to_int().to_double() / 255
    })
    let color = match base {
      CmykColor => cmyk_rgb(values)
      IccColor(profile) if !profile.srgb => profile.rgb(values)
      _ if channels == 1 => [values[0], values[0], values[0]]
      _ => values
    }
    pack_icc_rgb(color)
  })
}

///|
fn indexed_image_decode_range(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  bits : Int32,
) -> (Double, Double) raise {
  let max_sample = (1 << bits) - 1
  match get(document, object, "Decode") {
    PdfNull => (0.0, max_sample.to_double())
    PdfArray([low, high]) =>
      (number(resolve(document, low)), number(resolve(document, high)))
    _ => @failure.reject("invalid-pdf", "Invalid indexed image Decode array")
  }
}

///|
fn indexed_image_stride(
  width : Int32,
  height : Int32,
  bits : Int32,
) -> (Int32, Int64) raise @failure.Failure {
  let samples_per_byte = 8 / bits
  let stride = (width.to_int64() + samples_per_byte.to_int64() - 1L) /
    samples_per_byte.to_int64()
  guard stride > 0L && stride <= 2147483647L / height.to_int64() else {
    @failure.reject(
      "limit-exceeded", "PDF image sample storage exceeds address range",
    )
  }
  (samples_per_byte, stride)
}

///|
fn decode_indexed_rgba(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  width : Int32,
  height : Int32,
  w : Int32,
  h : Int32,
  bits : Int32,
  palette : Array[Int32],
  low : Double,
  high : Double,
  mask_max_bytes? : Int64,
) -> Bytes raise {
  let (samples_per_byte, stride) = indexed_image_stride(width, height, bits)
  let max_sample = (1 << bits) - 1
  let data = image_stream_bytes(document, object, width, height, 1, bits)
  guard data.length().to_int64() == stride * height.to_int64() else {
    @failure.reject("invalid-pdf", "Invalid indexed image sample count")
  }
  let alpha = sampled_mask(
    image_mask(document, object, width, height, max_bytes?=mask_max_bytes),
    width,
    height,
    w,
    h,
  )
  let pixels = w * h
  @pdfcore.sdk_check(pixels)
  @pdfcore.sdk_decoded(pixels * 4)
  let mut color = 0
  Bytes::makei(pixels * 4, i => {
    let channel = i % 4
    if channel == 0 {
      let source = image_sample_index(i / 4, width, height, w, h)
      let x = (source % width.to_int64()).to_int()
      let y = source / width.to_int64()
      let offset = (y * stride + (x / samples_per_byte).to_int64()).to_int()
      let shift = 8 - (x % samples_per_byte + 1) * bits
      let sample = (data[offset].to_int() >> shift) & max_sample
      let index = (low +
        (high - low) * sample.to_double() / max_sample.to_double())
        .round()
        .to_int()
        .max(0)
        .min(palette.length() - 1)
      color = palette[index]
    }
    if channel == 3 {
      alpha.map(mask => mask[i / 4]).unwrap_or(255)
    } else {
      (color >> (channel * 8)).to_byte()
    }
  })
}

///|
fn add_indexed_image(
  context : ContentContext,
  object : @syntax.PdfObject,
  key : String,
  width : Int32,
  height : Int32,
  bits : Int32,
  palette : Array[Int32],
) -> Unit raise {
  let document = context.session.document
  let (low, high) = indexed_image_decode_range(document, object, bits)
  guard raw(object, "Mask") == @syntax.PdfNull else {
    @failure.reject(
      "unsupported-pdf", "Color-key and explicit image masks are unsupported",
    )
  }
  guard get(document, get(document, object, "SMask"), "Matte") ==
    @syntax.PdfNull else {
    @failure.reject("unsupported-pdf", "PDF indexed images cannot use Matte")
  }
  let (_, stride) = indexed_image_stride(width, height, bits)
  let mask_bytes = mask_scratch_bytes(document, object, width, height)
  if context.defer_flate_decode {
    context.deferredImages[key] = {
      source: object,
      width,
      height,
      preview: None,
      encoding: deferred_image_encoding(document, object),
      mask_bytes,
      kind: Indexed(bits, palette, low, high),
    }
    return
  }
  let (w, h) = context.image_display_size(width, height)
  let raw_bytes = stride * height.to_int64()
  let total_raw = checked_image_sum(raw_bytes, mask_bytes)
  let rgba_bytes = w.to_int64() * h.to_int64() * 4L
  let reserved = context.decoded_image_bytes
  errdefer {
    context.decoded_image_bytes = reserved
  }
  context.check_image_bytes(checked_image_sum(total_raw, rgba_bytes))
  context.reserve_image_bytes(rgba_bytes)
  let mask_limit = context.max_image_bytes.map(max => {
    (max - reserved - raw_bytes - rgba_bytes).max(0L)
  })
  let rgba = decode_indexed_rgba(
    document,
    object,
    width,
    height,
    w,
    h,
    bits,
    palette,
    low,
    high,
    mask_max_bytes?=mask_limit,
  )
  context.images.add(key, w, h, rgba)
}

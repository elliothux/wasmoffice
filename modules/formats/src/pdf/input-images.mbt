///|
fn image_size(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  packed_samples~ : Bool = false,
) -> (Int32, Int32) raise @failure.Failure {
  let width = integer(get(document, object, "Width"))
  let height = integer(get(document, object, "Height"))
  guard width > 0 && height > 0 else {
    @failure.reject("invalid-pdf", "Invalid PDF image dimensions")
  }
  let bits = if jpx_filter(document, object) {
    8
  } else {
    integer(get(document, object, "BitsPerComponent"))
  }
  guard (bits == 1 || bits == 8 || (packed_samples && (bits == 2 || bits == 4))) &&
    raw(object, "ImageMask") != @syntax.PdfBoolean(true) else {
    @failure.reject(
      "unsupported-pdf", "PDF image requires 1-bit or 8-bit samples",
    )
  }
  (width, height)
}

///|
fn image_decode(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  channels : Int32,
) -> Array[Double] raise @failure.Failure {
  let value = get(document, object, "Decode")
  if value == @syntax.PdfNull {
    return Array::makei(channels * 2, i => if i % 2 == 0 { 0.0 } else { 1.0 })
  }
  guard value is PdfArray(items) && items.length() == channels * 2 else {
    @failure.reject("invalid-pdf", "Invalid image Decode array")
  }
  items.map(item => {
    let value = number(item)
    guard value >= 0 && value <= 1 else {
      @failure.reject("unsupported-pdf", "Unsupported image Decode range")
    }
    value
  })
}

///|
fn decoded_sample(value : Byte, low : Double, high : Double) -> Byte {
  ((low + (high - low) * value.to_int().to_double() / 255) * 255)
  .round()
  .to_int()
  .max(0)
  .min(255)
  .to_byte()
}

///|
fn check_jpeg(
  bytes : Bytes,
  width : Int32,
  height : Int32,
  channels : Int32,
) -> (Int32?, Int32, Bytes) raise {
  guard bytes.length() >= 4 && bytes[0:2] == b"\xff\xd8" else {
    @failure.reject("invalid-image", "DCT image is not a JPEG")
  }
  let mut index = 2
  let mut found = false
  let mut transform : Int32? = None
  let mut blocks = 0
  let mut kept_start = 0
  let kept : Array[BytesView] = []
  while index < bytes.length() {
    @pdfcore.sdk_check(1)
    let marker_start = index
    guard bytes[index] == 255 else {
      @failure.reject("invalid-image", "Malformed JPEG marker")
    }
    while index < bytes.length() && bytes[index] == 255 {
      @pdfcore.sdk_check(1)
      index += 1
    }
    guard index < bytes.length() else {
      @failure.reject("invalid-image", "Truncated JPEG marker")
    }
    let marker = bytes[index].to_int()
    index += 1
    if marker == 0xda {
      guard found else {
        @failure.reject("invalid-image", "JPEG has no frame header")
      }
      if kept.is_empty() {
        return (transform, blocks, bytes)
      }
      kept.push(bytes[kept_start:])
      let length = kept.fold(init=0, (total, part) => total + part.length())
      @pdfcore.sdk_decoded(length)
      let output = FixedArray::make(length, b'\x00')
      let mut offset = 0
      for part in kept {
        output.blit_from_bytesview(offset, part)
        offset += part.length()
      }
      return (transform, blocks, Bytes::from_array(output))
    }
    guard marker != 0xd9 && index + 2 <= bytes.length() else {
      @failure.reject("invalid-image", "Truncated JPEG header")
    }
    let length = bytes[index].to_int() * 256 + bytes[index + 1].to_int()
    guard length >= 2 && length <= bytes.length() - index else {
      @failure.reject("invalid-image", "Invalid JPEG marker length")
    }
    if marker == 0xe2 &&
      length >= 14 &&
      bytes[index + 2:index + 14] == b"ICC_PROFILE\x00" {
      // The PDF color space controls conversion. Hide JPEG ICC metadata from
      // the display decoder and leave the original PDF stream untouched.
      kept.push(bytes[kept_start:marker_start])
      kept_start = index + length
    }
    if marker == 0xee && length >= 14 && bytes[index + 2:index + 7] == b"Adobe" {
      guard transform is None else {
        @failure.reject("invalid-image", "Duplicate Adobe JPEG transform")
      }
      transform = Some(bytes[index + 13].to_int())
    }
    if marker >= 0xc0 && marker <= 0xcf && ![0xc4, 0xc8, 0xcc].contains(marker) {
      guard [0xc0, 0xc1, 0xc2].contains(marker) &&
        !found &&
        length >= 8 + channels * 3 &&
        bytes[index + 2] == 8 &&
        bytes[index + 3].to_int() * 256 + bytes[index + 4].to_int() == height &&
        bytes[index + 5].to_int() * 256 + bytes[index + 6].to_int() == width &&
        bytes[index + 7].to_int() == channels else {
        @failure.reject(
          "unsupported-pdf", "JPEG precision, color components, or dimensions do not match PDF",
        )
      }
      let mut max_h = 1
      let mut max_v = 1
      let mut per_mcu = 0
      for channel in 0..<channels {
        let sample = bytes[index + 9 + channel * 3].to_int()
        let horizontal = sample >> 4
        let vertical = sample & 15
        guard horizontal >= 1 &&
          horizontal <= 4 &&
          vertical >= 1 &&
          vertical <= 4 else {
          @failure.reject("invalid-image", "Invalid JPEG sampling factors")
        }
        max_h = max_h.max(horizontal)
        max_v = max_v.max(vertical)
        per_mcu += horizontal * vertical
      }
      guard channels == 1 || per_mcu <= 10 else {
        @failure.reject("invalid-image", "JPEG MCU exceeds component budget")
      }
      blocks = if channels == 1 {
        (width + 7) / 8 * ((height + 7) / 8)
      } else {
        (width + max_h * 8 - 1) /
        (max_h * 8) *
        ((height + max_v * 8 - 1) / (max_v * 8)) *
        per_mcu
      }
      found = true
    }
    index += length
  }
  @failure.reject("invalid-image", "JPEG has no image scan")
}

///|
fn optional_positive_int(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  key : String,
) -> Int32? raise @failure.Failure {
  match get(document, object, key) {
    PdfInteger(v) if v > 0 => Some(v)
    PdfReal(v) | PdfExactReal(v) if v > 0 &&
      v <= 2147483647.0 &&
      v.to_int().to_double() == v => Some(v.to_int())
    _ => None
  }
}

///|
fn is_identity_gray_decode(
  document : @pdflite.PdfDocument,
  mask : @syntax.PdfObject,
) -> Bool raise @failure.Failure {
  match get(document, mask, "Decode") {
    PdfNull => true
    PdfArray([low, high]) =>
      match (resolve(document, low), resolve(document, high)) {
        (
          PdfInteger(0)
          | PdfReal(0.0)
          | PdfExactReal(0.0),
          PdfInteger(1)
          | PdfReal(1.0)
          | PdfExactReal(1.0),
        ) => true
        _ => false
      }
    _ => false
  }
}

///|
fn mask_scratch_bytes(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  width : Int32,
  height : Int32,
) -> Int64 raise @failure.Failure {
  guard width > 0 && height > 0 else { return 0L }
  let mut total = 0L
  let smask = get(document, object, "SMask")
  if smask is PdfStreamObject(_) {
    let alpha_bytes = width.to_int64() * height.to_int64()
    total = checked_image_sum(total, alpha_bytes)
    let is_jpx = jpx_filter(document, smask)
    let mw = optional_positive_int(document, smask, "Width").unwrap_or(width)
    let mh = optional_positive_int(document, smask, "Height").unwrap_or(height)
    let bits = if is_jpx {
      8
    } else {
      optional_positive_int(document, smask, "BitsPerComponent").unwrap_or(8)
    }
    let valid_bpc = bits == 1 || bits == 2 || bits == 4 || bits == 8
    if (mw, mh) == (width, height) &&
      valid_bpc &&
      !is_jpx &&
      !is_identity_gray_decode(document, smask) {
      let smask_raw = raster_image_stride(mw, mh, 1, bits) * mh.to_int64()
      total = checked_image_sum(total, smask_raw)
    }
  }
  let mask = get(document, object, "Mask")
  if mask is PdfStreamObject(_) {
    if optional_positive_int(document, mask, "Width") is Some(mw) &&
      optional_positive_int(document, mask, "Height") is Some(mh) {
      let default_bits = if raw(mask, "ImageMask") == @syntax.PdfBoolean(true) {
        1
      } else {
        8
      }
      let bits = optional_positive_int(document, mask, "BitsPerComponent").unwrap_or(
        default_bits,
      )
      if bits == 1 || bits == 2 || bits == 4 || bits == 8 {
        let mask_raw = raster_image_stride(mw, mh, 1, bits) * mh.to_int64()
        total = checked_image_sum(total, mask_raw)
      }
    }
  }
  total
}

///|
fn image_mask(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  width : Int32,
  height : Int32,
  max_bytes? : Int64,
) -> Bytes? raise {
  guard raw(object, "Mask") == @syntax.PdfNull else {
    @failure.reject(
      "unsupported-pdf", "Color-key and explicit image masks are unsupported",
    )
  }
  let mask = get(document, object, "SMask")
  if mask == @syntax.PdfNull {
    return None
  }
  if jpx_filter(document, mask) {
    if max_bytes is Some(limit) && width.to_int64() * height.to_int64() > limit {
      @failure.reject("limit-exceeded", "PDF soft mask exceeds image budget")
    }
    return Some(jpx_mask(document, mask, width, height))
  }
  guard image_size(document, mask) == (width, height) &&
    integer(get(document, mask, "BitsPerComponent")) == 8 &&
    is_name(get(document, mask, "ColorSpace"), "DeviceGray") &&
    raw(mask, "SMask") == @syntax.PdfNull else {
    @failure.reject("unsupported-pdf", "Unsupported PDF soft mask")
  }
  let decode = image_decode(document, mask, 1)
  let mask_bytes = width.to_int64() * height.to_int64()
  let mask_peak = if decode[0] == 0.0 && decode[1] == 1.0 {
    mask_bytes
  } else {
    checked_image_sum(mask_bytes, mask_bytes)
  }
  if max_bytes is Some(limit) && mask_peak > limit {
    @failure.reject("limit-exceeded", "PDF soft mask exceeds image budget")
  }
  let bytes = stream_bytes(document, mask)
  guard bytes.length().to_int64() == mask_bytes else {
    @failure.reject(
      "invalid-pdf", "PDF mask byte count does not match dimensions",
    )
  }
  if decode[0] == 0.0 && decode[1] == 1.0 {
    return Some(bytes)
  }
  Some(
    Bytes::makei(bytes.length(), i => {
      decoded_sample(bytes[i], decode[0], decode[1])
    }),
  )
}

///|
fn flate_image_mask(
  document : @pdflite.PdfDocument,
  mask : @syntax.PdfObject,
  width : Int32,
  height : Int32,
) -> (@syntax.PdfObject, Array[Double]) raise @failure.Failure {
  guard image_size(document, mask) == (width, height) &&
    integer(get(document, mask, "BitsPerComponent")) == 8 &&
    is_name(get(document, mask, "ColorSpace"), "DeviceGray") &&
    raw(mask, "SMask") == @syntax.PdfNull else {
    @failure.reject("unsupported-pdf", "Unsupported PDF soft mask")
  }
  (mask, image_decode(document, mask, 1))
}

///|
fn image_matte(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  channels : Int32,
) -> Array[Double]? raise @failure.Failure {
  let value = get(document, get(document, object, "SMask"), "Matte")
  matte_components(value, channels)
}

///|
fn matte_components(
  value : @syntax.PdfObject,
  channels : Int32,
) -> Array[Double]? raise @failure.Failure {
  if value == @syntax.PdfNull {
    return None
  }
  guard value is PdfArray(values) && values.length() == channels else {
    @failure.reject(
      "invalid-pdf", "PDF Matte must match the image color components",
    )
  }
  Some(
    values.map(value => {
      let component = number(value)
      guard component >= 0 && component <= 1 else {
        @failure.reject(
          "invalid-pdf", "PDF Matte component leaves the color range",
        )
      }
      component
    }),
  )
}

///|
fn unblend_sample(value : Byte, alpha : Byte, matte : Double) -> Byte {
  if alpha == 0 {
    return 0
  }
  let opacity = alpha.to_int().to_double() / 255
  ((value.to_int().to_double() - matte * 255 * (1 - opacity)) / opacity)
  .round()
  .to_int()
  .max(0)
  .min(255)
  .to_byte()
}

///|
fn raster_image_stride(
  width : Int32,
  height : Int32,
  channels : Int32,
  bits : Int32,
) -> Int64 raise @failure.Failure {
  let stride = (width.to_int64() * channels.to_int64() * bits.to_int64() + 7L) /
    8L
  guard stride > 0L && stride <= 2147483647L / height.to_int64() else {
    @failure.reject(
      "limit-exceeded", "PDF image sample storage exceeds address range",
    )
  }
  stride
}

///|
fn decode_raster_rgba(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  width : Int32,
  height : Int32,
  w : Int32,
  h : Int32,
  bits : Int32,
  space : InputColorSpace,
  channels : Int32,
  decode : Array[Double],
  matte : Array[Double]?,
  profile : IccProfile?,
  mask_max_bytes? : Int64,
) -> Bytes raise {
  let stride = raster_image_stride(width, height, channels, bits)
  let bytes = image_stream_bytes(
    document, object, width, height, channels, bits,
  )
  guard bytes.length().to_int64() == stride * height.to_int64() else {
    @failure.reject(
      "invalid-pdf", "PDF image sample count does not match dimensions",
    )
  }
  let alpha = image_mask(
    document,
    object,
    width,
    height,
    max_bytes?=mask_max_bytes,
  )
  let gray = space.components() == 1
  let tint = space is TintColor(_, _, _)
  let cmyk = space is (CmykColor | IccCmykColor(_, _))
  let pixels = w * h
  let stride = stride.to_int()
  @pdfcore.sdk_check(pixels)
  @pdfcore.sdk_decoded(pixels * (4 + channels))
  let pixel_source = (pixel : Int32) => {
    image_sample_index(pixel, width, height, w, h)
  }
  let sample = (pixel : Int64, channel : Int32) => {
    let offset = (pixel % width.to_int64()).to_int() * channels + channel
    let row = (pixel / width.to_int64()).to_int() * stride
    if bits == 8 {
      bytes[row + offset]
    } else {
      let value = bytes[row + offset / 8].to_int()
      if ((value >> (7 - offset % 8)) & 1) == 0 {
        b'\x00'
      } else {
        b'\xff'
      }
    }
  }
  let alpha = sampled_mask(alpha, width, height, w, h)
  if cmyk {
    let samples = Bytes::makei(pixels * 4, i => {
      sample(pixel_source(i / 4), i % 4)
    })
    cmyk_rgba(samples, pixels, None, decode, alpha, matte, space~)
  } else if tint {
    tint_rgba(
      space,
      pixels,
      (i, c) => sample(pixel_source(i), c),
      decode,
      alpha,
      matte,
    )
  } else {
    let rgba = Bytes::makei(pixels * 4, i => {
      let pixel = i / 4
      let channel = i % 4
      if channel == 3 {
        alpha.map(mask => mask[pixel]).unwrap_or(255)
      } else {
        let c = if gray { 0 } else { channel }
        let value = decoded_sample(
          sample(pixel_source(pixel), c),
          decode[c * 2],
          decode[c * 2 + 1],
        )
        if matte is Some(matte) && alpha is Some(alpha) {
          unblend_sample(value, alpha[pixel], matte[c])
        } else {
          value
        }
      }
    })
    icc_rgba(rgba, profile)
  }
}

///|
fn add_image(
  context : ContentContext,
  object : @syntax.PdfObject,
  key : String,
  resources : @syntax.PdfObject,
) -> Unit raise {
  if context.searchOnly {
    return
  }
  if context.imageKeys.contains(key) {
    return
  }
  let document = context.session.document
  let filter = get(document, object, "Filter")
  let jpeg = is_name(filter, "DCTDecode") ||
    (filter is PdfArray([PdfNameObject(name)]) && name == pdf_name("DCTDecode"))
  let mask = get(document, object, "SMask")
  let jpeg_flate_mask = jpeg &&
    context.extraction is None &&
    raw(object, "Mask") == @syntax.PdfNull &&
    is_plain_flate(document, mask)
  let preview_flate = context.extraction is None &&
    raw(object, "Mask") == @syntax.PdfNull &&
    get(document, object, "BitsPerComponent") == @syntax.PdfInteger(8) &&
    is_plain_flate(document, object) &&
    (mask == @syntax.PdfNull || is_plain_flate(document, mask))
  let (width, height) = image_size(document, object, packed_samples=true)
  if jpx_filter(document, object) {
    add_jpx_image(context, object, key, resources, width, height)
    context.imageKeys.push(key)
    return
  }
  let space = context.color_space(
    resources,
    get(document, object, "ColorSpace"),
  )
  let bits = integer(get(document, object, "BitsPerComponent"))
  if space is IndexedColor(palette) {
    guard !jpeg else {
      @failure.reject("unsupported-pdf", "JPEG cannot use an indexed palette")
    }
    add_indexed_image(context, object, key, width, height, bits, palette)
    context.imageKeys.push(key)
    return
  }
  guard bits == 1 || bits == 8 else {
    @failure.reject(
      "unsupported-pdf", "PDF image requires 1-bit or 8-bit samples",
    )
  }
  let gray = space.components() == 1
  let tint = space is TintColor(_, _, _)
  let cmyk = space is (CmykColor | IccCmykColor(_, _))
  guard gray || cmyk || tint || space is (RgbColor | IccColor(_)) else {
    @failure.reject("unsupported-pdf", "PDF image color space is unsupported")
  }
  let profile = match space {
    IccColor(profile) if !profile.srgb => Some(profile)
    _ => None
  }
  let channels = space.components()
  let decode = image_decode(document, object, channels)
  if preview_flate && !cmyk && !tint {
    let mask = if mask == @syntax.PdfNull {
      None
    } else {
      Some(flate_image_mask(document, mask, width, height))
    }
    context.flateImages[key] = {
      source: object,
      width,
      height,
      channels,
      preview: None,
      decode,
      mask,
      matte: image_matte(document, object, channels),
      profile,
    }
    context.imageKeys.push(key)
    return
  }
  let matte = image_matte(document, object, channels)
  if jpeg {
    let flate_mask = if jpeg_flate_mask && !cmyk && !tint {
      Some(flate_image_mask(document, mask, width, height))
    } else {
      None
    }
    let alpha = if flate_mask is None {
      image_mask(document, object, width, height)
    } else {
      None
    }
    guard !tint else {
      @failure.reject(
        "unsupported-pdf", "JPEG tint sampling requires decoded source channels",
      )
    }
    guard bits == 8 else {
      @failure.reject("invalid-pdf", "JPEG requires 8-bit samples")
    }
    guard raw(object, "DecodeParms") == @syntax.PdfNull else {
      @failure.reject("unsupported-pdf", "JPEG DecodeParms are unsupported")
    }
    let bytes = object.deep_copy().stream_bytes()
    let (transform, blocks, bytes) = check_jpeg(bytes, width, height, channels)
    if cmyk {
      cmyk_pixels(
        context,
        key,
        bytes,
        width,
        height,
        transform,
        blocks,
        decode,
        alpha,
        matte,
        space~,
      )
    } else {
      @pdfcore.sdk_decoded(bytes.length())
      context.jpeg[key] = {
        bytes,
        width,
        height,
        preview: None,
        blocks,
        decode,
        alpha,
        flateMask: flate_mask,
        matte,
        profile,
      }
    }
  } else {
    guard raw(object, "Mask") == @syntax.PdfNull else {
      @failure.reject(
        "unsupported-pdf", "Color-key and explicit image masks are unsupported",
      )
    }
    let stride = raster_image_stride(width, height, channels, bits)
    let mask_bytes = mask_scratch_bytes(document, object, width, height)
    if context.defer_flate_decode {
      context.deferredImages[key] = {
        source: object,
        width,
        height,
        preview: None,
        encoding: deferred_image_encoding(document, object),
        mask_bytes,
        kind: Raster(bits, space, channels, decode, matte, profile),
      }
      context.imageKeys.push(key)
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
    let rgba = decode_raster_rgba(
      document,
      object,
      width,
      height,
      w,
      h,
      bits,
      space,
      channels,
      decode,
      matte,
      profile,
      mask_max_bytes?=mask_limit,
    )
    context.images.add(key, w, h, rgba)
  }
  context.imageKeys.push(key)
}

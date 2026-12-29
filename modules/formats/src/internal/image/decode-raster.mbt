///|
fn lenient_tiff_exif_orientation(
  bytes : Bytes,
  tiff : Int32,
  end : Int32,
) -> Int32 {
  guard tiff >= 0 && end >= tiff && end <= bytes.length() else { return 1 }
  let length = end - tiff
  guard length >= 14 else { return 1 }
  let little = match bytes[tiff:tiff + 4] {
    b"II\x2a\x00" => true
    b"MM\x00\x2a" => false
    _ => return 1
  }
  let read = fn(at : Int32, size : Int32) -> Int64 {
    let mut value = 0L
    for i in 0..<size {
      let index = if little { at + size - i - 1 } else { at + i }
      value = value * 256L + bytes[tiff + index].to_int().to_int64()
    }
    value
  }
  let ifd = read(4, 4)
  guard ifd >= 8L && ifd <= (length - 2).to_int64() else { return 1 }
  let at = ifd.to_int()
  let count = read(at, 2).to_int()
  let max_entries = (length - at - 2) / 12
  let bounded = count.min(max_entries)
  for i in 0..<bounded {
    let entry = at + 2 + i * 12
    if read(entry, 2).to_int() == 0x0112 {
      if read(entry + 2, 2) == 3L && read(entry + 4, 4) == 1L {
        let value = read(entry + 8, 2).to_int()
        if value >= 1 && value <= 8 {
          return value
        }
      }
      return 1
    }
  }
  1
}

///|
/// Read EXIF orientation (1..8) from JPEG APP1 or PNG eXIf chunks without
/// rejecting camera IFD1 thumbnails, non-72dpi density tags, MakerNote, or XMP.
pub fn lenient_exif_orientation(bytes : Bytes) -> Int32 {
  if bytes.length() >= 4 && bytes[0:2] == b"\xff\xd8" {
    let mut pos = 2
    while pos < bytes.length() {
      guard jpeg_ext_segment(bytes, pos) is Some((marker, start, end)) else {
        break
      }
      if marker == 0xda || marker == 0xd9 {
        break
      }
      if marker == 0xe1 &&
        end - start >= 6 &&
        bytes[start:start + 6] == b"Exif\x00\x00" {
        return lenient_tiff_exif_orientation(bytes, start + 6, end)
      }
      pos = end
    }
    return 1
  }
  if bytes.length() >= 33 && bytes[0:8] == b"\x89PNG\x0d\x0a\x1a\x0a" {
    let mut offset = 8
    while offset <= bytes.length() - 12 {
      let size = image_uint(bytes, offset, 4)
      guard size <= (bytes.length() - offset - 12).to_int64() else { break }
      let start = offset + 8
      let end = start + size.to_int()
      match bytes[offset + 4:start] {
        b"eXIf" => return lenient_tiff_exif_orientation(bytes, start, end)
        b"IDAT" | b"IEND" => break
        _ => ()
      }
      offset = end + 4
    }
  }
  1
}

///|
/// Compute aspect-preserving target dimensions bounded by `max_dim` and `max_pixels`.
pub fn fit_raster_dimensions(
  width : Int32,
  height : Int32,
  max_dim : Int32,
  max_pixels : Int32,
) -> (Int32, Int32) {
  let w = width.max(1)
  let h = height.max(1)
  let dim_cap = max_dim.max(1)
  let pix_cap = max_pixels.max(1).to_int64()
  if w <= dim_cap && h <= dim_cap && w.to_int64() * h.to_int64() <= pix_cap {
    return (w, h)
  }
  let wf = w.to_double()
  let hf = h.to_double()
  let scale = (pix_cap.to_double() / (wf * hf))
    .sqrt()
    .min(dim_cap.to_double() / wf)
    .min(dim_cap.to_double() / hf)
    .min(1.0)
  let mut out_w = (wf * scale).floor().to_int().max(1).min(dim_cap)
  let mut out_h = (hf * scale).floor().to_int().max(1).min(dim_cap)
  while out_w.to_int64() * out_h.to_int64() > pix_cap {
    if out_w >= out_h && out_w > 1 {
      out_w -= 1
    } else if out_h > 1 {
      out_h -= 1
    } else {
      break
    }
  }
  (out_w, out_h)
}

///|
/// Inspect display dimensions of any supported raster (including camera EXIF
/// orientation swaps for JPEG and PNG) without decoding pixels.
pub fn raster_display_dimensions(
  bytes : Bytes,
  exif_orientation~ : Bool = true,
) -> (Int32, Int32)? {
  let dims : (String, Int64, Int64)? = match @layout.raster_header(bytes) {
    Some(info) => Some(info)
    None =>
      tiff_rgb_dimensions(bytes).map(d => {
        ("tiff", d.0.to_int64(), d.1.to_int64())
      })
  }
  guard dims is Some((kind, raw_w, raw_h)) &&
    raw_w > 0L &&
    raw_h > 0L &&
    raw_w <= 2147483647L &&
    raw_h <= 2147483647L else {
    return None
  }
  let w = raw_w.to_int()
  let h = raw_h.to_int()
  if exif_orientation && (kind == "jpeg" || kind == "png") {
    if lenient_exif_orientation(bytes) >= 5 {
      return Some((h, w))
    }
  }
  Some((w, h))
}

///|
/// Bilinearly resample an RGBA8 buffer to target dimensions using pixel centers.
pub fn downsample_rgba(
  width : Int32,
  height : Int32,
  rgba : Bytes,
  target_width : Int32,
  target_height : Int32,
) -> Bytes {
  if width == target_width && height == target_height {
    return rgba
  }
  let out = FixedArray::make(target_width * target_height * 4, b'\x00')
  let sw = width.to_double()
  let sh = height.to_double()
  let tw = target_width.to_double()
  let th = target_height.to_double()
  for y in 0..<target_height {
    let fy = ((y.to_double() + 0.5) * sh / th - 0.5)
      .max(0.0)
      .min((height - 1).to_double())
    let y0 = fy.floor().to_int()
    let y1 = (y0 + 1).min(height - 1)
    let dy = fy - y0.to_double()
    for x in 0..<target_width {
      let fx = ((x.to_double() + 0.5) * sw / tw - 0.5)
        .max(0.0)
        .min((width - 1).to_double())
      let x0 = fx.floor().to_int()
      let x1 = (x0 + 1).min(width - 1)
      let dx = fx - x0.to_double()
      let i00 = (y0 * width + x0) * 4
      let i10 = (y0 * width + x1) * 4
      let i01 = (y1 * width + x0) * 4
      let i11 = (y1 * width + x1) * 4
      let dst = (y * target_width + x) * 4
      for c in 0..<4 {
        let p00 = rgba[i00 + c].to_int().to_double()
        let p10 = rgba[i10 + c].to_int().to_double()
        let p01 = rgba[i01 + c].to_int().to_double()
        let p11 = rgba[i11 + c].to_int().to_double()
        let top = p00 + (p10 - p00) * dx
        let bottom = p01 + (p11 - p01) * dx
        out[dst + c] = (top + (bottom - top) * dy)
          .round()
          .to_int()
          .max(0)
          .min(255)
          .to_byte()
      }
    }
  }
  Bytes::from_array(out)
}

///|
priv struct JpegHeaderSummary {
  sof_marker : Int32
  sof_pos : Int32
  width : Int32
  height : Int32
  ids : Array[Int32]
  adobe_transform : Int32
  max_dht_selector : Int32
}

///|
fn inspect_jpeg_header(bytes : Bytes) -> JpegHeaderSummary? {
  guard bytes.length() >= 4 && bytes[0] == b'\xff' && bytes[1] == b'\xd8' else {
    return None
  }
  let mut pos = 2
  let mut sof_marker = -1
  let mut sof_pos = -1
  let mut width = 0
  let mut height = 0
  let mut ids : Array[Int32] = []
  let mut adobe_transform = -1
  let mut max_dht_selector = -1
  while pos < bytes.length() {
    guard jpeg_ext_segment(bytes, pos) is Some((marker, start, end)) else {
      return None
    }
    if marker == 0xda || marker == 0xd9 {
      break
    }
    if (marker == 0xc0 || marker == 0xc1 || marker == 0xc2) && sof_marker == -1 {
      guard end - start >= 6 && bytes[start] == b'\x08' else { return None }
      let h = (bytes[start + 1].to_int() << 8) | bytes[start + 2].to_int()
      let w = (bytes[start + 3].to_int() << 8) | bytes[start + 4].to_int()
      let nc = bytes[start + 5].to_int()
      guard (nc == 1 || nc == 3 || nc == 4) && end - start == 6 + nc * 3 else {
        return None
      }
      sof_marker = marker
      sof_pos = start - 3
      width = w
      height = h
      ids = Array::make(nc, 0)
      for i in 0..<nc {
        ids[i] = bytes[start + 6 + i * 3].to_int()
      }
    } else if marker == 0xc4 {
      let mut p = start
      while p < end {
        if end - p < 17 {
          return None
        }
        let th = bytes[p].to_int() & 0x0f
        max_dht_selector = max_dht_selector.max(th)
        p += 1
        let mut total = 0
        for i in 0..<16 {
          total += bytes[p + i].to_int()
        }
        p += 16 + total
      }
    } else if marker == 0xee &&
      end - start >= 12 &&
      bytes[start:start + 5] == b"Adobe" {
      adobe_transform = bytes[start + 11].to_int()
    }
    pos = end
  }
  guard sof_marker != -1 else { return None }
  Some({
    sof_marker,
    sof_pos,
    width,
    height,
    ids,
    adobe_transform,
    max_dht_selector,
  })
}

///|
/// Rewrite SOF1 -> SOF0 (when valid) and remap 3-component IDs to [1, 2, 3]
/// so `wasmoffice/image` can decode baseline/progressive JPEGs with non-JFIF IDs.
fn normalize_jpeg_for_raster(
  bytes : Bytes,
  summary : JpegHeaderSummary,
  remap_ids : Bool,
  rewrite_sof1 : Bool,
) -> Bytes {
  let out = FixedArray::makei(bytes.length(), i => bytes[i])
  if rewrite_sof1 && summary.sof_marker == 0xc1 {
    let mut marker_at = summary.sof_pos
    while marker_at < bytes.length() && bytes[marker_at] == b'\xff' {
      marker_at += 1
    }
    if marker_at < bytes.length() && bytes[marker_at] == b'\xc1' {
      out[marker_at] = b'\xc0'
    }
  }
  if remap_ids && summary.ids.length() == 3 {
    let orig = summary.ids
    let map_id = fn(id : Int32) -> Byte {
      for i in 0..<3 {
        if orig[i] == id {
          return (i + 1).to_byte()
        }
      }
      id.to_byte()
    }
    let mut pos = 2
    let mut restart_interval = 0
    while pos < bytes.length() {
      guard jpeg_ext_segment(bytes, pos) is Some((marker, start, end)) else {
        break
      }
      if marker == 0xd9 {
        break
      }
      if marker == 0xdd && end - start == 2 {
        restart_interval = (bytes[start].to_int() << 8) |
          bytes[start + 1].to_int()
      } else if marker == 0xc0 || marker == 0xc1 || marker == 0xc2 {
        for i in 0..<3 {
          out[start + 6 + i * 3] = (i + 1).to_byte()
        }
      } else if marker == 0xda {
        let count = bytes[start].to_int()
        if end - start >= 1 + count * 2 {
          for i in 0..<count {
            let at = start + 1 + i * 2
            out[at] = map_id(bytes[at].to_int())
          }
        }
        if summary.sof_marker != 0xc2 {
          break
        }
        // Advance past progressive entropy data to normalize subsequent scans.
        guard jpeg_ext_scan_entropy(bytes, end, restart_interval)
          is Some((_, next)) else {
          break
        }
        pos = next
        continue
      }
      pos = end
    }
  }
  Bytes::from_array(out)
}

///|
fn cmyk_samples_to_rgba(
  width : Int32,
  height : Int32,
  samples : Bytes,
  adobe_transform : Int32,
) -> Bytes {
  let pixels = width * height
  let out = FixedArray::make(pixels * 4, b'\xff')
  for i in 0..<pixels {
    let src = i * 4
    let dst = i * 4
    let c0 = samples[src].to_int()
    let c1 = samples[src + 1].to_int()
    let c2 = samples[src + 2].to_int()
    let k_inv = samples[src + 3].to_int()
    let (ri, gi, bi) = if adobe_transform == 2 {
      jpeg_ext_ycbcr_to_rgb(c0, c1, c2)
    } else {
      (c0, c1, c2)
    }
    out[dst] = ((ri * k_inv + 127) / 255).to_byte()
    out[dst + 1] = ((gi * k_inv + 127) / 255).to_byte()
    out[dst + 2] = ((bi * k_inv + 127) / 255).to_byte()
    out[dst + 3] = b'\xff'
  }
  Bytes::from_array(out)
}

///|
fn decode_any_jpeg(
  bytes : Bytes,
  exif_orientation : Bool,
) -> (Int32, Int32, Bytes)? {
  guard inspect_jpeg_header(bytes) is Some(summary) else { return None }
  let w = summary.width
  let h = summary.height
  guard w > 0 &&
    h > 0 &&
    w <= jpeg_ext_max_dim &&
    h <= jpeg_ext_max_dim &&
    w.to_int64() * h.to_int64() <= jpeg_ext_max_pixels else {
    return None
  }
  let nc = summary.ids.length()
  let orientation = if exif_orientation {
    lenient_exif_orientation(bytes)
  } else {
    1
  }
  if nc == 4 {
    let prepared = if summary.sof_marker == 0xc1 &&
      summary.max_dht_selector <= 1 {
      normalize_jpeg_for_raster(bytes, summary, false, true)
    } else {
      bytes
    }
    let decoded = try {
      let (dw, dh, samples) = @raster.decode_cmyk_jpeg(prepared)
      if dw == w && dh == h && samples.length() == w * h * 4 {
        Some(
          (w, h, cmyk_samples_to_rgba(w, h, samples, summary.adobe_transform)),
        )
      } else {
        None
      }
    } catch {
      _ => None
    }
    let result = match decoded {
      Some(r) => Some(r)
      None => decode_jpeg_extended(bytes)
    }
    return result.map(r => orient_raster(r.0, r.1, r.2, orientation))
  }
  let is_rgb = nc == 3 &&
    (
      summary.adobe_transform == 0 ||
      (summary.adobe_transform == -1 && summary.ids == [82, 71, 66])
    )
  if !is_rgb && summary.sof_marker != 0xc1 {
    let remap = nc == 3 && summary.ids != [1, 2, 3]
    let prepared = if remap {
      normalize_jpeg_for_raster(bytes, summary, true, false)
    } else {
      bytes
    }
    let fast = try {
      let img = @raster.decode_jpeg(prepared, inverse=jpeg_idct).to_rgba8()
      if img.width == w && img.height == h && img.data.length() == w * h * 4 {
        Some((w, h, img.data))
      } else {
        None
      }
    } catch {
      _ => None
    }
    if fast is Some((dw, dh, rgba)) {
      return Some(orient_raster(dw, dh, rgba, orientation))
    }
  }
  if !is_rgb && summary.sof_marker == 0xc1 && summary.max_dht_selector <= 1 {
    let remap = nc == 3 && summary.ids != [1, 2, 3]
    let prepared = normalize_jpeg_for_raster(bytes, summary, remap, true)
    let fast = try {
      let img = @raster.decode_jpeg(prepared, inverse=jpeg_idct).to_rgba8()
      if img.width == w && img.height == h && img.data.length() == w * h * 4 {
        Some((w, h, img.data))
      } else {
        None
      }
    } catch {
      _ => None
    }
    if fast is Some((dw, dh, rgba)) {
      return Some(orient_raster(dw, dh, rgba, orientation))
    }
  }
  decode_jpeg_extended(bytes).map(r => orient_raster(r.0, r.1, r.2, orientation))
}

///|
/// Decode any supported PNG, JPEG, GIF, BMP, or TIFF image to RGBA8 in pure
/// MoonBit for headless rendering, applying lenient EXIF orientation when
/// requested and downsampling oversized images to fit `(max_dim, max_pixels)`.
pub fn decode_raster(
  bytes : Bytes,
  exif_orientation~ : Bool = false,
  max_dim~ : Int32 = @layout.ImageDimension,
  max_pixels~ : Int32 = @layout.ImageBytes / 4,
) -> (Int32, Int32, Bytes)? {
  if bytes.length() < 4 {
    return None
  }
  let decoded : (Int32, Int32, Bytes)? = if bytes[0] == b'\xff' &&
    bytes[1] == b'\xd8' {
    match decode_plain_jpeg(bytes, exif_orientation) {
      Some(r) => Some(r)
      None => decode_any_jpeg(bytes, exif_orientation)
    }
  } else if bytes.length() >= 8 && bytes[0:8] == b"\x89PNG\x0d\x0a\x1a\x0a" {
    match decode_plain_png(bytes, exif_orientation) {
      Some(r) => Some(r)
      None => {
        let img = @raster.decode_png(bytes).to_rgba8() catch {
          _ => return None
        }
        guard img.width > 0 &&
          img.height > 0 &&
          img.data.length() == img.width * img.height * 4 else {
          return None
        }
        let orientation = if exif_orientation {
          lenient_exif_orientation(bytes)
        } else {
          1
        }
        Some(orient_raster(img.width, img.height, img.data, orientation))
      }
    }
  } else if bytes.length() >= 6 &&
    (bytes[0:6] == b"GIF87a" || bytes[0:6] == b"GIF89a") {
    let img = @raster.decode_gif(bytes).to_rgba8() catch { _ => return None }
    guard img.width > 0 &&
      img.height > 0 &&
      img.data.length() == img.width * img.height * 4 else {
      return None
    }
    Some((img.width, img.height, img.data))
  } else if bytes[0:2] == b"BM" {
    let img = @raster.decode_bmp(bytes).to_rgba8() catch { _ => return None }
    guard img.width > 0 &&
      img.height > 0 &&
      img.data.length() == img.width * img.height * 4 else {
      return None
    }
    Some((img.width, img.height, img.data))
  } else if tiff_rgb_dimensions(bytes) is Some(_) {
    return decode_tiff_rgb(bytes, max_pixels~)
  } else {
    None
  }
  guard decoded is Some((w, h, rgba)) else { return None }
  let (tw, th) = fit_raster_dimensions(w, h, max_dim, max_pixels)
  if tw == w && th == h {
    Some((w, h, rgba))
  } else {
    Some((tw, th, downsample_rgba(w, h, rgba, tw, th)))
  }
}

///|
/// Decode a PDF JPEG stream to full natural RGBA8 pixels without applying EXIF
/// orientation or rejecting ICC/XMP/Photoshop/Adobe/trailing metadata.
pub fn decode_pdf_jpeg_rgba(bytes : Bytes) -> (Int32, Int32, Bytes)? {
  match decode_plain_jpeg(bytes, false) {
    Some(r) => Some(r)
    None => decode_any_jpeg(bytes, false)
  }
}

///|
/// Validate a cached `bmp:` glyph PNG against `FontBudget` and PNG `IHDR` bounds,
/// then decode it to RGBA8 with an optional output byte cap.
pub fn decode_bitmap_glyph_rgba(
  probe : @layout.TextProbe,
  key : String,
  max_bytes? : Int32,
) -> (Int32, Int32, Bytes) raise @failure.Failure {
  if max_bytes is Some(limit) && limit < 0 {
    @failure.reject("invalid-operation", "maxBytes must be non-negative")
  }
  let (w, h, png_bytes) = match probe.validated_bitmap_glyph(key) {
    Ok(Some(entry)) => entry
    Ok(None) =>
      @failure.reject("missing-image", "Unknown bitmap glyph key", part=key)
    Err(code) =>
      @failure.reject(
        code,
        "Bitmap glyph failed budget or PNG validation",
        part=key,
      )
  }
  let expected_bytes = w.to_int64() * h.to_int64() * 4L
  if max_bytes is Some(limit) && expected_bytes > limit.to_int64() {
    @failure.reject(
      "limit-exceeded",
      "Decoded bitmap glyph exceeds maxBytes budget",
      part=key,
    )
  }
  let (max_pixels, _) = probe.bitmap_budget()
  guard decode_raster(
      png_bytes,
      exif_orientation=false,
      max_dim=@layout.BitmapMaxEdge,
      max_pixels~,
    )
    is Some((dw, dh, rgba)) &&
    dw == w &&
    dh == h &&
    rgba.length().to_int64() == expected_bytes else {
    @failure.reject(
      "bitmap-invalid-image",
      "Bitmap glyph PNG could not be decoded to matching RGBA dimensions",
      part=key,
    )
  }
  if max_bytes is Some(limit) && rgba.length().to_int64() > limit.to_int64() {
    @failure.reject(
      "limit-exceeded",
      "Decoded bitmap glyph exceeds maxBytes budget",
      part=key,
    )
  }
  (dw, dh, rgba)
}

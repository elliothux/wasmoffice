///|
priv struct TiffField {
  offset : Int32
  size : Int32
  count : Int64
}

///|
priv struct TiffRgb {
  width : Int32
  height : Int32
  channels : Int32
  sample_bytes : Int32
  little : Bool
  associated : Bool
  row_offsets : Array[Int32]
}

///|
fn tiff_rgb_uint(
  bytes : BytesView,
  offset : Int32,
  size : Int32,
  little : Bool,
) -> Int64 {
  let mut value = 0L
  for i in 0..<size {
    let index = if little { size - 1 - i } else { i }
    value = value * 256 + bytes[offset + index].to_int().to_int64()
  }
  value
}

///|
fn tiff_rgb_range(
  read_at : (Int32, Int32) -> BytesView raise @failure.Failure,
  offset : Int32,
  size : Int32,
) -> BytesView raise @failure.Failure {
  let bytes = read_at(offset, size)
  guard bytes.length() == size else {
    @failure.reject("truncated-source", "Incomplete TIFF source range", offset~)
  }
  bytes
}

///|
fn tiff_rgb_fields(
  directory : BytesView,
  ifd : Int64,
  length : Int64,
  little : Bool,
) -> Map[Int32, TiffField]? {
  let read = (at, size) => tiff_rgb_uint(directory, at, size, little)
  let count = (directory.length() - 4) / 12
  let end = ifd + 2 + directory.length().to_int64()
  guard read(count * 12, 4) == 0 else { return None }
  let fields : Map[Int32, TiffField] = Map([])
  for index in 0..<count {
    let entry = index * 12
    let tag = read(entry, 2).to_int()
    let kind = read(entry + 2, 2).to_int()
    let items = read(entry + 4, 4)
    let size = match kind {
      1 | 2 | 6 | 7 => 1
      3 | 8 => 2
      4 | 9 | 11 | 13 => 4
      5 | 10 | 12 => 8
      _ => return None
    }
    let payload = items * size.to_int64()
    let offset = if payload <= 4 {
      ifd + (2 + entry + 8).to_int64()
    } else {
      read(entry + 8, 4)
    }
    guard offset >= 8 &&
      offset <= length - payload &&
      (payload <= 4 || offset + payload <= ifd || offset >= end) else {
      return None
    }
    match tag {
      322 | 323 | 324 | 325 | 330 => return None
      254
      | 255
      | 256
      | 257
      | 258
      | 259
      | 262
      | 266
      | 273
      | 274
      | 277
      | 278
      | 279
      | 284
      | 317
      | 338
      | 339 => {
        guard items > 0 &&
          !fields.contains(tag) &&
          (
            kind == 3 ||
            (kind == 4 && [254, 256, 257, 273, 278, 279].contains(tag))
          ) else {
          return None
        }
        fields[tag] = { offset: offset.to_int(), size, count: items, }
      }
      _ => ()
    }
  }
  Some(fields)
}

///|
fn read_tiff_rgb(
  length : Int32,
  read_at : (Int32, Int32) -> BytesView raise @failure.Failure,
) -> TiffRgb? raise @failure.Failure {
  guard length >= 14 else { return None }
  let header = tiff_rgb_range(read_at, 0, 8)
  let little = match header[:2] {
    b"II" => true
    b"MM" => false
    _ => return None
  }
  guard tiff_rgb_uint(header, 2, 2, little) == 42 else { return None }
  let length = length.to_int64()
  let ifd_start = tiff_rgb_uint(header, 4, 4, little)
  guard ifd_start >= 8 && ifd_start <= length - 6 else { return None }
  let size = tiff_rgb_range(read_at, ifd_start.to_int(), 2)
  let entries = tiff_rgb_uint(size, 0, 2, little)
  let directory_size = entries * 12 + 4
  let ifd_end = ifd_start + 2 + directory_size
  guard entries <= 512 && ifd_end <= length else { return None }
  let directory_start = ifd_start.to_int() + 2
  let directory = tiff_rgb_range(
    read_at,
    directory_start,
    directory_size.to_int(),
  )
  guard tiff_rgb_fields(directory, ifd_start, length, little) is Some(fields) else {
    return None
  }
  let values = (field : TiffField) => {
    let size = field.count.to_int() * field.size
    if size <= 4 {
      let offset = field.offset - directory_start
      directory[offset:offset + size]
    } else {
      tiff_rgb_range(read_at, field.offset, size)
    }
  }
  let scalar = (tag : Int32, fallback : Int64) => {
    match fields.get(tag) {
      None => fallback
      Some(field) =>
        if field.count == 1 {
          tiff_rgb_uint(
            directory,
            field.offset - directory_start,
            field.size,
            little,
          )
        } else {
          -1L
        }
    }
  }
  guard scalar(254, 0) == 0 &&
    scalar(255, 1) == 1 &&
    scalar(259, 1) == 1 &&
    scalar(262, -1) == 2 &&
    scalar(266, 1) == 1 &&
    scalar(274, 1) == 1 &&
    scalar(284, 1) == 1 &&
    scalar(317, 1) == 1 else {
    return None
  }
  let width = scalar(256, -1)
  let height = scalar(257, -1)
  let channels = scalar(277, 1)
  let extra = scalar(338, 0)
  guard width > 0 &&
    width <= length / 3 &&
    height > 0 &&
    height <= length / 3 &&
    (
      (channels == 3 && !fields.contains(338)) ||
      (channels == 4 && (extra == 1 || extra == 2))
    ) else {
    return None
  }
  guard fields.get(258) is Some(bits) && bits.count == channels else {
    return None
  }
  let bit_values = values(bits)
  let depth = tiff_rgb_uint(bit_values, 0, bits.size, little)
  guard depth == 8 || depth == 16 else { return None }
  for channel in 0..<channels.to_int() {
    guard tiff_rgb_uint(bit_values, channel * bits.size, bits.size, little) ==
      depth else {
      return None
    }
  }
  if fields.get(339) is Some(sample_format) {
    guard sample_format.count == channels else { return None }
    let formats = values(sample_format)
    for channel in 0..<channels.to_int() {
      guard tiff_rgb_uint(
          formats,
          channel * sample_format.size,
          sample_format.size,
          little,
        ) ==
        1 else {
        return None
      }
    }
  }
  let rows = scalar(278, height).min(height)
  guard rows > 0 &&
    fields.get(273) is Some(offsets) &&
    fields.get(279) is Some(counts) else {
    return None
  }
  let strips = (height + rows - 1) / rows
  guard offsets.count == strips && counts.count == strips else { return None }
  let offset_values = values(offsets)
  let count_values = values(counts)
  let sample_bytes = depth / 8
  let stride = width * channels * sample_bytes
  guard stride <= length / height else { return None }
  let row_offsets = []
  for strip in 0..<strips.to_int() {
    let offset = tiff_rgb_uint(
      offset_values,
      strip * offsets.size,
      offsets.size,
      little,
    )
    let strip_rows = rows.min(height - strip.to_int64() * rows)
    let count = tiff_rgb_uint(
      count_values,
      strip * counts.size,
      counts.size,
      little,
    )
    guard count == strip_rows * stride &&
      offset >= 8 &&
      offset <= length - count &&
      (offset + count <= ifd_start || offset >= ifd_end) else {
      return None
    }
    for row in 0..<strip_rows.to_int() {
      row_offsets.push((offset + row.to_int64() * stride).to_int())
    }
  }
  Some({
    width: width.to_int(),
    height: height.to_int(),
    channels: channels.to_int(),
    sample_bytes: sample_bytes.to_int(),
    little,
    associated: extra == 1,
    row_offsets,
  })
}

///|
pub fn tiff_rgb_output_size(
  width : Int32,
  height : Int32,
  pixels : Int32,
) -> (Int32, Int32) {
  let scale = (pixels.to_double() / (width.to_double() * height.to_double()))
    .sqrt()
    .min(1)
    .min(@layout.ImageDimension.to_double() / width.to_double())
    .min(@layout.ImageDimension.to_double() / height.to_double())
  let w = (width.to_double() * scale).to_int().max(1)
  let h = (height.to_double() * scale).to_int().max(1)
  // Rounding an axis up to one pixel can put a thin image over budget.
  if w * h <= pixels {
    (w, h)
  } else if w >= h {
    (pixels / h, h)
  } else {
    (w, pixels / w)
  }
}

///|
fn TiffRgb::sample(self : TiffRgb, bytes : Bytes, offset : Int32) -> Int64 {
  let first = bytes[offset].to_int64()
  if self.sample_bytes == 1 {
    return first
  }
  let second = bytes[offset + 1].to_int64()
  if self.little {
    second * 256 + first
  } else {
    first * 256 + second
  }
}

///|
fn TiffRgb::max_sample(self : TiffRgb) -> Int64 {
  if self.sample_bytes == 1 {
    255L
  } else {
    65535L
  }
}

///|
fn tiff_rgb_byte(value : Int64, full : Int64) -> Byte {
  if full == 255 {
    return value.to_byte()
  }
  // Use integer rounding where the scaled numerator fits, including ordinary scans.
  if value > 70000000000000000L {
    return (value.to_double() / full.to_double() * 255)
      .round()
      .to_int()
      .to_byte()
  }
  let divisor = full.reinterpret_as_uint64()
  ((value.reinterpret_as_uint64() * 255 + divisor / 2) / divisor).to_byte()
}

///|
fn TiffRgb::copy_rgba(
  self : TiffRgb,
  bytes : Bytes,
  rgba : FixedArray[Byte],
) -> Bool {
  let full = self.max_sample()
  let step = self.sample_bytes
  let pixel_bytes = step * self.channels
  for y, row in self.row_offsets {
    for x in 0..<self.width {
      let source = row + x * pixel_bytes
      let target = (y * self.width + x) * 4
      let alpha = if self.channels == 4 {
        self.sample(bytes, source + 3 * step)
      } else {
        full
      }
      let color_full = if self.associated && alpha > 0 { alpha } else { full }
      for channel in 0..<3 {
        let value = self.sample(bytes, source + channel * step)
        guard !self.associated || value <= alpha else { return false }
        rgba[target + channel] = tiff_rgb_byte(value, color_full)
      }
      rgba[target + 3] = tiff_rgb_byte(alpha, full)
    }
  }
  true
}

///|
/// A constant source rectangle gives the same area average for every enclosed
/// output pixel, regardless of the fractional edges of its sampling footprint.
fn TiffRgb::constant_span(
  self : TiffRgb,
  bytes : Bytes,
  first_row : Int32,
  last_row : Int32,
  first_pixel : Int32,
  last_pixel : Int32,
) -> Bool {
  let stride = self.sample_bytes * self.channels
  let left = first_pixel * stride
  let start = self.row_offsets[first_row] + left
  let length = (last_pixel - first_pixel + 1) * stride
  guard bytes.range_equal(
    bytes,
    start~,
    other_start=start + stride,
    len=length - stride,
  ) else {
    return false
  }
  for row = first_row + 1; row <= last_row; row = row + 1 {
    guard bytes.range_equal(
      bytes,
      start~,
      other_start=self.row_offsets[row] + left,
      len=length,
    ) else {
      return false
    }
  }
  true
}

///|
fn TiffRgb::sample_rgba(
  self : TiffRgb,
  bytes : Bytes,
  width : Int32,
  height : Int32,
  rgba : FixedArray[Byte],
) -> Bool {
  // Integer edge overlaps give each output pixel the same total area, even at
  // fractional source boundaries. Accumulate colors in premultiplied form.
  let source_width = self.width.to_int64()
  let source_height = self.height.to_int64()
  let target_width = width.to_int64()
  let target_height = height.to_int64()
  let area = source_width * source_height
  let full = self.max_sample()
  let step = self.sample_bytes
  let pixel_bytes = step * self.channels
  for y in 0..<height {
    let top = y.to_int64() * source_height
    let bottom = top + source_height
    let first_row = (top / target_height).to_int()
    let last_row = ((bottom - 1) / target_height).to_int()
    for x = 0; x < width; {
      let left = x.to_int64() * source_width
      let right = left + source_width
      let mut alpha_sum = 0L
      let mut red = 0L
      let mut green = 0L
      let mut blue = 0L
      let first_pixel = (left / target_width).to_int()
      let last_pixel = ((right - 1) / target_width).to_int()
      for sy = first_row; sy <= last_row; sy = sy + 1 {
        let row = self.row_offsets[sy]
        let y = sy.to_int64() * target_height
        let weight_y = bottom.min(y + target_height) - top.max(y)
        for sx = first_pixel; sx <= last_pixel; sx = sx + 1 {
          let offset = row + sx * pixel_bytes
          let x = sx.to_int64() * target_width
          let weight = (right.min(x + target_width) - left.max(x)) * weight_y
          let alpha = if self.channels == 4 {
            self.sample(bytes, offset + 3 * step)
          } else {
            full
          }
          let r = self.sample(bytes, offset)
          let g = self.sample(bytes, offset + step)
          let b = self.sample(bytes, offset + 2 * step)
          guard !self.associated || (r <= alpha && g <= alpha && b <= alpha) else {
            return false
          }
          let color_weight = weight *
            (if self.associated { full } else { alpha })
          alpha_sum += weight * alpha
          red += r * color_weight
          green += g * color_weight
          blue += b * color_weight
        }
      }
      let target = (y * width + x) * 4
      if alpha_sum > 0 {
        let color_full = alpha_sum * full
        rgba[target] = tiff_rgb_byte(red, color_full)
        rgba[target + 1] = tiff_rgb_byte(green, color_full)
        rgba[target + 2] = tiff_rgb_byte(blue, color_full)
      }
      rgba[target + 3] = tiff_rgb_byte(alpha_sum, area * full)
      let end = (x + 16).min(width)
      if x % 16 == 0 &&
        end > x + 1 &&
        self.constant_span(
          bytes,
          first_row,
          last_row,
          first_pixel,
          ((end.to_int64() * source_width - 1) / target_width).to_int(),
        ) {
        if alpha_sum > 0 {
          for pixel = x + 1; pixel < end; pixel = pixel + 1 {
            rgba.blit_to(
              rgba,
              src_offset=target,
              dst_offset=(y * width + pixel) * 4,
              len=4,
            )
          }
        }
        continue end
      }
      continue x + 1
    }
  }
  true
}

///|
fn read_memory_tiff_rgb(bytes : Bytes) -> TiffRgb? {
  read_tiff_rgb(bytes.length(), (offset, size) => bytes[offset:offset + size]) catch {
    _ => None
  }
}

///|
/// Validate TIFF metadata without reading strip pixels or verifying a CRC.
/// Returns source dimensions, which can exceed the decoded output pixel budget.
pub fn tiff_rgb_dimensions_at(
  length : Int32,
  read_at : (Int32, Int32) -> BytesView raise @failure.Failure,
) -> (Int32, Int32)? raise @failure.Failure {
  read_tiff_rgb(length, read_at).map(image => (image.width, image.height))
}

///|
/// Validate TIFF metadata and return the original image dimensions.
pub fn tiff_rgb_dimensions(bytes : Bytes) -> (Int32, Int32)? {
  read_memory_tiff_rgb(bytes).map(image => (image.width, image.height))
}

///|
/// Decode a single classic TIFF RGB image to straight RGBA within the raster budget.
pub fn decode_tiff_rgb(
  bytes : Bytes,
  max_pixels? : Int32,
) -> (Int32, Int32, Bytes)? {
  guard read_memory_tiff_rgb(bytes) is Some(image) else { return None }
  let output_limit = @layout.ImageBytes / 4
  let budget = max_pixels.unwrap_or(output_limit).min(output_limit)
  guard budget > 0 else { return None }
  let (width, height) = tiff_rgb_output_size(image.width, image.height, budget)
  let rgba : FixedArray[Byte] = FixedArray::make(width * height * 4, 0)
  let valid = if width == image.width && height == image.height {
    image.copy_rgba(bytes, rgba)
  } else {
    image.sample_rgba(bytes, width, height, rgba)
  }
  if valid {
    Some((width, height, rgba.unsafe_reinterpret_as_bytes()))
  } else {
    None
  }
}

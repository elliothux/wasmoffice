///|
/// Pure MoonBit PNG-to-RGBA8 decoder (zero external dependencies, reusing
/// `moonbitlang/core/compress/zlib`). Supports non-interlaced grayscale (1/2/4/8-bit),
/// RGB (8-bit), indexed palette (1/2/4/8-bit with `PLTE`+`tRNS`), grayscale+alpha (8-bit),
/// and RGBA (8-bit) with all 5 standard PNG scanline filters.

///|
const MAX_PNG_PIXELS : Int64 = 16_777_216L

///|
const MAX_PNG_IDAT_BYTES : Int64 = 67_108_864L

///|
fn png_u32_be(bytes : Bytes, offset : Int32) -> UInt32 {
  (bytes[offset].to_uint() << 24) |
  (bytes[offset + 1].to_uint() << 16) |
  (bytes[offset + 2].to_uint() << 8) |
  bytes[offset + 3].to_uint()
}

///|
pub fn has_png_signature(bytes : Bytes) -> Bool {
  bytes.length() >= 8 &&
  bytes[0] == b'\x89' &&
  bytes[1] == b'\x50' &&
  bytes[2] == b'\x4E' &&
  bytes[3] == b'\x47' &&
  bytes[4] == b'\x0D' &&
  bytes[5] == b'\x0A' &&
  bytes[6] == b'\x1A' &&
  bytes[7] == b'\x0A'
}

///|
fn paeth_predictor(a : Int32, b : Int32, c : Int32) -> Int32 {
  let p = a + b - c
  let pa = (p - a).abs()
  let pb = (p - b).abs()
  let pc = (p - c).abs()
  if pa <= pb && pa <= pc {
    a
  } else if pb <= pc {
    b
  } else {
    c
  }
}

///|
fn unpack_sample(row : Array[Byte], x : Int32, bit_depth : Int32) -> Int32 {
  match bit_depth {
    8 => row[x].to_int()
    4 => {
      let b = row[x / 2].to_int()
      if x % 2 == 0 {
        (b >> 4) & 0x0F
      } else {
        b & 0x0F
      }
    }
    2 => {
      let b = row[x / 4].to_int()
      (b >> (6 - x % 4 * 2)) & 0x03
    }
    1 => {
      let b = row[x / 8].to_int()
      (b >> (7 - x % 8)) & 0x01
    }
    _ => 0
  }
}

///|
fn scale_gray_sample(sample : Int32, bit_depth : Int32) -> Byte {
  match bit_depth {
    8 => sample.to_byte()
    4 => (sample * 17).to_byte()
    2 => (sample * 85).to_byte()
    1 => if sample != 0 { b'\xFF' } else { b'\x00' }
    _ => b'\x00'
  }
}

///|
fn chunk_type_eq(
  bytes : Bytes,
  offset : Int32,
  a : Byte,
  b : Byte,
  c : Byte,
  d : Byte,
) -> Bool {
  bytes[offset] == a &&
  bytes[offset + 1] == b &&
  bytes[offset + 2] == c &&
  bytes[offset + 3] == d
}

///|
/// Decodes PNG bytes into an unpremultiplied RGBA8 `OutputImageAsset`.
pub fn decode_png_rgba(
  bytes : Bytes,
  img_id : UInt64,
  img_ver : UInt64,
  part_name~ : String = "png",
) -> @print.OutputImageAsset raise @base.CoreError {
  if !has_png_signature(bytes) {
    raise @base.CorruptFormat(part=part_name, reason="invalid PNG signature")
  }
  let total_len = bytes.length().to_int64()
  let mut pos = 8L
  let mut saw_ihdr = false
  let mut saw_iend = false
  let mut width = 0
  let mut height = 0
  let mut bit_depth = 0
  let mut color_type = 0
  let mut palette : Bytes? = None
  let mut trns : Bytes? = None
  let idat : Array[Byte] = []
  while pos + 12L <= total_len {
    let chunk_len = png_u32_be(bytes, pos.to_int()).to_int64()
    let type_off = (pos + 4L).to_int()
    let data_off = pos + 8L
    let data_end = data_off + chunk_len
    let next_pos = data_end + 4L
    if next_pos > total_len || chunk_len < 0L {
      raise @base.CorruptFormat(part=part_name, reason="truncated PNG chunk")
    }
    if chunk_type_eq(bytes, type_off, b'I', b'H', b'D', b'R') {
      if saw_ihdr || chunk_len != 13L {
        raise @base.CorruptFormat(part=part_name, reason="invalid PNG IHDR")
      }
      let d = data_off.to_int()
      let w_u = png_u32_be(bytes, d)
      let h_u = png_u32_be(bytes, d + 4)
      if w_u == 0U || h_u == 0U || w_u > 0x7FFF_FFFFU || h_u > 0x7FFF_FFFFU {
        raise @base.CorruptFormat(
          part=part_name,
          reason="invalid PNG dimensions",
        )
      }
      width = w_u.reinterpret_as_int()
      height = h_u.reinterpret_as_int()
      if width.to_int64() * height.to_int64() > MAX_PNG_PIXELS {
        raise @base.UnsupportedConstruct(
          reason="PNG exceeds max pixel limit: \{width}x\{height}",
        )
      }
      bit_depth = bytes[d + 8].to_int()
      color_type = bytes[d + 9].to_int()
      let compression = bytes[d + 10].to_int()
      let filter_method = bytes[d + 11].to_int()
      let interlace = bytes[d + 12].to_int()
      if compression != 0 || filter_method != 0 {
        raise @base.CorruptFormat(
          part=part_name,
          reason="unsupported PNG compression or filter method",
        )
      }
      if interlace != 0 {
        raise @base.UnsupportedConstruct(
          reason="interlaced PNG is not supported: \{part_name}",
        )
      }
      saw_ihdr = true
    } else if chunk_type_eq(bytes, type_off, b'P', b'L', b'T', b'E') {
      if chunk_len == 0L || chunk_len > 768L || chunk_len % 3L != 0L {
        raise @base.CorruptFormat(part=part_name, reason="invalid PNG PLTE")
      }
      palette = Some(bytes[data_off.to_int():data_end.to_int()].to_owned())
    } else if chunk_type_eq(bytes, type_off, b't', b'R', b'N', b'S') {
      if chunk_len > 768L {
        raise @base.CorruptFormat(part=part_name, reason="invalid PNG tRNS")
      }
      trns = Some(bytes[data_off.to_int():data_end.to_int()].to_owned())
    } else if chunk_type_eq(bytes, type_off, b'I', b'D', b'A', b'T') {
      if idat.length().to_int64() + chunk_len > MAX_PNG_IDAT_BYTES {
        raise @base.UnsupportedConstruct(
          reason="PNG IDAT exceeds size limit: \{part_name}",
        )
      }
      for k in data_off.to_int()..<data_end.to_int() {
        idat.push(bytes[k])
      }
    } else if chunk_type_eq(bytes, type_off, b'I', b'E', b'N', b'D') {
      saw_iend = true
      break
    }
    pos = next_pos
  }
  if !saw_ihdr || !saw_iend || idat.is_empty() {
    raise @base.CorruptFormat(
      part=part_name,
      reason="incomplete PNG chunk stream",
    )
  }
  let valid_combo = match (color_type, bit_depth) {
    (0, 1) | (0, 2) | (0, 4) | (0, 8) => true
    (2, 8) => true
    (3, 1) | (3, 2) | (3, 4) | (3, 8) => true
    (4, 8) => true
    (6, 8) => true
    _ => false
  }
  if !valid_combo {
    raise @base.UnsupportedConstruct(
      reason="unsupported PNG color_type=\{color_type} bit_depth=\{bit_depth}",
    )
  }
  let channels = match color_type {
    0 | 3 => 1
    4 => 2
    2 => 3
    _ => 4
  }
  let bits_per_pixel = channels * bit_depth
  let row_bytes = ((width.to_int64() * bits_per_pixel.to_int64() + 7L) / 8L).to_int()
  let filter_bpp = if bits_per_pixel >= 8 { bits_per_pixel / 8 } else { 1 }
  let stride = 1 + row_bytes
  let expected_len_64 = height.to_int64() * stride.to_int64()
  if expected_len_64 > 0x7FFF_FFFFL {
    raise @base.UnsupportedConstruct(reason="PNG decoded buffer exceeds Int32")
  }
  let expected_len = expected_len_64.to_int()
  let idat_bytes = Bytes::from_array(idat[:])
  let raw = @zlib.decompress(idat_bytes[:], max_output_bytes=expected_len) catch {
    err =>
      raise @base.CorruptFormat(
        part=part_name,
        reason="PNG zlib decompress failed: \{err.to_string()}",
      )
  }
  if raw.length() != expected_len {
    raise @base.CorruptFormat(
      part=part_name,
      reason="PNG scanline length mismatch: expected \{expected_len}, got \{raw.length()}",
    )
  }
  let mut prev_row : Array[Byte] = Array::make(row_bytes, b'\x00')
  let mut curr_row : Array[Byte] = Array::make(row_bytes, b'\x00')
  let rgba : Array[Byte] = Array(capacity=width * height * 4)
  let trns_gray_key : Int32? = match (color_type, trns) {
    (0, Some(t)) if t.length() >= 2 =>
      Some(((t[0].to_int() << 8) | t[1].to_int()) & 0xFF)
    _ => None
  }
  let trns_rgb_key : (Byte, Byte, Byte)? = match (color_type, trns) {
    (2, Some(t)) if t.length() >= 6 => Some((t[1], t[3], t[5]))
    _ => None
  }
  for y in 0..<height {
    let src_base = y * stride
    let filter = raw[src_base].to_int()
    for x in 0..<row_bytes {
      let raw_b = raw[src_base + 1 + x].to_int()
      let left = if x >= filter_bpp {
        curr_row[x - filter_bpp].to_int()
      } else {
        0
      }
      let up = prev_row[x].to_int()
      let up_left = if x >= filter_bpp {
        prev_row[x - filter_bpp].to_int()
      } else {
        0
      }
      let recon = match filter {
        0 => raw_b
        1 => (raw_b + left) & 0xFF
        2 => (raw_b + up) & 0xFF
        3 => (raw_b + (left + up) / 2) & 0xFF
        4 => (raw_b + paeth_predictor(left, up, up_left)) & 0xFF
        _ =>
          raise @base.CorruptFormat(
            part=part_name,
            reason="invalid PNG filter type \{filter}",
          )
      }
      curr_row[x] = recon.to_byte()
    }
    match color_type {
      0 =>
        for x in 0..<width {
          let sample = unpack_sample(curr_row, x, bit_depth)
          let g = scale_gray_sample(sample, bit_depth)
          let a = match trns_gray_key {
            Some(k) if sample == k => b'\x00'
            _ => b'\xFF'
          }
          rgba.push(g)
          rgba.push(g)
          rgba.push(g)
          rgba.push(a)
        }
      2 =>
        for x in 0..<width {
          let off = x * 3
          let r = curr_row[off]
          let g = curr_row[off + 1]
          let b = curr_row[off + 2]
          let a = match trns_rgb_key {
            Some((kr, kg, kb)) if r == kr && g == kg && b == kb => b'\x00'
            _ => b'\xFF'
          }
          rgba.push(r)
          rgba.push(g)
          rgba.push(b)
          rgba.push(a)
        }
      3 => {
        guard palette is Some(pal) else {
          raise @base.CorruptFormat(
            part=part_name,
            reason="indexed PNG missing PLTE chunk",
          )
        }
        let pal_count = pal.length() / 3
        for x in 0..<width {
          let idx = unpack_sample(curr_row, x, bit_depth)
          if idx >= pal_count {
            raise @base.CorruptFormat(
              part=part_name,
              reason="indexed PNG palette index out of range",
            )
          }
          let po = idx * 3
          let a = match trns {
            Some(t) if idx < t.length() => t[idx]
            _ => b'\xFF'
          }
          rgba.push(pal[po])
          rgba.push(pal[po + 1])
          rgba.push(pal[po + 2])
          rgba.push(a)
        }
      }
      4 =>
        for x in 0..<width {
          let off = x * 2
          let g = curr_row[off]
          let a = curr_row[off + 1]
          rgba.push(g)
          rgba.push(g)
          rgba.push(g)
          rgba.push(a)
        }
      _ =>
        for x in 0..<width {
          let off = x * 4
          rgba.push(curr_row[off])
          rgba.push(curr_row[off + 1])
          rgba.push(curr_row[off + 2])
          rgba.push(curr_row[off + 3])
        }
    }
    let tmp = prev_row
    prev_row = curr_row
    curr_row = tmp
  }
  let asset : @print.OutputImageAsset = {
    img_id,
    img_ver,
    width,
    height,
    rgba_pixels: Bytes::from_array(rgba[:]),
  }
  asset.validate()
  asset
}

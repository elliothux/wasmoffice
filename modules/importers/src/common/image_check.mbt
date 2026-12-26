///|
/// Validated PNG or JPEG metadata extracted purely from container headers.
#derive(Eq, Debug)
pub(all) struct ValidatedImage {
  ext : String
  content_type : String
  width : Int32
  height : Int32
}

///|
fn be_u16(data : BytesView, offset : Int32) -> Int32 {
  (data[offset].to_int() << 8) | data[offset + 1].to_int()
}

///|
fn be_u32(data : BytesView, offset : Int32) -> UInt32 {
  (data[offset].to_uint() << 24) |
  (data[offset + 1].to_uint() << 16) |
  (data[offset + 2].to_uint() << 8) |
  data[offset + 3].to_uint()
}

///|
fn inspect_png(data : BytesView) -> ValidatedImage? {
  // 8-byte signature + 4-byte len + "IHDR" + 13-byte IHDR data = 29 bytes min
  if data.length() < 29 ||
    data[:8] != b"\x89PNG\r\n\x1a\n" ||
    data[12:16] != b"IHDR" ||
    be_u32(data, 8) < 13U {
    return None
  }
  let w_u = be_u32(data, 16)
  let h_u = be_u32(data, 20)
  if w_u == 0U || h_u == 0U || w_u > 65535U || h_u > 65535U {
    return None
  }
  Some({
    ext: "png",
    content_type: "image/png",
    width: w_u.reinterpret_as_int(),
    height: h_u.reinterpret_as_int(),
  })
}

///|
fn inspect_jpeg(data : BytesView) -> ValidatedImage? {
  let len = data.length()
  if len < 4 || data[0] != b'\xff' || data[1] != b'\xd8' {
    return None
  }
  let mut pos = 2
  while pos + 1 < len {
    if data[pos] != b'\xff' {
      return None
    }
    while pos < len && data[pos] == b'\xff' {
      pos += 1
    }
    if pos >= len {
      return None
    }
    let marker = data[pos].to_int()
    pos += 1
    if marker == 0xd9 || marker == 0xda {
      return None
    }
    if marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7) {
      continue
    }
    if pos + 2 > len {
      return None
    }
    let seg_len = be_u16(data, pos)
    if seg_len < 2 || pos + seg_len > len {
      return None
    }
    if marker == 0xc0 ||
      marker == 0xc1 ||
      marker == 0xc2 ||
      marker == 0xc3 ||
      marker == 0xc5 ||
      marker == 0xc6 ||
      marker == 0xc7 ||
      marker == 0xc9 ||
      marker == 0xca ||
      marker == 0xcb ||
      marker == 0xcd ||
      marker == 0xce ||
      marker == 0xcf {
      if seg_len < 7 {
        return None
      }
      let height = be_u16(data, pos + 3)
      let width = be_u16(data, pos + 5)
      if width <= 0 || height <= 0 {
        return None
      }
      return Some({ ext: "jpg", content_type: "image/jpeg", width, height, })
    }
    pos += seg_len
  }
  None
}

///|
/// Validates PNG/JPEG header signature and dimensions, charging `budget.max_pixels`.
/// Returns `None` for unsupported, malformed, or over-budget images.
pub fn validate_image(
  bytes : Bytes,
  budget : ImportBudget,
  part~ : String = "",
) -> ValidatedImage? {
  let info = match inspect_png(bytes[:]) {
    Some(png) => png
    None =>
      match inspect_jpeg(bytes[:]) {
        Some(jpg) => jpg
        None => return None
      }
  }
  budget.charge_pixels(info.width, info.height, part~) catch {
    _ => return None
  }
  Some(info)
}

///|
pub fn tiff_exif_orientation(
  bytes : Bytes,
  tiff : Int32,
  end : Int32,
) -> Int32? {
  guard tiff >= 0 && end >= tiff && end <= bytes.length() else { return None }
  let length = end - tiff
  guard length >= 14 else { return None }
  let little = match bytes[tiff:tiff + 4] {
    b"II\x2a\x00" => true
    b"MM\x00\x2a" => false
    _ => return None
  }
  let read = fn(at : Int32, size : Int32) -> Int64 {
    let mut value = 0L
    for i in 0..<size {
      let index = if little { at + size - i - 1 } else { at + i }
      value = value * 256 + bytes[tiff + index].to_int().to_int64()
    }
    value
  }
  let mut orientation : Int32? = None
  let directory = fn(offset : Int64, root : Bool) -> Int64? {
    guard offset >= 8 && offset <= (length - 6).to_int64() else { return None }
    let at = offset.to_int()
    let count = read(at, 2).to_int()
    guard count <= (length - at - 6) / 12 else { return None }
    // Linked directories can carry metadata for other images.
    guard read(at + 2 + count * 12, 4) == 0 else { return None }
    let directory_end = at + 6 + count * 12
    let mut sub = 0L
    let mut density_tags = 0
    for i in 0..<count {
      let entry = at + 2 + i * 12
      match read(entry, 2).to_int() {
        0x0112 | 0xa001 as tag => {
          guard read(entry + 2, 2) == 3 && read(entry + 4, 4) == 1 else {
            return None
          }
          let value = read(entry + 8, 2).to_int()
          if tag == 0x0112 {
            guard (root || value == 1) &&
              value >= 1 &&
              value <= 8 &&
              orientation.unwrap_or(value) == value else {
              return None
            }
            orientation = Some(value)
          } else {
            guard value == 1 else { return None }
          }
        }
        0x8769 => {
          guard root &&
            sub == 0 &&
            read(entry + 2, 2) == 4 &&
            read(entry + 4, 4) == 1 else {
            return None
          }
          sub = read(entry + 8, 4)
          guard sub > offset else { return None }
        }
        0x011a | 0x011b as tag => {
          let bit = if tag == 0x011a { 1 } else { 2 }
          let ratio = read(entry + 8, 4)
          guard root &&
            (density_tags & bit) == 0 &&
            read(entry + 2, 2) == 5 &&
            read(entry + 4, 4) == 1 &&
            ratio >= directory_end.to_int64() &&
            ratio <= (length - 8).to_int64() else {
            return None
          }
          let numerator = read(ratio.to_int(), 4)
          let denominator = read(ratio.to_int() + 4, 4)
          // At Chromium's default 72 dpi the density-corrected size is unchanged.
          guard denominator > 0 && numerator == denominator * 72 else {
            return None
          }
          density_tags = density_tags | bit
        }
        0x0128 => {
          guard root &&
            (density_tags & 4) == 0 &&
            read(entry + 2, 2) == 3 &&
            read(entry + 4, 4) == 1 &&
            read(entry + 8, 2) == 2 else {
            return None
          }
          density_tags = density_tags | 4
        }
        0x014a | 0x927c => return None
        _ => ()
      }
    }
    guard density_tags == 0 || density_tags == 7 else { return None }
    Some(sub)
  }
  guard directory(read(4, 4), true) is Some(sub) else { return None }
  if sub != 0 {
    guard directory(sub, false) is Some(0L) else { return None }
  }
  Some(orientation.unwrap_or(1))
}

///|
fn jpeg_orientation(bytes : Bytes) -> Int32? {
  let mut orientation = None
  for offset = 2; offset < bytes.length(); {
    guard bytes[offset] == b'\xff' else { return None }
    let mut marker = offset + 1
    while marker < bytes.length() && bytes[marker] == b'\xff' {
      marker += 1
    }
    guard marker + 2 < bytes.length() else { return None }
    if bytes[marker] == b'\xda' {
      break
    }
    let size = raster_uint(bytes, marker + 1, 2).to_int()
    guard size >= 2 && size <= bytes.length() - marker - 1 else { return None }
    let start = marker + 3
    let end = marker + 1 + size
    if bytes[marker] == b'\xe1' &&
      end - start >= 6 &&
      bytes[start:start + 6] == b"Exif\x00\x00" {
      guard orientation is None else { return None }
      guard tiff_exif_orientation(bytes, start + 6, end) is Some(value) else {
        return None
      }
      orientation = Some(value)
    }
    continue end
  }
  Some(orientation.unwrap_or(1))
}

///|
fn png_orientation(bytes : Bytes) -> Int32? {
  for offset = 8; offset <= bytes.length() - 12; {
    let size = raster_uint(bytes, offset, 4)
    guard size <= (bytes.length() - offset - 12).to_int64() else { return None }
    let start = offset + 8
    match bytes[offset + 4:start] {
      b"eXIf" =>
        return tiff_exif_orientation(bytes, start, start + size.to_int())
      b"IDAT" => break
      _ => ()
    }
    continue start + size.to_int() + 4
  }
  Some(1)
}

///|
fn display_raster_size(bytes : Bytes) -> (Int64, Int64)? {
  guard raster_header(bytes) is Some((kind, width, height)) &&
    width > 0 &&
    height > 0 else {
    return None
  }
  let orientation = match kind {
    "jpeg" => jpeg_orientation(bytes)
    "png" => png_orientation(bytes)
    // Extended WebP can carry EXIF with dimensions interpreted by the decoder.
    "webp" if bytes[12:16] == b"VP8X" && (bytes[20].to_int() & 8) != 0 => None
    _ => Some(1)
  }
  guard orientation is Some(value) else { return None }
  Some(if value >= 5 { (height, width) } else { (width, height) })
}

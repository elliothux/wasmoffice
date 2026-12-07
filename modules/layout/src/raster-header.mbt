///|
fn raster_uint(bytes : Bytes, offset : Int32, length : Int32) -> Int64 {
  let mut value = 0L
  for i = offset; i < offset + length; i = i + 1 {
    value = value * 256 + bytes[i].to_int().to_int64()
  }
  value
}

///|
fn raster_little(bytes : Bytes, offset : Int32, size : Int32) -> Int64 {
  let mut value = 0L
  for i in 0..<size {
    value = value | (bytes[offset + i].to_int().to_int64() << (i * 8))
  }
  value
}

///|
fn webp_dimensions(bytes : Bytes, total : Int64) -> RasterHeaderScan {
  guard bytes.length() >= 25 && bytes[0:4] == b"RIFF" && bytes[8:12] == b"WEBP" else {
    return InvalidRasterHeader
  }
  let end = raster_little(bytes, 4, 4) + 8
  let chunk = raster_little(bytes, 16, 4)
  guard end <= total && chunk + 20 <= end else { return InvalidRasterHeader }
  match bytes[12:16] {
    b"VP8X" if bytes.length() >= 30 && chunk == 10 =>
      RasterDimensions(
        "webp",
        1 + raster_little(bytes, 24, 3),
        1 + raster_little(bytes, 27, 3),
      )
    b"VP8L" if chunk >= 5 && bytes[20] == b'\x2f' => {
      let bits = raster_little(bytes, 21, 4)
      RasterDimensions("webp", 1 + (bits & 0x3fff), 1 + ((bits >> 14) & 0x3fff))
    }
    b"VP8 " if bytes.length() >= 30 &&
      chunk >= 10 &&
      bytes[23:26] == b"\x9d\x01\x2a" =>
      RasterDimensions(
        "webp",
        raster_little(bytes, 26, 2) & 0x3fff,
        raster_little(bytes, 28, 2) & 0x3fff,
      )
    _ => InvalidRasterHeader
  }
}

///|
fn bmp_dimensions(bytes : Bytes, total : Int64) -> RasterHeaderScan {
  guard bytes.length() >= 26 && bytes[0:2] == b"BM" else {
    return InvalidRasterHeader
  }
  let dib = raster_little(bytes, 14, 4)
  let pixels = raster_little(bytes, 10, 4)
  guard pixels >= 14 + dib && pixels <= total else {
    return InvalidRasterHeader
  }
  if dib == 12 && raster_little(bytes, 22, 2) == 1 {
    RasterDimensions(
      "bmp",
      raster_little(bytes, 18, 2),
      raster_little(bytes, 20, 2),
    )
  } else if dib >= 40 &&
    bytes.length() >= 30 &&
    raster_little(bytes, 26, 2) == 1 {
    let width = raster_little(bytes, 18, 4).to_int().to_int64()
    let height = raster_little(bytes, 22, 4).to_int().to_int64()
    RasterDimensions("bmp", width, height.abs())
  } else {
    InvalidRasterHeader
  }
}

///|
pub(all) enum RasterHeaderScan {
  RasterDimensions(String, Int64, Int64)
  RasterReadAt(Int64)
  InvalidRasterHeader
}

///|
/// Read dimensions only. Insertion still validates format-specific file boundaries.
pub fn raster_header(bytes : Bytes) -> (String, Int64, Int64)? {
  match raster_header_window(bytes, 0L, bytes.length().to_int64()) {
    RasterDimensions(kind, width, height) => Some((kind, width, height))
    _ => None
  }
}

///|
/// Walk JPEG markers without retaining or transferring their skipped payloads.
pub fn raster_header_window(
  bytes : Bytes,
  offset : Int64,
  total : Int64,
) -> RasterHeaderScan {
  let size = bytes.length()
  let end = offset + size.to_int64()
  let mut cursor = offset
  if offset == 0L {
    if size >= 33 &&
      bytes[0:8] == b"\x89PNG\x0d\x0a\x1a\x0a" &&
      raster_uint(bytes, 8, 4) == 13 &&
      bytes[12:16] == b"IHDR" {
      let width = raster_uint(bytes, 16, 4)
      let height = raster_uint(bytes, 20, 4)
      // PNG stores unsigned fields but only permits positive signed 31-bit dimensions.
      guard width <= 2147483647L && height <= 2147483647L else {
        return InvalidRasterHeader
      }
      return RasterDimensions("png", width, height)
    }
    if size >= 13 && (bytes[0:6] == b"GIF87a" || bytes[0:6] == b"GIF89a") {
      let width = raster_uint(bytes, 6, 1) + 256L * raster_uint(bytes, 7, 1)
      let height = raster_uint(bytes, 8, 1) + 256L * raster_uint(bytes, 9, 1)
      return RasterDimensions("gif", width, height)
    }
    if size >= 12 && bytes[0:4] == b"RIFF" && bytes[8:12] == b"WEBP" {
      return webp_dimensions(bytes, total)
    }
    if size >= 2 && bytes[0:2] == b"BM" {
      return bmp_dimensions(bytes, total)
    }
    guard size >= 4 && bytes[0:2] == b"\xff\xd8" else {
      return InvalidRasterHeader
    }
    cursor = 2L
  }
  while cursor <= total - 4L {
    if cursor >= end {
      return RasterReadAt(cursor)
    }
    guard bytes[(cursor - offset).to_int()] == b'\xff' else { break }
    cursor += 1L
    while cursor < end && bytes[(cursor - offset).to_int()] == b'\xff' {
      cursor += 1L
    }
    guard cursor <= total - 3L else { break }
    if cursor == end {
      return RasterReadAt(cursor - 1L)
    }
    let marker_at = cursor - 1L
    let marker = bytes[(cursor - offset).to_int()].to_int()
    cursor += 1L
    if marker == 0xda || marker == 0xd9 {
      break
    }
    if marker == 1 || (marker >= 0xd0 && marker <= 0xd7) {
      continue
    }
    if cursor + 2L > end {
      return RasterReadAt(marker_at)
    }
    let position = (cursor - offset).to_int()
    let length = raster_uint(bytes, position, 2)
    guard length >= 2L && length <= total - cursor else { break }
    if marker >= 0xc0 &&
      marker <= 0xcf &&
      marker != 0xc4 &&
      marker != 0xc8 &&
      marker != 0xcc &&
      length >= 8L {
      if cursor + 7L > end {
        return RasterReadAt(marker_at)
      }
      return RasterDimensions(
        "jpeg",
        raster_uint(bytes, position + 5, 2),
        raster_uint(bytes, position + 3, 2),
      )
    }
    cursor += length
  }
  InvalidRasterHeader
}

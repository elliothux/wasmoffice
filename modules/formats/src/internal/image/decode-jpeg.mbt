///|
fn orient_raster(
  width : Int32,
  height : Int32,
  pixels : Bytes,
  orientation : Int32,
) -> (Int32, Int32, Bytes) {
  if orientation == 1 {
    return (width, height, pixels)
  }
  let (out_width, out_height) = if orientation >= 5 {
    (height, width)
  } else {
    (width, height)
  }
  let oriented = Bytes::makei(pixels.length(), byte => {
    let x = byte / 4 % out_width
    let y = byte / 4 / out_width
    let (sx, sy) = match orientation {
      2 => (width - 1 - x, y)
      3 => (width - 1 - x, height - 1 - y)
      4 => (x, height - 1 - y)
      5 => (y, x)
      6 => (y, height - 1 - x)
      7 => (width - 1 - y, height - 1 - x)
      _ => (width - 1 - y, x)
    }
    pixels[(sy * width + sx) * 4 + byte % 4]
  })
  (out_width, out_height, oriented)
}

///|
/// Decode JPEG only when the browser would use the default grayscale or YCbCr path.
fn decode_plain_jpeg(
  bytes : Bytes,
  exif_orientation : Bool,
) -> (Int32, Int32, Bytes)? {
  let (_, _, width, height) = type_info(bytes) catch { _ => return None }
  let mut exif : Int32? = None
  for offset = 2; offset < bytes.length(); {
    guard bytes[offset] == b'\xff' else { return None }
    let mut marker = offset + 1
    while marker < bytes.length() && bytes[marker] == b'\xff' {
      marker += 1
    }
    guard marker + 2 < bytes.length() else { return None }
    let length = image_uint(bytes, marker + 1, 2).to_int()
    guard length >= 2 && length <= bytes.length() - marker - 1 else {
      return None
    }
    let start = marker + 3
    let end = marker + 1 + length
    match bytes[marker] {
      b'\xda' => break
      b'\xe0' =>
        if end - start < 5 || bytes[start:start + 5] != b"JFIF\x00" {
          return None
        }
      b'\xe1' => {
        guard exif is None &&
          end - start >= 6 &&
          bytes[start:start + 6] == b"Exif\x00\x00" &&
          @layout.tiff_exif_orientation(bytes, start + 6, end)
          is Some(orientation) &&
          (exif_orientation || orientation == 1) else {
          return None
        }
        exif = Some(orientation)
      }
      b'\xee' =>
        if end - start != 12 ||
          bytes[start:start + 5] != b"Adobe" ||
          bytes[start + 11] != b'\x01' {
          return None
        }
      b'\xc0' | b'\xc2' =>
        if end - start != 9 &&
          (
            end - start != 15 ||
            bytes[start + 6] != b'\x01' ||
            bytes[start + 9] != b'\x02' ||
            bytes[start + 12] != b'\x03'
          ) {
          return None
        }
      // shortcut: Keep ICC and other APP metadata on the host until the core
      // can reproduce the browser's interpretation.
      byte if byte >= b'\xe2' && byte <= b'\xef' => return None
      _ => ()
    }
    continue end
  }
  let image = @raster.decode_jpeg(bytes, inverse=jpeg_idct).to_rgba8() catch {
    _ => return None
  }
  guard image.width == width &&
    image.height == height &&
    image.data.length() == width * height * 4 else {
    return None
  }
  Some(orient_raster(width, height, image.data, exif.unwrap_or(1)))
}

///|
/// Prepare PNG or JPEG pixels when source color and raster rules are supported.
pub fn decode_plain_raster(
  bytes : Bytes,
  exif_orientation~ : Bool = false,
) -> (Int32, Int32, Bytes)? {
  if bytes.length() >= 2 && bytes[0:2] == b"\xff\xd8" {
    decode_plain_jpeg(bytes, exif_orientation)
  } else {
    decode_plain_png(bytes, exif_orientation)
  }
}

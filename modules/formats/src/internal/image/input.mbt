///|
pub const InputBytes : Int32 = 268435456

///|
fn image_uint(bytes : Bytes, offset : Int32, length : Int32) -> Int64 {
  let mut value = 0L
  for i = offset; i < offset + length; i = i + 1 {
    value = value * 256 + bytes[i].to_int().to_int64()
  }
  value
}

///|
pub fn type_info(
  bytes : Bytes,
) -> (String, String, Int32, Int32) raise @failure.Failure {
  guard bytes.length() <= InputBytes else {
    @failure.reject("limit-exceeded", "Image input exceeds budget")
  }
  guard @layout.raster_header(bytes) is Some((kind, width, height)) &&
    width > 0 &&
    height > 0 &&
    (
      (
        kind == "png" &&
        bytes.length() >= 45 &&
        bytes[bytes.length() - 12:bytes.length() - 4] == b"\x00\x00\x00\x00IEND"
      ) ||
      (kind == "jpeg" && bytes[bytes.length() - 2:] == b"\xff\xd9")
    ) else {
    @failure.reject("invalid-image", "Invalid PNG or JPEG image header")
  }
  (
    if kind == "png" {
      "png"
    } else {
      "jpg"
    },
    "image/" + kind,
    width.to_int(),
    height.to_int(),
  )
}

///|
/// Reject images whose decoded RGBA pixel buffer exceeds `max_bytes` using
/// header dimensions before allocating or decoding pixels.
pub fn check_decoded_byte_budget(
  bytes : Bytes,
  max_bytes : Int32,
  part : String,
) -> Unit raise @failure.Failure {
  guard max_bytes >= 0 else {
    @failure.reject("invalid-operation", "maxBytes must be non-negative")
  }
  let dims : (Int64, Int64)? = match @layout.raster_header(bytes) {
    Some((_, width, height)) => Some((width, height))
    None =>
      tiff_rgb_dimensions(bytes).map(d => (d.0.to_int64(), d.1.to_int64()))
  }
  if dims is Some((width, height)) && width > 0L && height > 0L {
    let limit = max_bytes.to_int64()
    // Guard against Int64 overflow when computing width * height * 4.
    if width > limit / 4L || height > limit / 4L || width * height > limit / 4L {
      @failure.reject(
        "limit-exceeded",
        "Decoded image (\{width}x\{height}) exceeds maxBytes budget \{max_bytes}",
        part~,
      )
    }
  }
}

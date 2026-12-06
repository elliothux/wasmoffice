///|
pub struct PdfEncodedImage {
  width : Int32
  height : Int32
  rgb_flate : Bytes
  alpha_flate : Bytes?
  encoded_bytes : Int32
}

///|
pub fn collect_document_images(
  layout : @layout.PositionedDocument,
  white_transparent_rgb~ : Bool = false,
) -> Array[(String, Bool)] {
  let seen : Map[(String, Bool), Bool] = Map([])
  let keys : Array[(String, Bool)] = []
  for frame in layout.pages {
    for primitive in frame.primitives {
      if primitive is Image(image, _) {
        let key = (
          image.key,
          white_transparent_rgb && image.interpolate is None,
        )
        if !seen.contains(key) {
          seen[key] = true
          keys.push(key)
        }
      }
    }
  }
  keys
}

///|
pub fn encode_image_for_pdf(
  source : @layout.ImageResource,
  output_limit : Int32,
  white_transparent_rgb~ : Bool = false,
) -> PdfEncodedImage raise @failure.Failure {
  guard source.width > 0 &&
    source.height > 0 &&
    source.width.to_int64() * source.height.to_int64() * 4L ==
    source.rgba.length().to_int64() &&
    source.rgba.length() <= @layout.ImageBytes else {
    @failure.reject(
      "invalid-image", "Invalid PDF image dimensions or RGBA data",
    )
  }
  let pixel_count = source.width * source.height
  let rgb = FixedArray::make(pixel_count * 3, b'\x00')
  let alpha = FixedArray::make(pixel_count, b'\xff')
  let mut has_alpha = false
  for pixel in 0..<pixel_count {
    let base = pixel * 4
    let a = source.rgba[base + 3]
    let out = pixel * 3
    if white_transparent_rgb && a == b'\x00' {
      // Match the independent color plane used for Office picture sampling.
      rgb[out] = b'\xff'
      rgb[out + 1] = b'\xff'
      rgb[out + 2] = b'\xff'
    } else {
      rgb[out] = source.rgba[base]
      rgb[out + 1] = source.rgba[base + 1]
      rgb[out + 2] = source.rgba[base + 2]
    }
    alpha[pixel] = a
    if a != b'\xff' {
      has_alpha = true
    }
  }
  let rgb_flate = @flate.pdf_flate_encode(Bytes::from_array(rgb))
  let alpha_flate = if has_alpha {
    Some(@flate.pdf_flate_encode(Bytes::from_array(alpha)))
  } else {
    None
  }
  let encoded_bytes = rgb_flate.length() +
    alpha_flate.map(bytes => bytes.length()).unwrap_or(0)
  guard encoded_bytes <= output_limit else {
    @failure.reject("limit-exceeded", "PDF image exceeds output budget")
  }
  {
    width: source.width,
    height: source.height,
    rgb_flate,
    alpha_flate,
    encoded_bytes,
  }
}

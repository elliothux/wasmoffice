///|
fn Session::known_stored_image(
  self : Session,
  key : String,
) -> Unit raise @failure.Failure {
  self.check()
  guard !key.has_prefix("#") else {
    @failure.reject("unsupported-package", "Generated image has no stored span")
  }
  guard self.slides.any(slide => slide.image_keys().contains(key)) ||
    self.current().image_keys().contains(key) else {
    @failure.reject("invalid-image", "Unknown presentation image")
  }
  guard !self.media.contains(key) else {
    @failure.reject("unsupported-package", "Modified image has no stored span")
  }
}

///|
/// File offset and length of one stored picture. The host slices and decodes it.
pub fn Session::image_span(
  self : Session,
  key : String,
) -> (Int64, Int64) raise @failure.Failure {
  self.known_stored_image(key)
  self.opc.stored_span(key)
}

///|
/// Dimensions from the picture header. The payload stays on the host.
pub fn Session::stored_image_header(
  self : Session,
  key : String,
) -> (Int32, Int32) raise @failure.Failure {
  self.known_stored_image(key)
  let (size, read_at) = self.opc.part_probe(key)
  let mut offset = 0L
  for _ in 0..<8 {
    let length = (size - offset).min(4096L).to_int()
    guard length > 0 else { break }
    let window = read_at(offset, length).to_owned()
    match @layout.raster_header_window(window, offset, size) {
      RasterDimensions(_, width, height) => {
        guard width > 0L &&
          height > 0L &&
          width <= 2147483647L &&
          height <= 2147483647L else {
          @failure.reject("invalid-image", "Invalid image dimensions")
        }
        return (width.to_int(), height.to_int())
      }
      RasterReadAt(next) => {
        guard next > offset && next < size else { break }
        offset = next
      }
      _ => break
    }
  }
  @failure.reject(
    "invalid-image", "Unsupported or malformed raster image header",
  )
}

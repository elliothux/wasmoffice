///|
pub fn PdfSession::image(
  self : PdfSession,
  layout_id : Int32,
  key : String,
  images : @layout.Images,
  size~ : (Int32, Int32)? = None,
) -> (String, Bytes, Int32, Int32, Bool) raise @failure.Failure {
  let display = self.current_display(layout_id)
  guard display.images.contains(key) else {
    @failure.reject("missing-image", "Unknown PDF page image")
  }
  let image = display.resources.get(key) catch {
    @failure.Failure(code="missing-image", ..) as missing => {
      let (width, height, output) = if display.flateImages.get(key)
        is Some(flate) &&
        flate.preview is Some((width, height)) {
        (
          width,
          height,
          pdf_bound(self.budget, () => flate.raster(width, height)),
        )
      } else {
        guard display.jpeg.get(key) is Some(jpeg) else { raise missing }
        let (width, height) = jpeg.display_size()
        guard jpeg.core_pixels(self.budget) is Some(output) else {
          if size is None {
            return (
              "jpeg",
              jpeg.bytes,
              width,
              height,
              jpeg.needs_source_samples(),
            )
          }
          raise missing
        }
        (width, height, output)
      }
      images.add(key, width, height, output)
      display.resources.add(key, width, height, output)
      display.resources.get(key)
    }
    error => raise error
  }
  if size is Some((width, height)) {
    let rgba = pdf_bound(self.budget, () => resized_rgba(image, width, height))
    return ("rgba", rgba, width, height, false)
  }
  ("rgba", image.rgba, image.width, image.height, false)
}

///|
pub fn PdfSession::decoded_image(
  self : PdfSession,
  layout_id : Int32,
  key : String,
  width : Int32,
  height : Int32,
  rgba : Bytes,
  images : @layout.Images,
) -> Unit raise @failure.Failure {
  let display = self.current_display(layout_id)
  guard display.jpeg.get(key) is Some(jpeg) &&
    (width, height) == jpeg.display_size() &&
    width.to_int64() *
    height.to_int64() *
    (if jpeg.needs_source_samples() { 12L } else { 4L }) ==
    rgba.length().to_int64() else {
    @failure.reject("invalid-image", "JPEG decoder dimensions do not match PDF")
  }
  let output = pdf_bound(self.budget, () => jpeg.pixels(rgba))
  display.resources.add(key, width, height, output)
  images.add(key, width, height, output)
}

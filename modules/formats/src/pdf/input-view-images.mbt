///|
pub fn PdfSession::image(
  self : PdfSession,
  layout_id : Int32,
  key : String,
  images : @layout.Images,
  size~ : (Int32, Int32)? = None,
  max_bytes? : Int32,
  require_rgba~ : Bool = false,
) -> (String, Bytes, Int32, Int32, Bool) raise @failure.Failure {
  if max_bytes is Some(limit) && limit < 0 {
    @failure.reject("invalid-operation", "maxBytes must be non-negative")
  }
  let check_budget = fn(
    w : Int32,
    h : Int32,
    raw_bytes : Int64,
  ) -> Unit raise @failure.Failure {
    let out_rgba_bytes = w.to_int64() * h.to_int64() * 4L
    let peak_bytes = checked_image_sum(raw_bytes, out_rgba_bytes)
    if max_bytes is Some(limit) && peak_bytes > limit.to_int64() {
      @failure.reject(
        "limit-exceeded", "Decoded PDF image exceeds maxBytes budget",
      )
    }
  }
  let display = self.current_display(layout_id)
  guard display.images.contains(key) else {
    @failure.reject("missing-image", "Unknown PDF page image")
  }
  let image = display.resources.get(key) catch {
    @failure.Failure(code="missing-image", ..) as missing => {
      let (width, height, output) = if display.flateImages.get(key)
        is Some(flate) {
        let (width, height) = flate.preview.unwrap_or(
          (flate.width, flate.height),
        )
        check_budget(width, height, flate.raw_bytes())
        (
          width,
          height,
          self.read_source("pdf-image", () => {
            pdf_bound(self.budget, () => flate.raster(width, height))
          }),
        )
      } else if display.deferredImages.get(key) is Some(deferred) {
        let (width, height) = deferred.display_size()
        let raw_bytes = deferred.raw_bytes()
        check_budget(width, height, raw_bytes)
        let mask_limit = max_bytes.map(limit => {
          let main_bytes = raw_bytes - deferred.mask_bytes
          let out_rgba_bytes = width.to_int64() * height.to_int64() * 4L
          (limit.to_int64() - main_bytes - out_rgba_bytes).max(0L)
        })
        (
          width,
          height,
          self.read_source("pdf-image", () => {
            pdf_bound(self.budget, () => {
              deferred.raster(
                self.document,
                width,
                height,
                mask_max_bytes?=mask_limit,
              )
            })
          }),
        )
      } else {
        guard display.jpeg.get(key) is Some(jpeg) else { raise missing }
        let (width, height) = jpeg.display_size()
        check_budget(width, height, jpeg.raw_bytes())
        // JPEG bytes and any Flate /SMask stream are already materialized on JpegImage;
        // avoid wrapping core_pixels in read_source so ranged PDFs do not trip sdk_active().
        guard jpeg.core_pixels(
            self.budget,
            force_core=require_rgba || size is Some(_),
          )
          is Some(output) else {
          if require_rgba {
            @failure.reject(
              "unsupported-image",
              "PDF JPEG image could not be decoded to RGBA",
              part=key,
            )
          }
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
      if !display.temporary {
        images.add(key, width, height, output)
      }
      display.resources.add(key, width, height, output)
      display.resources.get(key)
    }
    error => raise error
  }
  if size is Some((width, height)) {
    check_budget(width, height, 0L)
    let rgba = pdf_bound(self.budget, () => resized_rgba(image, width, height))
    return ("rgba", rgba, width, height, false)
  }
  check_budget(image.width, image.height, 0L)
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
) -> Bytes raise @failure.Failure {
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
  if !display.temporary {
    images.add(key, width, height, output)
  }
  output
}

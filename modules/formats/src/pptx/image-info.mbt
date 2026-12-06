///|
pub const ImageInputBytes : Int32 = @image.InputBytes

///|
pub fn verifies_upload_raster(bytes : Bytes) -> Bool {
  @image.decode_plain_raster(bytes, exif_orientation=true) is Some(_)
}

///|
fn SourceCache::embedded_tiff_size(
  self : SourceCache,
  opc : @opc.Package,
  key : String,
  media : Map[String, Bytes],
) -> (Int32, Int32)? raise @failure.Failure {
  if media.get(key) is Some(bytes) {
    return @image.tiff_rgb_dimensions(bytes)
  }
  if self.tiff_sizes.get(key) is Some(size) {
    return size
  }
  guard opc.names.contains(key.to_lower()) else { return None }
  let size = try {
    let (length, read_at) = opc.part_probe(key)
    @image.tiff_rgb_dimensions_at(length, read_at)
  } catch {
    @failure.Failure(code="source-range-required", ..) as error => {
      self.pending_tiff = Some(key)
      raise error
    }
    @failure.Failure(code="limit-exceeded" | "missing-part", ..) => None
    error => raise error
  }
  self.pending_tiff = None
  self.tiff_sizes[key] = size
  size
}

///|
fn SourceCache::embedded_raster_reason(
  self : SourceCache,
  opc : @opc.Package,
  key : String,
  parts : Map[String, @xml.Document],
  media : Map[String, Bytes],
  unsupported~ : String = "Unsupported or external image",
) -> String raise @failure.Failure {
  match image_content_type(opc, key, parts) {
    Some("image/png" | "image/jpeg" | "image/gif") => ""
    Some("image/tiff") =>
      if self.embedded_tiff_size(opc, key, media) is Some(_) {
        ""
      } else {
        "Unsupported TIFF encoding or dimensions"
      }
    _ => unsupported
  }
}

///|
fn Session::batch_image_pixels(
  self : Session,
  key : String,
  preview? : String,
) -> (Bool, Int64) raise @failure.Failure {
  // A native TIFF was already probed while reading its slide. Looking up its
  // dimensions must not load its strips before that image is requested.
  if !self.media.contains(key) &&
    self.cache.tiff_sizes.get(key) is Some(Some((width, height))) {
    return (true, width.to_int64() * height.to_int64())
  }
  let source = self.image_bytes(key, preview?)
  if @image.tiff_rgb_dimensions(source) is Some((width, height)) {
    return (true, width.to_int64() * height.to_int64())
  }
  guard @layout.raster_header(source) is Some((_, width, height)) &&
    width > 0L &&
    height > 0L else {
    @failure.reject(
      "invalid-image",
      "Unsupported or malformed PNG, JPEG or GIF image header",
      part=key,
    )
  }
  @layout.check_raster_size(width, height)
  (false, width * height)
}

///|
fn Session::tiff_image_budget(
  self : Session,
  key : String,
  pixels : Int64,
  images : @layout.Images,
  preview? : String,
  batch? : Array[String],
) -> Int32 raise @failure.Failure {
  let keys = match batch {
    Some(keys) if keys.contains(key) => keys
    _ =>
      match preview {
        Some(part) => self.source_slide(part).image_keys(visible_only=true)
        None => {
          let current = self.current().image_keys(visible_only=true)
          if current.contains(key) {
            current
          } else {
            self.slides
            .iter()
            .map(slide => slide.image_keys(visible_only=true))
            .find_first(keys => keys.contains(key))
            .unwrap_or([key])
          }
        }
      }
  }
  guard keys.length() <= 256 else {
    @failure.reject("limit-exceeded", "Presentation images exceed 256")
  }
  let mut available = (match preview {
      Some(_) => images.available_bytes(key)
      None => images.available_bytes_excluding_unused(key, keys)
    }).to_int64() /
    4L
  let mut tiff_pixels = pixels
  let mut tiff_count = 1L
  for other in keys {
    if other == key || images.contains(other) {
      continue
    }
    let (is_tiff, size) = self.batch_image_pixels(other, preview?)
    if is_tiff {
      tiff_pixels += size
      tiff_count += 1L
    } else {
      available -= size
    }
  }
  guard available >= tiff_count else {
    @failure.reject("limit-exceeded", "Decoded image budget exceeded")
  }
  tiff_pixel_share(pixels, tiff_pixels, tiff_count, available)
}

///|
fn tiff_pixel_share(
  pixels : Int64,
  tiff_pixels : Int64,
  tiff_count : Int64,
  available : Int64,
) -> Int32 {
  // Leave ordinary rasters at their original size. Divide only the TIFF share.
  let share = if available >= tiff_pixels {
    pixels
  } else {
    // A tiny source still needs one pixel, as does every remaining TIFF.
    (available * pixels / tiff_pixels).max(1L).min(available - tiff_count + 1L)
  }
  share.to_int()
}

///|
fn Session::check_preview_image_sizes(
  self : Session,
  keys : Array[String],
  images : @layout.Images,
) -> Unit raise @failure.Failure {
  let tiffs : Array[(String, (Int32, Int32), (Int32, Int32))] = []
  let mut available = @layout.ImageBytes.to_int64() / 4L
  let mut tiff_pixels = 0L
  for key in keys {
    let image = images.get(key)
    let source_size = match self.media.get(key) {
      Some(bytes) => @image.tiff_rgb_dimensions(bytes)
      None => self.cache.tiff_sizes.get(key).unwrap_or(None)
    }
    if source_size is Some((w, h)) {
      tiffs.push((key, (w, h), (image.width, image.height)))
      tiff_pixels += w.to_int64() * h.to_int64()
    } else {
      available -= image.width.to_int64() * image.height.to_int64()
    }
  }
  // An empty preview reserves the ordinary rasters and apportions each TIFF
  // against the remaining source areas in the original preparation order.
  let mut tiff_count = tiffs.length().to_int64()
  for (key, (w, h), actual) in tiffs {
    let pixels = w.to_int64() * h.to_int64()
    guard available >= tiff_count &&
      @image.tiff_rgb_output_size(
        w,
        h,
        tiff_pixel_share(pixels, tiff_pixels, tiff_count, available),
      ) ==
      actual else {
      @failure.reject(
        "missing-image",
        "Decoded image dimensions differ from isolated preview: " + key,
        part=key,
      )
    }
    let (width, height) = actual
    available -= width.to_int64() * height.to_int64()
    tiff_pixels -= pixels
    tiff_count -= 1L
  }
}

///|
fn raster_image_info(
  bytes : Bytes,
  embedded~ : Bool = false,
) -> (String, String, Int32, Int32) raise @failure.Failure {
  if embedded &&
    bytes.length() <= ImageInputBytes &&
    @image.tiff_rgb_dimensions(bytes) is Some((width, height)) {
    return ("tiff", "image/tiff", width, height)
  }
  if bytes.length() < 6 || (bytes[0:6] != b"GIF87a" && bytes[0:6] != b"GIF89a") {
    return @image.type_info(bytes)
  }
  guard bytes.length() <= ImageInputBytes else {
    @failure.reject("limit-exceeded", "Image input exceeds budget")
  }
  guard bytes.length() >= 14 && bytes[bytes.length() - 1] == b'\x3b' else {
    @failure.reject("invalid-image", "Invalid GIF image header or trailer")
  }
  guard @layout.raster_header(bytes) is Some((_, width, height)) &&
    width > 0 &&
    height > 0 else {
    @failure.reject("invalid-image", "Invalid GIF image dimensions")
  }
  @layout.check_raster_size(width, height)
  ("gif", "image/gif", width.to_int(), height.to_int())
}

///|
fn Session::cached_image_matches(
  self : Session,
  key : String,
  images : @layout.Images,
  batch? : Array[String],
) -> Bool raise @failure.Failure {
  guard images.contains(key) else { return false }
  self.check()
  guard self.slides.any(slide => slide.image_keys().contains(key)) ||
    self.current().image_keys().contains(key) else {
    return false
  }
  let tiff_size = match self.media.get(key) {
    Some(bytes) => @image.tiff_rgb_dimensions(bytes)
    None => self.cache.tiff_sizes.get(key).unwrap_or(None)
  }
  match tiff_size {
    Some((width, height)) => {
      let cached = images.get(key)
      let max_pixels = self.tiff_image_budget(
        key,
        width.to_int64() * height.to_int64(),
        images,
        batch?,
      )
      @image.tiff_rgb_output_size(width, height, max_pixels) ==
      (cached.width, cached.height)
    }
    None => true
  }
}

///|
/// Decode a single native embedded image on demand for streaming PDF export.
pub fn Session::decode_image_for_export(
  self : Session,
  key : String,
) -> @layout.ImageResource? raise @failure.Failure {
  let source = self.image_bytes(key)
  let decoded = if @image.decode_plain_raster(source, exif_orientation=true)
    is Some(raster) {
    Some(raster)
  } else if @image.tiff_rgb_dimensions(source) is Some((width, height)) {
    if !self.media.contains(key) && self.opc.names.contains(key.to_lower()) {
      self.cache.tiff_sizes[key] = Some((width, height))
    }
    let max_pixels = @layout.ImageBytes / 4
    guard @image.decode_tiff_rgb(source, max_pixels~) is Some(raster) else {
      @failure.reject("invalid-image", "Invalid TIFF pixel data", part=key)
    }
    Some(raster)
  } else {
    None
  }
  match decoded {
    Some((width, height, rgba)) => Some({ identity: key, width, height, rgba, })
    None => None
  }
}

///|
pub fn Session::register_image(
  self : Session,
  images : @layout.Images,
  key : String,
  width : Int32,
  height : Int32,
  pixels : Bytes,
  preview~ : Bool,
  batch? : Array[String],
) -> @layout.ImageResource raise @failure.Failure {
  let affects_view = !preview &&
    self.view is Some(_) &&
    self.current().image_keys(visible_only=true).contains(key)
  let previous = if !preview && images.contains(key) {
    images.get(key).identity
  } else {
    ""
  }
  if !preview {
    let active = match batch {
      Some(keys) if keys.contains(key) => keys
      _ => {
        let current = self.current().image_keys(visible_only=true)
        if current.contains(key) {
          current
        } else {
          [key]
        }
      }
    }
    guard pixels.length() <=
      images.available_bytes_excluding_unused(key, active) else {
      @failure.reject("limit-exceeded", "Decoded image budget exceeded")
    }
    images.evict_unused(active, pixels.length(), replace_key=key)
  }
  images.add(key, width, height, pixels)
  let image = images.get(key)
  if !preview && image.identity != previous {
    if affects_view {
      self.view = None
    }
    self.show_drawing = None
  }
  image
}

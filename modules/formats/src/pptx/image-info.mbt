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
    guard length <= 2147483647L else { return None }
    @image.tiff_rgb_dimensions_at(length.to_int(), (offset, size) => {
      read_at(offset.to_int64(), size)
    })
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
  // The screen descriptor, one image descriptor, one data byte and the
  // required block markers need at least 28 bytes even without a palette.
  guard bytes.length() >= 28 && bytes[bytes.length() - 1] == b'\x3b' else {
    @failure.reject("invalid-image", "Invalid GIF image header or trailer")
  }
  guard @layout.raster_header(bytes) is Some((_, width, height)) &&
    width > 0 &&
    height > 0 else {
    @failure.reject("invalid-image", "Invalid GIF image dimensions")
  }
  ("gif", "image/gif", width.to_int(), height.to_int())
}

///|
fn Session::decode_native_image(
  self : Session,
  key : String,
  source : Bytes,
  max_pixels : () -> Int32 raise @failure.Failure,
) -> (Int32, Int32, Bytes)? raise @failure.Failure {
  if @layout.raster_header(source) is Some((_, width, height)) &&
    (
      width > @layout.ImageDimension.to_int64() ||
      height > @layout.ImageDimension.to_int64() ||
      width * height > (@layout.ImageBytes / 4).to_int64()
    ) {
    return None
  }
  let raster = @image.decode_plain_raster(source, exif_orientation=true)
  if raster is Some(_) {
    return raster
  }
  if @image.tiff_rgb_dimensions(source) is Some((width, height)) {
    let part = raster_source_key(key)
    if !self.media.contains(part) && self.opc.names.contains(part.to_lower()) {
      self.cache.tiff_sizes[part] = Some((width, height))
    }
    let max_pixels = max_pixels()
    guard @image.decode_tiff_rgb(source, max_pixels~) is Some(raster) else {
      @failure.reject("invalid-image", "Invalid TIFF pixel data", part=key)
    }
    Some(raster)
  } else {
    None
  }
}

///|
/// Decode a single native embedded image on demand for streaming PDF export.
pub fn Session::decode_image_for_export(
  self : Session,
  key : String,
) -> @layout.ImageResource? raise @failure.Failure {
  self.check()
  if self.find_shadow(key, None) is Some(shadow) {
    let (width, height, rgba) = shadow.raster(self)
    return Some({ identity: key, width, height, rgba, })
  }
  let source = self.image_bytes(key)
  match self.decode_native_image(key, source, () => @layout.ImageBytes / 4) {
    Some((width, height, rgba)) =>
      Some({
        identity: key,
        width,
        height,
        rgba: apply_raster_effects(key, rgba),
      })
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
  host_decoded~ : Bool = false,
) -> @layout.ImageResource raise @failure.Failure {
  guard pixels.length() % 4 == 0 else {
    @failure.reject("invalid-image", "Invalid RGBA byte length")
  }
  let pixels = if host_decoded {
    apply_raster_effects(key, pixels)
  } else {
    pixels
  }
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

///|
pub const ImageBytes : Int32 = 16777216

///|
pub const ImageDimension : Int32 = 4096

///|
pub(all) struct ImageResource {
  identity : String
  width : Int32
  height : Int32
  rgba : Bytes
}

///|
pub struct Images {
  entries : Map[String, ImageResource]
  order : Array[String]
  cache_bytes : Int32
  mut retained : Int64
}

///|
pub fn Images::new(cache_bytes~ : Int32 = ImageBytes) -> Images {
  {
    entries: Map([]),
    order: [],
    cache_bytes: cache_bytes.max(ImageBytes),
    retained: 0,
  }
}

///|
/// Copy cache membership while sharing immutable pixel and encoded payloads.
pub fn Images::copy(self : Images) -> Images {
  { ..self, entries: self.entries.copy(), order: self.order.copy(), }
}

///|
fn Images::touch_order(self : Images, key : String) -> Unit {
  for index in 0..<self.order.length() {
    if self.order[index] == key {
      ignore(self.order.remove(index))
      break
    }
  }
  self.order.push(key)
}

///|
pub fn Images::touch(self : Images, keys : Array[String]) -> Unit {
  for key in keys {
    if self.entries.contains(key) {
      self.touch_order(key)
    }
  }
}

///|
/// Evict least-recently-used entries outside `protected_keys` until `needed` bytes fit.
pub fn Images::evict_unused(
  self : Images,
  protected_keys : Array[String],
  needed : Int32,
  replace_key~ : String = "",
) -> Unit {
  guard self.cache_bytes > ImageBytes else { return }
  let mut available = self.available_bytes(replace_key)
  let needs_slot = !replace_key.is_empty() &&
    !self.entries.contains(replace_key)
  let mut index = 0
  while index < self.order.length() &&
        (
          needed.to_int64() > available ||
          (needs_slot && self.entries.length() >= 256)
        ) {
    let key = self.order[index]
    let image = self.entries[key]
    if key == replace_key ||
      protected_keys.contains(key) ||
      protected_keys.contains(image.identity) {
      index += 1
      continue
    }
    ignore(self.order.remove(index))
    self.entries.remove(key)
    let size = image.rgba.length().to_int64()
    self.retained -= size
    available += size
  }
}

///|
pub fn Images::add(
  self : Images,
  key : String,
  width : Int32,
  height : Int32,
  rgba : Bytes,
) -> Unit raise @failure.Failure {
  guard !key.is_empty() &&
    key.length() <= 256 &&
    width > 0 &&
    width <= ImageDimension &&
    height > 0 &&
    height <= ImageDimension &&
    rgba.length() <= ImageBytes &&
    width * height * 4 == rgba.length() else {
    @failure.reject(
      "invalid-image", "Invalid image dimensions or RGBA byte length",
    )
  }
  guard rgba.length().to_int64() <= self.available_bytes(key) else {
    @failure.reject("limit-exceeded", "Decoded image budget exceeded")
  }
  let previous = self.entries
    .get(key)
    .map(image => image.rgba.length())
    .unwrap_or(0)
  let identity = raster_identity(width, height, rgba, encoded=false)
  self.entries[key] = { identity, width, height, rgba, }
  self.touch_order(key)
  self.retained += (rgba.length() - previous).to_int64()
}

///|
fn raster_identity(
  width : Int32,
  height : Int32,
  bytes : Bytes,
  encoded~ : Bool,
) -> String {
  let identity = StringBuilder()
  if encoded {
    identity <+ "source:"
  }
  identity <+ "\{width}x\{height}:"
  for byte in @crypto.sha256(bytes) {
    identity.write_char(
      "0123456789abcdef"[byte.to_int() >> 4].to_char().unwrap(),
    )
    identity.write_char(
      "0123456789abcdef"[byte.to_int() & 15].to_char().unwrap(),
    )
  }
  identity.to_string()
}

///|
/// Register image header metadata without allocating or decoding RGBA pixels.
/// Provide `source` for content-hashed identities (e.g. TIFF) or `identity` for
/// procedural resources (e.g. outer shadows).
pub fn Images::add_header(
  self : Images,
  key : String,
  width : Int32,
  height : Int32,
  source? : Bytes,
  identity? : String,
  variant~ : String = "",
) -> ImageResource? raise @failure.Failure {
  guard !key.is_empty() && key.length() <= 256 else {
    @failure.reject("invalid-image", "Invalid image key")
  }
  guard width > 0 &&
    width <= ImageDimension &&
    height > 0 &&
    height <= ImageDimension else {
    return None
  }
  if self.entries.get(key) is Some(image) {
    self.touch_order(key)
    return Some(image)
  }
  let resolved_identity = match identity {
    Some(id) if !id.is_empty() => variant + id
    _ =>
      match source {
        Some(bytes) =>
          variant + raster_identity(width, height, bytes, encoded=true)
        None => variant + key
      }
  }
  let image : ImageResource = {
    identity: resolved_identity,
    width,
    height,
    rgba: b"",
  }
  self.entries[key] = image
  self.touch_order(key)
  Some(image)
}

///|
/// This entry is sufficient for layout and browser display. Pixel-based export
/// can replace it with a decoded resource on demand.
pub fn Images::add_source(
  self : Images,
  key : String,
  source : Bytes,
  variant~ : String = "",
) -> ImageResource? raise @failure.Failure {
  guard !key.is_empty() && key.length() <= 256 else {
    @failure.reject("invalid-image", "Invalid image key")
  }
  guard display_raster_size(source) is Some((width, height)) else {
    return None
  }
  if self.entries.get(key) is Some(image) {
    self.touch_order(key)
    return Some(image)
  }
  let width = width.to_int()
  let height = height.to_int()
  let image : ImageResource = {
    identity: variant + raster_identity(width, height, source, encoded=true),
    width,
    height,
    rgba: b"",
  }
  self.entries[key] = image
  self.touch_order(key)
  Some(image)
}

///|
pub fn Images::source_key(self : Images, identity : String) -> String? {
  for key, image in self.entries {
    if image.identity == identity {
      return Some(key)
    }
  }
  None
}

///|
pub fn Images::contains(self : Images, key : String) -> Bool {
  self.entries.contains(key)
}

///|
pub fn Images::has_pixels(self : Images, key : String) -> Bool {
  match self.entries.get(key) {
    Some(image) =>
      image.width > 0 &&
      image.height > 0 &&
      image.width.to_int64() * image.height.to_int64() * 4L ==
      image.rgba.length().to_int64()
    None => false
  }
}

///|
/// Reserve the identity of an unavailable display resource without pixels.
pub fn Images::add_unavailable(self : Images, key : String) -> Unit {
  if !self.entries.contains(key) {
    self.entries[key] = {
      identity: "unavailable:" + key,
      width: 1,
      height: 1,
      rgba: b"",
    }
    self.touch_order(key)
  }
}

///|
/// Capacity for a new entry or a replacement of the given key.
fn Images::available_bytes(self : Images, key : String) -> Int64 {
  self.cache_bytes.to_int64() -
  self.retained +
  self.entries
  .get(key)
  .map(image => image.rgba.length())
  .unwrap_or(0)
  .to_int64()
}

///|
pub fn Images::get(
  self : Images,
  key : String,
) -> ImageResource raise @failure.Failure {
  self.entries
  .get(key)
  .unwrap_or_error(
    @failure.Failure(
      code="missing-image",
      part=key,
      offset=-1,
      message="Missing decoded image: " + key,
    ),
  )
}

///|
/// Resolve a rendered resource using the identity exposed in a drawing batch.
pub fn Images::get_by_identity(
  self : Images,
  identity : String,
) -> ImageResource? {
  self.entries.values().find_first(image => image.identity == identity)
}

///|
pub fn Images::clear(self : Images) -> Unit {
  self.entries.clear()
  self.order.clear()
  self.retained = 0
}

///|
pub fn Images::retain(self : Images, keys : Array[String]) -> Unit {
  let kept : Array[String] = []
  for key in self.order {
    if self.entries.get(key) is Some(image) {
      if keys.contains(key) || keys.contains(image.identity) {
        kept.push(key)
      } else {
        self.retained -= image.rgba.length().to_int64()
        self.entries.remove(key)
      }
    }
  }
  self.order.clear()
  self.order.append(kept)
}

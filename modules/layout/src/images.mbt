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
  mut retained : Int32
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
        (needed > available || (needs_slot && self.entries.length() >= 256)) {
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
    let size = image.rgba.length()
    self.retained -= size
    available += size
  }
}

///|
/// Available bytes within the per-batch `ImageBytes` active budget for `key`.
pub fn Images::available_bytes_excluding_unused(
  self : Images,
  key : String,
  protected_keys : Array[String],
) -> Int32 {
  if self.cache_bytes <= ImageBytes {
    return self.available_bytes(key)
  }
  let mut protected_retained = 0
  for entry_key, image in self.entries {
    if entry_key != key &&
      (
        protected_keys.contains(entry_key) ||
        protected_keys.contains(image.identity)
      ) {
      protected_retained += image.rgba.length()
    }
  }
  ImageBytes - protected_retained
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
    width.to_int64() * height.to_int64() * 4 == rgba.length().to_int64() else {
    @failure.reject(
      "invalid-image", "Invalid image dimensions or RGBA byte length",
    )
  }
  let previous = self.entries
    .get(key)
    .map(image => image.rgba.length())
    .unwrap_or(0)
  guard previous > 0 || self.entries.length() < 256 else {
    @failure.reject("limit-exceeded", "Image count budget exceeded")
  }
  guard rgba.length() <= self.available_bytes(key) else {
    @failure.reject("limit-exceeded", "Decoded image budget exceeded")
  }
  let identity = StringBuilder()
  identity <+ "\{width}x\{height}:"
  for byte in @crypto.sha256(rgba) {
    identity.write_char(
      "0123456789abcdef"[byte.to_int() >> 4].to_char().unwrap(),
    )
    identity.write_char(
      "0123456789abcdef"[byte.to_int() & 15].to_char().unwrap(),
    )
  }
  self.entries[key] = { identity: identity.to_string(), width, height, rgba, }
  self.touch_order(key)
  self.retained += rgba.length() - previous
}

///|
pub fn Images::contains(self : Images, key : String) -> Bool {
  self.entries.contains(key)
}

///|
/// Capacity for a new entry or a replacement of the given key.
pub fn Images::available_bytes(self : Images, key : String) -> Int32 {
  self.cache_bytes -
  self.retained +
  self.entries.get(key).map(image => image.rgba.length()).unwrap_or(0)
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
        self.retained -= image.rgba.length()
        self.entries.remove(key)
      }
    }
  }
  self.order.clear()
  self.order.append(kept)
}

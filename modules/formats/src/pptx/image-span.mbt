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

///|
fn collect_object_image_keys(object : Object, seen : Set[String]) -> Unit {
  let paragraphs = if object.table is Some(table) {
    let all = object.paragraphs.copy()
    for row in table.rows {
      for cell in row.cells {
        all.append(cell.paragraphs)
      }
    }
    all
  } else {
    object.paragraphs
  }
  for paragraph in paragraphs {
    if paragraph.picture is Some((key, _)) {
      seen.insert(key)
    }
    for run in paragraph.runs {
      if run.paint.bind(paint => paint.fill) is Some(Picture(key, _, _, _, _)) {
        seen.insert(key)
      }
    }
  }
  if object.shadow is Some(shadow) && shadow.image is Some(image) {
    seen.insert(image.key)
  }
  if object.effects is Some(effects) {
    for effect in effects.masks() {
      if effect.image is Some(image) {
        seen.insert(image.key)
      }
    }
  }
  if object.image is Some(key) {
    seen.insert(key)
  }
}

///|
/// Returns deduplicated, sorted image keys referenced by any slide master or
/// slide layout, plus any modified/unsaved embedded image keys in `self.media`.
pub fn Session::pinned_image_keys(self : Session) -> Array[String] {
  if self.closed {
    return []
  }
  let seen : Set[String] = Set([])
  // Include modified/unsaved embedded images, skipping explicitly non-image parts.
  for key in self.media.keys() {
    let is_image = try {
      match image_content_type(self.opc, key, self.parts) {
        Some(ct) => ct.has_prefix("image/")
        None => true
      }
    } catch {
      _ => true
    }
    if is_image {
      seen.insert(key)
    }
  }
  // Collect all slide master and slide layout parts and any images they reference.
  let shared_parts : Set[String] = Set([])
  let master_kind = relationship_uri + "/slideMaster"
  let layout_kind = relationship_uri + "/slideLayout"
  let image_kind = relationship_uri + "/image"
  try {
    let links = self.relationships()
    for rel in links {
      if !rel.external && (rel.kind == master_kind || rel.kind == layout_kind) {
        shared_parts.insert(rel.target)
      }
      if rel.owner.has_prefix("ppt/slideMasters/") ||
        rel.owner.has_prefix("ppt/slideLayouts/") {
        shared_parts.insert(rel.owner)
      }
    }
    for rel in links {
      if !rel.external &&
        rel.kind == image_kind &&
        shared_parts.contains(rel.owner) {
        seen.insert(rel.target)
      }
    }
  } catch {
    _ => ()
  }
  // Also include images attached to inherited master/layout objects on loaded slides.
  for slide in self.slides {
    for object in slide.objects {
      let part = object.source.tree.part
      if part == slide.tree.part {
        continue
      }
      let nodes = object.source.tree.document.nodes()
      let is_shared = shared_parts.contains(part) ||
        (
          nodes.length() > 0 &&
          ["sldMaster", "sldLayout"].contains(nodes[0].name)
        )
      if is_shared {
        collect_object_image_keys(object, seen)
      }
    }
  }
  let keys = seen.to_array()
  keys.sort()
  keys
}

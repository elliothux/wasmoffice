///|
priv struct ParsedFonts {
  faces : Map[(String, Int32, String, Bool), Font]
  buffers : Map[String, (Int32, Int32)]
  budget : @fonts.FontBudget
  mut bytes : Int32
}

///|
let parsed_fonts : ParsedFonts = {
  faces: Map([]),
  buffers: Map([]),
  budget: @fonts.FontBudget::browser_default(),
  bytes: 0,
}

///|
fn ParsedFonts::release_buffer(self : ParsedFonts, sha256 : String) -> Unit {
  if self.buffers.get(sha256) is Some((refs, len)) {
    if refs <= 1 {
      self.buffers.remove(sha256)
      self.bytes -= len
    } else {
      self.buffers[sha256] = (refs - 1, len)
    }
  }
}

///|
fn ParsedFonts::load(
  self : ParsedFonts,
  bytes : Bytes,
  sha256 : String,
  meta : @fonts.SfntFaceMeta,
  face_index : Int32,
  effective_coords : Array[@fonts.AxisCoord],
  coords_key : String,
  unicode : Bool,
) -> Font raise @failure.Failure {
  let key = (sha256, face_index, coords_key, unicode)
  if self.faces.get(key) is Some(entry) {
    return entry
  }
  let font = parse_font(
    bytes, sha256, meta, face_index, effective_coords, coords_key, unicode,
  )
  let delta_bytes = if self.buffers.contains(sha256) {
    0
  } else {
    bytes.length()
  }
  while self.faces.length() >= self.budget.max_active_faces_per_doc ||
        delta_bytes > self.budget.max_resident_bytes - self.bytes {
    guard self.faces.keys().next() is Some(oldest) else { break }
    self.faces.remove(oldest)
    self.release_buffer(oldest.0)
  }
  self.faces[key] = font
  match self.buffers.get(sha256) {
    Some((refs, len)) => self.buffers[sha256] = (refs + 1, len)
    None => {
      self.buffers[sha256] = (1, bytes.length())
      self.bytes += bytes.length()
    }
  }
  font
}

///|
priv struct GlyphOutlines {
  entries : Map[String, (String, Array[Double])]
  mut units : Int32
}

///|
let shared_glyph_outlines : GlyphOutlines = { entries: Map([]), units: 0, }

///|
fn GlyphOutlines::keep(
  self : GlyphOutlines,
  key : String,
  path : String,
  bounds : Array[Double],
) -> Unit {
  let units = key.length() + path.length() + 32
  if units > 8388608 {
    return
  }
  while units > 8388608 - self.units {
    let oldest = self.entries.keys().next().unwrap()
    self.units -= oldest.length() + self.entries[oldest].0.length() + 32
    self.entries.remove(oldest)
  }
  self.entries[key] = (path, bounds)
  self.units += units
}

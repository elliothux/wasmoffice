///|
pub const FontInputBytes : Int32 = 33554432

///|
struct Font {
  font : @font.Font
  identity : String
  upem : Int32
  bytes : Bytes
  sha256 : String
  face_index : Int32
  is_cff : Bool
  is_collection : Bool
  has_morx : Bool
  color_kind : @fonts.ColorKind
  colr : @hb_color.ColrTable?
  cpal : @hb_color.CpalTable?
  skrifa_bitmaps : @skrifa_core.BitmapStrikes?
  design_coords : Array[@fonts.AxisCoord]
  normalized_coords : Array[Int32]
  coords_key : String
  source_scoped : Bool
  os2_version : Int32?
  fs_type_raw : Int32?
  permissions : @fonts.FontPermissions
  skrifa_outlines : @outline.OutlineGlyphCollection?
  ascent : Int32
  descent : Int32
  line_ascent : Int32
  line_descent : Int32
  presentation_gap : Int32
  word_ascent : Int32
  word_descent : Int32
  cell_ascent : Int32
  cell_descent : Int32
  symbol_cmap : Bool
  bbox : Array[Int32]
  cap_height : Int32
  italic_angle : Double
}

///|
fn has_symbol_cmap(face : @face.Face) -> Bool {
  guard face.reference_table(@common.Tag::from_string("cmap")) is Ok(blob) else {
    return false
  }
  let data = blob.as_view()
  guard data.length() >= 4 else { return false }
  let count = data[2].to_int() * 256 + data[3].to_int()
  for index in 0..<count.min((data.length() - 4) / 8) {
    let start = 4 + 8 * index
    if data[start:start + 4] == b"\x00\x03\x00\x00" {
      return true
    }
  }
  false
}

///|
fn font_line_extents(
  face : @face.Face,
  os2 : @sfnt.Os2Table?,
  typo : Bool,
) -> (Int32, Int32, Int32) raise @failure.Failure {
  let hhea = match face.reference_table(@common.Tag::from_string("hhea")) {
    Ok(blob) => blob.as_view()
    Err(_) => @failure.reject("malformed-font", "Missing hhea metrics")
  }
  guard hhea.length() >= 36 else {
    @failure.reject("malformed-font", "Invalid hhea metrics")
  }
  let signed = fn(offset) {
    let value = hhea[offset].to_int() * 256 + hhea[offset + 1].to_int()
    if value >= 32768 {
      value - 65536
    } else {
      value
    }
  }
  let ascent = signed(4)
  let descent = signed(6)
  // Win metrics bound clipping; USE_TYPO_METRICS overrides valid hhea line metrics.
  if os2 is Some(os2) {
    if typo &&
      os2.typo_ascender >= 0 &&
      os2.typo_descender <= 0 &&
      os2.typo_ascender > os2.typo_descender {
      return (os2.typo_ascender, -os2.typo_descender, os2.typo_line_gap.max(0))
    }
  }
  if ascent >= 0 && descent <= 0 && ascent > descent {
    (ascent, -descent, signed(8).max(0))
  } else if os2 is Some(os2) {
    (os2.win_ascent, os2.win_descent, 0)
  } else {
    @failure.reject("malformed-font", "Source font has no valid line metrics")
  }
}

///|
pub struct TextProbe {
  fonts : Array[Font]
  mut budget : @fonts.FontBudget
  mut face_limit : Int32
  registry : @fonts.FontRegistry
  mut policy : @fonts.FontPolicy
  pull : @fonts.PullCoordinator
  catalog : Array[@fonts.CatalogEntry]
  catalog_files : Map[(String, String), @fonts.ManifestFile]
  source_face_identities : Map[@fonts.SourceFace, String]
  instance_handles : Array[@fonts.InstanceHandle]
  pending_requests : Array[@fonts.FontResourceRequest]
  pending_request_keys : Map[String, Bool]
  session_generation : Int32
  mut next_pending_req_id : Int32
  mut source_priority_seq : Int32
  outlines : Map[String, String]
  outline_boxes : Map[String, Array[Double]]
  bitmap_cache : Map[String, Bytes]
  mut bitmap_cache_bytes : Int32
  color_diagnostics : Array[String]
  mut font_bytes : Int32
  mut outline_bytes : Int32
  mut closed : Bool
  mut paragraphs : Map[ParagraphCacheKey, CachedParagraph]
  mut paragraph_versions : Map[Int32, ParagraphVersion]
  mut next_paragraph_version : Int32
  mut text_units : Int32
  mut pagination : PaginationCache?
  mut section_pagination : Map[Int32, PaginationCache]
  mut measured_shape : MeasuredShape?
  priv linked_frames : Map[Int32, LinkedFrameLayout]
}

///|
/// Create a text probe using an elastic `FontBudget` (defaults to browser budget).
pub fn TextProbe::new(
  embedded_faces~ : Bool = false,
  budget? : @fonts.FontBudget,
) -> TextProbe {
  ignore(embedded_faces)
  let budget = budget.unwrap_or(@fonts.FontBudget::browser_default())
  {
    fonts: [],
    budget,
    face_limit: budget.max_active_faces_per_doc,
    registry: @fonts.FontRegistry::new(budget),
    policy: @fonts.FontPolicy::default(),
    pull: @fonts.PullCoordinator::new(
      max_fetch_rounds_per_stage=budget.max_fetch_rounds_per_stage,
    ),
    catalog: [],
    catalog_files: Map([]),
    source_face_identities: Map([]),
    instance_handles: [],
    pending_requests: [],
    pending_request_keys: Map([]),
    session_generation: 1,
    next_pending_req_id: 1,
    source_priority_seq: 0,
    outlines: Map([]),
    outline_boxes: Map([]),
    bitmap_cache: Map([]),
    bitmap_cache_bytes: 0,
    color_diagnostics: [],
    font_bytes: 0,
    outline_bytes: 0,
    closed: false,
    paragraphs: Map([]),
    paragraph_versions: Map([]),
    next_paragraph_version: 0,
    text_units: 0,
    pagination: None,
    section_pagination: Map([]),
    measured_shape: None,
    linked_frames: Map([]),
  }
}

///|
/// Fork a probe's loaded faces and outlines for independently scoped rendering.
pub fn TextProbe::fork_render_resources(self : TextProbe) -> TextProbe {
  {
    ..self,
    fonts: self.fonts.copy(),
    catalog: self.catalog.copy(),
    catalog_files: self.catalog_files.copy(),
    source_face_identities: self.source_face_identities.copy(),
    instance_handles: self.instance_handles.copy(),
    pending_requests: [],
    pending_request_keys: Map([]),
    outlines: self.outlines.copy(),
    outline_boxes: self.outline_boxes.copy(),
    bitmap_cache: self.bitmap_cache.copy(),
    color_diagnostics: [],
    paragraphs: Map([]),
    paragraph_versions: Map([]),
    next_paragraph_version: 0,
    text_units: 0,
    pagination: None,
    section_pagination: Map([]),
    measured_shape: None,
    linked_frames: Map([]),
  }
}

///|
fn TextProbe::check(self : TextProbe) -> Unit raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "Text probe is closed")
  }
}

///|
/// Add a font face (TTF, OTF CFF/CFF2, TTC/OTC collection member, or variable instance).
pub fn TextProbe::add_font_face(
  self : TextProbe,
  bytes : Bytes,
  identity : String,
  face_index~ : Int32 = 0,
  design_coords~ : Array[@fonts.AxisCoord] = [],
  unicode~ : Bool = true,
  source_scoped~ : Bool = false,
) -> Int32 raise @failure.Failure {
  self.admit_font(bytes.length(), identity)
  let meta = @fonts.inspect_ttc_face(bytes[:], face_index) catch {
    @failure.Failure(code="sfnt-invalid-magic", ..) =>
      @failure.reject(
        "unsupported-font", "Only TTF, OTF CFF/CFF2, and TTC/OTC fonts are supported",
      )
    @failure.Failure(code="sfnt-invalid-face-index", message~, ..) =>
      @failure.reject("unsupported-font", message)
    @failure.Failure(message~, ..) => @failure.reject("malformed-font", message)
  }
  let (effective_coords, coords_key) = canonical_design_coords(
    meta.axes,
    design_coords,
  )
  let sha256 = @fonts.sha256_hex(bytes[:])
  let already_resident = self.fonts.iter().any(f => f.sha256 == sha256)
  let delta_bytes = if already_resident { 0 } else { bytes.length() }
  guard delta_bytes <= self.budget.max_resident_bytes - self.font_bytes else {
    @failure.reject("limit-exceeded", "Font budget exceeded")
  }
  let parsed = parsed_fonts.load(
    bytes, sha256, meta, face_index, effective_coords, coords_key, unicode,
  )
  self.register_font(parsed, identity, source_scoped, already_resident)
}

///|
/// Fonts are tried in supplied order; face 0 and default variation coordinates only.
pub fn TextProbe::add_font(
  self : TextProbe,
  bytes : Bytes,
  identity : String,
) -> Int32 raise @failure.Failure {
  self.add_font_face(
    bytes,
    identity,
    face_index=0,
    design_coords=[],
    unicode=true,
    source_scoped=false,
  )
}

///|
/// Positioned glyph fonts may omit cmap and OS/2; their source mapping owns Unicode.
/// Tagged `source_scoped` by default so PDF source fonts do not pollute general fallback pools.
pub fn TextProbe::add_source_font(
  self : TextProbe,
  bytes : Bytes,
  identity : String,
  source_scoped~ : Bool = true,
) -> Int32 raise @failure.Failure {
  self.add_font_face(
    bytes,
    identity,
    face_index=0,
    design_coords=[],
    unicode=false,
    source_scoped~,
  )
}

///|
fn TextProbe::admit_font(
  self : TextProbe,
  length : Int32,
  identity : String,
) -> Unit raise @failure.Failure {
  self.check()
  self.measured_shape = None
  self.linked_frames.clear()
  guard self.fonts.length() < self.face_limit &&
    length <= self.budget.max_single_file_bytes else {
    @failure.reject("limit-exceeded", "Font budget exceeded")
  }
  guard !identity.is_empty() &&
    identity.length() <= 256 &&
    !self.fonts.iter().any(f => f.identity == identity) else {
    @failure.reject(
      "invalid-operation", "Font identity must be unique and nonempty",
    )
  }
}

///|
fn TextProbe::register_font(
  self : TextProbe,
  parsed : Font,
  identity : String,
  source_scoped : Bool,
  already_resident : Bool,
) -> Int32 {
  self.fonts.push({
    ..parsed,
    identity,
    source_scoped,
    bbox: parsed.bbox.copy(),
  })
  if !already_resident {
    self.font_bytes += parsed.bytes.length()
  }
  self.paragraphs.clear()
  self.text_units = 0
  self.pagination = None
  self.section_pagination.clear()
  self.fonts.length() - 1
}

///|
fn parse_font(
  bytes : Bytes,
  sha256 : String,
  meta : @fonts.SfntFaceMeta,
  face_index : Int32,
  effective_coords : Array[@fonts.AxisCoord],
  coords_key : String,
  unicode : Bool,
) -> Font raise @failure.Failure {
  let face = @face.Face::from_bytes(bytes, index=face_index)
  match face.ensure_sfnt_tables() {
    Err(_) => @failure.reject("malformed-font", "Invalid font directory")
    Ok(_) => ()
  }
  let font = @font.Font::new(face)
  let head = match face.reference_table(@common.Tag::from_string("head")) {
    Err(_) => @failure.reject("malformed-font", "Missing head table")
    Ok(blob) =>
      match @sfnt.HeadTable::parse(blob.as_view()) {
        Err(_) => @failure.reject("malformed-font", "Invalid head table")
        Ok(head) => head
      }
  }
  let upem = head.units_per_em
  guard upem >= 16 && upem <= 16384 else {
    @failure.reject("malformed-font", "Invalid font metrics")
  }
  if unicode {
    match font.glyph_for_codepoint(32U) {
      Err(_) => @failure.reject("malformed-font", "Invalid font cmap")
      Ok(_) => ()
    }
  }
  font.set_scale(upem, upem)
  if !effective_coords.is_empty() {
    let hb_coords = effective_coords.map(coord => {
      @var.AxisCoord::new(@common.Tag::from_string(coord.tag), coord.value)
    })
    match font.set_variations(hb_coords) {
      Ok(_) => ()
      Err(_) =>
        @failure.reject(
          "malformed-font", "Failed to apply font variation coordinates",
        )
    }
  }
  let normalized_coords = font.variation_coords()
  let is_collection = meta.kind is @fonts.Collection
  let (permissions, _) = @fonts.font_permissions_from_os2(
    meta.os2_version,
    meta.fs_type_raw,
    is_collection~,
  )
  let colr : @hb_color.ColrTable? = match meta.color_kind {
    ColrV0 | ColrV1 =>
      match face.reference_table(@common.Tag::from_string("COLR")) {
        Ok(blob) =>
          match @hb_color.ColrTable::parse(blob.as_view()) {
            Ok(table) => Some(table)
            Err(_) => None
          }
        Err(_) => None
      }
    _ => None
  }
  let cpal : @hb_color.CpalTable? = match meta.color_kind {
    ColrV0 | ColrV1 =>
      // Use HarfBuzz CPAL (Skrifa CPAL v1 has known offset bugs).
      match face.reference_table(@common.Tag::from_string("CPAL")) {
        Ok(blob) =>
          match @hb_color.CpalTable::parse(blob.as_view()) {
            Ok(table) => Some(table)
            Err(_) => None
          }
        Err(_) => None
      }
    _ => None
  }
  let skrifa_font_ref : @moon_skrifa.FontRef? = if meta.is_cff ||
    meta.color_kind is @fonts.Sbix ||
    meta.color_kind is @fonts.Cbdt {
    @moon_skrifa.FontRef::from_index(bytes, face_index.reinterpret_as_uint())
  } else {
    None
  }
  let skrifa_outlines = if meta.is_cff {
    skrifa_font_ref.map(@outline.OutlineGlyphCollection::from_font)
  } else {
    None
  }
  let skrifa_bitmaps : @skrifa_core.BitmapStrikes? = match meta.color_kind {
    Sbix | Cbdt =>
      match skrifa_font_ref {
        Some(fref) => {
          let strikes = @skrifa_core.BitmapStrikes::BitmapStrikes(fref)
          if strikes.is_empty() {
            None
          } else {
            Some(strikes)
          }
        }
        None => None
      }
    _ => None
  }
  let os2 = match font.os2() {
    Ok(Some(table)) => Some(table)
    Ok(None) if !unicode => None
    _ => @failure.reject("malformed-font", "Missing or invalid OS/2 metrics")
  }
  let head_bytes = face
    .reference_table(@common.Tag::from_string("head"))
    .unwrap()
    .as_view()
  guard head_bytes.length() >= 54 &&
    (
      os2 is None ||
      (os2 is Some(table) && table.win_ascent + table.win_descent > 0)
    ) else {
    @failure.reject("malformed-font", "Invalid line or bounding metrics")
  }
  let os2_bytes = os2.map(_ => {
    face.reference_table(@common.Tag::from_string("OS/2")).unwrap().as_view()
  })
  let typo = os2_bytes
    .map(bytes => (bytes[63].to_int() & 128) != 0)
    .unwrap_or(false)
  let (ascent, descent, line_gap) = font_line_extents(face, os2, typo)
  let (line_ascent, line_descent, presentation_gap) = match os2 {
    Some(table) => {
      let line_descent = if typo { descent } else { table.win_descent }
      // ONLYOFFICE uses OS/2 extents while retaining a taller hhea line height.
      let height = if typo {
        ascent + descent + line_gap
      } else {
        (ascent + descent + line_gap).max(table.win_ascent + table.win_descent)
      }
      let raw_ascent = if typo { ascent } else { table.win_ascent }
      (
        height - line_descent,
        line_descent,
        (height - raw_ascent - line_descent).max(0),
      )
    }
    None => (ascent + line_gap, descent, line_gap.max(0))
  }
  let bbox = [36, 38, 40, 42].map(offset => {
    let value = head_bytes[offset].to_int() * 256 +
      head_bytes[offset + 1].to_int()
    if value >= 32768 {
      value - 65536
    } else {
      value
    }
  })
  let (word_ascent, word_descent) = match os2 {
    Some(table) => {
      let bytes = os2_bytes.unwrap()
      // ONLYOFFICE Word adds 30% for East Asian code pages before scaling to points.
      if bytes.length() >= 86 && (bytes[79].to_int() & 0x1e) != 0 {
        let height = if typo {
          table.typo_ascender - table.typo_descender
        } else {
          table.win_ascent + table.win_descent
        }
        let descent = (if typo {
          -table.typo_descender
        } else {
          table.win_descent
        }).to_double()
        let word_descent = (descent + height.to_double() * 0.15).to_int()
        ((height.to_double() * 1.3).to_int() - word_descent, word_descent)
      } else {
        (line_ascent, line_descent)
      }
    }
    None => (line_ascent, line_descent)
  }
  {
    font,
    identity: "",
    upem,
    bytes,
    sha256,
    face_index,
    is_cff: meta.is_cff,
    is_collection,
    has_morx: meta.has_morx,
    color_kind: meta.color_kind,
    colr,
    cpal,
    skrifa_bitmaps,
    design_coords: effective_coords,
    normalized_coords,
    coords_key,
    source_scoped: false,
    os2_version: meta.os2_version,
    fs_type_raw: meta.fs_type_raw,
    permissions,
    skrifa_outlines,
    ascent,
    descent,
    line_ascent,
    line_descent,
    presentation_gap,
    word_ascent,
    word_descent,
    cell_ascent: os2.map(table => table.win_ascent).unwrap_or(bbox[3].max(0)),
    cell_descent: os2
    .map(table => table.win_descent)
    .unwrap_or((-bbox[1]).max(0)),
    symbol_cmap: unicode && has_symbol_cmap(face),
    bbox,
    cap_height: os2
    .map(table => table.cap_height.unwrap_or(table.win_ascent))
    .unwrap_or(ascent),
    italic_angle: match font.post() {
      Ok(Some(post)) => post.italic_angle.to_double() / 65536
      _ => 0
    },
  }
}

///|
/// Return font bytes for PDF export embedding after enforcing OS/2 fsType subsetting rules.
pub fn TextProbe::font_bytes(
  self : TextProbe,
  index : Int32,
) -> Bytes raise @failure.Failure {
  self.check()
  guard index >= 0 && index < self.fonts.length() else {
    @failure.reject("missing-font", "Unknown font")
  }
  let font = self.fonts[index]
  let (permissions, _) = @fonts.font_permissions_from_os2(
    font.os2_version,
    font.fs_type_raw,
    is_collection=font.is_collection,
  )
  guard permissions.embed_subset else {
    @failure.reject(
      "unsupported-font-embedding", "Font embedding or subsetting is restricted by OS/2 fsType",
    )
  }
  font.bytes
}

///|
/// Return the resolved OS/2 permissions for a loaded font face.
pub fn TextProbe::font_permissions(
  self : TextProbe,
  index : Int32,
) -> @fonts.FontPermissions raise @failure.Failure {
  self.check()
  guard index >= 0 && index < self.fonts.length() else {
    @failure.reject("missing-font", "Unknown font")
  }
  self.fonts[index].permissions
}

///|
/// Return the canonical clamped variation design coordinates for a loaded font face.
pub fn TextProbe::font_design_coords(
  self : TextProbe,
  index : Int32,
) -> Array[@fonts.AxisCoord] raise @failure.Failure {
  self.check()
  guard index >= 0 && index < self.fonts.length() else {
    @failure.reject("missing-font", "Unknown font")
  }
  self.fonts[index].design_coords.copy()
}

///|
/// Return raw source font bytes strictly for internal screen, layout, or PDF input reading.
pub fn TextProbe::source_font_bytes(
  self : TextProbe,
  index : Int32,
) -> Bytes raise @failure.Failure {
  self.check()
  guard index >= 0 && index < self.fonts.length() else {
    @failure.reject("missing-font", "Unknown font")
  }
  self.fonts[index].bytes
}

///|
pub fn TextProbe::font_index(
  self : TextProbe,
  identity : String,
) -> Int32 raise @failure.Failure {
  self.check()
  for index, font in self.fonts {
    if font.identity == identity {
      return index
    }
  }
  @failure.reject("missing-font", "Missing font: " + identity)
}

///|
pub fn TextProbe::outline_resources(
  self : TextProbe,
) -> Array[Outline] raise @failure.Failure {
  self.check()
  self.outlines.iter().map(pair => { key: pair.0, path: pair.1, }).collect()
}

///|
/// Resource closure of the commands the Canvas client will actually replay.
pub fn TextProbe::drawing_outlines(
  self : TextProbe,
  regions : Array[DrawingRegion],
) -> Array[Outline] raise @failure.Failure {
  self.check()
  if self.outlines.is_empty() {
    return []
  }
  let resources : Map[String, String] = Map([])
  let mut screen = false
  fn collect(commands : Array[DrawCommand]) -> Bool {
    for command in commands {
      match command {
        Glyphs(_, _, _, glyphs) =>
          for glyph in glyphs {
            if !resources.contains(glyph.outline) &&
              self.outlines.get(glyph.outline) is Some(path) {
              resources[glyph.outline] = path
            }
            if screen && glyph.strokeWidth == 0 {
              let size = (glyph.scaleY.abs() *
                glyph.upem.to_double() *
                (2540.0 / 72.0))
                .round()
                .to_int()
              let key = "\{glyph.outline}:screen:\{size}"
              if self.outlines.get(key) is Some(path) {
                resources[key] = path
              }
            }
          }
        PixelCenters => screen = true
        Layer(_, body) | Tile(_, _, _, _, _, _, _, body) =>
          if !collect(body) {
            return false
          }
        Mask(mask, body, ..) =>
          if !collect(mask) || !collect(body) {
            return false
          }
        // The body of a cached chart is already encoded and may reference any outline.
        CachedDrawing(_, _) => return false
        _ => ()
      }
    }
    true
  }
  for region in regions {
    if !collect(region.commands) {
      return self.outline_resources()
    }
  }
  resources.iter().map(pair => { key: pair.0, path: pair.1, }).collect()
}

///|
pub fn TextProbe::font_info(
  self : TextProbe,
) -> Array[FontInfo] raise @failure.Failure {
  self.check()
  self.fonts.map(font => {
    identity: font.identity,
    face: font.face_index,
    variation: font.coords_key,
    upem: font.upem,
    sha256: font.sha256,
    ascent: font.ascent,
    descent: font.descent,
    bbox: font.bbox,
    capHeight: font.cap_height,
    italicAngle: font.italic_angle,
  })
}

///|
pub fn TextProbe::glyph_width(
  self : TextProbe,
  index : Int32,
  glyph : UInt32,
) -> Double raise @failure.Failure {
  self.check()
  guard index >= 0 && index < self.fonts.length() else {
    @failure.reject("missing-font", "Unknown font")
  }
  let font = self.fonts[index]
  match font.font.glyph_h_advance(glyph) {
    Ok(width) => width.to_double() * 1000 / font.upem.to_double()
    Err(_) => @failure.reject("malformed-font", "Invalid glyph advance")
  }
}

///|
fn TextProbe::line_metrics(
  self : TextProbe,
  index : Int32,
  size : Double,
  leading~ : Bool = false,
  cell~ : Bool = false,
  word~ : Bool = false,
) -> (Double, Double) {
  let font = self.fonts[index]
  if cell {
    return font.cell_metrics(size)
  }
  if leading {
    let scale = size / font.upem.to_double()
    return (
      (if word { font.word_ascent } else { font.line_ascent }).to_double() *
      scale,
      (if word { font.word_descent } else { font.line_descent }).to_double() *
      scale,
    )
  }
  scaled_line_metrics(font.ascent, font.descent, font.upem, size)
}

///|
fn Font::cell_metrics(self : Font, size : Double) -> (Double, Double) {
  let scale = size / 0.75 / self.upem.to_double()
  // Native spreadsheets round Win extents at 96 dpi and include one border pixel.
  (
    (self.cell_ascent.to_double() * scale).ceil() * 0.75,
    ((self.cell_descent.to_double() * scale).ceil() + 1) * 0.75,
  )
}

///|
/// Returns unrounded ascent including the line gap, and descent, in points.
pub fn TextProbe::presentation_metrics(
  self : TextProbe,
  index : Int32,
  size : Double,
) -> (Double, Double) raise @failure.Failure {
  let (ascent, descent, gap) = self.presentation_extents(index, size)
  (ascent + gap, descent)
}

///|
/// Returns unrounded presentation ascent, descent, and line gap in points.
/// At 16pt the three metrics sum to a 19.2pt native presentation line.
pub fn TextProbe::presentation_extents(
  self : TextProbe,
  index : Int32,
  size : Double,
) -> (Double, Double, Double) raise @failure.Failure {
  self.check()
  guard self.fonts.get(index) is Some(font) else {
    @failure.reject("missing-font", "Invalid presentation font index")
  }
  guard size > 0 && size <= 4096 else {
    @failure.reject("invalid-style", "Invalid presentation font size")
  }
  // ONLYOFFICE DrawingDocument normalizes each font's extents to 120% of its size.
  let scale = size * 1.2 / (font.line_ascent + font.line_descent).to_double()
  (
    (font.line_ascent - font.presentation_gap).to_double() * scale,
    font.line_descent.to_double() * scale,
    font.presentation_gap.to_double() * scale,
  )
}

///|
/// Returns spreadsheet ascent and descent in points, including the bottom grid pixel.
/// For example, add both results to obtain an automatic row's minimum height.
pub fn TextProbe::cell_metrics(
  self : TextProbe,
  index : Int32,
  size : Double,
) -> (Double, Double) raise @failure.Failure {
  self.check()
  guard self.fonts.get(index) is Some(font) else {
    @failure.reject("missing-font", "Invalid cell font index")
  }
  guard size > 0 && size <= 4096 else {
    @failure.reject("invalid-style", "Invalid cell font size")
  }
  font.cell_metrics(size)
}

///|
fn scaled_line_metrics(
  ascent : Int32,
  descent : Int32,
  upem : Int32,
  size : Double,
) -> (Double, Double) {
  // LibreOffice MSO1 rounds font metrics at 8640 DPI before converting to twips.
  let scale = (size * 120).round() / upem.to_double()
  let ascent = (ascent.to_double() * scale).round()
  let descent = (descent.to_double() * scale).round()
  let baseline = (ascent / 6).round() / 20
  let height = ((ascent + descent) / 6).round() / 20
  (baseline, height - baseline)
}

///|
fn TextProbe::outline(
  self : TextProbe,
  index : Int32,
  glyph : UInt32,
) -> (String, String, Bool) raise @failure.Failure {
  let font = self.fonts[index]
  let key = font_outline_key(font, glyph)
  if self.outlines.get(key) is Some(path) {
    return (key, path, false)
  }
  if shared_glyph_outlines.entries.get(key) is Some((path, bounds)) {
    self.keep_outline(key, path, bounds)
    return (key, path, true)
  }
  let pen : GlyphOutlinePen = {
    path: StringBuilder(),
    bounds: [],
    valid: true,
  }
  let callbacks : OutlinePenCallbacks = {
    move_to: (x, y) => {
      pen.point(x, y)
      pen.path <+ "M\{x} \{y}"
    },
    line_to: (x, y) => {
      pen.point(x, y)
      pen.path <+ "L\{x} \{y}"
    },
    quad_to: (x1, y1, x, y) => {
      pen.point(x1, y1)
      pen.point(x, y)
      pen.path <+ "Q\{x1} \{y1} \{x} \{y}"
    },
    curve_to: (x1, y1, x2, y2, x, y) => {
      pen.point(x1, y1)
      pen.point(x2, y2)
      pen.point(x, y)
      pen.path <+ "C\{x1} \{y1} \{x2} \{y2} \{x} \{y}"
    },
    close: () => pen.path.write_char('Z'),
  }
  match draw_font_glyph_outline(font, glyph, callbacks) {
    Err(_) => @failure.reject("malformed-font", "Glyph outline parsing failed")
    Ok(false) =>
      @failure.reject("unsupported-font", "Glyph has no supported outline")
    Ok(true) => ()
  }
  guard pen.valid else {
    @failure.reject("malformed-font", "Glyph outline coordinates exceed budget")
  }
  let path = pen.path.to_string()
  self.keep_outline(key, path, pen.bounds)
  shared_glyph_outlines.keep(key, path, pen.bounds)
  (key, path, true)
}

///|
fn TextProbe::keep_outline(
  self : TextProbe,
  key : String,
  path : String,
  bounds : Array[Double],
) -> Unit raise @failure.Failure {
  guard path.length() <= 8388608 - self.outline_bytes else {
    @failure.reject("limit-exceeded", "Outline cache budget exceeded")
  }
  self.outline_bytes += path.length()
  self.outlines[key] = path
  self.outline_boxes[key] = bounds.copy()
}

///|
pub fn TextProbe::close(self : TextProbe) -> Unit {
  self.closed = true
  self.measured_shape = None
  self.fonts.clear()
  self.catalog.clear()
  self.catalog_files.clear()
  self.source_face_identities.clear()
  self.instance_handles.clear()
  self.pending_requests.clear()
  self.pending_request_keys.clear()
  self.outlines.clear()
  self.outline_boxes.clear()
  self.bitmap_cache.clear()
  self.bitmap_cache_bytes = 0
  self.color_diagnostics.clear()
  self.paragraphs.clear()
  self.paragraph_versions.clear()
  self.text_units = 0
  self.pagination = None
  self.section_pagination.clear()
  self.font_bytes = 0
  self.outline_bytes = 0
}

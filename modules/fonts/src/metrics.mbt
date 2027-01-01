///|
/// Immutable font face identifier for layout dependency tracking.
#derive(Compare, Eq, Hash, Debug)
pub(all) struct FontFaceId(UInt64)

///|
pub fn FontFaceId::new(value : UInt64) -> FontFaceId {
  FontFaceId(value)
}

///|
pub fn FontFaceId::value(self : FontFaceId) -> UInt64 {
  let FontFaceId(value) = self
  value
}

///|
/// Versioned reference to a specific font face used during shaping.
#derive(Compare, Eq, Hash, Debug)
pub(all) struct FontFaceRef {
  face_id : UInt64
  version : UInt64
}

///|
/// Per-glyph metric entry in font design units.
#derive(Eq, Debug)
pub(all) struct GlyphMetrics {
  glyph_id : UInt32
  advance_units : Int32
}

///|
/// Result of resolving a Unicode codepoint through a `LayoutFontEnv`.
#derive(Eq, Debug)
pub(all) struct ResolvedGlyph {
  face_id : UInt64
  face_version : UInt64
  glyph_id : UInt32
  advance_units : Int32
  units_per_em : Int32
  ascent : Int32
  descent : Int32
  line_gap : Int32
  is_missing : Bool
}

///|
/// Immutable metrics descriptor for one registered font face.
pub struct FontFaceMetrics {
  face_id : UInt64
  version : UInt64
  family : String
  weight : Int32
  italic : Bool
  units_per_em : Int32
  ascent : Int32
  descent : Int32
  line_gap : Int32
  scripts : ReadOnlyArray[String]
  languages : ReadOnlyArray[String]
  default_advance_units : Int32?
  covers_unmapped : Bool
  glyph_id_salt : UInt32
  priv glyph_map : Map[UInt32, GlyphMetrics]
}

///|
pub fn FontFaceMetrics::new(
  face_id~ : UInt64,
  version~ : UInt64,
  family~ : String,
  weight~ : Int32 = 400,
  italic~ : Bool = false,
  units_per_em~ : Int32 = 1000,
  ascent~ : Int32 = 800,
  descent~ : Int32 = 200,
  line_gap~ : Int32 = 0,
  scripts~ : ReadOnlyArray[String] = [],
  languages~ : ReadOnlyArray[String] = [],
  glyph_map~ : Map[UInt32, GlyphMetrics] = Map([]),
  default_advance_units~ : Int32? = None,
  covers_unmapped~ : Bool = false,
  glyph_id_salt~ : UInt32 = 0U,
) -> FontFaceMetrics {
  let copied_map : Map[UInt32, GlyphMetrics] = Map([])
  for cp, gm in glyph_map {
    copied_map[cp] = gm
  }
  let safe_upem = if units_per_em > 0 { units_per_em } else { 1000 }
  {
    face_id,
    version,
    family,
    weight,
    italic,
    units_per_em: safe_upem,
    ascent,
    descent,
    line_gap,
    scripts,
    languages,
    default_advance_units,
    covers_unmapped,
    glyph_id_salt,
    glyph_map: copied_map,
  }
}

///|
/// Builds a contiguous codepoint-to-glyph map with uniform advance width.
pub fn glyph_range_map(
  start_cp : UInt32,
  end_cp_inclusive : UInt32,
  advance_units : Int32,
  glyph_id_base~ : UInt32 = 1U,
) -> Map[UInt32, GlyphMetrics] {
  let out : Map[UInt32, GlyphMetrics] = Map([])
  if end_cp_inclusive < start_cp {
    return out
  }
  let mut cp = start_cp
  let mut gid = glyph_id_base
  for ;; {
    out[cp] = { glyph_id: gid, advance_units, }
    if cp == end_cp_inclusive {
      break
    }
    cp += 1U
    gid += 1U
  }
  out
}

///|
pub fn FontFaceMetrics::face_ref(self : FontFaceMetrics) -> FontFaceRef {
  { face_id: self.face_id, version: self.version, }
}

///|
pub fn FontFaceMetrics::glyph_count(self : FontFaceMetrics) -> Int32 {
  self.glyph_map.length()
}

///|
pub fn FontFaceMetrics::glyph_metrics(
  self : FontFaceMetrics,
  codepoint : UInt32,
) -> GlyphMetrics? {
  match self.glyph_map.get(codepoint) {
    Some(gm) =>
      Some({
        glyph_id: gm.glyph_id + self.glyph_id_salt,
        advance_units: gm.advance_units,
      })
    None =>
      if self.covers_unmapped {
        match self.default_advance_units {
          Some(adv) =>
            Some({
              glyph_id: self.glyph_id_salt + codepoint,
              advance_units: adv,
            })
          None => None
        }
      } else {
        None
      }
  }
}

///|
pub fn FontFaceMetrics::covers(
  self : FontFaceMetrics,
  codepoint : UInt32,
) -> Bool {
  self.glyph_metrics(codepoint) is Some(_)
}

///|
fn read_i16_be(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> Int32 raise @base.CoreError {
  let raw = read_u16_be(bytes, offset, part)
  if raw >= 0x8000 {
    raw - 0x10000
  } else {
    raw
  }
}

///|
fn parse_hmtx_advances(
  bytes : BytesView,
  hmtx : SfntTableEntry,
  num_h_metrics : Int32,
) -> Array[Int32] raise @base.CoreError {
  let advances : Array[Int32] = []
  let max_entries = hmtx.length / 4
  let count = if num_h_metrics < max_entries {
    num_h_metrics
  } else {
    max_entries
  }
  for i in 0..<count {
    advances.push(read_u16_be(bytes, hmtx.offset + i * 4, "hmtx"))
  }
  advances
}

///|
fn advance_for_gid(
  advances : Array[Int32],
  gid : UInt32,
  fallback : Int32,
) -> Int32 {
  if advances.is_empty() {
    return fallback
  }
  let idx = gid.reinterpret_as_int()
  if idx >= 0 && idx < advances.length() {
    advances[idx]
  } else {
    advances[advances.length() - 1]
  }
}

///|
fn parse_cmap_format4(
  bytes : BytesView,
  sub_off : Int32,
  table_end : Int64,
  advances : Array[Int32],
  fallback_adv : Int32,
) -> Map[UInt32, GlyphMetrics] raise @base.CoreError {
  let out : Map[UInt32, GlyphMetrics] = Map([])
  if sub_off.to_int64() + 14L > table_end {
    return out
  }
  let length = read_u16_be(bytes, sub_off + 2, "cmap")
  let sub_end = sub_off.to_int64() + length.to_int64()
  let bound = if sub_end < table_end { sub_end } else { table_end }
  let seg_count_x2 = read_u16_be(bytes, sub_off + 6, "cmap")
  if seg_count_x2 <= 0 || seg_count_x2 % 2 != 0 {
    return out
  }
  let seg_count = seg_count_x2 / 2
  let end_codes_off = sub_off + 14
  let start_codes_off = end_codes_off + seg_count_x2 + 2
  let id_delta_off = start_codes_off + seg_count_x2
  let id_range_off = id_delta_off + seg_count_x2
  if id_range_off.to_int64() + seg_count_x2.to_int64() > bound {
    return out
  }
  for s in 0..<seg_count {
    let end_cp = read_u16_be(bytes, end_codes_off + s * 2, "cmap")
    let start_cp = read_u16_be(bytes, start_codes_off + s * 2, "cmap")
    if start_cp > end_cp || start_cp == 0xFFFF {
      continue
    }
    let delta = read_i16_be(bytes, id_delta_off + s * 2, "cmap")
    let ro_pos = id_range_off + s * 2
    let range_offset = read_u16_be(bytes, ro_pos, "cmap")
    for cp in start_cp..<=end_cp {
      let gid_int = if range_offset == 0 {
        (cp + delta) & 0xFFFF
      } else {
        let g_pos = ro_pos.to_int64() +
          range_offset.to_int64() +
          (cp - start_cp).to_int64() * 2L
        if g_pos < 0L || g_pos + 2L > bound {
          continue
        }
        let raw_gid = read_u16_be(bytes, g_pos.to_int(), "cmap")
        if raw_gid == 0 {
          0
        } else {
          (raw_gid + delta) & 0xFFFF
        }
      }
      if gid_int != 0 {
        let gid = gid_int.reinterpret_as_uint()
        out[cp.reinterpret_as_uint()] = {
          glyph_id: gid,
          advance_units: advance_for_gid(advances, gid, fallback_adv),
        }
      }
    }
  }
  out
}

///|
fn parse_cmap_format12(
  bytes : BytesView,
  sub_off : Int32,
  table_end : Int64,
  advances : Array[Int32],
  fallback_adv : Int32,
) -> Map[UInt32, GlyphMetrics] raise @base.CoreError {
  let out : Map[UInt32, GlyphMetrics] = Map([])
  if sub_off.to_int64() + 16L > table_end {
    return out
  }
  let num_groups = read_u32_be_checked(bytes, sub_off + 12, "cmap")
  let max_groups = 65536
  let count = if num_groups < max_groups { num_groups } else { max_groups }
  for i in 0..<count {
    let g_off = sub_off.to_int64() + 16L + i.to_int64() * 12L
    if g_off + 12L > table_end {
      break
    }
    let start_cp = read_u32_be(bytes, g_off.to_int(), "cmap")
    let end_cp = read_u32_be(bytes, g_off.to_int() + 4, "cmap")
    let start_gid = read_u32_be(bytes, g_off.to_int() + 8, "cmap")
    if end_cp < start_cp {
      continue
    }
    // Bound expansion per group to avoid blowing memory on malformed SFNTs.
    let span = end_cp - start_cp
    if span > 65535U {
      continue
    }
    let mut cp = start_cp
    let mut gid = start_gid
    for ;; {
      if gid != 0U {
        out[cp] = {
          glyph_id: gid,
          advance_units: advance_for_gid(advances, gid, fallback_adv),
        }
      }
      if cp == end_cp {
        break
      }
      cp += 1U
      gid += 1U
    }
  }
  out
}

///|
fn parse_cmap_glyph_map(
  bytes : BytesView,
  cmap : SfntTableEntry,
  advances : Array[Int32],
  fallback_adv : Int32,
) -> Map[UInt32, GlyphMetrics] raise @base.CoreError {
  if cmap.length < 4 {
    return Map([])
  }
  let num_tables = read_u16_be(bytes, cmap.offset + 2, "cmap")
  let table_end = cmap.offset.to_int64() + cmap.length.to_int64()
  let mut fmt12_off : Int32? = None
  let mut fmt4_off : Int32? = None
  for i in 0..<num_tables {
    let rec = cmap.offset.to_int64() + 4L + i.to_int64() * 8L
    if rec + 8L > table_end {
      break
    }
    let platform_id = read_u16_be(bytes, rec.to_int(), "cmap")
    let encoding_id = read_u16_be(bytes, rec.to_int() + 2, "cmap")
    let rel_off = read_u32_be_checked(bytes, rec.to_int() + 4, "cmap")
    let sub_off = cmap.offset.to_int64() + rel_off.to_int64()
    if sub_off < cmap.offset.to_int64() || sub_off + 2L > table_end {
      continue
    }
    let fmt = read_u16_be(bytes, sub_off.to_int(), "cmap")
    let is_unicode = (
        platform_id == 3 && (encoding_id == 1 || encoding_id == 10)
      ) ||
      (platform_id == 0 && (encoding_id == 3 || encoding_id == 4))
    if !is_unicode {
      continue
    }
    if fmt == 12 && fmt12_off is None {
      fmt12_off = Some(sub_off.to_int())
    } else if fmt == 4 && fmt4_off is None {
      fmt4_off = Some(sub_off.to_int())
    }
  }
  match fmt12_off {
    Some(off) =>
      parse_cmap_format12(bytes, off, table_end, advances, fallback_adv)
    None =>
      match fmt4_off {
        Some(off) =>
          parse_cmap_format4(bytes, off, table_end, advances, fallback_adv)
        None => Map([])
      }
  }
}

///|
/// Extracts `FontFaceMetrics` (head, hhea, hmtx, cmap, OS/2, name) from SFNT/TTC bytes.
pub fn FontFaceMetrics::from_sfnt(
  bytes : BytesView,
  face_index~ : Int32 = 0,
  face_id~ : UInt64,
  version~ : UInt64 = 1UL,
  family_override? : String,
  scripts~ : ReadOnlyArray[String] = [],
  languages~ : ReadOnlyArray[String] = [],
  glyph_id_salt~ : UInt32 = 0U,
) -> FontFaceMetrics raise @base.CoreError {
  let meta = inspect_ttc_face(bytes, face_index)
  let by_tag : Map[String, SfntTableEntry] = Map([])
  for t in meta.tables {
    by_tag[t.tag] = t
  }
  let upem = match meta.upem {
    Some(u) if u > 0 => u
    _ => 1000
  }
  let mut ascent = upem * 4 / 5
  let mut descent = upem - ascent
  let mut line_gap = 0
  let mut num_h_metrics = 0
  if by_tag.get("hhea") is Some(hhea) && hhea.length >= 36 {
    ascent = read_i16_be(bytes, hhea.offset + 4, "hhea")
    let raw_desc = read_i16_be(bytes, hhea.offset + 6, "hhea")
    descent = if raw_desc < 0 { -raw_desc } else { raw_desc }
    line_gap = read_i16_be(bytes, hhea.offset + 8, "hhea")
    num_h_metrics = read_u16_be(bytes, hhea.offset + 34, "hhea")
  }
  let fallback_adv = upem / 2
  let advances = match by_tag.get("hmtx") {
    Some(hmtx) if num_h_metrics > 0 =>
      parse_hmtx_advances(bytes, hmtx, num_h_metrics)
    _ => []
  }
  let glyph_map = match by_tag.get("cmap") {
    Some(cmap) => parse_cmap_glyph_map(bytes, cmap, advances, fallback_adv)
    None => Map([])
  }
  let family = match family_override {
    Some(f) if !f.is_empty() => f
    _ =>
      if meta.family_names.is_empty() {
        "Unknown"
      } else {
        meta.family_names[0]
      }
  }
  let weight = match meta.weight_class {
    Some(w) if w >= 1 && w <= 1000 => w
    _ => 400
  }
  let italic = match meta.fs_selection {
    Some(sel) => (sel & 0x0001) != 0
    None => false
  }
  FontFaceMetrics::new(
    face_id~,
    version~,
    family~,
    weight~,
    italic~,
    units_per_em=upem,
    ascent~,
    descent~,
    line_gap~,
    scripts~,
    languages~,
    glyph_map~,
    default_advance_units=Some(fallback_adv),
    covers_unmapped=false,
    glyph_id_salt~,
  )
}

///|
/// Ordered fallback chain for font resolution.
#derive(Eq, Debug)
pub(all) struct FontFallbackChain {
  primary_family : String
  fallback_families : ReadOnlyArray[String]
}

///|
/// Immutable font and shaping environment fixed for a layout pass.
pub struct LayoutFontEnv {
  primary_family : String
  fallback_families : ReadOnlyArray[String]
  language : String
  compat_mode : String
  shaping_flags : UInt32
  priv faces : Map[UInt64, FontFaceMetrics]
  priv by_family : Map[String, Array[UInt64]]
}

///|
fn build_family_index(
  faces : Map[UInt64, FontFaceMetrics],
) -> Map[String, Array[UInt64]] {
  let index : Map[String, Array[UInt64]] = Map([])
  for id, face in faces {
    let key = normalize_family_name(face.family)
    match index.get(key) {
      Some(ids) => ids.push(id)
      None => index[key] = [id]
    }
  }
  for _, ids in index {
    ids.sort()
  }
  index
}

///|
pub fn LayoutFontEnv::new(
  primary_family~ : String,
  fallback_families~ : ReadOnlyArray[String] = [],
  language~ : String = "en-US",
  compat_mode~ : String = "default",
  shaping_flags~ : UInt32 = 0U,
  faces~ : ReadOnlyArray[FontFaceMetrics] = [],
) -> LayoutFontEnv {
  let face_map : Map[UInt64, FontFaceMetrics] = Map([])
  for face in faces {
    face_map[face.face_id] = face
  }
  {
    primary_family,
    fallback_families,
    language,
    compat_mode,
    shaping_flags,
    faces: face_map,
    by_family: build_family_index(face_map),
  }
}

///|
pub fn LayoutFontEnv::fallback_chain(self : LayoutFontEnv) -> FontFallbackChain {
  {
    primary_family: self.primary_family,
    fallback_families: self.fallback_families,
  }
}

///|
pub fn LayoutFontEnv::get_face(
  self : LayoutFontEnv,
  face_id : UInt64,
) -> FontFaceMetrics? {
  self.faces.get(face_id)
}

///|
pub fn LayoutFontEnv::with_face(
  self : LayoutFontEnv,
  face : FontFaceMetrics,
) -> LayoutFontEnv {
  let next_faces : Map[UInt64, FontFaceMetrics] = Map([])
  for id, existing in self.faces {
    next_faces[id] = existing
  }
  next_faces[face.face_id] = face
  { ..self, faces: next_faces, by_family: build_family_index(next_faces), }
}

///|
pub fn LayoutFontEnv::with_faces(
  self : LayoutFontEnv,
  faces : ReadOnlyArray[FontFaceMetrics],
) -> LayoutFontEnv {
  let next_faces : Map[UInt64, FontFaceMetrics] = Map([])
  for id, existing in self.faces {
    next_faces[id] = existing
  }
  for face in faces {
    next_faces[face.face_id] = face
  }
  { ..self, faces: next_faces, by_family: build_family_index(next_faces), }
}

///|
pub fn LayoutFontEnv::without_face(
  self : LayoutFontEnv,
  face_id : UInt64,
) -> LayoutFontEnv {
  let next_faces : Map[UInt64, FontFaceMetrics] = Map([])
  for id, existing in self.faces {
    if id != face_id {
      next_faces[id] = existing
    }
  }
  { ..self, faces: next_faces, by_family: build_family_index(next_faces), }
}

///|
pub fn LayoutFontEnv::with_primary_family(
  self : LayoutFontEnv,
  primary_family : String,
) -> LayoutFontEnv {
  { ..self, primary_family, }
}

///|
pub fn LayoutFontEnv::with_fallback_chain(
  self : LayoutFontEnv,
  chain : FontFallbackChain,
) -> LayoutFontEnv {
  {
    ..self,
    primary_family: chain.primary_family,
    fallback_families: chain.fallback_families,
  }
}

///|
pub fn LayoutFontEnv::with_language(
  self : LayoutFontEnv,
  language : String,
) -> LayoutFontEnv {
  { ..self, language, }
}

///|
pub fn LayoutFontEnv::with_compat_mode(
  self : LayoutFontEnv,
  compat_mode : String,
) -> LayoutFontEnv {
  { ..self, compat_mode, }
}

///|
pub fn LayoutFontEnv::with_shaping_flags(
  self : LayoutFontEnv,
  shaping_flags : UInt32,
) -> LayoutFontEnv {
  { ..self, shaping_flags, }
}

///|
fn language_prefix(lang : String) -> String {
  let norm = normalize_family_name(lang)
  match norm.find("-") {
    Some(idx) => norm[:idx].to_owned()
    None => norm
  }
}

///|
fn face_language_rank(face : FontFaceMetrics, env_lang : String) -> Int32 {
  if face.languages.is_empty() {
    return 2
  }
  let target = normalize_family_name(env_lang)
  let target_prefix = language_prefix(env_lang)
  let mut best = 3
  for lang in face.languages {
    let norm = normalize_family_name(lang)
    if norm == target {
      return 0
    }
    if !target_prefix.is_empty() && language_prefix(lang) == target_prefix {
      if best > 1 {
        best = 1
      }
    }
  }
  best
}

///|
fn LayoutFontEnv::candidate_families(
  self : LayoutFontEnv,
  preferred_family : String?,
) -> Array[String] {
  let out : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  let add = (fam : String) => {
    let norm = normalize_family_name(fam)
    if !norm.is_empty() && !seen.contains(norm) {
      seen[norm] = true
      out.push(norm)
    }
  }
  match preferred_family {
    Some(pf) => add(pf)
    None => ()
  }
  add(self.primary_family)
  for fam in self.fallback_families {
    add(fam)
  }
  out
}

///|
fn LayoutFontEnv::ordered_faces_for_family(
  self : LayoutFontEnv,
  norm_family : String,
  weight : Int32,
  italic : Bool,
) -> Array[FontFaceMetrics] {
  let out : Array[FontFaceMetrics] = []
  match self.by_family.get(norm_family) {
    None => return out
    Some(ids) =>
      for id in ids {
        if self.faces.get(id) is Some(face) {
          out.push(face)
        }
      }
  }
  out.sort_by((a, b) => {
    let lr = compare_int(
      face_language_rank(a, self.language),
      face_language_rank(b, self.language),
    )
    if lr != 0 {
      return lr
    }
    let ai = if a.italic == italic { 0 } else { 1 }
    let bi = if b.italic == italic { 0 } else { 1 }
    let ir = compare_int(ai, bi)
    if ir != 0 {
      return ir
    }
    let (aw1, aw2) = weight_score(a.weight, weight)
    let (bw1, bw2) = weight_score(b.weight, weight)
    let w1 = compare_int(aw1, bw1)
    if w1 != 0 {
      return w1
    }
    let w2 = compare_int(aw2, bw2)
    if w2 != 0 {
      return w2
    }
    if a.version > b.version {
      -1
    } else if a.version < b.version {
      1
    } else if a.face_id > b.face_id {
      -1
    } else if a.face_id < b.face_id {
      1
    } else {
      0
    }
  })
  out
}

///|
/// Returns the highest-ranked face for line-box metrics on empty lines.
pub fn LayoutFontEnv::primary_face_metrics(
  self : LayoutFontEnv,
  preferred_family? : String,
  weight~ : Int32 = 400,
  italic~ : Bool = false,
) -> FontFaceMetrics? {
  for fam in self.candidate_families(preferred_family) {
    let faces = self.ordered_faces_for_family(fam, weight, italic)
    if !faces.is_empty() {
      return Some(faces[0])
    }
  }
  None
}

///|
/// Resolves a Unicode codepoint against preferred, primary, and fallback families.
pub fn LayoutFontEnv::resolve_glyph(
  self : LayoutFontEnv,
  codepoint : UInt32,
  preferred_family? : String,
  weight~ : Int32 = 400,
  italic~ : Bool = false,
) -> ResolvedGlyph {
  let candidates = self.candidate_families(preferred_family)
  let mut first_face : FontFaceMetrics? = None
  for fam in candidates {
    let ordered = self.ordered_faces_for_family(fam, weight, italic)
    for face in ordered {
      if first_face is None {
        first_face = Some(face)
      }
      if face.glyph_metrics(codepoint) is Some(gm) {
        return {
          face_id: face.face_id,
          face_version: face.version,
          glyph_id: gm.glyph_id,
          advance_units: gm.advance_units,
          units_per_em: face.units_per_em,
          ascent: face.ascent,
          descent: face.descent,
          line_gap: face.line_gap,
          is_missing: false,
        }
      }
    }
  }
  match first_face {
    Some(face) => {
      let fallback_adv = match face.default_advance_units {
        Some(adv) => adv
        None => face.units_per_em / 2
      }
      {
        face_id: face.face_id,
        face_version: face.version,
        glyph_id: 0U,
        advance_units: fallback_adv,
        units_per_em: face.units_per_em,
        ascent: face.ascent,
        descent: face.descent,
        line_gap: face.line_gap,
        is_missing: true,
      }
    }
    None =>
      {
        face_id: 0UL,
        face_version: 0UL,
        glyph_id: 0U,
        advance_units: 500,
        units_per_em: 1000,
        ascent: 800,
        descent: 200,
        line_gap: 0,
        is_missing: true,
      }
  }
}

///|
fn faces_may_overlap(a : FontFaceMetrics, b : FontFaceMetrics) -> Bool {
  if a.covers_unmapped || b.covers_unmapped {
    return true
  }
  if a.glyph_map.is_empty() || b.glyph_map.is_empty() {
    return false
  }
  let (smaller, larger) = if a.glyph_map.length() <= b.glyph_map.length() {
    (a.glyph_map, b.glyph_map)
  } else {
    (b.glyph_map, a.glyph_map)
  }
  for cp, _ in smaller {
    if larger.contains(cp) {
      return true
    }
  }
  false
}

///|
/// Checks whether cached shaping dependencies remain valid under `self`.
/// Returns `false` if any used face changed/disappeared/was superseded, if a
/// previously missed codepoint is now covered by the active fallback chain, or
/// if explicit shaping context expectations drifted.
pub fn LayoutFontEnv::dependency_still_valid(
  self : LayoutFontEnv,
  used_faces : ReadOnlyArray[FontFaceRef],
  missed_codepoints : ReadOnlyArray[UInt32],
  family_hint : String,
  weight~ : Int32 = 400,
  italic~ : Bool = false,
  expected_language? : String,
  expected_compat_mode? : String,
  expected_shaping_flags? : UInt32,
) -> Bool {
  if expected_language is Some(lang) && lang != self.language {
    return false
  }
  if expected_compat_mode is Some(mode) && mode != self.compat_mode {
    return false
  }
  if expected_shaping_flags is Some(flags) && flags != self.shaping_flags {
    return false
  }
  let preferred_opt : String? = if family_hint.is_empty() {
    None
  } else {
    Some(family_hint)
  }
  let candidates = self.candidate_families(preferred_opt)
  let candidate_set : Map[String, Bool] = Map([])
  for fam in candidates {
    candidate_set[fam] = true
  }
  let used_set : Map[UInt64, Bool] = Map([])
  for used in used_faces {
    if used.face_id != 0UL || used.version != 0UL {
      used_set[used.face_id] = true
    }
  }
  for used in used_faces {
    if used.face_id == 0UL && used.version == 0UL {
      continue
    }
    guard self.faces.get(used.face_id) is Some(face) else { return false }
    if face.version != used.version {
      return false
    }
    let norm_fam = normalize_family_name(face.family)
    if !candidate_set.contains(norm_fam) {
      return false
    }
    let ordered = self.ordered_faces_for_family(norm_fam, weight, italic)
    for earlier in ordered {
      if earlier.face_id == used.face_id {
        break
      }
      if !used_set.contains(earlier.face_id) && faces_may_overlap(earlier, face) {
        return false
      }
    }
  }
  for cp in missed_codepoints {
    let resolved = self.resolve_glyph(
      cp,
      preferred_family?=preferred_opt,
      weight~,
      italic~,
    )
    if !resolved.is_missing {
      return false
    }
  }
  true
}

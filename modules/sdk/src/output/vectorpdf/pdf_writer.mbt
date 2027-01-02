///|
/// Low-level PDF 1.7 object table, resource registries, `/ToUnicode` CMap builder,
/// FlateDecode stream writer, Image/Form XObjects, shadings, and 20-byte `xref` emitter.

///|
priv struct FontSlot {
  res_name : String
  obj_id : Int32
  base_font : String
  char_to_code : Map[Char, Int32]
  used_codes : Array[(Int32, Char)]
  mut next_custom_idx : Int32
}

///|
priv struct EmbeddedFontSlot {
  res_name : String
  obj_id : Int32
  font : SfntEmbedFont
  used_gids : Map[UInt32, Bool]
  gid_to_unicode : Map[UInt32, String]
}

///|
priv struct PdfDocBuilder {
  compress_streams : Bool
  embed_fonts : Bool
  lossy_fallback : Bool
  font_programs : Map[UInt64, SfntEmbedFont]
  bodies : Array[Bytes]
  ext_gstate_cache : Map[String, String]
  ext_gstate_objs : Map[String, Int32]
  mut next_gs_idx : Int32
  image_cache : Map[(UInt64, UInt64), (String, Int32)]
  mut next_img_idx : Int32
  font_slots : Array[FontSlot]
  font_lookup : Map[String, Array[Int32]]
  embedded_slots : Array[EmbeddedFontSlot]
  embedded_lookup : Map[UInt64, Int32]
  mut next_font_idx : Int32
  mut next_shading_idx : Int32
  mut ext_gstate_count : Int32
  mut image_xobjects : Int32
  mut shading_count : Int32
  mut substituted_glyph_count : Int32
  missing_codepoints : Array[Int32]
  missing_codepoint_set : Map[Int32, Bool]
}

///|
fn append_bytes(out : Array[Byte], src : Bytes) -> Unit {
  for i in 0..<src.length() {
    out.push(src[i])
  }
}

///|
fn append_ascii(out : Array[Byte], s : String) -> Unit {
  for i in 0..<s.length() {
    let ch = s[i].to_int()
    out.push((ch & 0x7F).to_byte())
  }
}

///|
fn ascii_bytes(s : String) -> Bytes {
  let out : Array[Byte] = Array(capacity=s.length())
  append_ascii(out, s)
  Bytes::from_array(out[:])
}

///|
fn pad_left_zero(value : Int32, width : Int32) -> String {
  let s = value.to_string()
  let sb = StringBuilder()
  let mut pad = width - s.length()
  while pad > 0 {
    sb.write_char('0')
    pad -= 1
  }
  sb.write_string(s)
  sb.to_string()
}

///|
fn fmt_scaled(v : Double, scale : Double, digits : Int32) -> String {
  if v.is_nan() || v.is_inf() {
    return "0"
  }
  let rounded_int = v.round()
  if (v - rounded_int).abs() < 0.5 / scale &&
    rounded_int >= -2147483647.0 &&
    rounded_int <= 2147483647.0 {
    return rounded_int.to_int().to_string()
  }
  let neg = v < 0.0
  let av = if neg { -v } else { v }
  let scale_i = scale.round().to_int64()
  let scaled = (av * scale).round().to_int64()
  if scaled == 0L {
    return "0"
  }
  let int_part = scaled / scale_i
  let frac_part = scaled % scale_i
  let prefix = if neg { "-" } else { "" }
  if frac_part == 0L {
    return "\{prefix}\{int_part}"
  }
  let frac_s = frac_part.to_string()
  let sb = StringBuilder()
  sb.write_string(prefix)
  sb.write_string(int_part.to_string())
  sb.write_char('.')
  let mut pad = digits - frac_s.length()
  while pad > 0 {
    sb.write_char('0')
    pad -= 1
  }
  let mut end = frac_s.length()
  while end > 0 && frac_s[end - 1] == '0' {
    end -= 1
  }
  for i in 0..<end {
    sb.write_char(frac_s[i].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn fmt_num(v : Double) -> String {
  fmt_scaled(v, 10000.0, 4)
}

///|
fn fmt_mat(v : Double) -> String {
  fmt_scaled(v, 1000000.0, 6)
}

///|
fn fmt_unit(v : Double) -> String {
  let clamped = if v.is_nan() || v.is_inf() {
    0.0
  } else if v < 0.0 {
    0.0
  } else if v > 1.0 {
    1.0
  } else {
    v
  }
  fmt_scaled(clamped, 10000.0, 4)
}

///|
fn fmt_rgb(c : @scene.Rgba8) -> String {
  let r = c.r.to_int().to_double() / 255.0
  let g = c.g.to_int().to_double() / 255.0
  let b = c.b.to_int().to_double() / 255.0
  "\{fmt_unit(r)} \{fmt_unit(g)} \{fmt_unit(b)}"
}

///|
fn PdfDocBuilder::new(
  compress_streams : Bool,
  embed_fonts : Bool,
  lossy_fallback : Bool,
  font_programs : Map[UInt64, SfntEmbedFont],
) -> PdfDocBuilder {
  // Reserve object 1 (Catalog) and object 2 (Pages).
  {
    compress_streams,
    embed_fonts,
    lossy_fallback,
    font_programs,
    bodies: [b"", b""],
    ext_gstate_cache: Map([]),
    ext_gstate_objs: Map([]),
    next_gs_idx: 1,
    image_cache: Map([]),
    next_img_idx: 1,
    font_slots: [],
    font_lookup: Map([]),
    embedded_slots: [],
    embedded_lookup: Map([]),
    next_font_idx: 1,
    next_shading_idx: 1,
    ext_gstate_count: 0,
    image_xobjects: 0,
    shading_count: 0,
    substituted_glyph_count: 0,
    missing_codepoints: [],
    missing_codepoint_set: Map([]),
  }
}

///|
fn format_codepoint_hex(cp : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string("U+")
  if cp > 0xFFFF {
    let top = (cp >> 16) & 0xFF
    if top > 0x0F {
      push_hex_digit(sb, (top >> 4) & 0x0F)
    }
    push_hex_digit(sb, top & 0x0F)
  }
  push_hex_u8(sb, (cp >> 8) & 0xFF)
  push_hex_u8(sb, cp & 0xFF)
  sb.to_string()
}

///|
fn PdfDocBuilder::record_missing_glyph(
  self : PdfDocBuilder,
  cp : Int32?,
) -> Unit {
  self.substituted_glyph_count += 1
  match cp {
    Some(code) if code > 0 =>
      if !self.missing_codepoint_set.contains(code) {
        self.missing_codepoint_set[code] = true
        self.missing_codepoints.push(code)
      }
    _ => ()
  }
}

///|
fn PdfDocBuilder::fail_if_strict_missing(
  self : PdfDocBuilder,
) -> Unit raise @base.CoreError {
  if !self.lossy_fallback && self.substituted_glyph_count > 0 {
    let sb = StringBuilder()
    sb.write_string("missing_font_coverage_for_unicode: ")
    if self.missing_codepoints.is_empty() {
      sb.write_string(
        "\{self.substituted_glyph_count} unmapped/.notdef glyph(s) cannot be represented by the active font",
      )
    } else {
      let limit = if self.missing_codepoints.length() < 8 {
        self.missing_codepoints.length()
      } else {
        8
      }
      sb.write_string("missing glyphs for ")
      for i in 0..<limit {
        if i > 0 {
          sb.write_string(", ")
        }
        sb.write_string(format_codepoint_hex(self.missing_codepoints[i]))
      }
      if self.missing_codepoints.length() > limit {
        sb.write_string(
          ", ... (+\{self.missing_codepoints.length() - limit} more)",
        )
      }
    }
    sb.write_string(
      "; supply a covering SFNT font (with embedFontRequested: true) or pass lossyFallback: true",
    )
    raise @base.UnsupportedConstruct(reason=sb.to_string())
  }
}

///|
fn PdfDocBuilder::alloc_obj(self : PdfDocBuilder) -> Int32 {
  self.bodies.push(b"")
  self.bodies.length()
}

///|
fn PdfDocBuilder::set_obj(
  self : PdfDocBuilder,
  obj_id : Int32,
  body : Bytes,
) -> Unit {
  self.bodies[obj_id - 1] = body
}

///|
fn PdfDocBuilder::add_obj(self : PdfDocBuilder, body : Bytes) -> Int32 {
  let id = self.alloc_obj()
  self.set_obj(id, body)
  id
}

///|
fn PdfDocBuilder::build_stream_obj(
  self : PdfDocBuilder,
  extra_dict : String,
  raw_data : Bytes,
) -> Bytes {
  let (payload, filter_entry) = if self.compress_streams &&
    raw_data.length() > 0 {
    let deflated = @zlib.compress(raw_data[:])
    if deflated.length() < raw_data.length() {
      (deflated, " /Filter /FlateDecode")
    } else {
      (raw_data, "")
    }
  } else {
    (raw_data, "")
  }
  let out : Array[Byte] = Array(
    capacity=extra_dict.length() + filter_entry.length() + payload.length() + 64,
  )
  append_ascii(out, "<< ")
  append_ascii(out, extra_dict)
  append_ascii(out, filter_entry)
  append_ascii(out, " /Length \{payload.length()} >>\nstream\n")
  append_bytes(out, payload)
  append_ascii(out, "\nendstream")
  Bytes::from_array(out[:])
}

///|
fn blend_mode_pdf_name(bm : @scene.BlendMode) -> String {
  match bm {
    Normal => "Normal"
    Multiply => "Multiply"
    Difference => "Difference"
    Overlay => "Overlay"
    Darken => "Darken"
    SoftLight => "SoftLight"
    Color => "Color"
  }
}

///|
fn PdfDocBuilder::get_or_create_ext_gstate(
  self : PdfDocBuilder,
  fill_alpha : Double,
  stroke_alpha : Double,
  blend_mode : @scene.BlendMode,
) -> (String, Int32) {
  let ca_s = fmt_unit(fill_alpha)
  let cap_s = fmt_unit(stroke_alpha)
  let bm_s = blend_mode_pdf_name(blend_mode)
  let key = "a:\{ca_s}_\{cap_s}_\{bm_s}"
  match (self.ext_gstate_cache.get(key), self.ext_gstate_objs.get(key)) {
    (Some(name), Some(id)) => (name, id)
    _ => {
      let name = "GS\{self.next_gs_idx}"
      self.next_gs_idx += 1
      let dict = "<< /Type /ExtGState /ca \{ca_s} /CA \{cap_s} /BM /\{bm_s} >>"
      let id = self.add_obj(ascii_bytes(dict))
      self.ext_gstate_cache[key] = name
      self.ext_gstate_objs[key] = id
      self.ext_gstate_count += 1
      (name, id)
    }
  }
}

///|
fn PdfDocBuilder::register_smask_ext_gstate(
  self : PdfDocBuilder,
  mask_kind : @scene.MaskKind,
  form_obj_id : Int32,
) -> (String, Int32) {
  let name = "GS\{self.next_gs_idx}"
  self.next_gs_idx += 1
  let s_name = match mask_kind {
    Alpha => "Alpha"
    Luminosity => "Luminosity"
  }
  let bc_entry = match mask_kind {
    Alpha => ""
    Luminosity => " /BC [0]"
  }
  let dict = "<< /Type /ExtGState /SMask << /Type /Mask /S /\{s_name} /G \{form_obj_id} 0 R\{bc_entry} >> >>"
  let id = self.add_obj(ascii_bytes(dict))
  self.ext_gstate_count += 1
  (name, id)
}

///|
fn PdfDocBuilder::get_or_create_image_xobject(
  self : PdfDocBuilder,
  asset : @print.OutputImageAsset,
) -> (String, Int32) {
  let key = (asset.img_id, asset.img_ver)
  match self.image_cache.get(key) {
    Some(pair) => pair
    None => {
      let pixel_count = asset.width * asset.height
      let rgb : Array[Byte] = Array(capacity=pixel_count * 3)
      let alpha : Array[Byte] = Array(capacity=pixel_count)
      let mut has_alpha = false
      for i in 0..<pixel_count {
        let off = i * 4
        rgb.push(asset.rgba_pixels[off])
        rgb.push(asset.rgba_pixels[off + 1])
        rgb.push(asset.rgba_pixels[off + 2])
        let a = asset.rgba_pixels[off + 3]
        if a != b'\xFF' {
          has_alpha = true
        }
        alpha.push(a)
      }
      let smask_entry = if has_alpha {
        let smask_body = self.build_stream_obj(
          "/Type /XObject /Subtype /Image /Width \{asset.width} /Height \{asset.height} /ColorSpace /DeviceGray /BitsPerComponent 8",
          Bytes::from_array(alpha[:]),
        )
        let smask_id = self.add_obj(smask_body)
        " /SMask \{smask_id} 0 R"
      } else {
        ""
      }
      let img_body = self.build_stream_obj(
        "/Type /XObject /Subtype /Image /Width \{asset.width} /Height \{asset.height} /ColorSpace /DeviceRGB /BitsPerComponent 8\{smask_entry}",
        Bytes::from_array(rgb[:]),
      )
      let img_id = self.add_obj(img_body)
      let name = "Im\{self.next_img_idx}"
      self.next_img_idx += 1
      self.image_cache[key] = (name, img_id)
      self.image_xobjects += 1
      (name, img_id)
    }
  }
}

///|
fn winansi_byte(cp : Int32) -> Int32? {
  if (cp >= 0x20 && cp <= 0x7E) || (cp >= 0xA0 && cp <= 0xFF) {
    return Some(cp)
  }
  match cp {
    0x20AC => Some(0x80)
    0x201A => Some(0x82)
    0x0192 => Some(0x83)
    0x201E => Some(0x84)
    0x2026 => Some(0x85)
    0x2020 => Some(0x86)
    0x2021 => Some(0x87)
    0x02C6 => Some(0x88)
    0x2030 => Some(0x89)
    0x0160 => Some(0x8A)
    0x2039 => Some(0x8B)
    0x0152 => Some(0x8C)
    0x017D => Some(0x8E)
    0x2018 => Some(0x91)
    0x2019 => Some(0x92)
    0x201C => Some(0x93)
    0x201D => Some(0x94)
    0x2022 => Some(0x95)
    0x2013 => Some(0x96)
    0x2014 => Some(0x97)
    0x02DC => Some(0x98)
    0x2122 => Some(0x99)
    0x0161 => Some(0x9A)
    0x203A => Some(0x9B)
    0x0153 => Some(0x9C)
    0x017E => Some(0x9E)
    0x0178 => Some(0x9F)
    _ => None
  }
}

///|
fn custom_code_slot(idx : Int32) -> Int32? {
  // Use only byte slots unassigned in WinAnsiEncoding: 0x01..=0x1F (31 slots)
  // plus the 5 unassigned CP1252 slots 0x81, 0x8D, 0x8F, 0x90, 0x9D.
  if idx < 31 {
    Some(0x01 + idx)
  } else if idx == 31 {
    Some(0x81)
  } else if idx == 32 {
    Some(0x8D)
  } else if idx == 33 {
    Some(0x8F)
  } else if idx == 34 {
    Some(0x90)
  } else if idx == 35 {
    Some(0x9D)
  } else {
    None
  }
}

///|
fn PdfDocBuilder::new_font_slot(
  self : PdfDocBuilder,
  base_font : String,
  lookup_key : String,
) -> Int32 {
  let obj_id = self.alloc_obj()
  let res_name = "F\{self.next_font_idx}"
  self.next_font_idx += 1
  let slot : FontSlot = {
    res_name,
    obj_id,
    base_font,
    char_to_code: Map([]),
    used_codes: [],
    next_custom_idx: 0,
  }
  let idx = self.font_slots.length()
  self.font_slots.push(slot)
  match self.font_lookup.get(lookup_key) {
    Some(list) => list.push(idx)
    None => self.font_lookup[lookup_key] = [idx]
  }
  idx
}

///|
fn PdfDocBuilder::encode_char(
  self : PdfDocBuilder,
  face_id : UInt64,
  base_font : String,
  ch : Char,
) -> (String, Int32, Int32) {
  let key = "\{face_id}:\{base_font}"
  let slot_indices = match self.font_lookup.get(key) {
    Some(list) => list
    None => {
      let idx = self.new_font_slot(base_font, key)
      self.font_lookup.get(key).unwrap_or([idx])
    }
  }
  for idx in slot_indices {
    let slot = self.font_slots[idx]
    match slot.char_to_code.get(ch) {
      Some(code) => return (slot.res_name, slot.obj_id, code)
      None => ()
    }
  }
  let cp = ch.to_int()
  let last_idx = slot_indices[slot_indices.length() - 1]
  let mut slot = self.font_slots[last_idx]
  let assigned_code = match winansi_byte(cp) {
    Some(b) => b
    None =>
      match custom_code_slot(slot.next_custom_idx) {
        Some(c) => {
          slot.next_custom_idx += 1
          c
        }
        None => {
          let fresh_idx = self.new_font_slot(base_font, key)
          slot = self.font_slots[fresh_idx]
          let c = custom_code_slot(slot.next_custom_idx).unwrap_or(0x01)
          slot.next_custom_idx += 1
          c
        }
      }
  }
  slot.char_to_code[ch] = assigned_code
  slot.used_codes.push((assigned_code, ch))
  (slot.res_name, slot.obj_id, assigned_code)
}

///|
fn push_hex_digit(sb : StringBuilder, nibble : Int32) -> Unit {
  let d = nibble & 0x0F
  let ch = if d < 10 { 0x30 + d } else { 0x41 + d - 10 }
  sb.write_char(ch.unsafe_to_char())
}

///|
fn push_hex_u8(sb : StringBuilder, b : Int32) -> Unit {
  push_hex_digit(sb, (b >> 4) & 0x0F)
  push_hex_digit(sb, b & 0x0F)
}

///|
fn char_to_utf16be_hex(ch : Char) -> String {
  let cp = ch.to_int()
  let sb = StringBuilder()
  if cp <= 0xFFFF {
    push_hex_u8(sb, (cp >> 8) & 0xFF)
    push_hex_u8(sb, cp & 0xFF)
  } else {
    let adj = cp - 0x10000
    let high = 0xD800 + ((adj >> 10) & 0x3FF)
    let low = 0xDC00 + (adj & 0x3FF)
    push_hex_u8(sb, (high >> 8) & 0xFF)
    push_hex_u8(sb, high & 0xFF)
    push_hex_u8(sb, (low >> 8) & 0xFF)
    push_hex_u8(sb, low & 0xFF)
  }
  sb.to_string()
}

///|
fn build_to_unicode_cmap(slot : FontSlot) -> String {
  let entries = slot.used_codes.copy()
  if entries.is_empty() {
    entries.push((0x20, ' '))
  }
  entries.sort_by((a, b) => a.0.compare(b.0))
  let sb = StringBuilder()
  sb.write_string("/CIDInit /ProcSet findresource begin\n")
  sb.write_string("12 dict begin\n")
  sb.write_string("begincmap\n")
  sb.write_string(
    "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n",
  )
  sb.write_string("/CMapName /WasmOffice-ToUnicode-\{slot.res_name} def\n")
  sb.write_string("/CMapType 2 def\n")
  sb.write_string("1 begincodespacerange\n<00> <FF>\nendcodespacerange\n")
  let mut offset = 0
  let total = entries.length()
  while offset < total {
    let chunk = if total - offset > 100 { 100 } else { total - offset }
    sb.write_string("\{chunk} beginbfchar\n")
    for i in 0..<chunk {
      let (code, ch) = entries[offset + i]
      sb.write_char('<')
      push_hex_u8(sb, code)
      sb.write_string("> <")
      sb.write_string(char_to_utf16be_hex(ch))
      sb.write_string(">\n")
    }
    sb.write_string("endbfchar\n")
    offset += chunk
  }
  sb.write_string("endcmap\n")
  sb.write_string("CMapName currentdict /CMap defineresource pop\nend\nend\n")
  sb.to_string()
}

///|
fn PdfDocBuilder::get_or_create_embedded_font(
  self : PdfDocBuilder,
  face_id : UInt64,
) -> EmbeddedFontSlot? {
  if !self.embed_fonts {
    return None
  }
  match self.embedded_lookup.get(face_id) {
    Some(idx) => Some(self.embedded_slots[idx])
    None =>
      match self.font_programs.get(face_id) {
        None => None
        Some(font) => {
          let obj_id = self.alloc_obj()
          let res_name = "F\{self.next_font_idx}"
          self.next_font_idx += 1
          let slot : EmbeddedFontSlot = {
            res_name,
            obj_id,
            font,
            used_gids: Map([]),
            gid_to_unicode: Map([]),
          }
          let idx = self.embedded_slots.length()
          self.embedded_slots.push(slot)
          self.embedded_lookup[face_id] = idx
          Some(slot)
        }
      }
  }
}

///|
fn push_hex_u16(sb : StringBuilder, value : UInt32) -> Unit {
  let v = (value & 0xFFFFU).reinterpret_as_int()
  push_hex_u8(sb, (v >> 8) & 0xFF)
  push_hex_u8(sb, v & 0xFF)
}

///|
fn string_to_utf16be_hex(s : String) -> String {
  let sb = StringBuilder()
  for ch in s {
    sb.write_string(char_to_utf16be_hex(ch))
  }
  sb.to_string()
}

///|
fn build_cid_widths_array(slot : EmbeddedFontSlot) -> String {
  let gids : Array[UInt32] = []
  for gid, _ in slot.used_gids {
    gids.push(gid)
  }
  if gids.is_empty() {
    return ""
  }
  gids.sort()
  let sb = StringBuilder()
  sb.write_char('[')
  let mut i = 0
  while i < gids.length() {
    let start_gid = gids[i]
    let mut end_idx = i
    while end_idx + 1 < gids.length() && gids[end_idx + 1] == gids[end_idx] + 1U {
      end_idx += 1
    }
    if i > 0 {
      sb.write_char(' ')
    }
    sb.write_string("\{start_gid} [")
    for k in i..<=end_idx {
      if k > i {
        sb.write_char(' ')
      }
      sb.write_string(slot.font.advance_pdf_units(gids[k]).to_string())
    }
    sb.write_char(']')
    i = end_idx + 1
  }
  sb.write_char(']')
  sb.to_string()
}

///|
fn build_to_unicode_cmap_cid(slot : EmbeddedFontSlot) -> String {
  let entries : Array[(UInt32, String)] = []
  for gid, uni in slot.gid_to_unicode {
    if !uni.is_empty() {
      entries.push((gid, uni))
    }
  }
  if entries.is_empty() {
    entries.push((0U, "\u{FFFD}"))
  }
  entries.sort_by((a, b) => a.0.compare(b.0))
  let sb = StringBuilder()
  sb.write_string("/CIDInit /ProcSet findresource begin\n")
  sb.write_string("12 dict begin\n")
  sb.write_string("begincmap\n")
  sb.write_string(
    "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n",
  )
  sb.write_string("/CMapName /WasmOffice-ToUnicode-\{slot.res_name} def\n")
  sb.write_string("/CMapType 2 def\n")
  sb.write_string("1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n")
  let mut offset = 0
  let total = entries.length()
  while offset < total {
    let chunk = if total - offset > 100 { 100 } else { total - offset }
    sb.write_string("\{chunk} beginbfchar\n")
    for i in 0..<chunk {
      let (gid, uni) = entries[offset + i]
      sb.write_char('<')
      push_hex_u16(sb, gid)
      sb.write_string("> <")
      sb.write_string(string_to_utf16be_hex(uni))
      sb.write_string(">\n")
    }
    sb.write_string("endbfchar\n")
    offset += chunk
  }
  sb.write_string("endcmap\n")
  sb.write_string("CMapName currentdict /CMap defineresource pop\nend\nend\n")
  sb.to_string()
}

///|
fn PdfDocBuilder::finalize_fonts(self : PdfDocBuilder) -> Unit {
  for slot in self.font_slots {
    let cmap_str = build_to_unicode_cmap(slot)
    let cmap_body = self.build_stream_obj("", ascii_bytes(cmap_str))
    let cmap_id = self.add_obj(cmap_body)
    let font_dict = "<< /Type /Font /Subtype /Type1 /BaseFont /\{slot.base_font} /Encoding /WinAnsiEncoding /ToUnicode \{cmap_id} 0 R >>"
    self.set_obj(slot.obj_id, ascii_bytes(font_dict))
  }
  for slot in self.embedded_slots {
    let f = slot.font
    let ff2_body = self.build_stream_obj(
      "/Length1 \{f.ttf_bytes.length()}",
      f.ttf_bytes,
    )
    let ff2_id = self.add_obj(ff2_body)
    let flags = 32 | (if f.is_italic { 64 } else { 0 })
    let desc_dict = "<< /Type /FontDescriptor /FontName /\{f.ps_name} /Flags \{flags} /FontBBox [\{f.bbox_x_min} \{f.bbox_y_min} \{f.bbox_x_max} \{f.bbox_y_max}] /ItalicAngle \{fmt_num(f.italic_angle)} /Ascent \{f.ascent} /Descent \{f.descent} /CapHeight \{f.cap_height} /StemV \{f.stem_v} /FontFile2 \{ff2_id} 0 R >>"
    let desc_id = self.add_obj(ascii_bytes(desc_dict))
    let w_arr = build_cid_widths_array(slot)
    let w_entry = if w_arr.is_empty() { "" } else { " /W \{w_arr}" }
    let cid_dict = "<< /Type /Font /Subtype /CIDFontType2 /BaseFont /\{f.ps_name} /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor \{desc_id} 0 R /CIDToGIDMap /Identity /DW \{f.default_advance_pdf}\{w_entry} >>"
    let cid_id = self.add_obj(ascii_bytes(cid_dict))
    let cmap_str = build_to_unicode_cmap_cid(slot)
    let cmap_body = self.build_stream_obj("", ascii_bytes(cmap_str))
    let cmap_id = self.add_obj(cmap_body)
    let type0_dict = "<< /Type /Font /Subtype /Type0 /BaseFont /\{f.ps_name} /Encoding /Identity-H /DescendantFonts [\{cid_id} 0 R] /ToUnicode \{cmap_id} 0 R >>"
    self.set_obj(slot.obj_id, ascii_bytes(type0_dict))
  }
}

///|
fn format_pdf_string_literal(s : String) -> String {
  let mut ascii_only = true
  for ch in s {
    let cp = ch.to_int()
    if cp < 0x20 || cp > 0x7E {
      ascii_only = false
      break
    }
  }
  if !ascii_only {
    // ISO 32000-1 §7.9.2.2: UTF-16BE text string with BOM <FEFF...>.
    return "<FEFF\{string_to_utf16be_hex(s)}>"
  }
  let sb = StringBuilder()
  sb.write_char('(')
  for ch in s {
    let code = ch.to_int()
    if code == 0x28 {
      sb.write_string("\\(")
    } else if code == 0x29 {
      sb.write_string("\\)")
    } else if code == 0x5C {
      sb.write_string("\\\\")
    } else {
      sb.write_char(ch)
    }
  }
  sb.write_char(')')
  sb.to_string()
}

///|
fn PdfDocBuilder::serialize(
  self : PdfDocBuilder,
  page_ids : Array[Int32],
  options : VectorPdfOptions,
  cancel : @base.CancellationToken,
) -> Bytes raise @base.CoreError {
  cancel.check()
  self.finalize_fonts()
  let kids = StringBuilder()
  for i in 0..<page_ids.length() {
    if i > 0 {
      kids.write_char(' ')
    }
    kids.write_string("\{page_ids[i]} 0 R")
  }
  self.set_obj(1, ascii_bytes("<< /Type /Catalog /Pages 2 0 R >>"))
  self.set_obj(
    2,
    ascii_bytes(
      "<< /Type /Pages /Kids [\{kids.to_string()}] /Count \{page_ids.length()} >>",
    ),
  )
  let info_entries = StringBuilder()
  info_entries.write_string(
    "/Producer \{format_pdf_string_literal(options.producer)}",
  )
  match options.title {
    Some(t) =>
      info_entries.write_string(" /Title \{format_pdf_string_literal(t)}")
    None => ()
  }
  let info_id = self.add_obj(ascii_bytes("<< \{info_entries.to_string()} >>"))
  let out : Array[Byte] = []
  append_ascii(out, "%PDF-1.7\n%")
  out.push(b'\xE2')
  out.push(b'\xE3')
  out.push(b'\xCF')
  out.push(b'\xD3')
  out.push(b'\n')
  let total_objs = self.bodies.length()
  let offsets : Array[Int32] = Array(capacity=total_objs)
  for i in 0..<total_objs {
    offsets.push(out.length())
    append_ascii(out, "\{i + 1} 0 obj\n")
    append_bytes(out, self.bodies[i])
    append_ascii(out, "\nendobj\n")
  }
  cancel.check()
  let xref_offset = out.length()
  append_ascii(out, "xref\n0 \{total_objs + 1}\n0000000000 65535 f \n")
  for off in offsets {
    append_ascii(out, "\{pad_left_zero(off, 10)} 00000 n \n")
  }
  append_ascii(
    out,
    "trailer\n<< /Size \{total_objs + 1} /Root 1 0 R /Info \{info_id} 0 R >>\nstartxref\n\{xref_offset}\n%%EOF\n",
  )
  Bytes::from_array(out[:])
}

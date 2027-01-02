///|
/// TrueType SFNT table extraction and `cmap` / `hmtx` / descriptor parsing for
/// PDF 1.7 Type0 (`/Identity-H`) + `/CIDFontType2` + `/FontFile2` embedding.

///|
priv struct SfntEmbedFont {
  ps_name : String
  ttf_bytes : Bytes
  units_per_em : Int32
  bbox_x_min : Int32
  bbox_y_min : Int32
  bbox_x_max : Int32
  bbox_y_max : Int32
  ascent : Int32
  descent : Int32
  cap_height : Int32
  italic_angle : Double
  is_italic : Bool
  stem_v : Int32
  default_advance_pdf : Int32
  advances : Array[Int32]
  unicode_to_gid : Map[UInt32, UInt32]
  gid_to_unicode : Map[UInt32, String]
}

///|
fn sfnt_check(
  len : Int32,
  offset : Int32,
  size : Int32,
  part : String,
) -> Unit raise @base.CoreError {
  if offset < 0 ||
    size < 0 ||
    offset.to_int64() + size.to_int64() > len.to_int64() {
    raise @base.CorruptFormat(
      part~,
      reason="truncated SFNT table \{part} at offset \{offset} (size \{size}, len \{len})",
    )
  }
}

///|
fn sfnt_u16(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> Int32 raise @base.CoreError {
  sfnt_check(bytes.length(), offset, 2, part)
  (bytes[offset].to_int() << 8) | bytes[offset + 1].to_int()
}

///|
fn sfnt_i16(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> Int32 raise @base.CoreError {
  let raw = sfnt_u16(bytes, offset, part)
  if raw >= 0x8000 {
    raw - 0x10000
  } else {
    raw
  }
}

///|
fn sfnt_u32(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> UInt32 raise @base.CoreError {
  sfnt_check(bytes.length(), offset, 4, part)
  (bytes[offset].to_uint() << 24) |
  (bytes[offset + 1].to_uint() << 16) |
  (bytes[offset + 2].to_uint() << 8) |
  bytes[offset + 3].to_uint()
}

///|
fn sfnt_u32_checked(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> Int32 raise @base.CoreError {
  let u = sfnt_u32(bytes, offset, part)
  if u > 0x7FFF_FFFFU {
    raise @base.CorruptFormat(part~, reason="SFNT offset exceeds Int32")
  }
  u.reinterpret_as_int()
}

///|
fn sfnt_i32(
  bytes : BytesView,
  offset : Int32,
  part : String,
) -> Int32 raise @base.CoreError {
  sfnt_u32(bytes, offset, part).reinterpret_as_int()
}

///|
fn push_u16_be(out : Array[Byte], value : Int32) -> Unit {
  out.push(((value >> 8) & 0xFF).to_byte())
  out.push((value & 0xFF).to_byte())
}

///|
fn push_u32_be(out : Array[Byte], value : UInt32) -> Unit {
  out.push(((value >> 24) & 0xFFU).to_byte())
  out.push(((value >> 16) & 0xFFU).to_byte())
  out.push(((value >> 8) & 0xFFU).to_byte())
  out.push((value & 0xFFU).to_byte())
}

///|
fn extract_ttc_face_ttf(
  bytes : BytesView,
  meta : @fonts.SfntFaceMeta,
) -> Bytes raise @base.CoreError {
  let num_tables = meta.tables.length()
  if num_tables <= 0 {
    raise @base.CorruptFormat(part="ttcf", reason="TTC face has zero tables")
  }
  let mut max_pow2 = 1
  let mut entry_selector = 0
  while max_pow2 * 2 <= num_tables {
    max_pow2 *= 2
    entry_selector += 1
  }
  let search_range = max_pow2 * 16
  let range_shift = num_tables * 16 - search_range
  let dir_size = 12 + num_tables * 16
  let out : Array[Byte] = Array(capacity=dir_size + 1024)
  push_u32_be(out, 0x0001_0000U)
  push_u16_be(out, num_tables)
  push_u16_be(out, search_range)
  push_u16_be(out, entry_selector)
  push_u16_be(out, range_shift)
  let sorted = meta.tables.copy()
  sorted.sort_by((a, b) => a.tag.compare(b.tag))
  let mut cursor = dir_size
  let offsets : Array[Int32] = Array(capacity=num_tables)
  for t in sorted {
    offsets.push(cursor)
    let pad = (4 - t.length % 4) % 4
    cursor += t.length + pad
  }
  for i in 0..<sorted.length() {
    let t = sorted[i]
    for j in 0..<4 {
      let ch = if j < t.tag.length() { t.tag[j].to_int() } else { 0x20 }
      out.push((ch & 0xFF).to_byte())
    }
    push_u32_be(out, 0U)
    push_u32_be(out, offsets[i].reinterpret_as_uint())
    push_u32_be(out, t.length.reinterpret_as_uint())
  }
  for t in sorted {
    sfnt_check(bytes.length(), t.offset, t.length, t.tag)
    for k in 0..<t.length {
      out.push(bytes[t.offset + k])
    }
    let pad = (4 - t.length % 4) % 4
    for _ in 0..<pad {
      out.push(b'\x00')
    }
  }
  Bytes::from_array(out[:])
}

///|
fn sanitize_pdf_font_name(raw : String, fallback : String) -> String {
  let sb = StringBuilder()
  let mut count = 0
  for ch in raw {
    if count >= 60 {
      break
    }
    let cp = ch.to_int()
    if (cp >= 0x41 && cp <= 0x5A) ||
      (cp >= 0x61 && cp <= 0x7A) ||
      (cp >= 0x30 && cp <= 0x39) ||
      cp == 0x2D ||
      cp == 0x5F {
      sb.write_char(ch)
      count += 1
    }
  }
  let out = sb.to_string()
  if out.is_empty() {
    fallback
  } else {
    out
  }
}

///|
fn decode_name_bytes_utf16be(bytes : BytesView) -> String {
  let sb = StringBuilder()
  let mut i = 0
  while i + 1 < bytes.length() {
    let u = (bytes[i].to_int() << 8) | bytes[i + 1].to_int()
    i += 2
    if u >= 0xD800 && u <= 0xDBFF && i + 1 < bytes.length() {
      let low = (bytes[i].to_int() << 8) | bytes[i + 1].to_int()
      if low >= 0xDC00 && low <= 0xDFFF {
        i += 2
        let cp = 0x10000 + ((u - 0xD800) << 10) + (low - 0xDC00)
        sb.write_char(cp.unsafe_to_char())
        continue
      }
    }
    if u < 0xD800 || u > 0xDFFF {
      sb.write_char(u.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn parse_postscript_name(
  bytes : BytesView,
  table : @fonts.SfntTableEntry,
) -> String raise @base.CoreError {
  if table.length < 6 {
    return ""
  }
  let base = table.offset
  let count = sfnt_u16(bytes, base + 2, "name")
  let str_off = sfnt_u16(bytes, base + 4, "name")
  let storage_start = base.to_int64() + str_off.to_int64()
  let table_end = base.to_int64() + table.length.to_int64()
  let mut fallback = ""
  for i in 0..<count {
    let rec = base.to_int64() + 6L + i.to_int64() * 12L
    if rec + 12L > table_end {
      break
    }
    let pos = rec.to_int()
    let platform_id = sfnt_u16(bytes, pos, "name")
    let encoding_id = sfnt_u16(bytes, pos + 2, "name")
    let name_id = sfnt_u16(bytes, pos + 6, "name")
    if name_id != 6 {
      continue
    }
    let len = sfnt_u16(bytes, pos + 8, "name")
    let off = sfnt_u16(bytes, pos + 10, "name")
    if len <= 0 || len > 512 {
      continue
    }
    let s0 = storage_start + off.to_int64()
    let s1 = s0 + len.to_int64()
    if s0 < storage_start || s1 > table_end {
      continue
    }
    let slice = bytes[s0.to_int():s1.to_int()]
    if platform_id == 3 && (encoding_id == 1 || encoding_id == 10) {
      let s = decode_name_bytes_utf16be(slice)
      if !s.is_empty() {
        return s
      }
    } else if platform_id == 1 && encoding_id == 0 && fallback.is_empty() {
      let sb = StringBuilder()
      for k in 0..<slice.length() {
        sb.write_char(slice[k].to_int().unsafe_to_char())
      }
      fallback = sb.to_string()
    }
  }
  fallback
}

///|
fn codepoint_to_string(cp : UInt32) -> String? {
  if cp > 0x10FFFFU || (cp >= 0xD800U && cp <= 0xDFFFU) {
    return None
  }
  let sb = StringBuilder()
  sb.write_char(cp.reinterpret_as_int().unsafe_to_char())
  Some(sb.to_string())
}

///|
fn is_compat_or_radical_cp(cp : UInt32) -> Bool {
  cp == 0x00A0U ||
  (cp >= 0x2100U && cp <= 0x214FU) ||
  (cp >= 0x2E80U && cp <= 0x2FDFU) ||
  (cp >= 0xF900U && cp <= 0xFAFFU) ||
  (cp >= 0xFE00U && cp <= 0xFFEFU) ||
  (cp >= 0x2F800U && cp <= 0x2FA1FU)
}

///|
fn first_codepoint(s : String) -> UInt32 {
  for ch in s {
    return ch.to_int().reinterpret_as_uint()
  }
  0U
}

///|
fn record_cmap_pair(
  cp : UInt32,
  gid : UInt32,
  unicode_to_gid : Map[UInt32, UInt32],
  gid_to_unicode : Map[UInt32, String],
) -> Unit {
  if gid == 0U {
    return
  }
  if !unicode_to_gid.contains(cp) {
    unicode_to_gid[cp] = gid
  }
  // Prefer canonical script codepoints over Kangxi radicals / compatibility aliases.
  let should_set = match gid_to_unicode.get(gid) {
    None => true
    Some(existing) =>
      is_compat_or_radical_cp(first_codepoint(existing)) &&
      !is_compat_or_radical_cp(cp)
  }
  if should_set {
    if codepoint_to_string(cp) is Some(s) {
      gid_to_unicode[gid] = s
    }
  }
}

///|
fn parse_embed_cmap_format4(
  bytes : BytesView,
  sub_off : Int32,
  table_end : Int64,
  unicode_to_gid : Map[UInt32, UInt32],
  gid_to_unicode : Map[UInt32, String],
) -> Unit raise @base.CoreError {
  if sub_off.to_int64() + 14L > table_end {
    return
  }
  let length = sfnt_u16(bytes, sub_off + 2, "cmap")
  let sub_end = sub_off.to_int64() + length.to_int64()
  let bound = if sub_end < table_end { sub_end } else { table_end }
  let seg_count_x2 = sfnt_u16(bytes, sub_off + 6, "cmap")
  if seg_count_x2 <= 0 || seg_count_x2 % 2 != 0 {
    return
  }
  let seg_count = seg_count_x2 / 2
  let end_codes_off = sub_off + 14
  let start_codes_off = end_codes_off + seg_count_x2 + 2
  let id_delta_off = start_codes_off + seg_count_x2
  let id_range_off = id_delta_off + seg_count_x2
  if id_range_off.to_int64() + seg_count_x2.to_int64() > bound {
    return
  }
  for s in 0..<seg_count {
    let end_cp = sfnt_u16(bytes, end_codes_off + s * 2, "cmap")
    let start_cp = sfnt_u16(bytes, start_codes_off + s * 2, "cmap")
    if start_cp > end_cp || start_cp == 0xFFFF {
      continue
    }
    let delta = sfnt_i16(bytes, id_delta_off + s * 2, "cmap")
    let ro_pos = id_range_off + s * 2
    let range_offset = sfnt_u16(bytes, ro_pos, "cmap")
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
        let raw_gid = sfnt_u16(bytes, g_pos.to_int(), "cmap")
        if raw_gid == 0 {
          0
        } else {
          (raw_gid + delta) & 0xFFFF
        }
      }
      if gid_int != 0 {
        record_cmap_pair(
          cp.reinterpret_as_uint(),
          gid_int.reinterpret_as_uint(),
          unicode_to_gid,
          gid_to_unicode,
        )
      }
    }
  }
}

///|
fn parse_embed_cmap_format12(
  bytes : BytesView,
  sub_off : Int32,
  table_end : Int64,
  unicode_to_gid : Map[UInt32, UInt32],
  gid_to_unicode : Map[UInt32, String],
) -> Unit raise @base.CoreError {
  if sub_off.to_int64() + 16L > table_end {
    return
  }
  let num_groups = sfnt_u32_checked(bytes, sub_off + 12, "cmap")
  let count = if num_groups < 65536 { num_groups } else { 65536 }
  for i in 0..<count {
    let g_off = sub_off.to_int64() + 16L + i.to_int64() * 12L
    if g_off + 12L > table_end {
      break
    }
    let start_cp = sfnt_u32(bytes, g_off.to_int(), "cmap")
    let end_cp = sfnt_u32(bytes, g_off.to_int() + 4, "cmap")
    let start_gid = sfnt_u32(bytes, g_off.to_int() + 8, "cmap")
    if end_cp < start_cp || end_cp - start_cp > 65535U {
      continue
    }
    let mut cp = start_cp
    let mut gid = start_gid
    for ;; {
      if gid != 0U {
        record_cmap_pair(cp, gid, unicode_to_gid, gid_to_unicode)
      }
      if cp == end_cp {
        break
      }
      cp += 1U
      gid += 1U
    }
  }
}

///|
fn parse_embed_cmap(
  bytes : BytesView,
  cmap : @fonts.SfntTableEntry,
) -> (Map[UInt32, UInt32], Map[UInt32, String]) raise @base.CoreError {
  let unicode_to_gid : Map[UInt32, UInt32] = Map([])
  let gid_to_unicode : Map[UInt32, String] = Map([])
  if cmap.length < 4 {
    return (unicode_to_gid, gid_to_unicode)
  }
  let num_tables = sfnt_u16(bytes, cmap.offset + 2, "cmap")
  let table_end = cmap.offset.to_int64() + cmap.length.to_int64()
  let mut fmt12_off : Int32? = None
  let mut fmt4_off : Int32? = None
  for i in 0..<num_tables {
    let rec = cmap.offset.to_int64() + 4L + i.to_int64() * 8L
    if rec + 8L > table_end {
      break
    }
    let platform_id = sfnt_u16(bytes, rec.to_int(), "cmap")
    let encoding_id = sfnt_u16(bytes, rec.to_int() + 2, "cmap")
    let rel_off = sfnt_u32_checked(bytes, rec.to_int() + 4, "cmap")
    let sub_off = cmap.offset.to_int64() + rel_off.to_int64()
    if sub_off < cmap.offset.to_int64() || sub_off + 2L > table_end {
      continue
    }
    let fmt = sfnt_u16(bytes, sub_off.to_int(), "cmap")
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
      parse_embed_cmap_format12(
        bytes, off, table_end, unicode_to_gid, gid_to_unicode,
      )
    None =>
      match fmt4_off {
        Some(off) =>
          parse_embed_cmap_format4(
            bytes, off, table_end, unicode_to_gid, gid_to_unicode,
          )
        None => ()
      }
  }
  (unicode_to_gid, gid_to_unicode)
}

///|
fn scale_to_pdf_units(value : Int32, upem : Int32) -> Int32 {
  if upem <= 0 {
    return value
  }
  (value.to_double() * 1000.0 / upem.to_double()).round().to_int()
}

///|
fn parse_sfnt_embed_font(
  face_id : UInt64,
  raw_bytes : Bytes,
  face_index : Int32,
) -> SfntEmbedFont raise @base.CoreError {
  let meta = @fonts.inspect_ttc_face(raw_bytes[:], face_index)
  if meta.is_cff {
    raise @base.UnsupportedConstruct(
      reason="CFF/OTF font embedding is not yet supported for face_id=\{face_id}",
    )
  }
  let ttf_bytes = if meta.kind == @fonts.Collection {
    extract_ttc_face_ttf(raw_bytes[:], meta)
  } else {
    raw_bytes
  }
  let ttf_meta = if meta.kind == @fonts.Collection {
    @fonts.inspect_sfnt_bytes(ttf_bytes[:])
  } else {
    meta
  }
  let by_tag : Map[String, @fonts.SfntTableEntry] = Map([])
  for t in ttf_meta.tables {
    by_tag[t.tag] = t
  }
  let view = ttf_bytes[:]
  let mut upem = match ttf_meta.upem {
    Some(u) if u > 0 => u
    _ => 1000
  }
  let mut bbox_x_min = 0
  let mut bbox_y_min = -200
  let mut bbox_x_max = 1000
  let mut bbox_y_max = 800
  let mut mac_style = 0
  if by_tag.get("head") is Some(head) && head.length >= 54 {
    let u = sfnt_u16(view, head.offset + 18, "head")
    if u > 0 {
      upem = u
    }
    bbox_x_min = scale_to_pdf_units(
      sfnt_i16(view, head.offset + 36, "head"),
      upem,
    )
    bbox_y_min = scale_to_pdf_units(
      sfnt_i16(view, head.offset + 38, "head"),
      upem,
    )
    bbox_x_max = scale_to_pdf_units(
      sfnt_i16(view, head.offset + 40, "head"),
      upem,
    )
    bbox_y_max = scale_to_pdf_units(
      sfnt_i16(view, head.offset + 42, "head"),
      upem,
    )
    mac_style = sfnt_u16(view, head.offset + 44, "head")
  }
  let mut ascent = 800
  let mut descent = -200
  let mut num_h_metrics = 0
  if by_tag.get("hhea") is Some(hhea) && hhea.length >= 36 {
    ascent = scale_to_pdf_units(sfnt_i16(view, hhea.offset + 4, "hhea"), upem)
    let raw_desc = scale_to_pdf_units(
      sfnt_i16(view, hhea.offset + 6, "hhea"),
      upem,
    )
    descent = if raw_desc > 0 { -raw_desc } else { raw_desc }
    num_h_metrics = sfnt_u16(view, hhea.offset + 34, "hhea")
  }
  let mut cap_height = ascent
  if by_tag.get("OS/2") is Some(os2) && os2.length >= 90 {
    let os2_ver = sfnt_u16(view, os2.offset, "OS/2")
    if os2_ver >= 2 {
      let raw_cap = sfnt_i16(view, os2.offset + 88, "OS/2")
      if raw_cap > 0 {
        cap_height = scale_to_pdf_units(raw_cap, upem)
      }
    }
  }
  let mut italic_angle = 0.0
  if by_tag.get("post") is Some(post) && post.length >= 8 {
    italic_angle = sfnt_i32(view, post.offset + 4, "post").to_double() / 65536.0
  }
  let is_bold = (mac_style & 0x0001) != 0 ||
    (match ttf_meta.weight_class {
      Some(w) => w >= 600
      None => false
    })
  let is_italic = (mac_style & 0x0002) != 0 ||
    (match ttf_meta.fs_selection {
      Some(sel) => (sel & 0x0001) != 0
      None => false
    })
  let stem_v = if is_bold { 120 } else { 80 }
  let advances : Array[Int32] = []
  if by_tag.get("hmtx") is Some(hmtx) && num_h_metrics > 0 {
    let max_entries = hmtx.length / 4
    let count = if num_h_metrics < max_entries {
      num_h_metrics
    } else {
      max_entries
    }
    for i in 0..<count {
      advances.push(sfnt_u16(view, hmtx.offset + i * 4, "hmtx"))
    }
  }
  let default_adv = if advances.is_empty() {
    upem / 2
  } else {
    advances[advances.length() - 1]
  }
  let (unicode_to_gid, gid_to_unicode) = match by_tag.get("cmap") {
    Some(cmap) => parse_embed_cmap(view, cmap)
    None => (Map([]), Map([]))
  }
  let fallback_name = "WasmOfficeTTF-\{face_id}"
  let raw_ps = match by_tag.get("name") {
    Some(name_tbl) => parse_postscript_name(view, name_tbl)
    None => ""
  }
  let ps_name = sanitize_pdf_font_name(raw_ps, fallback_name)
  {
    ps_name,
    ttf_bytes,
    units_per_em: upem,
    bbox_x_min,
    bbox_y_min,
    bbox_x_max,
    bbox_y_max,
    ascent,
    descent,
    cap_height,
    italic_angle,
    is_italic,
    stem_v,
    default_advance_pdf: scale_to_pdf_units(default_adv, upem),
    advances,
    unicode_to_gid,
    gid_to_unicode,
  }
}

///|
fn SfntEmbedFont::advance_units(self : SfntEmbedFont, gid : UInt32) -> Int32 {
  if self.advances.is_empty() {
    return self.units_per_em / 2
  }
  let idx = gid.reinterpret_as_int()
  if idx >= 0 && idx < self.advances.length() {
    self.advances[idx]
  } else {
    self.advances[self.advances.length() - 1]
  }
}

///|
fn SfntEmbedFont::advance_pdf_units(
  self : SfntEmbedFont,
  gid : UInt32,
) -> Int32 {
  scale_to_pdf_units(self.advance_units(gid), self.units_per_em)
}

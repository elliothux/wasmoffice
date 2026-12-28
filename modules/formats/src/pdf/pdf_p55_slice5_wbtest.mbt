///|
fn p55_pdf_u16(out : Array[Byte], v : Int32) -> Unit {
  let u = v.reinterpret_as_uint()
  out.push(((u >> 8) & 255U).to_byte())
  out.push((u & 255U).to_byte())
}

///|
fn p55_pdf_u32(out : Array[Byte], v : UInt32) -> Unit {
  out.push(((v >> 24) & 255U).to_byte())
  out.push(((v >> 16) & 255U).to_byte())
  out.push(((v >> 8) & 255U).to_byte())
  out.push((v & 255U).to_byte())
}

///|
fn p55_pdf_zeros(out : Array[Byte], n : Int32) -> Unit {
  for _ in 0..<n {
    out.push(b'\x00')
  }
}

///|
fn p55_pdf_tag(out : Array[Byte], s : String) -> Unit {
  for i in 0..<4 {
    out.push(s[i].to_byte())
  }
}

///|
fn p55_pdf_head(upem : Int32, long_loca : Bool) -> Bytes {
  let out : Array[Byte] = []
  p55_pdf_u32(out, 0x00010000U)
  p55_pdf_u32(out, 0x00010000U)
  p55_pdf_u32(out, 0U)
  p55_pdf_u32(out, 0x5f0f3cf5U)
  p55_pdf_u16(out, 0x000b)
  p55_pdf_u16(out, upem)
  p55_pdf_zeros(out, 16)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, -200)
  p55_pdf_u16(out, 600)
  p55_pdf_u16(out, 800)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 8)
  p55_pdf_u16(out, 2)
  p55_pdf_u16(out, if long_loca { 1 } else { 0 })
  p55_pdf_u16(out, 0)
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_hhea(num_hmetrics : Int32, max_adv : Int32) -> Bytes {
  let out : Array[Byte] = []
  p55_pdf_u32(out, 0x00010000U)
  p55_pdf_u16(out, 800)
  p55_pdf_u16(out, -200)
  p55_pdf_u16(out, 200)
  p55_pdf_u16(out, max_adv)
  p55_pdf_zeros(out, 22)
  p55_pdf_u16(out, num_hmetrics)
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_hmtx(advances : Array[Int32]) -> Bytes {
  let out : Array[Byte] = []
  for adv in advances {
    p55_pdf_u16(out, adv)
    p55_pdf_u16(out, 0)
  }
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_maxp(num_glyphs : Int32, cff~ : Bool = false) -> Bytes {
  let out : Array[Byte] = []
  if cff {
    p55_pdf_u32(out, 0x00005000U)
    p55_pdf_u16(out, num_glyphs)
  } else {
    p55_pdf_u32(out, 0x00010000U)
    p55_pdf_u16(out, num_glyphs)
    p55_pdf_zeros(out, 26)
  }
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_os2(version : Int32, fs_type : Int32) -> Bytes {
  let out : Array[Byte] = []
  p55_pdf_u16(out, version)
  p55_pdf_u16(out, 500)
  p55_pdf_u16(out, 400)
  p55_pdf_u16(out, 5)
  p55_pdf_u16(out, fs_type)
  p55_pdf_zeros(out, 52)
  p55_pdf_u16(out, 0x0040)
  p55_pdf_u16(out, 0x0020)
  p55_pdf_u16(out, 0x007e)
  p55_pdf_u16(out, 800)
  p55_pdf_u16(out, -200)
  p55_pdf_u16(out, 200)
  p55_pdf_u16(out, 800)
  p55_pdf_u16(out, 200)
  p55_pdf_u32(out, 1U)
  p55_pdf_u32(out, 0U)
  p55_pdf_u16(out, 500)
  p55_pdf_u16(out, 700)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 1)
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_post() -> Bytes {
  let out : Array[Byte] = []
  p55_pdf_u32(out, 0x00030000U)
  p55_pdf_zeros(out, 28)
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_name(family : String) -> Bytes {
  let encoded : Array[Byte] = []
  for ch in family {
    encoded.push(b'\x00')
    encoded.push(ch.to_int().to_byte())
  }
  let out : Array[Byte] = []
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 1)
  p55_pdf_u16(out, 18)
  p55_pdf_u16(out, 3)
  p55_pdf_u16(out, 1)
  p55_pdf_u16(out, 0x0409)
  p55_pdf_u16(out, 1)
  p55_pdf_u16(out, encoded.length())
  p55_pdf_u16(out, 0)
  out.append(encoded)
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_cmap(mappings : Array[(Int32, Int32)]) -> Bytes {
  let seg_count = mappings.length() + 1
  let sub : Array[Byte] = []
  p55_pdf_u16(sub, 4)
  p55_pdf_u16(sub, 16 + seg_count * 8)
  p55_pdf_u16(sub, 0)
  p55_pdf_u16(sub, seg_count * 2)
  p55_pdf_u16(sub, 0)
  p55_pdf_u16(sub, 0)
  p55_pdf_u16(sub, 0)
  for pair in mappings {
    p55_pdf_u16(sub, pair.0)
  }
  p55_pdf_u16(sub, 0xFFFF)
  p55_pdf_u16(sub, 0)
  for pair in mappings {
    p55_pdf_u16(sub, pair.0)
  }
  p55_pdf_u16(sub, 0xFFFF)
  for pair in mappings {
    p55_pdf_u16(sub, pair.1 - pair.0)
  }
  p55_pdf_u16(sub, 1)
  for _ in 0..<seg_count {
    p55_pdf_u16(sub, 0)
  }
  let out : Array[Byte] = []
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 1)
  p55_pdf_u16(out, 3)
  p55_pdf_u16(out, 1)
  p55_pdf_u32(out, 12U)
  out.append(sub)
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_sfnt(scaler : UInt32, tables : Array[(String, Bytes)]) -> Bytes {
  let sorted = tables.copy()
  sorted.sort_by((a, b) => a.0.compare(b.0))
  let out : Array[Byte] = []
  p55_pdf_u32(out, scaler)
  p55_pdf_u16(out, sorted.length())
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 0)
  let mut offset = 12 + sorted.length() * 16
  for (tag, data) in sorted {
    p55_pdf_tag(out, tag)
    p55_pdf_u32(out, 0U)
    p55_pdf_u32(out, offset.reinterpret_as_uint())
    p55_pdf_u32(out, data.length().reinterpret_as_uint())
    offset += (data.length() + 3) / 4 * 4
  }
  for (_, data) in sorted {
    for b in data {
      out.push(b)
    }
    while out.length() % 4 != 0 {
      out.push(b'\x00')
    }
  }
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_ttc_from_tables(faces : Array[Array[(String, Bytes)]]) -> Bytes {
  // Build a spec-valid TTC where all table offsets are measured from byte 0 of the file.
  let out : Array[Byte] = []
  p55_pdf_tag(out, "ttcf")
  p55_pdf_u16(out, 1)
  p55_pdf_u16(out, 0)
  p55_pdf_u32(out, faces.length().reinterpret_as_uint())
  let mut cursor = 12 + faces.length() * 4
  let sorted_faces : Array[Array[(String, Bytes)]] = []
  let dir_offsets : Array[Int32] = []
  for tables in faces {
    let sorted = tables.copy()
    sorted.sort_by((a, b) => a.0.compare(b.0))
    dir_offsets.push(cursor)
    p55_pdf_u32(out, cursor.reinterpret_as_uint())
    cursor += 12 + sorted.length() * 16
    sorted_faces.push(sorted)
  }
  let table_blobs : Array[Bytes] = []
  for sorted in sorted_faces {
    p55_pdf_u32(out, 0x00010000U)
    p55_pdf_u16(out, sorted.length())
    p55_pdf_u16(out, 0)
    p55_pdf_u16(out, 0)
    p55_pdf_u16(out, 0)
    for (tag, data) in sorted {
      p55_pdf_tag(out, tag)
      p55_pdf_u32(out, 0U)
      p55_pdf_u32(out, cursor.reinterpret_as_uint())
      p55_pdf_u32(out, data.length().reinterpret_as_uint())
      table_blobs.push(data)
      cursor += (data.length() + 3) / 4 * 4
    }
  }
  for data in table_blobs {
    for b in data {
      out.push(b)
    }
    while out.length() % 4 != 0 {
      out.push(b'\x00')
    }
  }
  ignore(dir_offsets)
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_ttf_tables(
  fs_type : Int32,
  include_os2~ : Bool = true,
  extra_tables~ : Array[(String, Bytes)] = [],
) -> Array[(String, Bytes)] {
  let g = p55_pdf_rect_glyph()
  let glyf : Array[Byte] = []
  let loca : Array[Byte] = []
  for item in [b"", g, g] {
    p55_pdf_u32(loca, glyf.length().reinterpret_as_uint())
    for b in item {
      glyf.push(b)
    }
    while glyf.length() % 2 != 0 {
      glyf.push(b'\x00')
    }
  }
  p55_pdf_u32(loca, glyf.length().reinterpret_as_uint())
  let tables : Array[(String, Bytes)] = [
    ("head", p55_pdf_head(1000, true)),
    ("hhea", p55_pdf_hhea(3, 1000)),
    ("hmtx", p55_pdf_hmtx([500, 600, 600])),
    ("maxp", p55_pdf_maxp(3)),
    ("name", p55_pdf_name("TestTTF")),
    ("post", p55_pdf_post()),
    ("cmap", p55_pdf_cmap([(0x20, 0), (0x41, 1), (0x42, 2)])),
    ("loca", Bytes::from_array(loca[:])),
    ("glyf", Bytes::from_array(glyf[:])),
  ]
  if include_os2 {
    tables.push(("OS/2", p55_pdf_os2(4, fs_type)))
  }
  for item in extra_tables {
    tables.push(item)
  }
  tables
}

///|
fn p55_pdf_rect_glyph() -> Bytes {
  let out : Array[Byte] = []
  p55_pdf_u16(out, 1)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 300)
  p55_pdf_u16(out, 500)
  p55_pdf_u16(out, 3)
  p55_pdf_u16(out, 0)
  out.append([b'\x01', b'\x01', b'\x01', b'\x01'])
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 300)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, -300)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 500)
  p55_pdf_u16(out, 0)
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_ttf(
  fs_type : Int32,
  include_os2~ : Bool = true,
  extra_tables~ : Array[(String, Bytes)] = [],
) -> Bytes {
  p55_pdf_sfnt(
    0x00010000U,
    p55_pdf_ttf_tables(fs_type, include_os2~, extra_tables~),
  )
}

///|
fn p55_pdf_cff_index(items : Array[Bytes]) -> Array[Byte] {
  let out : Array[Byte] = []
  p55_pdf_u16(out, items.length())
  if items.is_empty() {
    return out
  }
  out.push(b'\x04') // offSize = 4
  let mut off = 1U
  for item in items {
    p55_pdf_u32(out, off)
    off += item.length().reinterpret_as_uint()
  }
  p55_pdf_u32(out, off)
  for item in items {
    for b in item {
      out.push(b)
    }
  }
  out
}

///|
fn p55_pdf_cff_int32(out : Array[Byte], v : Int32) -> Unit {
  out.push(b'\x1d')
  p55_pdf_u32(out, v.reinterpret_as_uint())
}

///|
fn p55_pdf_cff1_font(fs_type : Int32) -> Bytes {
  // Minimal valid SID-keyed CFF1 with 2 glyphs (.notdef + 'A' rectangle).
  let cs_notdef : Bytes = [b'\x0e'] // endchar
  let cs_a : Bytes = [
    b'\xf7', b'\x00', // rmoveto dx=108 (approx)
     b'\x8b', // dy=0
     b'\x15', // rmoveto
     b'\xfa', b'\x00', // rlineto dx=300+
     b'\x8b', // dy=0
     b'\x05', // rlineto
     b'\x8b', b'\xfb', b'\x00', // dy
     b'\x05', b'\x0e', // endchar
  ]
  let charstrings = p55_pdf_cff_index([cs_notdef, cs_a])
  let private_dict : Array[Byte] = [b'\x8b', b'\x14'] // defaultWidthX = 0
  let name_idx = p55_pdf_cff_index([b"MiniCFF"])
  let string_idx = p55_pdf_cff_index([])
  let gsubr_idx = p55_pdf_cff_index([])
  let charset : Array[Byte] = [b'\x00', b'\x00', b'\x01'] // format 0, gid 1 -> SID 1 ('!')

  // Top DICT with fixed 5-byte int32 placeholders for charset(15), charstrings(17), private(18)
  let top_dict_len = 25
  let top_dict_idx_len = 2 + 1 + 8 + top_dict_len
  let header_len = 4
  let string_off = header_len + name_idx.length() + top_dict_idx_len
  let gsubr_off = string_off + string_idx.length()
  let charset_off = gsubr_off + gsubr_idx.length()
  let cs_off = charset_off + charset.length()
  let priv_off = cs_off + charstrings.length()

  let top : Array[Byte] = []
  p55_pdf_cff_int32(top, charset_off)
  top.push(b'\x0f') // charset
  p55_pdf_cff_int32(top, cs_off)
  top.push(b'\x11') // CharStrings
  p55_pdf_cff_int32(top, private_dict.length())
  p55_pdf_cff_int32(top, priv_off)
  top.push(b'\x12') // Private
  // Verify exact top dict size (6+6+11 = 23 bytes; pad with none via exact length).
  let top_idx = p55_pdf_cff_index([Bytes::from_array(top[:])])
  let actual_diff = top_idx.length() - top_dict_idx_len
  let top_fixed : Array[Byte] = []
  p55_pdf_cff_int32(top_fixed, charset_off + actual_diff)
  top_fixed.push(b'\x0f')
  p55_pdf_cff_int32(top_fixed, cs_off + actual_diff)
  top_fixed.push(b'\x11')
  p55_pdf_cff_int32(top_fixed, private_dict.length())
  p55_pdf_cff_int32(top_fixed, priv_off + actual_diff)
  top_fixed.push(b'\x12')
  let final_top_idx = p55_pdf_cff_index([Bytes::from_array(top_fixed[:])])

  let cff : Array[Byte] = [b'\x01', b'\x00', b'\x04', b'\x04']
  cff.append(name_idx)
  cff.append(final_top_idx)
  cff.append(string_idx)
  cff.append(gsubr_idx)
  cff.append(charset)
  cff.append(charstrings)
  cff.append(private_dict)

  let tables : Array[(String, Bytes)] = [
    ("head", p55_pdf_head(1000, false)),
    ("hhea", p55_pdf_hhea(2, 1000)),
    ("hmtx", p55_pdf_hmtx([500, 600])),
    ("maxp", p55_pdf_maxp(2, cff=true)),
    ("OS/2", p55_pdf_os2(4, fs_type)),
    ("name", p55_pdf_name("MiniCFF")),
    ("post", p55_pdf_post()),
    ("cmap", p55_pdf_cmap([(0x20, 0), (0x41, 1)])),
    ("CFF ", Bytes::from_array(cff[:])),
  ]
  p55_pdf_sfnt(0x4f54544fU, tables)
}

///|
fn p55_pdf_sbix_table(png : Bytes) -> Bytes {
  let out : Array[Byte] = []
  p55_pdf_u16(out, 1)
  p55_pdf_u16(out, 1)
  p55_pdf_u32(out, 1U)
  p55_pdf_u32(out, 12U)
  // Strike ppem=16, 3 glyphs (0, 1, 2)
  p55_pdf_u16(out, 16)
  p55_pdf_u16(out, 72)
  let data_off = 4 + 4 * 4
  p55_pdf_u32(out, data_off.reinterpret_as_uint()) // gid 0 empty
  p55_pdf_u32(out, data_off.reinterpret_as_uint()) // gid 1 starts
  let g1_len = 8 + png.length()
  p55_pdf_u32(out, (data_off + g1_len).reinterpret_as_uint())
  p55_pdf_u32(out, (data_off + g1_len).reinterpret_as_uint())
  p55_pdf_u16(out, 0) // originX
  p55_pdf_u16(out, 0) // originY
  p55_pdf_tag(out, "png ")
  for b in png {
    out.push(b)
  }
  Bytes::from_array(out[:])
}

///|
fn p55_pdf_bytes_contains(haystack : Bytes, needle : Bytes) -> Bool {
  if needle.is_empty() || needle.length() > haystack.length() {
    return false
  }
  let limit = haystack.length() - needle.length()
  for i in 0..<=limit {
    if haystack[i:i + needle.length()] == needle[:] {
      return true
    }
  }
  false
}

///|
fn p55_pdf_fvar(min_w : Double, def_w : Double, max_w : Double) -> Bytes {
  let out : Array[Byte] = []
  p55_pdf_u16(out, 1)
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 16) // axesArrayOffset
  p55_pdf_u16(out, 2) // reserved
  p55_pdf_u16(out, 1) // axisCount
  p55_pdf_u16(out, 20) // axisSize
  p55_pdf_u16(out, 0) // instanceCount
  p55_pdf_u16(out, 8) // instanceSize (axisCount * 4 + 4)
  p55_pdf_tag(out, "wght")
  p55_pdf_u32(out, (min_w * 65536.0).to_int().reinterpret_as_uint())
  p55_pdf_u32(out, (def_w * 65536.0).to_int().reinterpret_as_uint())
  p55_pdf_u32(out, (max_w * 65536.0).to_int().reinterpret_as_uint())
  p55_pdf_u16(out, 0)
  p55_pdf_u16(out, 256)
  Bytes::from_array(out[:])
}

///|
test "P55 Slice 5 OS/2.fsType matrix enforces §6.3 rules across export and redaction" {
  let ttf0 = p55_pdf_ttf(0x0000)
  let ttf4 = p55_pdf_ttf(0x0004)
  let ttf8 = p55_pdf_ttf(0x0008)
  let ttf100 = p55_pdf_ttf(0x0100)
  let ttf104 = p55_pdf_ttf(0x0104)
  let ttf208_no_bmp = p55_pdf_ttf(0x0208)
  let ttf300_no_bmp = p55_pdf_ttf(0x0300)
  let ttf2 = p55_pdf_ttf(0x0002)
  let ttf_no_os2 = p55_pdf_ttf(0x0000, include_os2=false)
  let ttc100 = p55_pdf_ttc_from_tables([p55_pdf_ttf_tables(0x0100)])
  let ttc104 = p55_pdf_ttc_from_tables([p55_pdf_ttf_tables(0x0104)])
  let png = @image.encode_png(2, 2, Bytes::makei(16, _ => b'\xff'))
  let sbix208 = p55_pdf_sfnt(0x00010000U, [
    ("head", p55_pdf_head(1000, true)),
    ("hhea", p55_pdf_hhea(3, 1000)),
    ("hmtx", p55_pdf_hmtx([500, 600, 600])),
    ("maxp", p55_pdf_maxp(3)),
    ("OS/2", p55_pdf_os2(4, 0x0208)),
    ("name", p55_pdf_name("Bmp208")),
    ("post", p55_pdf_post()),
    ("cmap", p55_pdf_cmap([(0x20, 0), (0x41, 1)])),
    ("sbix", p55_pdf_sbix_table(png)),
  ])
  let sbix300 = p55_pdf_sfnt(0x00010000U, [
    ("head", p55_pdf_head(1000, true)),
    ("hhea", p55_pdf_hhea(3, 1000)),
    ("hmtx", p55_pdf_hmtx([500, 600, 600])),
    ("maxp", p55_pdf_maxp(3)),
    ("OS/2", p55_pdf_os2(4, 0x0300)),
    ("name", p55_pdf_name("Bmp300")),
    ("post", p55_pdf_post()),
    ("cmap", p55_pdf_cmap([(0x20, 0), (0x41, 1)])),
    ("sbix", p55_pdf_sbix_table(png)),
  ])

  assert_true(
    pdf_font_export_mode(ttf0, 0) is Ok(SubsetTrueType(read_only=false, ..)),
  )
  assert_true(
    pdf_font_export_mode(ttf8, 0) is Ok(SubsetTrueType(read_only=false, ..)),
  )
  assert_true(
    pdf_font_export_mode(ttf4, 0) is Ok(SubsetTrueType(read_only=true, ..)),
  )
  assert_true(
    pdf_font_export_mode(ttf100, 0)
    is Ok(FullSingleFaceTrueType(read_only=false)),
  )
  assert_true(
    pdf_font_export_mode(ttf104, 0)
    is Ok(FullSingleFaceTrueType(read_only=true)),
  )
  assert_true(
    pdf_font_export_mode(sbix208, 0) is Ok(BitmapOnly(read_only=false)),
  )
  assert_true(
    pdf_font_export_mode(sbix300, 0) is Ok(BitmapOnly(read_only=false)),
  )

  // Denied cases (ordinary export)
  for
    pair in [
      ("ttc100", ttc100),
      ("ttc104", ttc104),
      ("ttf208_no_bmp", ttf208_no_bmp),
      ("ttf300_no_bmp", ttf300_no_bmp),
      ("ttf2", ttf2),
      ("ttf_no_os2", ttf_no_os2),
    ] {
    guard pdf_font_export_mode(pair.1, 0) is Err((code, _)) else {
      fail("Expected PDF export denial for \{pair.0}")
    }
    assert_eq(code, "unsupported-font-export")
  }

  // Redaction rebuild allowed ONLY for 0x0000 and 0x0008
  assert_true(pdf_font_export_mode(ttf0, 0, clean_fonts=true) is Ok(_))
  assert_true(pdf_font_export_mode(ttf8, 0, clean_fonts=true) is Ok(_))
  for
    no_redact in [
      ttf4, ttf100, ttf104, ttf208_no_bmp, ttf300_no_bmp, sbix208, sbix300, ttf2,
      ttf_no_os2,
    ] {
    guard pdf_font_export_mode(no_redact, 0, clean_fonts=true) is Err((code, _)) else {
      fail("Expected redaction rebuild denial")
    }
    assert_eq(code, "unsupported-font-export")
  }
}

///|
test "P55 Slice 5 PDF write exports CFF1 FontFile3 CIDFontType0 with ToUnicode and multi-text ActualText" {
  let probe = @layout.TextProbe::new()
  let cff_bytes = p55_pdf_cff1_font(0x0000)
  let font_idx = probe.add_font(cff_bytes, "mini-cff1")
  let layout : @layout.PositionedDocument = {
    pages: [
      {
        width: 200.0,
        height: 100.0,
        primitives: [
          @layout.Text({
            text: "AB",
            runs: [
              {
                color: "000000",
                text: "AB",
                x: 10.0,
                baseline: 50.0,
                glyphs: [
                  {
                    id: 1U,
                    cluster: 0,
                    font: font_idx,
                    outline: "M0 0L10 0L10 10Z",
                    strokeWidth: 0.0,
                    x: 0.0,
                    y: 0.0,
                    scale: 0.012,
                    advance: 600,
                    yAdvance: 0,
                    xOffset: 0,
                    yOffset: 0,
                  },
                  {
                    // Same GID 1 with a different text string -> ActualText override emitted.
                    id: 1U,
                    cluster: 1,
                    font: font_idx,
                    outline: "M0 0L10 0L10 10Z",
                    strokeWidth: 0.0,
                    x: 7.2,
                    y: 0.0,
                    scale: 0.012,
                    advance: 600,
                    yAdvance: 0,
                    xOffset: 0,
                    yOffset: 0,
                  },
                ],
              },
            ],
          }),
        ],
      },
    ],
    fonts: probe.font_info(),
    links: [],
  }
  let pdf = write(layout, probe, @layout.Images::new(), 1048576) catch {
    @failure.Failure(code~, message~, ..) => fail("\{code}: \{message}")
  }
  assert_true(p55_pdf_bytes_contains(pdf, b"/CIDFontType0"))
  assert_true(p55_pdf_bytes_contains(pdf, b"/FontFile3"))
  assert_true(p55_pdf_bytes_contains(pdf, b"/CIDFontType0C"))
  assert_true(p55_pdf_bytes_contains(pdf, b"/ToUnicode"))
  assert_true(!p55_pdf_bytes_contains(pdf, b"/CIDToGIDMap"))
  assert_true(p55_pdf_bytes_contains(pdf, b"/ActualText"))
}

///|
test "P55 Slice 5 PDF write handles batched fonts, 0x0100 full embed, non-strict diagnostics, and bitmap emoji SMask" {
  let probe = @layout.TextProbe::new()
  let ttf0 = p55_pdf_ttf(0x0000)
  let ttf100 = p55_pdf_ttf(0x0100)
  let rgba = Bytes::from_array([
    b'\xff', b'\x00', b'\x00', b'\xff', b'\x00', b'\xff', b'\x00', b'\x80', b'\x00',
    b'\x00', b'\xff', b'\xff', b'\xff', b'\xff', b'\x00', b'\x40',
  ])
  let png = @image.encode_png(2, 2, rgba)
  let sbix208 = p55_pdf_sfnt(0x00010000U, [
    ("head", p55_pdf_head(1000, true)),
    ("hhea", p55_pdf_hhea(3, 1000)),
    ("hmtx", p55_pdf_hmtx([500, 600, 600])),
    ("maxp", p55_pdf_maxp(3)),
    ("OS/2", p55_pdf_os2(4, 0x0208)),
    ("name", p55_pdf_name("Emoji208")),
    ("post", p55_pdf_post()),
    ("cmap", p55_pdf_cmap([(0x20, 0), (0x41, 1)])),
    ("sbix", p55_pdf_sbix_table(png)),
  ])
  let ttf2 = p55_pdf_ttf(0x0002)
  let idx0 = probe.add_font(ttf0, "batched-0")
  let idx100 = probe.add_font(ttf100, "full-100")
  let idx_bmp = probe.add_font(sbix208, "emoji-208")
  let idx2 = probe.add_font(ttf2, "restricted-2")

  fn make_glyph(font : Int32, outline : String, x : Double) -> @layout.Glyph {
    {
      id: 1U,
      cluster: 0,
      font,
      outline,
      strokeWidth: 0.0,
      x,
      y: 0.0,
      scale: 0.016,
      advance: 600,
      yAdvance: 0,
      xOffset: 0,
      yOffset: 0,
    }
  }
  let layout : @layout.PositionedDocument = {
    pages: [
      {
        width: 200.0,
        height: 100.0,
        primitives: [
          @layout.Text({
            text: "AAA",
            runs: [
              {
                color: "000000",
                text: "A",
                x: 10.0,
                baseline: 50.0,
                glyphs: [make_glyph(idx0, "M0 0L10 0Z", 0.0)],
              },
              {
                color: "000000",
                text: "A",
                x: 20.0,
                baseline: 50.0,
                glyphs: [make_glyph(idx100, "M0 0L10 0Z", 0.0)],
              },
              {
                color: "000000",
                text: "😀",
                x: 30.0,
                baseline: 50.0,
                glyphs: [make_glyph(idx_bmp, "", 0.0)],
              },
            ],
          }),
        ],
      },
    ],
    fonts: probe.font_info(),
    links: [],
  }
  let diags : Array[String] = []
  let pdf = write(
    layout,
    probe,
    @layout.Images::new(),
    2097152,
    diagnostics=diags,
  )
  assert_true(diags.is_empty())
  assert_true(p55_pdf_bytes_contains(pdf, b"/FontFile2"))
  assert_true(p55_pdf_bytes_contains(pdf, b"/Subtype /Image"))
  assert_true(p55_pdf_bytes_contains(pdf, b"/Filter /FlateDecode"))
  assert_true(p55_pdf_bytes_contains(pdf, b"/SMask"))
  assert_true(p55_pdf_bytes_contains(pdf, b"/ActualText"))

  // Strict mode rejects 0x0002; non-strict emits unsupported-font-export without embedding.
  let restricted_layout : @layout.PositionedDocument = {
    pages: [
      {
        width: 200.0,
        height: 100.0,
        primitives: [
          @layout.Text({
            text: "A",
            runs: [
              {
                color: "000000",
                text: "A",
                x: 10.0,
                baseline: 50.0,
                glyphs: [make_glyph(idx2, "M0 0L10 0Z", 0.0)],
              },
            ],
          }),
        ],
      },
    ],
    fonts: probe.font_info(),
    links: [],
  }
  let strict_code = try {
    ignore(write(restricted_layout, probe, @layout.Images::new(), 1048576))
    ""
  } catch {
    @failure.Failure(code~, ..) => code
  }
  assert_eq(strict_code, "unsupported-font-export")

  let non_strict_diags : Array[String] = []
  let non_strict_pdf = write(
    restricted_layout,
    probe,
    @layout.Images::new(),
    1048576,
    strict_fonts=false,
    diagnostics=non_strict_diags,
  )
  assert_eq(non_strict_diags, ["unsupported-font-export"])
  assert_true(!p55_pdf_bytes_contains(non_strict_pdf, b"/FontFile2"))
  assert_true(!p55_pdf_bytes_contains(non_strict_pdf, b"/FontFile3"))
}

///|
test "P55 Slice 5 variable font isolated per-instance subset_with_variations uses user-space design coords" {
  let probe = @layout.TextProbe::new()
  let vf_bytes = p55_pdf_ttf(0x0000, extra_tables=[
    ("fvar", p55_pdf_fvar(100.0, 400.0, 900.0)),
  ])
  let inst_400 = probe.add_font_face(vf_bytes, "vf-400", design_coords=[
    { tag: "wght", value: 400.0, },
  ])
  let inst_700 = probe.add_font_face(vf_bytes, "vf-700", design_coords=[
    { tag: "wght", value: 700.0, },
  ])
  assert_eq(probe.font_design_coords(inst_400), [])
  assert_eq(probe.font_design_coords(inst_700), [{ tag: "wght", value: 700.0, }])
  let layout : @layout.PositionedDocument = {
    pages: [
      {
        width: 200.0,
        height: 100.0,
        primitives: [
          @layout.Text({
            text: "AB",
            runs: [
              {
                color: "000000",
                text: "A",
                x: 10.0,
                baseline: 50.0,
                glyphs: [
                  {
                    id: 1U,
                    cluster: 0,
                    font: inst_400,
                    outline: "M0 0L10 0Z",
                    strokeWidth: 0.0,
                    x: 0.0,
                    y: 0.0,
                    scale: 0.012,
                    advance: 600,
                    yAdvance: 0,
                    xOffset: 0,
                    yOffset: 0,
                  },
                ],
              },
              {
                color: "000000",
                text: "B",
                x: 20.0,
                baseline: 50.0,
                glyphs: [
                  {
                    id: 2U,
                    cluster: 0,
                    font: inst_700,
                    outline: "M0 0L10 0Z",
                    strokeWidth: 0.0,
                    x: 0.0,
                    y: 0.0,
                    scale: 0.012,
                    advance: 600,
                    yAdvance: 0,
                    xOffset: 0,
                    yOffset: 0,
                  },
                ],
              },
            ],
          }),
        ],
      },
    ],
    fonts: probe.font_info(),
    links: [],
  }
  let pdf = write(layout, probe, @layout.Images::new(), 1048576) catch {
    @failure.Failure(code~, message~, ..) => fail("\{code}: \{message}")
  }
  assert_true(p55_pdf_bytes_contains(pdf, b"/FontFile2"))
  assert_true(p55_pdf_bytes_contains(pdf, b"/CIDFontType2"))
  assert_true(p55_pdf_bytes_contains(pdf, b"/ToUnicode"))
}

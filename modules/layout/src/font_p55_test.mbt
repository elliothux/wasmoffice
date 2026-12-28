///|
fn p55_u16(out : Array[Byte], v : Int32) -> Unit {
  let u = v.reinterpret_as_uint()
  out.push(((u >> 8) & 255U).to_byte())
  out.push((u & 255U).to_byte())
}

///|
fn p55_u24(out : Array[Byte], v : UInt32) -> Unit {
  out.push(((v >> 16) & 255U).to_byte())
  out.push(((v >> 8) & 255U).to_byte())
  out.push((v & 255U).to_byte())
}

///|
fn p55_u32(out : Array[Byte], v : UInt32) -> Unit {
  out.push(((v >> 24) & 255U).to_byte())
  out.push(((v >> 16) & 255U).to_byte())
  out.push(((v >> 8) & 255U).to_byte())
  out.push((v & 255U).to_byte())
}

///|
fn p55_zeros(out : Array[Byte], n : Int32) -> Unit {
  for _ in 0..<n {
    out.push(b'\x00')
  }
}

///|
fn p55_tag(out : Array[Byte], s : String) -> Unit {
  for i in 0..<4 {
    out.push(s[i].to_byte())
  }
}

///|
fn p55_head(upem : Int32, long_loca : Bool) -> Bytes {
  let out : Array[Byte] = []
  p55_u32(out, 0x00010000U)
  p55_u32(out, 0x00010000U)
  p55_u32(out, 0U)
  p55_u32(out, 0x5f0f3cf5U)
  p55_u16(out, 0x000b)
  p55_u16(out, upem)
  p55_zeros(out, 16)
  p55_u16(out, 0)
  p55_u16(out, -200)
  p55_u16(out, 600)
  p55_u16(out, 800)
  p55_u16(out, 0)
  p55_u16(out, 8)
  p55_u16(out, 2)
  p55_u16(out, if long_loca { 1 } else { 0 })
  p55_u16(out, 0)
  Bytes::from_array(out[:])
}

///|
fn p55_hhea(num_hmetrics : Int32, max_adv : Int32) -> Bytes {
  let out : Array[Byte] = []
  p55_u32(out, 0x00010000U)
  p55_u16(out, 800)
  p55_u16(out, -200)
  p55_u16(out, 200)
  p55_u16(out, max_adv)
  p55_zeros(out, 22)
  p55_u16(out, num_hmetrics)
  Bytes::from_array(out[:])
}

///|
fn p55_hmtx(advances : Array[Int32]) -> Bytes {
  let out : Array[Byte] = []
  for adv in advances {
    p55_u16(out, adv)
    p55_u16(out, 0)
  }
  Bytes::from_array(out[:])
}

///|
fn p55_maxp(num_glyphs : Int32, cff~ : Bool = false) -> Bytes {
  let out : Array[Byte] = []
  if cff {
    p55_u32(out, 0x00005000U)
    p55_u16(out, num_glyphs)
  } else {
    p55_u32(out, 0x00010000U)
    p55_u16(out, num_glyphs)
    p55_zeros(out, 26)
  }
  Bytes::from_array(out[:])
}

///|
fn p55_os2(version : Int32, fs_type : Int32, weight~ : Int32 = 400) -> Bytes {
  let out : Array[Byte] = []
  p55_u16(out, version)
  p55_u16(out, 500)
  p55_u16(out, weight)
  p55_u16(out, 5)
  p55_u16(out, fs_type)
  p55_zeros(out, 52)
  p55_u16(out, 0x0040)
  p55_u16(out, 0x0020)
  p55_u16(out, 0x007e)
  p55_u16(out, 800)
  p55_u16(out, -200)
  p55_u16(out, 200)
  p55_u16(out, 800)
  p55_u16(out, 200)
  p55_u32(out, 1U)
  p55_u32(out, 0U)
  if version >= 2 {
    p55_u16(out, 500)
    p55_u16(out, 700)
    p55_u16(out, 0)
    p55_u16(out, 0)
    p55_u16(out, 1)
  }
  Bytes::from_array(out[:])
}

///|
fn p55_cmap_format4(mappings : Array[(Int32, Int32)]) -> Array[Byte] {
  // mappings sorted by codepoint, each mapped individually.
  let seg_count = mappings.length() + 1
  let out : Array[Byte] = []
  p55_u16(out, 4)
  p55_u16(out, 16 + seg_count * 8)
  p55_u16(out, 0)
  p55_u16(out, seg_count * 2)
  p55_u16(out, 2)
  p55_u16(out, 0)
  p55_u16(out, seg_count * 2 - 2)
  for pair in mappings {
    p55_u16(out, pair.0)
  }
  p55_u16(out, 0xffff)
  p55_u16(out, 0)
  for pair in mappings {
    p55_u16(out, pair.0)
  }
  p55_u16(out, 0xffff)
  for pair in mappings {
    p55_u16(out, pair.1 - pair.0)
  }
  p55_u16(out, 1)
  for _ in mappings {
    p55_u16(out, 0)
  }
  p55_u16(out, 0)
  out
}

///|
fn p55_cmap_format12(mappings : Array[(UInt32, UInt32)]) -> Array[Byte] {
  let out : Array[Byte] = []
  p55_u16(out, 12)
  p55_u16(out, 0)
  p55_u32(out, (16 + mappings.length() * 12).reinterpret_as_uint())
  p55_u32(out, 0U)
  p55_u32(out, mappings.length().reinterpret_as_uint())
  for pair in mappings {
    p55_u32(out, pair.0)
    p55_u32(out, pair.0)
    p55_u32(out, pair.1)
  }
  out
}

///|
fn p55_cmap_format14(
  selector : UInt32,
  non_default : Array[(UInt32, Int32)],
) -> Array[Byte] {
  let out : Array[Byte] = []
  let subtable_len = 10 + 11 + 4 + non_default.length() * 5
  p55_u16(out, 14)
  p55_u32(out, subtable_len.reinterpret_as_uint())
  p55_u32(out, 1U)
  p55_u24(out, selector)
  p55_u32(out, 0U)
  p55_u32(out, 21U)
  p55_u32(out, non_default.length().reinterpret_as_uint())
  for pair in non_default {
    p55_u24(out, pair.0)
    p55_u16(out, pair.1)
  }
  out
}

///|
fn p55_cmap_single(mappings : Array[(Int32, Int32)]) -> Bytes {
  let sub = p55_cmap_format4(mappings)
  let out : Array[Byte] = []
  p55_u16(out, 0)
  p55_u16(out, 1)
  p55_u16(out, 3)
  p55_u16(out, 1)
  p55_u32(out, 12U)
  out.append(sub)
  Bytes::from_array(out[:])
}

///|
fn p55_cmap_with_f12(
  bmp : Array[(Int32, Int32)],
  smp : Array[(UInt32, UInt32)],
) -> Bytes {
  let s4 = p55_cmap_format4(bmp)
  let s12 = p55_cmap_format12(smp)
  let off4 = 4 + 2 * 8
  let off12 = off4 + s4.length()
  let out : Array[Byte] = []
  p55_u16(out, 0)
  p55_u16(out, 2)
  p55_u16(out, 3)
  p55_u16(out, 1)
  p55_u32(out, off4.reinterpret_as_uint())
  p55_u16(out, 3)
  p55_u16(out, 10)
  p55_u32(out, off12.reinterpret_as_uint())
  out.append(s4)
  out.append(s12)
  Bytes::from_array(out[:])
}

///|
fn p55_cmap_with_vs(
  bmp : Array[(Int32, Int32)],
  selector : UInt32,
  non_default : Array[(UInt32, Int32)],
) -> Bytes {
  let s4 = p55_cmap_format4(bmp)
  let s14 = p55_cmap_format14(selector, non_default)
  let off14 = 4 + 2 * 8
  let off4 = off14 + s14.length()
  let out : Array[Byte] = []
  p55_u16(out, 0)
  p55_u16(out, 2)
  p55_u16(out, 0)
  p55_u16(out, 5)
  p55_u32(out, off14.reinterpret_as_uint())
  p55_u16(out, 3)
  p55_u16(out, 1)
  p55_u32(out, off4.reinterpret_as_uint())
  out.append(s14)
  out.append(s4)
  Bytes::from_array(out[:])
}

///|
fn p55_glyph_triangle(x1 : Int32, y1 : Int32, x2 : Int32) -> Bytes {
  // 3 on-curve points: (0,0), (x1,y1), (x2,0) encoded as i16 deltas (flag=0x01).
  let out : Array[Byte] = []
  p55_u16(out, 1)
  p55_u16(out, 0)
  p55_u16(out, 0)
  p55_u16(out, x2)
  p55_u16(out, y1)
  p55_u16(out, 2)
  p55_u16(out, 0)
  out.push(0x01)
  out.push(0x01)
  out.push(0x01)
  p55_u16(out, 0)
  p55_u16(out, x1)
  p55_u16(out, x2 - x1)
  p55_u16(out, 0)
  p55_u16(out, y1)
  p55_u16(out, -y1)
  Bytes::from_array(out[:])
}

///|
fn p55_glyph_rect(width : Int32, height : Int32) -> Bytes {
  // 4 on-curve points: (0,0), (width,0), (width,height), (0,height)
  let out : Array[Byte] = []
  p55_u16(out, 1)
  p55_u16(out, 0)
  p55_u16(out, 0)
  p55_u16(out, width)
  p55_u16(out, height)
  p55_u16(out, 3)
  p55_u16(out, 0)
  out.push(0x01)
  out.push(0x01)
  out.push(0x01)
  out.push(0x01)
  p55_u16(out, 0)
  p55_u16(out, width)
  p55_u16(out, 0)
  p55_u16(out, -width)
  p55_u16(out, 0)
  p55_u16(out, 0)
  p55_u16(out, height)
  p55_u16(out, 0)
  Bytes::from_array(out[:])
}

///|
fn p55_glyf_loca(glyphs : Array[Bytes]) -> (Bytes, Bytes) {
  let glyf : Array[Byte] = []
  let loca : Array[Byte] = []
  for g in glyphs {
    p55_u32(loca, glyf.length().reinterpret_as_uint())
    for b in g {
      glyf.push(b)
    }
    while glyf.length() % 2 != 0 {
      glyf.push(b'\x00')
    }
  }
  p55_u32(loca, glyf.length().reinterpret_as_uint())
  (Bytes::from_array(glyf[:]), Bytes::from_array(loca[:]))
}

///|
fn p55_build_sfnt(scaler : UInt32, tables : Array[(String, Bytes)]) -> Bytes {
  let out : Array[Byte] = []
  p55_u32(out, scaler)
  p55_u16(out, tables.length())
  p55_u16(out, 0)
  p55_u16(out, 0)
  p55_u16(out, 0)
  let mut off = 12 + tables.length() * 16
  for entry in tables {
    p55_tag(out, entry.0)
    p55_u32(out, 0U)
    p55_u32(out, off.reinterpret_as_uint())
    p55_u32(out, entry.1.length().reinterpret_as_uint())
    let pad = (4 - entry.1.length() % 4) % 4
    off += entry.1.length() + pad
  }
  for entry in tables {
    for b in entry.1 {
      out.push(b)
    }
    p55_zeros(out, (4 - entry.1.length() % 4) % 4)
  }
  Bytes::from_array(out[:])
}

///|
fn p55_build_ttc(
  face0 : Array[(String, Bytes)],
  face1 : Array[(String, Bytes)],
) -> Bytes {
  let dir0_off = 12 + 8
  let dir1_off = dir0_off + 12 + face0.length() * 16
  let mut data_off = dir1_off + 12 + face1.length() * 16
  let out : Array[Byte] = []
  p55_tag(out, "ttcf")
  p55_u16(out, 1)
  p55_u16(out, 0)
  p55_u32(out, 2U)
  p55_u32(out, dir0_off.reinterpret_as_uint())
  p55_u32(out, dir1_off.reinterpret_as_uint())
  let bodies : Array[Bytes] = []
  for face in [face0, face1] {
    p55_u32(out, 0x00010000U)
    p55_u16(out, face.length())
    p55_u16(out, 0)
    p55_u16(out, 0)
    p55_u16(out, 0)
    for entry in face {
      p55_tag(out, entry.0)
      p55_u32(out, 0U)
      p55_u32(out, data_off.reinterpret_as_uint())
      p55_u32(out, entry.1.length().reinterpret_as_uint())
      bodies.push(entry.1)
      let pad = (4 - entry.1.length() % 4) % 4
      data_off += entry.1.length() + pad
    }
  }
  for body in bodies {
    for b in body {
      out.push(b)
    }
    p55_zeros(out, (4 - body.length() % 4) % 4)
  }
  Bytes::from_array(out[:])
}

///|
fn p55_basic_ttf_tables(
  upem : Int32,
  advance : Int32,
  glyph1 : Bytes,
  fs_type~ : Int32 = 0,
  os2_version~ : Int32 = 2,
  include_os2~ : Bool = true,
  cmap_bytes? : Bytes,
  extra~ : Array[(String, Bytes)] = [],
) -> Array[(String, Bytes)] {
  let g0 = p55_glyph_rect(200, 300)
  let (glyf, loca) = p55_glyf_loca([g0, glyph1])
  let tables : Array[(String, Bytes)] = []
  if include_os2 {
    tables.push(("OS/2", p55_os2(os2_version, fs_type)))
  }
  tables.push(
    ("cmap", cmap_bytes.unwrap_or(p55_cmap_single([(0x20, 0), (0x41, 1)]))),
  )
  tables.push(("glyf", glyf))
  tables.push(("head", p55_head(upem, true)))
  tables.push(("hhea", p55_hhea(2, advance)))
  tables.push(("hmtx", p55_hmtx([300, advance])))
  tables.push(("loca", loca))
  tables.push(("maxp", p55_maxp(2)))
  for e in extra {
    tables.push(e)
  }
  tables.sort_by((a, b) => a.0.compare(b.0))
  tables
}

///|
fn p55_fvar_wght(min : Int32, def : Int32, max : Int32) -> Bytes {
  let out : Array[Byte] = []
  p55_u16(out, 1)
  p55_u16(out, 0)
  p55_u16(out, 16)
  p55_u16(out, 2)
  p55_u16(out, 1)
  p55_u16(out, 20)
  p55_u16(out, 0)
  p55_u16(out, 8)
  p55_tag(out, "wght")
  p55_u32(out, (min << 16).reinterpret_as_uint())
  p55_u32(out, (def << 16).reinterpret_as_uint())
  p55_u32(out, (max << 16).reinterpret_as_uint())
  p55_u16(out, 0)
  p55_u16(out, 256)
  Bytes::from_array(out[:])
}

///|
fn p55_gvar_glyph1_dx(dx : Int32) -> Bytes {
  // axisCount=1, glyphCount=2, short offsets, glyph 1 shifts point 1 (x) by +dx at peak +1.0.
  let tuple_data : Array[Byte] = []
  // shared/private point numbers: count=1, run=0 (1 point), index=1
  tuple_data.push(1)
  tuple_data.push(0)
  tuple_data.push(1)
  // packed deltas x: run=0 (1 byte delta), dx
  tuple_data.push(0)
  tuple_data.push(dx.to_byte())
  // packed deltas y: run=0x80 (1 zero delta)
  tuple_data.push(0x80)
  let td_len = tuple_data.length()
  let header_bytes = 4 + 6 // tupleVariationCount+dataOffset + 1 tuple header (size+index+peak)
  let g1 : Array[Byte] = []
  // tupleVariationCount = 0x0001 (1 tuple, private point numbers on tupleIndex)
  p55_u16(g1, 0x0001)
  p55_u16(g1, header_bytes)
  p55_u16(g1, td_len)
  p55_u16(g1, 0xa000) // EMBEDDED_PEAK_TUPLE | PRIVATE_POINT_NUMBERS
  p55_u16(g1, 0x4000) // peak = +1.0 in F2Dot14
  g1.append(tuple_data)
  if g1.length() % 2 != 0 {
    g1.push(b'\x00')
  }
  let out : Array[Byte] = []
  p55_u16(out, 1)
  p55_u16(out, 0)
  p55_u16(out, 1) // axisCount
  p55_u16(out, 0) // sharedTupleCount
  p55_u32(out, 0U)
  p55_u16(out, 2) // glyphCount
  p55_u16(out, 0) // short offsets
  p55_u32(out, 26U) // data array offset (20 + 3*2)
  p55_u16(out, 0)
  p55_u16(out, 0)
  p55_u16(out, g1.length() / 2)
  out.append(g1)
  Bytes::from_array(out[:])
}

///|
fn p55_cff_index1(objects : Array[Array[Byte]]) -> Array[Byte] {
  let out : Array[Byte] = []
  p55_u16(out, objects.length())
  if objects.is_empty() {
    return out
  }
  out.push(1)
  let mut off = 1
  out.push(off.to_byte())
  for obj in objects {
    off += obj.length()
    out.push(off.to_byte())
  }
  for obj in objects {
    out.append(obj)
  }
  out
}

///|
fn p55_cff_dict_i32(out : Array[Byte], v : Int32) -> Unit {
  out.push(29)
  p55_u32(out, v.reinterpret_as_uint())
}

///|
fn p55_build_cff_table() -> Bytes {
  let cs_int = (v : Int32) => (v + 139).to_byte()
  // g0: .notdef endchar
  let g0 : Array[Byte] = [14]
  // g1 ('A'): 0 0 rmoveto 100 0 rlineto 0 100 rlineto -100 0 rlineto endchar
  let g1 : Array[Byte] = [
    cs_int(0),
    cs_int(0),
    21,
    cs_int(100),
    cs_int(0),
    5,
    cs_int(0),
    cs_int(100),
    5,
    cs_int(-100),
    cs_int(0),
    5,
    14,
  ]
  // g2 ('B'): 0 0 rmoveto 10 80 80 0 10 -80 rrcurveto endchar (cubic curve!)
  let g2 : Array[Byte] = [
    cs_int(0),
    cs_int(0),
    21,
    cs_int(10),
    cs_int(80),
    cs_int(80),
    cs_int(0),
    cs_int(10),
    cs_int(-80),
    8,
    14,
  ]
  let charstrings = p55_cff_index1([g0, g1, g2])
  let private_dict : Array[Byte] = []
  p55_cff_dict_i32(private_dict, 0)
  private_dict.push(20) // defaultWidthX = 0
  let name_ix = p55_cff_index1([[84, 101, 115, 116]]) // "Test"
  let top_dict_len = 6 + 11
  let top_ix_len = 2 + 1 + 2 + top_dict_len
  let cs_off = 4 + name_ix.length() + top_ix_len + 2 + 2
  let priv_off = cs_off + charstrings.length()
  let top_dict : Array[Byte] = []
  p55_cff_dict_i32(top_dict, cs_off)
  top_dict.push(17) // CharStrings
  p55_cff_dict_i32(top_dict, private_dict.length())
  p55_cff_dict_i32(top_dict, priv_off)
  top_dict.push(18) // Private
  let top_ix = p55_cff_index1([top_dict])
  let out : Array[Byte] = [1, 0, 4, 1]
  out.append(name_ix)
  out.append(top_ix)
  p55_u16(out, 0) // empty String INDEX
  p55_u16(out, 0) // empty GlobalSubrs INDEX
  out.append(charstrings)
  out.append(private_dict)
  Bytes::from_array(out[:])
}

///|
fn p55_build_otf_cff() -> Bytes {
  let tables : Array[(String, Bytes)] = [
    ("CFF ", p55_build_cff_table()),
    ("OS/2", p55_os2(2, 0)),
    ("cmap", p55_cmap_single([(0x20, 0), (0x41, 1), (0x42, 2)])),
    ("head", p55_head(1000, false)),
    ("hhea", p55_hhea(3, 500)),
    ("hmtx", p55_hmtx([300, 500, 500])),
    ("maxp", p55_maxp(3, cff=true)),
  ]
  tables.sort_by((a, b) => a.0.compare(b.0))
  p55_build_sfnt(0x4f54544fU, tables)
}

///|
fn p55_gsub_trk_i_to_g2() -> Bytes {
  // SingleSubst format 2 substituting glyph 1 ('i') -> glyph 2 under latn / TRK locl.
  let out : Array[Byte] = []
  // Header (10 bytes): scriptList=10, featureList=48, lookupList=68
  p55_u16(out, 1)
  p55_u16(out, 0)
  p55_u16(out, 10)
  p55_u16(out, 48)
  p55_u16(out, 68)
  // ScriptList at 10 (length 38): count=1, 'latn' -> offset 8 (18)
  p55_u16(out, 1)
  p55_tag(out, "latn")
  p55_u16(out, 8)
  // ScriptTable at 18: defaultLangSys=10 (28, empty), langSysCount=1, 'TRK ' -> offset 16 (34)
  p55_u16(out, 10)
  p55_u16(out, 1)
  p55_tag(out, "TRK ")
  p55_u16(out, 16)
  // Default LangSys at 28 (6 bytes): lookupOrder=0, reqFeatureIndex=0xffff, featureCount=0
  p55_u16(out, 0)
  p55_u16(out, 0xffff)
  p55_u16(out, 0)
  // TRK LangSys at 34 (8 bytes): lookupOrder=0, reqFeatureIndex=0xffff, featureCount=1, featureIdx=0
  p55_u16(out, 0)
  p55_u16(out, 0xffff)
  p55_u16(out, 1)
  p55_u16(out, 0)
  // Pad 6 bytes to reach offset 48 (currently at 42)
  p55_zeros(out, 6)
  // FeatureList at 48 (length 20): count=1, 'locl' -> offset 8 (56)
  p55_u16(out, 1)
  p55_tag(out, "locl")
  p55_u16(out, 8)
  // FeatureTable at 56: params=0, lookupCount=1, lookupIdx=0
  p55_u16(out, 0)
  p55_u16(out, 1)
  p55_u16(out, 0)
  p55_zeros(out, 6)
  // LookupList at 68: count=1, lookup[0] -> offset 4 (72)
  p55_u16(out, 1)
  p55_u16(out, 4)
  // Lookup at 72: type=1 (SingleSubst), flag=0, subtableCount=1, subtable[0] -> offset 8 (80)
  p55_u16(out, 1)
  p55_u16(out, 0)
  p55_u16(out, 1)
  p55_u16(out, 8)
  // SingleSubst format 2 at 80: format=2, coverageOffset=8 (88), glyphCount=1, substitute[0]=2
  p55_u16(out, 2)
  p55_u16(out, 8)
  p55_u16(out, 1)
  p55_u16(out, 2)
  // Coverage format 1 at 88: format=1, glyphCount=1, glyph[0]=1
  p55_u16(out, 1)
  p55_u16(out, 1)
  p55_u16(out, 1)
  Bytes::from_array(out[:])
}

///|
fn p55_paragraph(text : String, style : @layout.TextStyle) -> @layout.Paragraph {
  {
    id: 1,
    container: 0,
    nominalSize: style.size,
    frame: None,
    spans: [{ node: 1, text, style, drawing: None, field: "", }],
    defaultTab: 36.0,
    tabs: [],
    decimalSymbol: ".",
    expandSoftBreak: false,
    before: 0.0,
    after: 0.0,
    line: @layout.Auto(1.0),
    lineGrid: None,
    eastAsian: None,
    left: 0.0,
    right: 0.0,
    first: 0.0,
    align: "left",
    rtl: false,
    marker: None,
    pageBreakBefore: false,
    keepLines: false,
    keepNext: false,
    widowControl: false,
    suppressLineNumbers: false,
    readOnlyReason: "",
  }
}

///|
test "P55 TTC collection faces load distinct metrics, glyphs, and outlines" {
  let face0 = p55_basic_ttf_tables(1000, 500, p55_glyph_triangle(50, 100, 100))
  let face1 = p55_basic_ttf_tables(2000, 1400, p55_glyph_rect(300, 400))
  let ttc = p55_build_ttc(face0, face1)
  let probe = @layout.TextProbe::new()
  let idx0 = probe.add_font_face(ttc, "ttc-face-0", face_index=0)
  let idx1 = probe.add_font_face(ttc, "ttc-face-1", face_index=1)
  let infos = probe.font_info()
  assert_eq(infos[idx0].face, 0)
  assert_eq(infos[idx1].face, 1)
  assert_eq(infos[idx0].upem, 1000)
  assert_eq(infos[idx1].upem, 2000)
  assert_eq(probe.glyph_width(idx0, 1U), 500.0)
  assert_eq(probe.glyph_width(idx1, 1U), 700.0)
  let b0 = probe.shape("A", 12.0, "en", primary=idx0)
  let b1 = probe.shape("A", 12.0, "en", primary=idx1)
  assert_true(b0.glyphs[0].outline != b1.glyphs[0].outline)
  let outs = probe.outline_resources()
  let p0 = outs.iter().find_first(o => o.key == b0.glyphs[0].outline).unwrap().path
  let p1 = outs.iter().find_first(o => o.key == b1.glyphs[0].outline).unwrap().path
  assert_true(p0 != p1)
  // Shared TTC buffer bytes are counted once.
  assert_eq(b1.fontBytes, ttc.length())
}

///|
test "P55 variable font instances stay isolated with distinct outline keys" {
  let vf_tables = p55_basic_ttf_tables(1000, 500, p55_glyph_rect(200, 300), extra=[
    ("fvar", p55_fvar_wght(100, 400, 900)),
    ("gvar", p55_gvar_glyph1_dx(80)),
  ])
  let vf = p55_build_sfnt(0x00010000U, vf_tables)
  let probe = @layout.TextProbe::new()
  let i400 = probe.add_font_face(vf, "vf-400", design_coords=[
    { tag: "wght", value: 400.0, },
  ])
  let i700 = probe.add_font_face(vf, "vf-700", design_coords=[
    { tag: "wght", value: 700.0, },
  ])
  let infos = probe.font_info()
  assert_eq(infos[i400].variation, "default")
  assert_eq(infos[i700].variation, "wght=700")
  assert_eq(probe.font_design_coords(i700), [{ tag: "wght", value: 700.0, }])
  let b400_a = probe.shape("A", 12.0, "en", primary=i400)
  let b700 = probe.shape("A", 12.0, "en", primary=i700)
  let b400_b = probe.shape("A", 12.0, "en", primary=i400)
  assert_true(b400_a.glyphs[0].outline != b700.glyphs[0].outline)
  let outs = probe.outline_resources()
  let p400_a = outs
    .iter()
    .find_first(o => o.key == b400_a.glyphs[0].outline)
    .unwrap().path
  let p700 = outs
    .iter()
    .find_first(o => o.key == b700.glyphs[0].outline)
    .unwrap().path
  let p400_b = outs
    .iter()
    .find_first(o => o.key == b400_b.glyphs[0].outline)
    .unwrap().path
  assert_true(p400_a != p700)
  assert_eq(p400_a, p400_b)
}

///|
test "P55 OTF CFF1 extracts outlines via Skrifa and rejects cubics in redaction contours" {
  let otf = p55_build_otf_cff()
  let probe = @layout.TextProbe::new()
  let idx = probe.add_font_face(otf, "otf-cff")
  let batch = probe.shape("A", 12.0, "en", primary=idx)
  assert_true(batch.diagnostics.is_empty())
  let out_key = batch.glyphs[0].outline
  let path_str = probe
    .outline_resources()
    .iter()
    .find_first(o => o.key == out_key)
    .unwrap().path
  assert_true(path_str.contains("M") && path_str.contains("L"))
  let segs = probe.source_glyph_path(idx, 1U)
  assert_true(segs.length() >= 4)
  probe.prepare_screen_outlines(batch.glyphs, 423)
  assert_true(
    probe.outline_resources().iter().any(o => o.key == "\{out_key}:screen:423"),
  )
  let cubic_rejected = try {
    ignore(probe.source_glyph_contours(idx, 2U))
    ""
  } catch {
    @failure.Failure(code~, ..) => code
  }
  assert_eq(cubic_rejected, "protected-content")
}

///|
test "P55 OS/2 permissions gate export font_bytes while source_font_bytes and layout work" {
  let probe = @layout.TextProbe::new()
  let ok_bytes = p55_build_sfnt(
    0x00010000U,
    p55_basic_ttf_tables(1000, 500, p55_glyph_rect(200, 300), fs_type=0),
  )
  let ok_idx = probe.add_font(ok_bytes, "fs-ok")
  assert_eq(probe.font_bytes(ok_idx), ok_bytes)

  let no_os2 = p55_build_sfnt(
    0x00010000U,
    p55_basic_ttf_tables(1000, 500, p55_glyph_rect(200, 300), include_os2=false),
  )
  let no_os2_idx = probe.add_source_font(no_os2, "fs-missing-os2")
  assert_eq(probe.source_font_bytes(no_os2_idx), no_os2)
  assert_true(probe.source_glyph_path(no_os2_idx, 1U).length() > 0)
  let err_missing = try {
    ignore(probe.font_bytes(no_os2_idx))
    ""
  } catch {
    @failure.Failure(code~, ..) => code
  }
  assert_eq(err_missing, "unsupported-font-embedding")

  for bits in [0x0002, 0x0100, 0x0200, 0x0300] {
    let bytes = p55_build_sfnt(
      0x00010000U,
      p55_basic_ttf_tables(1000, 500, p55_glyph_rect(200, 300), fs_type=bits),
    )
    let idx = probe.add_font(bytes, "fs-\{bits}")
    assert_eq(probe.source_font_bytes(idx), bytes)
    let batch = probe.shape("A", 12.0, "en", primary=idx)
    assert_true(batch.diagnostics.is_empty())
    assert_true(!batch.glyphs[0].outline.is_empty())
    let code = try {
      ignore(probe.font_bytes(idx))
      ""
    } catch {
      @failure.Failure(code~, ..) => code
    }
    assert_eq(code, "unsupported-font-embedding")
  }
}

///|
test "P55 UAX #29 cluster fallback keeps emoji ZWJ and VS together without spurious diagnostics" {
  let probe = @layout.TextProbe::new()
  let latin = p55_build_sfnt(
    0x00010000U,
    p55_basic_ttf_tables(
      1000,
      500,
      p55_glyph_rect(200, 300),
      cmap_bytes=p55_cmap_single([(0x20, 0), (0x41, 1)]),
    ),
  )
  let emoji_cmap = p55_cmap_with_f12([(0x20, 0), (0x200d, 1)], [
    (0x1f467U, 1),
    (0x1f468U, 1),
    (0x1f469U, 1),
  ])
  let emoji = p55_build_sfnt(
    0x00010000U,
    p55_basic_ttf_tables(
      1000,
      800,
      p55_glyph_triangle(100, 200, 200),
      cmap_bytes=emoji_cmap,
    ),
  )
  let vs_cmap = p55_cmap_with_vs([(0x20, 0), (0x41, 1)], 0xfe0fU, [(0x41U, 1)])
  let vs_font = p55_build_sfnt(
    0x00010000U,
    p55_basic_ttf_tables(
      1000,
      600,
      p55_glyph_rect(250, 350),
      cmap_bytes=vs_cmap,
    ),
  )
  let i_latin = probe.add_font(latin, "latin")
  let i_emoji = probe.add_font(emoji, "emoji")
  let i_vs = probe.add_font(vs_font, "vs")
  // ZWJ family emoji stays in one font with zero diagnostics (no unsupported-emoji).
  let zwj = probe.shape(
    "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}",
    12.0,
    "en",
    primary=i_latin,
  )
  assert_true(zwj.diagnostics.is_empty())
  assert_true(zwj.runs.iter().all(r => r.font == i_emoji))
  // VS16 prefers font with cmap format 14 entry over base-only font.
  let vs = probe.shape("A\u{FE0F}", 12.0, "en", primary=i_latin)
  assert_true(vs.diagnostics.is_empty())
  assert_true(vs.runs.iter().all(r => r.font == i_vs))
  // Missing 😀 emits one deduplicated missing-glyph and renders .notdef in interactive mode.
  let missing = probe.shape("A\u{1F600}", 12.0, "en", primary=i_latin)
  assert_eq(missing.diagnostics.length(), 1)
  assert_eq(missing.diagnostics[0].code, "missing-glyph")
  assert_eq(missing.diagnostics[0].codepoint, 0x1f600)
  let lines = probe.paragraph_lines(
    p55_paragraph("A\u{1F600}", @layout.TextStyle::new("latin", 12.0, "000000")),
    { "*": "latin" },
    200.0,
    true,
    missingGlyphs=true,
  )
  let notdef = lines[0].runs[0].glyphs
    .iter()
    .find_first(g => g.id == 0U)
    .unwrap()
  assert_true(!notdef.outline.is_empty())
}

///|
test "P55 real BCP-47 language propagates and triggers OpenType locl shaping" {
  let g0 = p55_glyph_rect(200, 300)
  let g1 = p55_glyph_rect(100, 300)
  let g2 = p55_glyph_triangle(80, 200, 160)
  let (glyf, loca) = p55_glyf_loca([g0, g1, g2])
  let tables : Array[(String, Bytes)] = [
    ("GSUB", p55_gsub_trk_i_to_g2()),
    ("OS/2", p55_os2(2, 0)),
    ("cmap", p55_cmap_single([(0x20, 0), (0x69, 1)])),
    ("glyf", glyf),
    ("head", p55_head(1000, true)),
    ("hhea", p55_hhea(3, 500)),
    ("hmtx", p55_hmtx([300, 300, 500])),
    ("loca", loca),
    ("maxp", p55_maxp(3)),
  ]
  tables.sort_by((a, b) => a.0.compare(b.0))
  let font = p55_build_sfnt(0x00010000U, tables)
  let probe = @layout.TextProbe::new()
  ignore(probe.add_font(font, "trk-font"))
  let b_en = probe.shape("i", 12.0, "en-US")
  let b_tr = probe.shape("i", 12.0, "trk")
  let b_tr_bcp47 = probe.shape("i", 12.0, "tr-TR")
  assert_eq(b_en.runs[0].language, "en-US")
  assert_eq(b_tr.runs[0].language, "trk")
  assert_eq(b_tr_bcp47.runs[0].language, "tr-TR")
  assert_eq(b_en.glyphs[0].id, 1U)
  assert_eq(b_tr.glyphs[0].id, 2U)
  // Threading via TextStyle in paragraph_lines:
  let tr_style = @layout.TextStyle::new(
    "trk-font",
    12.0,
    "000000",
    language="trk",
  )
  let tr_bcp_style = @layout.TextStyle::new(
    "trk-font",
    12.0,
    "000000",
    language="tr-TR",
  )
  let empty_style = @layout.TextStyle::new("trk-font", 12.0, "000000")
  let lines = probe.paragraph_lines(
    {
      ..p55_paragraph("i", tr_style),
      spans: [
        { node: 1, text: "i", style: tr_style, drawing: None, field: "", },
        { node: 2, text: "i", style: tr_bcp_style, drawing: None, field: "", },
        { node: 3, text: "i", style: empty_style, drawing: None, field: "", },
      ],
    },
    { "*": "trk-font" },
    200.0,
    true,
  )
  assert_eq(lines[0].runs.length(), 3)
  assert_eq(lines[0].runs[0].bidi[0].language, "trk")
  assert_eq(lines[0].runs[0].glyphs[0].id, 2U)
  assert_eq(lines[0].runs[1].bidi[0].language, "tr-TR")
  assert_eq(lines[0].runs[2].bidi[0].language, "und")
  assert_eq(lines[0].runs[2].glyphs[0].id, 1U)
}

///|
test "P55 synthetic bold formula, elastic budget (>8 faces), and source_scoped fallback isolation" {
  let probe = @layout.TextProbe::new()
  for i in 0..<12 {
    let bytes = p55_build_sfnt(
      0x00010000U,
      p55_basic_ttf_tables(1000, 400 + i * 10, p55_glyph_rect(200, 300)),
    )
    ignore(probe.add_font(bytes, "face-\{i}"))
  }
  assert_eq(probe.font_info().length(), 12)
  // Synthetic bold stroke formula: upem * 0.343 / 12
  let bold_lines = probe.paragraph_lines(
    p55_paragraph("A", @layout.TextStyle::new("face-0|bold", 12.0, "000000")),
    { "*": "face-0" },
    200.0,
    true,
  )
  let expected_stroke = 1000.0 * 0.343 / 12.0
  assert_true(
    (bold_lines[0].runs[0].glyphs[0].strokeWidth - expected_stroke).abs() <
    0.000001,
  )
  // source_scoped PDF font must not pollute general fallback pool.
  let scoped = p55_build_sfnt(
    0x00010000U,
    p55_basic_ttf_tables(
      1000,
      500,
      p55_glyph_rect(200, 300),
      cmap_bytes=p55_cmap_single([(0x20, 0), (0x5a, 1)]),
    ),
  )
  let scoped_idx = probe.add_source_font(scoped, "pdf-scoped")
  let miss = probe.shape("Z", 12.0, "en", primary=0)
  assert_eq(miss.diagnostics.length(), 1)
  assert_eq(miss.diagnostics[0].code, "missing-glyph")
  let direct = probe.shape("Z", 12.0, "en", primary=scoped_idx)
  assert_true(direct.diagnostics.is_empty())
}

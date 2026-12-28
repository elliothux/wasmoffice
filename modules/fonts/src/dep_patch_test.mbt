///|
fn make_minimal_avar_1_axis() -> Bytes {
  // avar v1.0: major=1, minor=0, reserved=0 (NOT axisCount!), axisCount=1
  let buf : Array[Byte] = []
  push_u16_be(buf, 1) // major
  push_u16_be(buf, 0) // minor
  push_u16_be(buf, 0) // reserved (offset 4)
  push_u16_be(buf, 1) // axisCount (offset 6)
  // 3 segment maps: (-1 -> -1), (0 -> 0.5), (1 -> 1) in F2Dot14
  push_u16_be(buf, 3)
  push_u16_be(buf, 0xC000) // -1.0
  push_u16_be(buf, 0xC000) // -1.0
  push_u16_be(buf, 0x0000) // 0.0
  push_u16_be(buf, 0x2000) // +0.5
  push_u16_be(buf, 0x4000) // +1.0
  push_u16_be(buf, 0x4000) // +1.0
  Bytes::from_array(buf[:])
}

///|
fn make_eblc_ebdt_relative() -> (Bytes, Bytes) {
  // EBLC v2.0 with indexSubTableArrayOffset = 56, additionalOffsetToIndexSubtable = 8
  // => absolute subtable offset = 56 + 8 = 64 (NOT 8!).
  let eblc : Array[Byte] = []
  push_u16_be(eblc, 2) // major
  push_u16_be(eblc, 0) // minor
  push_u32_be(eblc, 1) // numSizes
  // BitmapSizeTable (48 bytes starting at offset 8)
  push_u32_be(eblc, 56) // indexSubTableArrayOffset
  push_u32_be(eblc, 24) // indexTablesSize
  push_u32_be(eblc, 1) // numberOfIndexSubTables
  push_u32_be(eblc, 0) // colorRef
  push_zeros(eblc, 24) // hori + vert SbitLineMetrics
  push_u16_be(eblc, 1) // startGlyphIndex
  push_u16_be(eblc, 1) // endGlyphIndex
  eblc.push(b'\x10') // ppemX = 16
  eblc.push(b'\x10') // ppemY = 16
  eblc.push(b'\x01') // bitDepth = 1
  eblc.push(b'\x01') // flags
  // IndexSubtableArray at offset 56 (8 bytes)
  push_u16_be(eblc, 1) // firstGlyphIndex
  push_u16_be(eblc, 1) // lastGlyphIndex
  push_u32_be(eblc, 8) // additionalOffsetToIndexSubtable (relative to 56!)
  // IndexSubtable format 1 at offset 64 (16 bytes)
  push_u16_be(eblc, 1) // indexFormat = 1
  push_u16_be(eblc, 1) // imageFormat = 1
  push_u32_be(eblc, 4) // imageDataOffset inside EBDT
  push_u32_be(eblc, 0) // offset[0]
  push_u32_be(eblc, 6) // offset[1] (5-byte small metrics + 1-byte bitmap)

  let ebdt : Array[Byte] = []
  push_u16_be(ebdt, 2) // major
  push_u16_be(ebdt, 0) // minor
  // SmallGlyphMetrics at offset 4: height=1, width=2, bearingX=0, bearingY=1, advance=2
  ebdt.push(b'\x01')
  ebdt.push(b'\x02')
  ebdt.push(b'\x00')
  ebdt.push(b'\x01')
  ebdt.push(b'\x02')
  ebdt.push(b'\xC0') // 1-bit row data
  (Bytes::from_array(eblc[:]), Bytes::from_array(ebdt[:]))
}

///|
fn make_sbix_with_dupe() -> (Bytes, Bytes) {
  let maxp : Array[Byte] = []
  push_u32_be(maxp, 0x0001_0000)
  push_u16_be(maxp, 4) // numGlyphs = 4 (0=png, 1=dupe->0, 2=cycle->3, 3=cycle->2)
  // Minimal 24-byte fake PNG payload with width=12, height=14 in IHDR bytes 16..24
  let png : Array[Byte] = [
    b'\x89', b'\x50', b'\x4E', b'\x47', b'\x0D', b'\x0A', b'\x1A', b'\x0A', b'\x00',
    b'\x00', b'\x00', b'\x0D', b'\x49', b'\x48', b'\x44', b'\x52',
  ]
  push_u32_be(png, 12)
  push_u32_be(png, 14)
  let g0_len = 8 + png.length()
  let g1_len = 8 + 2
  let g2_len = 8 + 2
  let g3_len = 8 + 2
  let off0 = 4 + (4 + 1) * 4
  let off1 = off0 + g0_len
  let off2 = off1 + g1_len
  let off3 = off2 + g2_len
  let off4 = off3 + g3_len
  let sbix : Array[Byte] = []
  push_u16_be(sbix, 1) // version
  push_u16_be(sbix, 1) // flags
  push_u32_be(sbix, 1) // numStrikes
  push_u32_be(sbix, 12) // strikeOffsets[0]
  // Strike header at offset 12
  push_u16_be(sbix, 32) // ppem
  push_u16_be(sbix, 72) // resolution
  push_u32_be(sbix, off0)
  push_u32_be(sbix, off1)
  push_u32_be(sbix, off2)
  push_u32_be(sbix, off3)
  push_u32_be(sbix, off4)
  // gid 0: "png " with origin (3, -5)
  push_u16_be(sbix, 3)
  push_u16_be(sbix, 0xFFFB)
  push_tag(sbix, "png ")
  for b in png {
    sbix.push(b)
  }
  // gid 1: "dupe" -> 0
  push_u16_be(sbix, 99)
  push_u16_be(sbix, 99)
  push_tag(sbix, "dupe")
  push_u16_be(sbix, 0)
  // gid 2: "dupe" -> 3 (cycle)
  push_u16_be(sbix, 0)
  push_u16_be(sbix, 0)
  push_tag(sbix, "dupe")
  push_u16_be(sbix, 3)
  // gid 3: "dupe" -> 2 (cycle)
  push_u16_be(sbix, 0)
  push_u16_be(sbix, 0)
  push_tag(sbix, "dupe")
  push_u16_be(sbix, 2)
  (Bytes::from_array(maxp[:]), Bytes::from_array(sbix[:]))
}

///|
test "harfbuzz TTC table offsets are file-relative (not dir_offset + table_offset)" {
  let ttc = build_two_face_ttc([("head", make_head(1000))], 0x0001_0000, [
    ("head", make_head(2048)),
  ])
  let blob = @blob.Blob::from_bytes(ttc)
  let f0_meta = @fonts.inspect_ttc_face(ttc[:], 0)
  let f1_meta = @fonts.inspect_ttc_face(ttc[:], 1)
  let parsed0 = @sfnt.Sfnt::parse_at(blob, f0_meta.dir_offset)
  let parsed1 = @sfnt.Sfnt::parse_at(blob, f1_meta.dir_offset)
  guard parsed0 is Ok(s0) && parsed1 is Ok(s1) else {
    fail("expected Sfnt::parse_at to succeed")
  }
  let head_tag = @common.Tag::from_chars('h', 'e', 'a', 'd')
  guard s0.table(head_tag) is Ok(h0) && s1.table(head_tag) is Ok(h1) else {
    fail("expected head table")
  }
  let v0 = h0.as_view()
  let v1 = h1.as_view()
  assert_eq((v0[18].to_int() << 8) | v0[19].to_int(), 1000)
  assert_eq((v1[18].to_int() << 8) | v1[19].to_int(), 2048)
  // Non-TTC base==0 remains identical.
  let single = build_single_sfnt(0x0001_0000, [("head", make_head(1024))])
  guard @sfnt.Sfnt::parse(@blob.Blob::from_bytes(single)) is Ok(ss) else {
    fail("expected single parse")
  }
  guard ss.table(head_tag) is Ok(hs) else { fail("expected single head") }
  let vs = hs.as_view()
  assert_eq((vs[18].to_int() << 8) | vs[19].to_int(), 1024)
}

///|
test "moon_skrifa avar reads axisCount at offset 6" {
  let font_bytes = build_single_sfnt(0x0001_0000, [
    ("avar", make_minimal_avar_1_axis()),
    ("fvar", make_fvar_wght(100, 400, 900)),
  ])
  guard @moon_skrifa.FontRef::from_bytes(font_bytes) is Some(font) else {
    fail("expected FontRef")
  }
  let axes = font.axes()
  assert_eq(axes.len(), 1)
  // Default value 400 maps to normalized 0.0, which avar remaps to +0.5 (8192 in F2Dot14).
  let loc = axes.location([@moon_skrifa.Setting::from_str("wght", 400.0)])
  assert_eq(loc.coords()[0], 8192)
}

///|
test "moon_skrifa EBLC uses relative index subtable offset" {
  let (eblc, ebdt) = make_eblc_ebdt_relative()
  let font_bytes = build_single_sfnt(0x0001_0000, [
    ("EBLC", eblc),
    ("EBDT", ebdt),
  ])
  guard @moon_skrifa.FontRef::from_bytes(font_bytes) is Some(font) else {
    fail("expected FontRef")
  }
  let strikes = font.bitmap_strikes()
  assert_eq(strikes.len(), 1)
  guard strikes.get(0) is Some(strike) else { fail("expected strike 0") }
  guard strike.get(@moon_skrifa.GlyphId::GlyphId(1)) is Some(glyph) else {
    fail("expected glyph 1 from EBLC/EBDT")
  }
  assert_eq(glyph.width(), Some(2))
  assert_eq(glyph.height(), Some(1))
  assert_eq(glyph.data().length(), 1)
}

///|
test "moon_skrifa sbix follows dupe redirection and guards cycles" {
  let (maxp, sbix) = make_sbix_with_dupe()
  let font_bytes = build_single_sfnt(0x0001_0000, [
    ("maxp", maxp),
    ("sbix", sbix),
  ])
  guard @moon_skrifa.FontRef::from_bytes(font_bytes) is Some(font) else {
    fail("expected FontRef")
  }
  let strikes = font.bitmap_strikes()
  guard strikes.get(0) is Some(strike) else { fail("expected strike 0") }
  guard strike.get(@moon_skrifa.GlyphId::GlyphId(1)) is Some(glyph) else {
    fail("expected dupe glyph 1 to redirect to glyph 0")
  }
  assert_eq(glyph.width(), Some(12))
  assert_eq(glyph.height(), Some(14))
  assert_eq(glyph.origin_x(), 3)
  assert_eq(glyph.origin_y(), -5)
  assert_true(strike.get(@moon_skrifa.GlyphId::GlyphId(2)) is None)
}

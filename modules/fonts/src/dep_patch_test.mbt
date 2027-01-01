///|
fn make_hhea(
  ascent : Int32,
  descent : Int32,
  line_gap : Int32,
  num_h_metrics : Int32,
) -> Bytes {
  let buf : Array[Byte] = []
  push_u32_be(buf, 0x0001_0000) // major/minor
  push_u16_be(buf, ascent & 0xFFFF)
  push_u16_be(buf, descent & 0xFFFF)
  push_u16_be(buf, line_gap & 0xFFFF)
  push_zeros(buf, 24)
  push_u16_be(buf, num_h_metrics)
  Bytes::from_array(buf[:])
}

///|
fn make_hmtx(advances : Array[Int32]) -> Bytes {
  let buf : Array[Byte] = []
  for adv in advances {
    push_u16_be(buf, adv)
    push_u16_be(buf, 0) // lsb
  }
  Bytes::from_array(buf[:])
}

///|
fn make_cmap_format4(start_cp : Int32, end_cp : Int32, delta : Int32) -> Bytes {
  let sub : Array[Byte] = []
  push_u16_be(sub, 4) // format
  push_u16_be(sub, 32) // length
  push_u16_be(sub, 0) // language
  push_u16_be(sub, 4) // segCountX2 (2 segments: range + sentinel)
  push_u16_be(sub, 4) // searchRange
  push_u16_be(sub, 1) // entrySelector
  push_u16_be(sub, 0) // rangeShift
  // endCode
  push_u16_be(sub, end_cp)
  push_u16_be(sub, 0xFFFF)
  // reservedPad
  push_u16_be(sub, 0)
  // startCode
  push_u16_be(sub, start_cp)
  push_u16_be(sub, 0xFFFF)
  // idDelta
  push_u16_be(sub, delta & 0xFFFF)
  push_u16_be(sub, 1)
  // idRangeOffset
  push_u16_be(sub, 0)
  push_u16_be(sub, 0)
  let buf : Array[Byte] = []
  push_u16_be(buf, 0) // version
  push_u16_be(buf, 1) // numTables
  push_u16_be(buf, 3) // platformID (Windows)
  push_u16_be(buf, 1) // encodingID (Unicode BMP)
  push_u32_be(buf, 12) // subtable offset
  for b in sub {
    buf.push(b)
  }
  Bytes::from_array(buf[:])
}

///|
fn make_cmap_format12(
  start_cp : Int32,
  end_cp : Int32,
  start_gid : Int32,
) -> Bytes {
  let buf : Array[Byte] = []
  push_u16_be(buf, 0) // version
  push_u16_be(buf, 1) // numTables
  push_u16_be(buf, 3) // platformID (Windows)
  push_u16_be(buf, 10) // encodingID (Unicode full repertoire)
  push_u32_be(buf, 12) // subtable offset
  // format 12 header (16 bytes) + 1 group (12 bytes) = 28 bytes
  push_u16_be(buf, 12)
  push_u16_be(buf, 0)
  push_u32_be(buf, 28)
  push_u32_be(buf, 0) // language
  push_u32_be(buf, 1) // numGroups
  push_u32_be(buf, start_cp)
  push_u32_be(buf, end_cp)
  push_u32_be(buf, start_gid)
  Bytes::from_array(buf[:])
}

///|
test "pure MoonBit SHA-256 matches FIPS 180-4 vectors" {
  assert_eq(
    @fonts.sha256_hex(b""[:]),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )
  assert_eq(
    @fonts.sha256_hex(b"abc"[:]),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
  assert_eq(
    @fonts.sha256_hex(
      b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"[:],
    ),
    "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
  )
  assert_eq(
    @fonts.sha256_hex(
      b"abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"[:],
    ),
    "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1",
  )
}

///|
test "FontFaceMetrics extracts head, hhea, hmtx, and cmap format 4 and 12 from SFNT" {
  // Format 4: 'A' (65) -> gid 1, 'B' (66) -> gid 2, 'C' (67) -> gid 3
  let ttf4 = build_single_sfnt(0x0001_0000, [
    ("OS/2", make_os2(4, 700, 5, 0, 0x0001)),
    ("cmap", make_cmap_format4(65, 67, -64)),
    ("head", make_head(1000)),
    ("hhea", make_hhea(820, -180, 50, 3)),
    ("hmtx", make_hmtx([500, 600, 650])),
    ("name", make_name("Metric Sans", "Bold Italic")),
  ])
  let m4 = @fonts.FontFaceMetrics::from_sfnt(
    ttf4[:],
    face_id=41UL,
    version=2UL,
    scripts=["Latn"],
  )
  assert_eq(m4.family, "Metric Sans")
  assert_eq(m4.weight, 700)
  assert_true(m4.italic)
  assert_eq(m4.units_per_em, 1000)
  assert_eq(m4.ascent, 820)
  assert_eq(m4.descent, 180)
  assert_eq(m4.line_gap, 50)
  assert_eq(m4.glyph_metrics(65U), Some({ glyph_id: 1U, advance_units: 600, }))
  assert_eq(m4.glyph_metrics(66U), Some({ glyph_id: 2U, advance_units: 650, }))
  // gid 3 clamps to last horizontal metric (650).
  assert_eq(m4.glyph_metrics(67U), Some({ glyph_id: 3U, advance_units: 650, }))
  assert_eq(m4.glyph_metrics(68U), None)

  // Format 12: U+1F600..U+1F601 -> gid 1..2 inside a TTC face 1.
  let ttc = build_two_face_ttc(
    [("head", make_head(1000)), ("name", make_name("Face Zero", "Regular"))],
    0x0001_0000,
    [
      ("cmap", make_cmap_format12(0x1F600, 0x1F601, 1)),
      ("head", make_head(2048)),
      ("hhea", make_hhea(1600, -400, 0, 2)),
      ("hmtx", make_hmtx([1024, 1800])),
      ("name", make_name("Emoji Face", "Regular")),
    ],
  )
  let m12 = @fonts.FontFaceMetrics::from_sfnt(
    ttc[:],
    face_index=1,
    face_id=42UL,
    version=1UL,
    glyph_id_salt=100U,
  )
  assert_eq(m12.family, "Emoji Face")
  assert_eq(m12.units_per_em, 2048)
  assert_eq(
    m12.glyph_metrics(0x1F600U),
    Some({ glyph_id: 101U, advance_units: 1800, }),
  )
}

///|
test "LayoutFontEnv dependency validation handles swaps, fallback, language, and unrelated fonts" {
  let primary = @fonts.FontFaceMetrics::new(
    face_id=1UL,
    version=1UL,
    family="Alpha",
    glyph_map=@fonts.glyph_range_map(0x41U, 0x7AU, 600),
  )
  let env = @fonts.LayoutFontEnv::new(
    primary_family="Alpha",
    fallback_families=["FallbackCJK"],
    language="en-US",
    faces=[primary],
  )
  let used : ReadOnlyArray[@fonts.FontFaceRef] = [
    { face_id: 1UL, version: 1UL, },
  ]
  let missed : ReadOnlyArray[UInt32] = [0x4E2DU]
  assert_true(env.dependency_still_valid(used, missed, ""))

  // Adding an unrelated font (not in chain, even covering missed codepoint) keeps cache valid.
  let unrelated = @fonts.FontFaceMetrics::new(
    face_id=99UL,
    version=1UL,
    family="UnusedComic",
    glyph_map=@fonts.glyph_range_map(0x4E2DU, 0x4E2DU, 1000),
  )
  let env_unrelated = env.with_face(unrelated)
  assert_true(env_unrelated.dependency_still_valid(used, missed, ""))

  // Disjoint same-family subset face does not falsely invalidate.
  let alpha_cyr = @fonts.FontFaceMetrics::new(
    face_id=5UL,
    version=1UL,
    family="Alpha",
    glyph_map=@fonts.glyph_range_map(0x0410U, 0x042FU, 600),
  )
  assert_true(env.with_face(alpha_cyr).dependency_still_valid(used, missed, ""))

  // Swapping to same-width, different-glyph version invalidates.
  let same_width_diff_glyph = @fonts.FontFaceMetrics::new(
    face_id=1UL,
    version=2UL,
    family="Alpha",
    glyph_map=@fonts.glyph_range_map(0x41U, 0x7AU, 600),
    glyph_id_salt=500U,
  )
  assert_false(
    env
    .with_face(same_width_diff_glyph)
    .dependency_still_valid(used, missed, ""),
  )

  // Completing fallback font covering previously missed codepoint invalidates.
  let fallback = @fonts.FontFaceMetrics::new(
    face_id=2UL,
    version=1UL,
    family="FallbackCJK",
    glyph_map=@fonts.glyph_range_map(0x4E2DU, 0x4E2DU, 1000),
  )
  assert_false(env.with_face(fallback).dependency_still_valid(used, missed, ""))

  // Primary family swap invalidates inheriting paragraphs.
  let beta = @fonts.FontFaceMetrics::new(
    face_id=3UL,
    version=1UL,
    family="Beta",
    glyph_map=@fonts.glyph_range_map(0x41U, 0x7AU, 550),
  )
  assert_false(
    env
    .with_face(beta)
    .with_primary_family("Beta")
    .dependency_still_valid(used, [], ""),
  )

  // Language-specific face added for ja-JP leaves en-US valid, invalidates when lang becomes ja-JP.
  let alpha_ja = @fonts.FontFaceMetrics::new(
    face_id=4UL,
    version=1UL,
    family="Alpha",
    languages=["ja-JP"],
    glyph_map=@fonts.glyph_range_map(0x41U, 0x7AU, 600),
    glyph_id_salt=900U,
  )
  let env_with_ja = env.with_face(alpha_ja)
  assert_true(env_with_ja.dependency_still_valid(used, [], ""))
  assert_false(
    env_with_ja
    .with_language("ja-JP")
    .dependency_still_valid(used, [], "", expected_language="en-US"),
  )
  assert_false(
    env_with_ja.with_language("ja-JP").dependency_still_valid(used, [], ""),
  )
}

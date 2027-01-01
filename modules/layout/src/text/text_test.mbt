///|
fn make_test_env(
  language~ : String = "en-US",
  extra_faces~ : ReadOnlyArray[@fonts.FontFaceMetrics] = [],
  fallbacks~ : ReadOnlyArray[String] = ["CjkFallback"],
) -> @fonts.LayoutFontEnv {
  let latin_map = @fonts.glyph_range_map(0x20U, 0x7EU, 500)
  let lat_ext = @fonts.glyph_range_map(
    0x00C0U,
    0x024FU,
    500,
    glyph_id_base=200U,
  )
  for cp, gm in lat_ext {
    latin_map[cp] = gm
  }
  let cyr = @fonts.glyph_range_map(0x0400U, 0x04FFU, 500, glyph_id_base=500U)
  for cp, gm in cyr {
    latin_map[cp] = gm
  }
  let heb = @fonts.glyph_range_map(0x0590U, 0x05FFU, 500, glyph_id_base=800U)
  for cp, gm in heb {
    latin_map[cp] = gm
  }
  let arab = @fonts.glyph_range_map(0x0600U, 0x06FFU, 500, glyph_id_base=1000U)
  for cp, gm in arab {
    latin_map[cp] = gm
  }
  let primary = @fonts.FontFaceMetrics::new(
    face_id=10UL,
    version=1UL,
    family="PrimarySans",
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    scripts=["Latn", "Cyrl", "Hebr", "Arab"],
    glyph_map=latin_map,
  )
  let faces : Array[@fonts.FontFaceMetrics] = [primary]
  for f in extra_faces {
    faces.push(f)
  }
  @fonts.LayoutFontEnv::new(
    primary_family="PrimarySans",
    fallback_families=fallbacks,
    language~,
    faces=ReadOnlyArray::from_array(faces),
  )
}

///|
fn make_cjk_face(
  face_id~ : UInt64 = 20UL,
  version~ : UInt64 = 1UL,
  family~ : String = "CjkFallback",
  glyph_id_salt~ : UInt32 = 0U,
) -> @fonts.FontFaceMetrics {
  let map = @fonts.glyph_range_map(0x3000U, 0x30FFU, 1000, glyph_id_base=1U)
  let ideographs = @fonts.glyph_range_map(
    0x4E00U,
    0x4E50U,
    1000,
    glyph_id_base=500U,
  )
  for cp, gm in ideographs {
    map[cp] = gm
  }
  // Common test ideographs: 你(4F60) 好(597D) 世(4E16) 界(754C) 中(4E2D) 文(6587)
  map[0x4F60U] = { glyph_id: 900U, advance_units: 1000, }
  map[0x597DU] = { glyph_id: 901U, advance_units: 1000, }
  map[0x754CU] = { glyph_id: 902U, advance_units: 1000, }
  map[0x6587U] = { glyph_id: 903U, advance_units: 1000, }
  @fonts.FontFaceMetrics::new(
    face_id~,
    version~,
    family~,
    units_per_em=1000,
    ascent=880,
    descent=120,
    line_gap=0,
    scripts=["Hani", "Hira", "Kana"],
    glyph_map=map,
    glyph_id_salt~,
  )
}

///|
test "UAX #24 script classification and paired-bracket inheritance" {
  // "(" and ")" around Hebrew inherit Hebrew; combining mark inherits Arabic.
  let text = "(שלום) مرحبا\u064E!"
  let chars = @text.decode_utf16_chars(text)
  let cps : Array[UInt32] = chars.map(c => c.codepoint)
  let scripts = @text.resolve_scripts(cps[:])
  assert_eq(scripts[0], Hebrew) // '(' backfilled from Hebrew
  assert_eq(scripts[1], Hebrew) // 'ש'
  assert_eq(scripts[5], Hebrew) // ')' inherits Hebrew from opener
  assert_eq(scripts[6], Hebrew) // ' ' inherits preceding strong Hebrew
  assert_eq(scripts[7], Arabic) // 'م'
  assert_eq(scripts[12], Arabic) // Fatha U+064E inherits Arabic
  assert_eq(scripts[13], Arabic) // '!' inherits Arabic

  let cjk = @text.decode_utf16_chars("「中文」").map(c => c.codepoint)
  let cjk_scripts = @text.resolve_scripts(cjk[:])
  assert_eq(cjk_scripts[0], Cjk)
  assert_eq(cjk_scripts[1], Cjk)
  assert_eq(cjk_scripts[3], Cjk)

  let cyr = @text.classify_script(0x0410U)
  assert_eq(cyr, Cyrillic)
}

///|
test "BiDi LTR+RTL mixed line and Parley cursor affinity round-trip" {
  let env = make_test_env()
  let style = { ..@text.TextStyle::default(), font_size_pt: 20.0, }
  // Each char has advance = 500/1000 * 20 = 10.0 pt.
  let text = "abשלום"
  let para = @text.shape_and_break_paragraph(text, style, 200.0, env)
  assert_eq(para.lines.length(), 1)
  let line = para.lines[0]
  assert_eq(line.glyphs.length(), 6)
  // Visual cluster order must be: 0('a'), 1('b'), 5('ם'), 4('ו'), 3('ל'), 2('ש').
  let clusters = line.glyphs.map(g => g.cluster)
  assert_eq(clusters, [0, 1, 5, 4, 3, 2])
  // Parley cursor affinity at BiDi boundary offset = 2:
  assert_eq(@text.cursor_x(line, { offset: 2, affinity: Trailing, }), 20.0)
  assert_eq(@text.cursor_x(line, { offset: 2, affinity: Leading, }), 60.0)
  // Interior positions agree regardless of affinity.
  assert_eq(@text.cursor_x(line, { offset: 1, affinity: Trailing, }), 10.0)
  assert_eq(@text.cursor_x(line, { offset: 1, affinity: Leading, }), 10.0)
  assert_eq(@text.cursor_x(line, { offset: 3, affinity: Trailing, }), 50.0)
  assert_eq(@text.cursor_x(line, { offset: 3, affinity: Leading, }), 50.0)
  // Hit testing both sides of the BiDi seam recovers distinct affinities and exact X.
  let hit_b_right = @text.hit_test_line(line, 18.0)
  assert_eq(hit_b_right, { offset: 2, affinity: Trailing, })
  assert_eq(@text.cursor_x(line, hit_b_right), 20.0)
  let hit_shin_right = @text.hit_test_line(line, 58.0)
  assert_eq(hit_shin_right, { offset: 2, affinity: Leading, })
  assert_eq(@text.cursor_x(line, hit_shin_right), 60.0)
  let hit_end = @text.hit_test_line(line, 22.0)
  assert_eq(hit_end, { offset: 6, affinity: Trailing, })
  assert_eq(@text.cursor_x(line, hit_end), 20.0)
}

///|
test "explicit newlines, tabs, first-line indent, and overflow breaking" {
  let env = make_test_env()
  let style = {
    ..@text.TextStyle::default(),
    font_size_pt: 10.0,
    tab_stop_pt: 30.0,
    line_height_mult: 1.0,
  }
  // Each ASCII char = 5.0 pt advance.
  let para = @text.shape_and_break_paragraph(
    "ab\tc\n\nXY\r\nABCDEFGH",
    style,
    100.0,
    env,
    first_line_indent=10.0,
  )
  assert_eq(para.lines.length(), 4)
  // Line 0: indent 10 + "ab"(10) -> x=20 -> tab advances to 30 (adv 10) -> "c"(5) at x=30.
  assert_eq(para.lines[0].glyphs[0].x, 10.0)
  assert_eq(para.lines[0].glyphs[2].advance, 10.0)
  assert_eq(para.lines[0].glyphs[3].x, 30.0)
  // Line 1: empty line between \n\n preserves line height (10.0).
  assert_eq(para.lines[1].glyphs.length(), 0)
  assert_eq(para.lines[1].height, 10.0)
  // Line 2: "XY"
  assert_eq(para.lines[2].glyphs.length(), 2)
  // Line 3: "ABCDEFGH" (8 * 5 = 40 <= 100)
  assert_eq(para.lines[3].glyphs.length(), 8)
  assert_eq(para.total_height, 40.0)

  // Overflow single word wraps strictly at character boundary without looping.
  let wrapped = @text.shape_and_break_paragraph("ABCDEFGH", style, 15.0, env)
  assert_eq(wrapped.lines.length(), 3)
  assert_eq(wrapped.lines[0].glyphs.length(), 3)
  assert_eq(wrapped.lines[1].glyphs.length(), 3)
  assert_eq(wrapped.lines[2].glyphs.length(), 2)
}

///|
test "CJK wrapping respects kinsoku punctuation and language-sensitive breaks" {
  let cjk = make_cjk_face()
  let env_zh = make_test_env(language="zh-CN", extra_faces=[cjk])
  let style = { ..@text.TextStyle::default(), font_size_pt: 10.0, }
  // Each CJK char = 10.0 pt advance. Width 25 allows 2 chars normally, but '。' cannot start line 2.
  let kinsoku = @text.shape_and_break_paragraph(
    "你好。世界", style, 25.0, env_zh,
  )
  assert_eq(kinsoku.lines.length(), 3)
  // Line 0 keeps "你" (avoids orphan '。' at start of line 1), line 1 gets "好。", line 2 gets "世界".
  assert_eq(kinsoku.lines[0].glyphs.length(), 1)
  assert_eq(kinsoku.lines[1].glyphs.length(), 2)
  assert_eq(kinsoku.lines[2].glyphs.length(), 2)

  // Language-sensitive break: French keeps ':' attached to preceding word across a space.
  let env_en = make_test_env(language="en-US", extra_faces=[cjk])
  let env_fr = make_test_env(language="fr-FR", extra_faces=[cjk])
  let en_colon = @text.shape_and_break_paragraph(
    "ab cd : e", style, 30.0, env_en,
  )
  let fr_colon = @text.shape_and_break_paragraph(
    "ab cd : e", style, 30.0, env_fr,
  )
  assert_eq(en_colon.language, "en-US")
  assert_eq(fr_colon.language, "fr-FR")
  assert_eq(en_colon.lines[0].glyphs.length(), 6) // "ab cd " then ": e"
  assert_eq(fr_colon.lines[0].glyphs.length(), 3) // "ab " then "cd : e"

  // Japanese keeps Katakana runs grouped while general CJK breaks between them.
  let env_ja = make_test_env(language="ja-JP", extra_faces=[cjk])
  let zh_kata = @text.shape_and_break_paragraph(
    "abカタカナ", style, 35.0, env_zh,
  )
  let ja_kata = @text.shape_and_break_paragraph(
    "abカタカナ", style, 35.0, env_ja,
  )
  // "ab"(10) + "カタ"(20) = 30 <= 35; "カ"(10) overflows.
  // zh breaks between 'タ' and 'カ' (len 4); ja breaks before 'カ' at Latin/Katakana edge (len 2).
  assert_eq(zh_kata.lines[0].glyphs.length(), 4)
  assert_eq(ja_kata.lines[0].glyphs.length(), 2)
}

///|
test "primary swap, fallback completion, same-width diff-glyph, and unrelated font stability" {
  let base_env = make_test_env()
  let style = { ..@text.TextStyle::default(), font_size_pt: 12.0, }
  let mixed_text = "Hi中文"
  let p0 = @text.shape_and_break_paragraph(mixed_text, style, 200.0, base_env)
  assert_eq(p0.used_faces, [{ face_id: 10UL, version: 1UL, }])
  assert_eq(p0.missed_codepoints, [0x4E2DU, 0x6587U])
  assert_true(
    base_env.dependency_still_valid(p0.used_faces, p0.missed_codepoints, ""),
  )

  // Unrelated font does not invalidate cached paragraph.
  let unrelated = @fonts.FontFaceMetrics::new(
    face_id=99UL,
    version=1UL,
    family="DecorativeUnused",
    glyph_map=@fonts.glyph_range_map(0x4E2DU, 0x6587U, 1000),
  )
  let env_unrelated = base_env.with_face(unrelated)
  assert_true(
    env_unrelated.dependency_still_valid(
      p0.used_faces,
      p0.missed_codepoints,
      "",
    ),
  )

  // Completing fallback font invalidates and fills previously missed codepoints.
  let env_cjk = base_env.with_face(make_cjk_face())
  assert_false(
    env_cjk.dependency_still_valid(p0.used_faces, p0.missed_codepoints, ""),
  )
  let p1 = @text.shape_and_break_paragraph(mixed_text, style, 200.0, env_cjk)
  assert_eq(p1.missed_codepoints, [])
  assert_eq(p1.used_faces.length(), 2)

  // Same-width, different-glyph primary font swap invalidates and changes glyph_id.
  let same_width_primary = @fonts.FontFaceMetrics::new(
    face_id=10UL,
    version=2UL,
    family="PrimarySans",
    units_per_em=1000,
    ascent=800,
    descent=200,
    glyph_map=@fonts.glyph_range_map(0x20U, 0x7EU, 500),
    glyph_id_salt=777U,
  )
  let env_swapped = env_cjk.with_face(same_width_primary)
  assert_false(
    env_swapped.dependency_still_valid(p1.used_faces, p1.missed_codepoints, ""),
  )
  let p2 = @text.shape_and_break_paragraph(
    mixed_text, style, 200.0, env_swapped,
  )
  assert_eq(p2.lines[0].width, p1.lines[0].width)
  assert_true(p2.lines[0].glyphs[0].glyph_id != p1.lines[0].glyphs[0].glyph_id)
  assert_eq(
    p2.lines[0].glyphs[0].glyph_id,
    p1.lines[0].glyphs[0].glyph_id + 777U,
  )

  // Changing primary family invalidates inheriting paragraphs.
  let alt_primary = @fonts.FontFaceMetrics::new(
    face_id=30UL,
    version=1UL,
    family="AltSans",
    glyph_map=@fonts.glyph_range_map(0x20U, 0x7EU, 600),
  )
  let env_alt = env_swapped
    .with_face(alt_primary)
    .with_primary_family("AltSans")
  assert_false(
    env_alt.dependency_still_valid(p2.used_faces, p2.missed_codepoints, ""),
  )

  // Compat mode and shaping flags are preserved and validated.
  let env_compat = env_cjk.with_compat_mode("word2013").with_shaping_flags(3U)
  let p3 = @text.shape_and_break_paragraph(mixed_text, style, 200.0, env_compat)
  assert_eq(p3.compat_mode, "word2013")
  assert_eq(p3.shaping_flags, 3U)
  assert_false(
    env_cjk.dependency_still_valid(
      p3.used_faces,
      p3.missed_codepoints,
      "",
      expected_compat_mode=p3.compat_mode,
      expected_shaping_flags=p3.shaping_flags,
    ),
  )
}

///|
test "RTL base paragraph keeps embedded digits left-to-right and validates inputs" {
  let env = make_test_env()
  let rtl_style = {
    ..@text.TextStyle::default(),
    font_size_pt: 20.0,
    base_direction: Rtl,
  }
  // "אב 12": RTL 'א'(0) 'ב'(1) ' '(2) + EN '1'(3) '2'(4) -> visual order [3,4,2,1,0].
  let para = @text.shape_and_break_paragraph("אב 12", rtl_style, 200.0, env)
  assert_eq(para.lines.length(), 1)
  assert_eq(para.lines[0].glyphs.map(g => g.cluster), [3, 4, 2, 1, 0])

  let bad_size = try {
    ignore(
      @text.shape_and_break_paragraph(
        "ok",
        { ..rtl_style, font_size_pt: 0.0, },
        100.0,
        env,
      ),
    )
    false
  } catch {
    _ => true
  }
  assert_true(bad_size)
}

///|
/// Additional edge-case tests for P0-06 fail-closed Unicode font coverage:
/// `.notdef` in embedded SFNT, unmapped glyph IDs, legacy `glyph_range_map`
/// synthetic faces, and UTF-16BE PDF `/Title` metadata.

///|
fn mk_glyph_page(
  face_id : UInt64,
  glyphs : ReadOnlyArray[@scene.GlyphPos],
) -> @vectorpdf.VectorPdfPageInput {
  {
    page_width_pt: 612.0,
    page_height_pt: 792.0,
    scene_nodes: [
      vnode(
        1UL,
        { x: 72.0, y: 72.0, w: 300.0, h: 20.0, },
        @scene.Glyphs(
          face_id~,
          face_ver=1UL,
          font_size=12.0,
          color=@scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
          integer_snap=false,
          glyphs~,
        ),
      ),
    ],
    text_runs: [],
    font_glyph_unicode: None,
    images: [],
  }
}

///|
fn unique_codepoints(text : String) -> Array[Int32] {
  let cps : Array[Int32] = []
  let seen : Map[Int32, Bool] = Map([])
  for ch in text {
    let cp = ch.to_int()
    if !seen.contains(cp) {
      seen[cp] = true
      cps.push(cp)
    }
  }
  cps
}

///|
fn make_synthetic_glyphs(
  face : @fonts.FontFaceMetrics,
  text : String,
) -> ReadOnlyArray[@scene.GlyphPos] {
  let out : Array[@scene.GlyphPos] = []
  let mut x = 72.0
  for ch in text {
    let cp = ch.to_int().reinterpret_as_uint()
    let gid = match face.glyph_metrics(cp) {
      Some(gm) => gm.glyph_id
      None => 0U
    }
    out.push({ glyph_id: gid, x, y: 84.0, })
    x += 6.0
  }
  ReadOnlyArray::from_array(out)
}

///|
fn build_unicode_test_ttf(cps : Array[Int32]) -> Bytes {
  let sorted = cps.copy()
  sorted.sort()
  let n = sorted.length()
  let head : Array[Byte] = Array::make(54, b'\x00')
  head[1] = b'\x01'
  head[18] = b'\x03'
  head[19] = b'\xE8' // upem = 1000
  head[40] = b'\x03'
  head[41] = b'\xE8'
  head[42] = b'\x03'
  head[43] = b'\x20'
  let hhea : Array[Byte] = Array::make(36, b'\x00')
  hhea[1] = b'\x01'
  hhea[4] = b'\x03'
  hhea[5] = b'\x20'
  hhea[6] = b'\xFF'
  hhea[7] = b'\x38'
  hhea[34] = (((n + 1) >> 8) & 0xFF).to_byte()
  hhea[35] = ((n + 1) & 0xFF).to_byte()
  let hmtx : Array[Byte] = []
  for _ in 0..<(n + 1) {
    t_u16(hmtx, 500)
    t_u16(hmtx, 0)
  }
  let os2 : Array[Byte] = Array::make(96, b'\x00')
  os2[1] = b'\x04'
  os2[4] = b'\x01'
  os2[5] = b'\x90'
  os2[63] = b'\x40'
  let post : Array[Byte] = Array::make(32, b'\x00')
  post[1] = b'\x03'
  let seg_count = n + 1
  let cmap : Array[Byte] = []
  t_u16(cmap, 0)
  t_u16(cmap, 1)
  t_u16(cmap, 3)
  t_u16(cmap, 1)
  t_u32(cmap, 12U)
  t_u16(cmap, 4)
  t_u16(cmap, 16 + seg_count * 8)
  t_u16(cmap, 0)
  t_u16(cmap, seg_count * 2)
  t_u16(cmap, 2)
  t_u16(cmap, 0)
  t_u16(cmap, seg_count * 2 - 2)
  for cp in sorted {
    t_u16(cmap, cp)
  }
  t_u16(cmap, 0xFFFF)
  t_u16(cmap, 0)
  for cp in sorted {
    t_u16(cmap, cp)
  }
  t_u16(cmap, 0xFFFF)
  for i in 0..<n {
    t_u16(cmap, (i + 1 - sorted[i]) & 0xFFFF)
  }
  t_u16(cmap, 1)
  for _ in 0..<seg_count {
    t_u16(cmap, 0)
  }
  let tables : Array[(String, Array[Byte])] = [
    ("OS/2", os2),
    ("cmap", cmap),
    ("head", head),
    ("hhea", hhea),
    ("hmtx", hmtx),
    ("post", post),
  ]
  let out : Array[Byte] = []
  t_u32(out, 0x0001_0000U)
  t_u16(out, tables.length())
  t_u16(out, 64)
  t_u16(out, 2)
  t_u16(out, tables.length() * 16 - 64)
  let mut cursor = 12 + tables.length() * 16
  for pair in tables {
    t_tag(out, pair.0)
    t_u32(out, 0U)
    t_u32(out, cursor.reinterpret_as_uint())
    t_u32(out, pair.1.length().reinterpret_as_uint())
    cursor += pair.1.length() + (4 - pair.1.length() % 4) % 4
  }
  for pair in tables {
    for b in pair.1 {
      out.push(b)
    }
    for _ in 0..<((4 - pair.1.length() % 4) % 4) {
      out.push(b'\x00')
    }
  }
  Bytes::from_array(out[:])
}

///|
test "embedded SFNT fails closed on .notdef and records substitution under lossy_fallback" {
  let ttf = build_test_ttf(0x0000)
  let metrics = @fonts.FontFaceMetrics::from_sfnt(
    ttf[:],
    face_id=77UL,
    version=1UL,
    family_override="TestSans",
  )
  let font_env = @fonts.LayoutFontEnv::new(primary_family="TestSans", faces=[
    metrics,
  ])
  let progs : ReadOnlyArray[@vectorpdf.VectorPdfFontProgram] = [
    { face_id: 77UL, sfnt_bytes: ttf, face_index: 0, },
  ]
  // DrawOp::Glyphs containing .notdef (gid=0)
  let notdef_page : @vectorpdf.VectorPdfPageInput = {
    page_width_pt: 612.0,
    page_height_pt: 792.0,
    scene_nodes: [
      vnode(
        1UL,
        { x: 72.0, y: 72.0, w: 120.0, h: 20.0, },
        @scene.Glyphs(
          face_id=77UL,
          face_ver=1UL,
          font_size=12.0,
          color=@scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
          integer_snap=false,
          glyphs=[
            { glyph_id: 1U, x: 72.0, y: 84.0, },
            { glyph_id: 0U, x: 79.0, y: 84.0, },
          ],
        ),
      ),
    ],
    text_runs: [],
    font_glyph_unicode: None,
    images: [],
  }
  try
    @vectorpdf.export_vector_pdf(
      [notdef_page],
      options={
        ..@vectorpdf.VectorPdfOptions::default(),
        embed_font_requested: true,
      },
      font_env=Some(font_env),
      font_programs=progs,
    )
  catch {
    @base.UnsupportedConstruct(reason~) =>
      assert_true(reason.contains("missing_font_coverage_for_unicode"))
    other => fail("expected UnsupportedConstruct, got \{Repr(other)}")
  } noraise {
    _ => fail("expected embedded SFNT .notdef to fail closed by default")
  }
  let notdef_lossy = @vectorpdf.export_vector_pdf(
    [notdef_page],
    options={
      ..@vectorpdf.VectorPdfOptions::default(),
      compress_streams: false,
      embed_font_requested: true,
      lossy_fallback: true,
    },
    font_env=Some(font_env),
    font_programs=progs,
  )
  assert_eq(notdef_lossy.metrics.substituted_glyph_count, 1)
  assert_true(bytes_to_ascii(notdef_lossy.pdf_bytes).contains("<0000> <003F>"))
  // VectorTextRun with uncovered CJK on embedded SFNT records exact missing codepoint.
  let run_page : @vectorpdf.VectorPdfPageInput = {
    page_width_pt: 612.0,
    page_height_pt: 792.0,
    scene_nodes: [],
    text_runs: [
      {
        face_id: 77UL,
        font_size: 12.0,
        x: 72.0,
        y: 84.0,
        text: "Hi 中",
        color: @scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
      },
    ],
    font_glyph_unicode: None,
    images: [],
  }
  try
    @vectorpdf.export_vector_pdf(
      [run_page],
      options={
        ..@vectorpdf.VectorPdfOptions::default(),
        embed_font_requested: true,
      },
      font_env=Some(font_env),
      font_programs=progs,
    )
  catch {
    @base.UnsupportedConstruct(reason~) => {
      assert_true(reason.contains("missing_font_coverage_for_unicode"))
      assert_true(reason.contains("U+4E2D"))
    }
    other => fail("expected UnsupportedConstruct, got \{Repr(other)}")
  } noraise {
    _ => fail("expected uncovered CJK in embedded VectorTextRun to fail closed")
  }
  let run_lossy = @vectorpdf.export_vector_pdf(
    [run_page],
    options={
      ..@vectorpdf.VectorPdfOptions::default(),
      compress_streams: false,
      embed_font_requested: true,
      lossy_fallback: true,
    },
    font_env=Some(font_env),
    font_programs=progs,
  )
  assert_eq(run_lossy.metrics.substituted_glyph_count, 1)
  assert_eq(run_lossy.metrics.missing_codepoints, [0x4E2D])
}

///|
test "legacy glyph_range_map synthetic face, unmapped glyph ID, and Unicode PDF Title" {
  // Legacy synthetic face using glyph_range_map(0x20U, 0x7EU, 500, glyph_id_base=1U) + covers_unmapped=true.
  let legacy_face = @fonts.FontFaceMetrics::new(
    face_id=2UL,
    version=1UL,
    family="Helvetica",
    glyph_map=@fonts.glyph_range_map(0x20U, 0x7EU, 500, glyph_id_base=1U),
    default_advance_units=Some(500),
    covers_unmapped=true,
  )
  let legacy_env = @fonts.LayoutFontEnv::new(primary_family="Helvetica", faces=[
    legacy_face,
  ])
  let legacy_page : @vectorpdf.VectorPdfPageInput = {
    page_width_pt: 612.0,
    page_height_pt: 792.0,
    scene_nodes: [
      vnode(
        1UL,
        { x: 72.0, y: 72.0, w: 200.0, h: 20.0, },
        @scene.Glyphs(
          face_id=2UL,
          face_ver=1UL,
          font_size=12.0,
          color=@scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
          integer_snap=false,
          glyphs=make_synthetic_glyphs(legacy_face, "Café — 5€"),
        ),
      ),
    ],
    text_runs: [],
    font_glyph_unicode: None,
    images: [],
  }
  let out = @vectorpdf.export_vector_pdf(
    [legacy_page],
    options={
      ..@vectorpdf.VectorPdfOptions::default(),
      title: Some("中文报告 café Ω"),
      compress_streams: false,
    },
    font_env=Some(legacy_env),
  )
  assert_eq(out.metrics.substituted_glyph_count, 0)
  let raw = bytes_to_ascii(out.pdf_bytes)
  assert_true(raw.contains("<E9> <00E9>"))
  assert_true(raw.contains("<97> <2014>"))
  assert_true(raw.contains("<80> <20AC>"))
  // Unicode /Title uses UTF-16BE with BOM (<FEFF...>), never `?` lossy corruption.
  assert_true(raw.contains("/Title <FEFF4E2D6587"))
  // Unmapped glyph ID with no font_env and no font_glyph_unicode fails closed.
  let unmapped_page : @vectorpdf.VectorPdfPageInput = {
    page_width_pt: 612.0,
    page_height_pt: 792.0,
    scene_nodes: [
      vnode(
        1UL,
        { x: 72.0, y: 72.0, w: 80.0, h: 20.0, },
        @scene.Glyphs(
          face_id=9UL,
          face_ver=1UL,
          font_size=12.0,
          color=@scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
          integer_snap=false,
          glyphs=[{ glyph_id: 999U, x: 72.0, y: 84.0, }],
        ),
      ),
    ],
    text_runs: [],
    font_glyph_unicode: None,
    images: [],
  }
  try @vectorpdf.export_vector_pdf([unmapped_page]) catch {
    @base.UnsupportedConstruct(reason~) =>
      assert_true(reason.contains("missing_font_coverage_for_unicode"))
    other => fail("expected UnsupportedConstruct, got \{Repr(other)}")
  } noraise {
    _ => fail("expected unmapped glyph ID to fail closed")
  }
}

///|
test "P0-A: explicit embed_font_requested=false fails closed on CJK even with covering SFNT unless lossy_fallback=true" {
  let cjk_text = "Hello 中文测试 café Ω"
  let uni_ttf = build_unicode_test_ttf(unique_codepoints(cjk_text))
  let sfnt_face = @fonts.FontFaceMetrics::from_sfnt(
    uni_ttf[:],
    face_id=89UL,
    version=1UL,
    family_override="UniSans",
  )
  let sfnt_env = @fonts.LayoutFontEnv::new(primary_family="UniSans", faces=[
    sfnt_face,
  ])
  let sfnt_prog : ReadOnlyArray[@vectorpdf.VectorPdfFontProgram] = [
    { face_id: 89UL, sfnt_bytes: uni_ttf, face_index: 0, },
  ]
  let glyph_page = mk_glyph_page(
    89UL,
    make_synthetic_glyphs(sfnt_face, cjk_text),
  )
  let run_page : @vectorpdf.VectorPdfPageInput = {
    page_width_pt: 612.0,
    page_height_pt: 792.0,
    scene_nodes: [],
    text_runs: [
      {
        face_id: 89UL,
        font_size: 12.0,
        x: 72.0,
        y: 84.0,
        text: cjk_text,
        color: @scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
      },
    ],
    font_glyph_unicode: None,
    images: [],
  }
  for page in [glyph_page, run_page] {
    // Default options embed Type0/CIDFontType2 cleanly.
    let def_out = @vectorpdf.export_vector_pdf(
      [page],
      options={
        ..@vectorpdf.VectorPdfOptions::default(),
        compress_streams: false,
      },
      font_env=Some(sfnt_env),
      font_programs=sfnt_prog,
    )
    assert_eq(def_out.metrics.substituted_glyph_count, 0)
    assert_true(bytes_to_ascii(def_out.pdf_bytes).contains("/FontFile2"))
    // Explicit embed_font_requested=false falls back to Type1 WinAnsi and MUST fail closed on CJK.
    try
      @vectorpdf.export_vector_pdf(
        [page],
        options={
          ..@vectorpdf.VectorPdfOptions::default(),
          embed_font_requested: false,
        },
        font_env=Some(sfnt_env),
        font_programs=sfnt_prog,
      )
    catch {
      @base.UnsupportedConstruct(reason~) => {
        assert_true(reason.contains("missing_font_coverage_for_unicode"))
        assert_true(reason.contains("U+4E2D"))
      }
      other => fail("expected UnsupportedConstruct, got \{Repr(other)}")
    } noraise {
      _ =>
        fail(
          "expected embed_font_requested=false on CJK to fail closed on Type1 WinAnsi",
        )
    }
    // Explicit embed_font_requested=false + lossy_fallback=true substitutes '?' and records metrics.
    let lossy = @vectorpdf.export_vector_pdf(
      [page],
      options={
        ..@vectorpdf.VectorPdfOptions::default(),
        compress_streams: false,
        embed_font_requested: false,
        lossy_fallback: true,
      },
      font_env=Some(sfnt_env),
      font_programs=sfnt_prog,
    )
    assert_eq(lossy.metrics.substituted_glyph_count, 5)
    assert_eq(lossy.metrics.missing_codepoints, [
      0x4E2D, 0x6587, 0x6D4B, 0x8BD5, 0x03A9,
    ])
    let raw = bytes_to_ascii(lossy.pdf_bytes)
    assert_true(!raw.contains("/FontFile2"))
    assert_true(raw.contains("/Encoding /WinAnsiEncoding"))
  }
}

///|
fn p55s5_name(family : String) -> Bytes {
  let encoded : Array[Byte] = []
  for ch in family {
    encoded.push(b'\x00')
    encoded.push(ch.to_int().to_byte())
  }
  let out : Array[Byte] = []
  p55_u16(out, 0)
  p55_u16(out, 1)
  p55_u16(out, 18)
  p55_u16(out, 3)
  p55_u16(out, 1)
  p55_u16(out, 0x0409)
  p55_u16(out, 1)
  p55_u16(out, encoded.length())
  p55_u16(out, 0)
  out.append(encoded)
  Bytes::from_array(out[:])
}

///|
fn p55s5_u24(out : Array[Byte], v : Int32) -> Unit {
  let u = v.reinterpret_as_uint()
  out.push(((u >> 16) & 255U).to_byte())
  out.push(((u >> 8) & 255U).to_byte())
  out.push((u & 255U).to_byte())
}

///|
fn p55s5_cpal_v1(bgra_colors : Array[(Int32, Int32, Int32, Int32)]) -> Bytes {
  // CPAL v1 with 1 palette, verifying HarfBuzz CPAL v1 offset handling.
  let out : Array[Byte] = []
  let num_colors = bgra_colors.length()
  let records_off = 12 + 2 + 12 // header(12) + 1 palette idx(2) + v1 tail(12)
  p55_u16(out, 1) // version
  p55_u16(out, num_colors)
  p55_u16(out, 1) // numPalettes
  p55_u16(out, num_colors) // numColorRecords
  p55_u32(out, records_off.reinterpret_as_uint())
  p55_u16(out, 0) // colorRecordIndices[0]
  p55_u32(out, 0U) // paletteFlagsOffset
  p55_u32(out, 0U) // paletteLabelsOffset
  p55_u32(out, 0U) // colorLabelsOffset
  for (b, g, r, a) in bgra_colors {
    out.push(b.to_byte())
    out.push(g.to_byte())
    out.push(r.to_byte())
    out.push(a.to_byte())
  }
  Bytes::from_array(out[:])
}

///|
fn p55s5_colr_v0(
  base_glyphs : Array[(Int32, Int32, Int32)],
  layers : Array[(Int32, Int32)],
) -> Bytes {
  let out : Array[Byte] = []
  let base_off = 14
  let layer_off = base_off + base_glyphs.length() * 6
  p55_u16(out, 0) // version
  p55_u16(out, base_glyphs.length())
  p55_u32(out, base_off.reinterpret_as_uint())
  p55_u32(out, layer_off.reinterpret_as_uint())
  p55_u16(out, layers.length())
  for (gid, first, count) in base_glyphs {
    p55_u16(out, gid)
    p55_u16(out, first)
    p55_u16(out, count)
  }
  for (gid, color_idx) in layers {
    p55_u16(out, gid)
    p55_u16(out, color_idx)
  }
  Bytes::from_array(out[:])
}

///|
fn p55s5_paint_solid(palette_idx : Int32, alpha_f2d14 : Int32) -> Bytes {
  let out : Array[Byte] = []
  out.push(b'\x02') // PaintSolid
  p55_u16(out, palette_idx)
  p55_u16(out, alpha_f2d14)
  Bytes::from_array(out[:])
}

///|
fn p55s5_paint_glyph(gid : Int32, child : Bytes) -> Bytes {
  let out : Array[Byte] = []
  out.push(b'\x0a') // PaintGlyph
  p55s5_u24(out, 6) // child offset relative to this paint
  p55_u16(out, gid)
  for b in child {
    out.push(b)
  }
  Bytes::from_array(out[:])
}

///|
fn p55s5_paint_translate(dx : Int32, dy : Int32, child : Bytes) -> Bytes {
  let out : Array[Byte] = []
  out.push(b'\x0e') // PaintTranslate
  p55s5_u24(out, 8)
  p55_u16(out, dx)
  p55_u16(out, dy)
  for b in child {
    out.push(b)
  }
  Bytes::from_array(out[:])
}

///|
fn p55s5_paint_colr_glyph(gid : Int32) -> Bytes {
  let out : Array[Byte] = []
  out.push(b'\x0b') // PaintColrGlyph
  p55_u16(out, gid)
  Bytes::from_array(out[:])
}

///|
fn p55s5_paint_composite(mode : Int32, src : Bytes, backdrop : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let src_off = 8
  let bg_off = src_off + src.length()
  out.push(b'\x20') // PaintComposite (32)
  p55s5_u24(out, src_off)
  out.push(mode.to_byte())
  p55s5_u24(out, bg_off)
  for b in src {
    out.push(b)
  }
  for b in backdrop {
    out.push(b)
  }
  Bytes::from_array(out[:])
}

///|
fn p55s5_paint_linear_gradient(
  extend_mode : Int32,
  stops : Array[(Int32, Int32, Int32)],
  x0 : Int32,
  y0 : Int32,
  x1 : Int32,
  y1 : Int32,
  x2 : Int32,
  y2 : Int32,
) -> Bytes {
  let out : Array[Byte] = []
  out.push(b'\x04') // PaintLinearGradient
  p55s5_u24(out, 16) // ColorLine right after paint header
  p55_u16(out, x0)
  p55_u16(out, y0)
  p55_u16(out, x1)
  p55_u16(out, y1)
  p55_u16(out, x2)
  p55_u16(out, y2)
  out.push(extend_mode.to_byte())
  p55_u16(out, stops.length())
  for (offset_f2d14, palette_idx, alpha_f2d14) in stops {
    p55_u16(out, offset_f2d14)
    p55_u16(out, palette_idx)
    p55_u16(out, alpha_f2d14)
  }
  Bytes::from_array(out[:])
}

///|
fn p55s5_paint_sweep_gradient(palette_idx : Int32) -> Bytes {
  let out : Array[Byte] = []
  out.push(b'\x08') // PaintSweepGradient
  p55s5_u24(out, 12)
  p55_u16(out, 250)
  p55_u16(out, 250)
  p55_u16(out, 0)
  p55_u16(out, 16384)
  out.push(b'\x00')
  p55_u16(out, 2)
  p55_u16(out, 0)
  p55_u16(out, palette_idx)
  p55_u16(out, 16384)
  p55_u16(out, 16384)
  p55_u16(out, palette_idx)
  p55_u16(out, 16384)
  Bytes::from_array(out[:])
}

///|
fn p55s5_colr_v1(
  base_paints : Array[(Int32, Bytes)],
  layer_paints : Array[Bytes],
) -> Bytes {
  let out : Array[Byte] = []
  let header_len = 34
  let base_list_off = header_len
  let base_list_len = 4 + base_paints.length() * 6
  let layer_list_off = if layer_paints.is_empty() {
    0
  } else {
    base_list_off + base_list_len
  }
  let layer_list_len = if layer_paints.is_empty() {
    0
  } else {
    4 + layer_paints.length() * 4
  }
  let payload_start = base_list_off + base_list_len + layer_list_len

  p55_u16(out, 1) // version
  p55_u16(out, 0) // numBaseGlyphRecords (v0)
  p55_u32(out, 0U)
  p55_u32(out, 0U)
  p55_u16(out, 0) // numLayerRecords (v0)
  p55_u32(out, base_list_off.reinterpret_as_uint())
  p55_u32(out, layer_list_off.reinterpret_as_uint())
  p55_u32(out, 0U) // clipListOffset
  p55_u32(out, 0U) // varIndexMapOffset
  p55_u32(out, 0U) // itemVariationStoreOffset

  let payload : Array[Byte] = []
  p55_u32(out, base_paints.length().reinterpret_as_uint())
  for (gid, paint) in base_paints {
    let rel = payload_start + payload.length() - base_list_off
    p55_u16(out, gid)
    p55_u32(out, rel.reinterpret_as_uint())
    for b in paint {
      payload.push(b)
    }
  }
  if !layer_paints.is_empty() {
    p55_u32(out, layer_paints.length().reinterpret_as_uint())
    for paint in layer_paints {
      let rel = payload_start + payload.length() - layer_list_off
      p55_u32(out, rel.reinterpret_as_uint())
      for b in paint {
        payload.push(b)
      }
    }
  }
  out.append(payload)
  Bytes::from_array(out[:])
}

///|
fn p55s5_fake_png(width : Int32, height : Int32) -> Bytes {
  // Minimal valid PNG signature + IHDR chunk (sufficient for header/bomb checks).
  let out : Array[Byte] = [
    b'\x89', b'\x50', b'\x4e', b'\x47', b'\x0d', b'\x0a', b'\x1a', b'\x0a',
  ]
  p55_u32(out, 13U)
  p55_tag(out, "IHDR")
  p55_u32(out, width.reinterpret_as_uint())
  p55_u32(out, height.reinterpret_as_uint())
  out.push(b'\x08') // bit depth
  out.push(b'\x06') // RGBA
  out.push(b'\x00')
  out.push(b'\x00')
  out.push(b'\x00')
  p55_u32(out, 0U) // CRC placeholder
  p55_u32(out, 0U)
  p55_tag(out, "IEND")
  p55_u32(out, 0U)
  Bytes::from_array(out[:])
}

///|
fn p55s5_sbix(
  strikes : Array[(Int32, Array[(Int32, Int32, String, Bytes)])],
) -> Bytes {
  let out : Array[Byte] = []
  p55_u16(out, 1) // version
  p55_u16(out, 1) // flags
  p55_u32(out, strikes.length().reinterpret_as_uint())
  let header_end = 8 + strikes.length() * 4
  let strike_blobs : Array[Bytes] = []
  let mut cursor = header_end
  for (ppem, glyphs) in strikes {
    p55_u32(out, cursor.reinterpret_as_uint())
    let s : Array[Byte] = []
    p55_u16(s, ppem)
    p55_u16(s, 72)
    let data_start = 4 + (glyphs.length() + 1) * 4
    let g_data : Array[Byte] = []
    for (ox, oy, kind, payload) in glyphs {
      p55_u32(s, (data_start + g_data.length()).reinterpret_as_uint())
      if !kind.is_empty() {
        p55_u16(g_data, ox)
        p55_u16(g_data, oy)
        p55_tag(g_data, kind)
        for b in payload {
          g_data.push(b)
        }
      }
    }
    p55_u32(s, (data_start + g_data.length()).reinterpret_as_uint())
    s.append(g_data)
    let blob = Bytes::from_array(s[:])
    cursor += blob.length()
    strike_blobs.push(blob)
  }
  for blob in strike_blobs {
    for b in blob {
      out.push(b)
    }
  }
  Bytes::from_array(out[:])
}

///|
fn p55s5_cbdt_cblc(
  ppem : Int32,
  first_gid : Int32,
  last_gid : Int32,
  png_bytes : Bytes,
  bearing_x : Int32,
  bearing_y : Int32,
  width : Int32,
  height : Int32,
) -> (Bytes, Bytes) {
  // CBLC v3 with 1 bitmapSizeTable and 1 indexSubTable format 1, using non-zero relative subtable offset.
  let cbdt : Array[Byte] = []
  p55_u32(cbdt, 0x00030000U) // version 3.0
  // Format 17 record starts at offset 4: smallMetrics(5) + dataLen(4) + png
  cbdt.push(height.to_byte())
  cbdt.push(width.to_byte())
  cbdt.push(bearing_x.to_byte())
  cbdt.push(bearing_y.to_byte())
  cbdt.push(ppem.to_byte())
  p55_u32(cbdt, png_bytes.length().reinterpret_as_uint())
  for b in png_bytes {
    cbdt.push(b)
  }
  let cblc : Array[Byte] = []
  p55_u32(cblc, 0x00030000U) // version 3.0
  p55_u32(cblc, 1U) // numSizes
  // bitmapSizeTable (48 bytes) starts at 8
  let index_subtable_array_off = 56
  let index_subtable_rel_off = 8 // relative to index_subtable_array_off (non-zero!)
  let count = last_gid - first_gid + 1
  let subtable_len = 8 + (count + 1) * 4
  let tables_size = 8 + subtable_len
  p55_u32(cblc, index_subtable_array_off.reinterpret_as_uint())
  p55_u32(cblc, tables_size.reinterpret_as_uint())
  p55_u32(cblc, 1U) // numberOfIndexSubTables
  p55_u32(cblc, 0U) // colorRef
  p55_zeros(cblc, 24) // hori + vert SbitLineMetrics (12+12)
  p55_u16(cblc, first_gid)
  p55_u16(cblc, last_gid)
  cblc.push(ppem.to_byte())
  cblc.push(ppem.to_byte())
  cblc.push(b'\x20') // bitDepth = 32
  cblc.push(b'\x01') // flags = horizontal
  // indexSubTableArray entry (8 bytes) at offset 56
  p55_u16(cblc, first_gid)
  p55_u16(cblc, last_gid)
  p55_u32(cblc, index_subtable_rel_off.reinterpret_as_uint())
  // indexSubTable format 1 at offset 64 (56 + 8)
  p55_u16(cblc, 1) // indexFormat = 1
  p55_u16(cblc, 17) // imageFormat = 17
  p55_u32(cblc, 4U) // imageDataOffset in CBDT
  let rec_size = 9 + png_bytes.length()
  for i in 0..<=count {
    let off = if i == 0 { 0 } else { rec_size }
    p55_u32(cblc, off.reinterpret_as_uint())
  }
  (Bytes::from_array(cbdt[:]), Bytes::from_array(cblc[:]))
}

///|
test "P55 Slice 5 COLR v0 resolves CPAL v1 palette colors and foreground 0xFFFF" {
  let probe = @layout.TextProbe::new()
  let tables = p55_basic_ttf_tables(
    1000,
    500,
    p55_glyph_rect(400, 400),
    cmap_bytes=p55_cmap_single([(0x20, 0), (0x41, 1)]),
  )
  // BGRA: palette 0 = red (alpha 204 ~ 0.8)
  tables.push(("CPAL", p55s5_cpal_v1([(0, 0, 255, 204)])))
  tables.push(("COLR", p55s5_colr_v0([(1, 0, 2)], [(1, 0), (1, 0xFFFF)])))
  let bytes = p55_build_sfnt(0x00010000U, tables)
  let idx = probe.add_font(bytes, "colr-v0-font")
  let (prims_opt, diags) = probe.resolve_colr_glyph(
    idx, 1U, "112233", 10.0, 20.0, 0.02,
  )
  assert_true(diags.is_empty())
  guard prims_opt is Some(prims) else { fail("Expected COLR v0 primitives") }
  assert_eq(prims.length(), 4) // Transform, Path(palette 0), Path(fg), Restore
  match prims[1] {
    @layout.Path(_, fill, _, _, pen) => {
      assert_eq(fill, "ff0000")
      assert_true((pen.fillAlpha - 0.8).abs() < 0.01)
    }
    _ => fail("Expected red palette path")
  }
  match prims[2] {
    @layout.Path(_, fill, _, _, pen) => {
      assert_eq(fill, "112233")
      assert_eq(pen.fillAlpha, 1.0)
    }
    _ => fail("Expected foreground path")
  }
  // Shaping keeps outline empty so monochrome ink does not double-paint.
  let batch = probe.shape("A", 20.0, "en", primary=idx)
  assert_eq(batch.glyphs.length(), 1)
  assert_eq(batch.glyphs[0].outline, "")
}

///|
test "P55 Slice 5 COLR v1 supports bounded subset and guards cycles, depth, and unsupported paints" {
  let probe = @layout.TextProbe::new()
  // Base glyph 1: composite SrcOver of translated glyph 1 with linear gradient.
  let grad = p55s5_paint_linear_gradient(
    0,
    [(0, 0, 16384), (16384, 1, 16384)],
    0,
    0,
    400,
    0,
    0,
    400,
  )
  let ok_paint = p55s5_paint_composite(
    3,
    p55s5_paint_translate(
      50,
      25,
      p55s5_paint_glyph(1, p55s5_paint_solid(0, 16384)),
    ),
    p55s5_paint_glyph(1, grad),
  )
  // Base glyph 2: cycle 2 -> 3 -> 2
  // Base glyph 4: sweep gradient (unsupported)
  // Base glyph 5: depth > 16 nested translates
  let mut deep = p55s5_paint_glyph(1, p55s5_paint_solid(0, 16384))
  for _ in 0..<=18 {
    deep = p55s5_paint_translate(1, 0, deep)
  }
  let tables = p55_basic_ttf_tables(
    1000,
    500,
    p55_glyph_rect(400, 400),
    cmap_bytes=p55_cmap_single([(0x20, 0), (0x41, 1)]),
  )
  tables.push(("CPAL", p55s5_cpal_v1([(0, 0, 255, 255), (255, 0, 0, 255)])))
  tables.push(
    (
      "COLR",
      p55s5_colr_v1(
        [
          (1, ok_paint),
          (2, p55s5_paint_colr_glyph(3)),
          (3, p55s5_paint_colr_glyph(2)),
          (4, p55s5_paint_glyph(1, p55s5_paint_sweep_gradient(0))),
          (5, deep),
          (
            6,
            p55s5_paint_composite(
              15,
              p55s5_paint_glyph(1, p55s5_paint_solid(0, 16384)),
              p55s5_paint_glyph(1, p55s5_paint_solid(1, 16384)),
            ),
          ),
        ],
        [],
      ),
    ),
  )
  let bytes = p55_build_sfnt(0x00010000U, tables)
  let idx = probe.add_font(bytes, "colr-v1-font")

  let (ok_prims, ok_diags) = probe.resolve_colr_glyph(
    idx, 1U, "000000", 0.0, 0.0, 0.01,
  )
  assert_true(ok_diags.is_empty())
  assert_true(ok_prims is Some(p) && p.length() >= 4)

  let (cyc_prims, cyc_diags) = probe.resolve_colr_glyph(
    idx, 2U, "000000", 0.0, 0.0, 0.01,
  )
  assert_true(cyc_prims is None)
  assert_true(cyc_diags.contains("colr-cycle-detected"))

  let (sweep_prims, sweep_diags) = probe.resolve_colr_glyph(
    idx, 4U, "000000", 0.0, 0.0, 0.01,
  )
  assert_true(sweep_prims is None)
  assert_true(sweep_diags.contains("colr-unsupported-paint"))

  let (deep_prims, deep_diags) = probe.resolve_colr_glyph(
    idx, 5U, "000000", 0.0, 0.0, 0.01,
  )
  assert_true(deep_prims is None)
  assert_true(deep_diags.contains("colr-depth-exceeded"))

  let (comp_prims, comp_diags) = probe.resolve_colr_glyph(
    idx, 6U, "000000", 0.0, 0.0, 0.01,
  )
  assert_true(comp_prims is None)
  assert_true(comp_diags.contains("colr-unsupported-composite"))
}

///|
test "P55 Slice 5 sbix dupe redirection, strike selection, PNG bomb rejection, and opcode 26 encoding" {
  let small_png = p55s5_fake_png(16, 16)
  let bomb_png = p55s5_fake_png(4096, 4096)
  let dupe_payload : Array[Byte] = []
  p55_u16(dupe_payload, 1)
  let sbix = p55s5_sbix([
    (
      20,
      [
        (0, 0, "", b""),
        (2, -3, "png ", small_png),
        (0, 0, "dupe", Bytes::from_array(dupe_payload[:])),
        (0, 0, "png ", bomb_png),
        (0, 0, "jpg ", b"not-png"),
      ],
    ),
    (
      40,
      [
        (0, 0, "", b""),
        (4, -6, "png ", small_png),
        (0, 0, "dupe", Bytes::from_array(dupe_payload[:])),
        (0, 0, "png ", bomb_png),
        (0, 0, "jpg ", b"not-png"),
      ],
    ),
  ])
  let (glyf, loca) = p55_glyf_loca([b"", b"", b"", b"", b""])
  let tables : Array[(String, Bytes)] = [
    ("head", p55_head(1000, true)),
    ("hhea", p55_hhea(5, 1000)),
    ("hmtx", p55_hmtx([500, 1000, 1000, 1000, 1000])),
    ("maxp", p55_maxp(5)),
    ("OS/2", p55_os2(4, 0x0208)),
    ("name", p55s5_name("SbixEmoji")),
    ("cmap", p55_cmap_single([(0x20, 0), (0x41, 1), (0x42, 2)])),
    ("loca", loca),
    ("glyf", glyf),
    ("sbix", sbix),
  ]
  let bytes = p55_build_sfnt(0x00010000U, tables)
  let budget : @fonts.FontBudget = {
    ..@fonts.FontBudget::browser_default(),
    max_bitmap_pixels: 256 * 256,
    max_bitmap_batch_bytes: 1024,
  }
  let probe = @layout.TextProbe::new(budget~)
  let idx = probe.add_font(bytes, "sbix-emoji")

  // Strike selection: 16 -> 20, 32 -> 40, 100 -> 40 (largest fallback)
  guard probe.extract_bitmap_glyph(idx, 1U, 16) is Ok(Some(g20)) else {
    fail("Expected 20ppem sbix strike")
  }
  assert_eq(g20.ppem_x, 20)
  assert_eq(g20.origin_x, 2)
  assert_eq(g20.origin_y, -3)
  assert_true(g20.is_sbix)
  assert_eq(probe.bitmap_glyph_bytes(g20.key.source_key()), Some(small_png))

  // Target key incorporates size/scale/dpr/filter/color policy independently of source key.
  let target_a = @layout.bitmap_target_cache_key(
    g20.key.source_key(),
    16.0,
    1.0,
    1.0,
    "linear",
    "srgb",
  )
  let target_b = @layout.bitmap_target_cache_key(
    g20.key.source_key(),
    16.0,
    1.0,
    2.0,
    "linear",
    "srgb",
  )
  assert_true(target_a != target_b)
  assert_true(target_a.has_prefix(g20.key.source_key()))

  // sbix dupe redirection (gid 2 -> gid 1)
  guard probe.extract_bitmap_glyph(idx, 2U, 32) is Ok(Some(g40)) else {
    fail("Expected sbix dupe redirected glyph at 40ppem")
  }
  assert_eq(g40.ppem_x, 40)
  assert_eq(g40.data, small_png)

  // PNG bomb rejected cleanly before caching or decoding
  guard probe.extract_bitmap_glyph(idx, 3U, 20) is Err(bomb_code) else {
    fail("Expected PNG bomb rejection")
  }
  assert_eq(bomb_code, "bitmap-budget-exceeded")
  // Unsupported sbix format rejected cleanly
  guard probe.extract_bitmap_glyph(idx, 4U, 20) is Err(fmt_code) else {
    fail("Expected unsupported sbix format rejection")
  }
  assert_eq(fmt_code, "unsupported-bitmap-format")

  // Verify ODC2 flat scene encodes BitmapGlyph as opcode 26.
  let placed = @layout.bitmap_glyph_placed_image(g20, 10.0, 50.0, 0.02, 1000)
  let doc : @layout.PositionedDocument = {
    pages: [
      {
        width: 100.0,
        height: 100.0,
        primitives: [
          @layout.BitmapGlyph(placed, ppem_x=20, ppem_y=20, opacity=0.75),
        ],
      },
    ],
    fonts: probe.font_info(),
    links: [],
  }
  let regions = doc.drawing(@layout.Images::new(), clear=false)
  let scene = @layout.flat_scene(regions)
  assert_true(scene.length() > 28)
  let mut found_op26 = false
  for i in 28..<(scene.length() - 3) {
    if scene[i] == b'\x1a' &&
      scene[i + 1] == b'\x00' &&
      scene[i + 2] == b'\x00' &&
      scene[i + 3] == b'\x00' {
      found_op26 = true
      break
    }
  }
  assert_true(found_op26)
}

///|
test "P55 Slice 5 CBDT/CBLC extraction with non-zero relative EBLC subtable offset and set_table helper" {
  let png = p55s5_fake_png(12, 12)
  let (cbdt, cblc) = p55s5_cbdt_cblc(16, 1, 1, png, 1, 10, 12, 12)
  let (glyf, loca) = p55_glyf_loca([b"", b""])
  let tables : Array[(String, Bytes)] = [
    ("head", p55_head(1000, true)),
    ("hhea", p55_hhea(2, 1000)),
    ("hmtx", p55_hmtx([500, 1000])),
    ("maxp", p55_maxp(2)),
    ("OS/2", p55_os2(4, 0x0300)),
    ("name", p55s5_name("CbdtEmoji")),
    ("cmap", p55_cmap_single([(0x20, 0), (0x41, 1)])),
    ("loca", loca),
    ("glyf", glyf),
    ("CBDT", cbdt),
    ("CBLC", cblc),
  ]
  let bytes = p55_build_sfnt(0x00010000U, tables)
  let probe = @layout.TextProbe::new()
  let idx = probe.add_font(bytes, "cbdt-emoji")
  guard probe.extract_bitmap_glyph(idx, 1U, 16) is Ok(Some(g)) else {
    fail("Expected CBDT glyph with non-zero relative subtable offset")
  }
  assert_true(!g.is_sbix)
  assert_eq(g.ppem_x, 16)
  assert_eq(g.origin_x, 1)
  assert_eq(g.origin_y, 10)
  assert_eq(g.width, 12)
  assert_eq(g.height, 12)
  assert_eq(g.data, png)
  // CBDT bearingY measures baseline -> top edge (Y-up).
  let placed = @layout.bitmap_glyph_placed_image(g, 5.0, 30.0, 0.016, 1000)
  assert_true((placed.x - 6.0).abs() < 0.001)
  assert_true((placed.y - 20.0).abs() < 0.001)

  // Verify Face::set_table assembly helper for range-fetched tables.
  let face = @layout.assemble_hb_face_from_tables(
    [("head", p55_head(1000, true))],
    index=0,
    upem=1000,
  )
  assert_eq(face.get_upem(), 1000)
  assert_true(face.reference_table(@common.Tag::from_string("head")) is Ok(_))
}

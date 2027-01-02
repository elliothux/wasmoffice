///|
fn vnode(
  id : UInt64,
  bounds : @scene.Rect,
  op : @scene.DrawOp,
) -> @scene.DrawNode {
  {
    id,
    region_id: 1UL,
    spatial_id: 0U,
    clip_id: 0U,
    style_id: 0U,
    z_order: 0,
    bounds,
    resource_refs: [],
    op,
  }
}

///|
fn make_rgba_image(
  img_id : UInt64,
  img_ver : UInt64,
  w : Int32,
  h : Int32,
) -> @print.OutputImageAsset {
  let out : Array[Byte] = []
  for y in 0..<h {
    for x in 0..<w {
      let r = (x * 255 / (if w > 1 { w - 1 } else { 1 })).to_byte()
      let g = (y * 255 / (if h > 1 { h - 1 } else { 1 })).to_byte()
      let b = b'\xC8'
      let a = if x == 0 && y == 0 { b'\x80' } else { b'\xFF' }
      out.push(r)
      out.push(g)
      out.push(b)
      out.push(a)
    }
  }
  {
    img_id,
    img_ver,
    width: w,
    height: h,
    rgba_pixels: Bytes::from_array(out[:]),
  }
}

///|
fn bytes_to_ascii(data : Bytes) -> String {
  let sb = StringBuilder()
  for i in 0..<data.length() {
    sb.write_char(data[i].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn make_glyphs_from_text(
  text : String,
  start_x : Double,
  y : Double,
  step_x : Double,
) -> (ReadOnlyArray[@scene.GlyphPos], Map[UInt32, String]) {
  let glyphs : Array[@scene.GlyphPos] = []
  let map : Map[UInt32, String] = Map([])
  let mut idx = 0
  for ch in text {
    let gid = (idx + 1).reinterpret_as_uint()
    let s = StringBuilder()
    s.write_char(ch)
    map[gid] = s.to_string()
    glyphs.push({ glyph_id: gid, x: start_x + idx.to_double() * step_x, y, })
    idx += 1
  }
  (ReadOnlyArray::from_array(glyphs), map)
}

///|
test "multi-page vector PDF emits real vector ops, text, clip, alpha, SMask, and RGBA image and parses back cleanly" {
  let face = @fonts.FontFaceMetrics::new(
    face_id=11UL,
    version=1UL,
    family="Helvetica",
    weight=700,
    italic=false,
  )
  let font_env = @fonts.LayoutFontEnv::new(primary_family="Helvetica", faces=[
    face,
  ])
  let (glyphs1, umap1) = make_glyphs_from_text(
    "Vector PDF Hello", 72.0, 90.0, 7.0,
  )
  let (glyphs2, umap2) = make_glyphs_from_text(
    "Page Two Unicode", 72.0, 90.0, 7.0,
  )
  let img = make_rgba_image(50UL, 1UL, 4, 4)
  let box_rect : @scene.Rect = { x: 72.0, y: 120.0, w: 180.0, h: 60.0, }
  let page1_nodes : ReadOnlyArray[@scene.DrawNode] = [
    vnode(
      1UL,
      box_rect,
      @scene.FillRect(
        rect=box_rect,
        color=@scene.Rgba8::new(b'\x25', b'\x63', b'\xEB', b'\xFF'),
      ),
    ),
    vnode(
      2UL,
      box_rect,
      @scene.StrokeRect(
        rect=box_rect,
        stroke_w=2.0,
        color=@scene.Rgba8::new(b'\x0F', b'\x17', b'\x2A', b'\xFF'),
        raster_mode=@scene.Fractional,
      ),
    ),
    vnode(
      3UL,
      { x: 72.0, y: 200.0, w: 200.0, h: 50.0, },
      @scene.DashedPath(
        stroke_w=1.5,
        color=@scene.Rgba8::new(b'\xDC', b'\x26', b'\x26', b'\xFF'),
        dash_offset=2.0,
        dashes=[6.0, 3.0],
        segs=[@scene.Move(72.0, 210.0), @scene.Line(272.0, 210.0)],
      ),
    ),
    vnode(
      4UL,
      { x: 72.0, y: 225.0, w: 120.0, h: 40.0, },
      @scene.Path(
        is_stroke=false,
        even_odd=true,
        stroke_w=1.0,
        color=@scene.Rgba8::new(b'\x16', b'\xA3', b'\x4A', b'\xFF'),
        segs=[
          @scene.Move(72.0, 225.0),
          @scene.Line(132.0, 225.0),
          @scene.Line(102.0, 265.0),
          @scene.Close,
        ],
      ),
    ),
    vnode(
      5UL,
      box_rect,
      @scene.Style(
        fill_alpha=0.5,
        stroke_alpha=0.75,
        blend_mode=@scene.Multiply,
      ),
    ),
    vnode(
      6UL,
      { x: 100.0, y: 140.0, w: 120.0, h: 60.0, },
      @scene.FillRect(
        rect={ x: 100.0, y: 140.0, w: 120.0, h: 60.0, },
        color=@scene.Rgba8::new(b'\xF5', b'\x9E', b'\x0B', b'\xFF'),
      ),
    ),
    vnode(7UL, box_rect, @scene.Restore),
    vnode(
      8UL,
      { x: 300.0, y: 120.0, w: 140.0, h: 120.0, },
      @scene.ClipRect(rect={ x: 300.0, y: 120.0, w: 140.0, h: 120.0, }),
    ),
    vnode(
      9UL,
      { x: 300.0, y: 120.0, w: 140.0, h: 120.0, },
      @scene.Mask(
        mask_kind=@scene.Alpha,
        mask_bounds={ x: 300.0, y: 120.0, w: 140.0, h: 120.0, },
        prims=[
          @scene.Rect(
            300.0,
            120.0,
            140.0,
            120.0,
            @scene.Rgba8::new(b'\xFF', b'\xFF', b'\xFF', b'\x99'),
          ),
        ],
      ),
    ),
    vnode(
      10UL,
      { x: 310.0, y: 130.0, w: 100.0, h: 80.0, },
      @scene.FillRect(
        rect={ x: 310.0, y: 130.0, w: 100.0, h: 80.0, },
        color=@scene.Rgba8::new(b'\x7C', b'\x3A', b'\xED', b'\xFF'),
      ),
    ),
    vnode(11UL, { x: 300.0, y: 120.0, w: 140.0, h: 120.0, }, @scene.Restore),
    vnode(12UL, { x: 300.0, y: 120.0, w: 140.0, h: 120.0, }, @scene.Restore),
    vnode(
      13UL,
      { x: 72.0, y: 300.0, w: 96.0, h: 96.0, },
      @scene.Image(
        rect={ x: 72.0, y: 300.0, w: 96.0, h: 96.0, },
        img_id=50UL,
        img_ver=1UL,
        sample_mode=@scene.Linear,
      ),
    ),
    vnode(
      14UL,
      { x: 72.0, y: 76.0, w: 200.0, h: 20.0, },
      @scene.Glyphs(
        face_id=11UL,
        face_ver=1UL,
        font_size=14.0,
        color=@scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
        integer_snap=false,
        glyphs=glyphs1,
      ),
    ),
    vnode(
      15UL,
      { x: 200.0, y: 300.0, w: 140.0, h: 48.0, },
      @scene.GradientRect(
        rect={ x: 200.0, y: 300.0, w: 140.0, h: 48.0, },
        x0=200.0,
        y0=300.0,
        x1=340.0,
        y1=300.0,
        has_clip_halfplane=false,
        stops=[
          {
            offset: 0.0,
            color: @scene.Rgba8::new(b'\xEF', b'\x44', b'\x44', b'\xFF'),
          },
          {
            offset: 0.5,
            color: @scene.Rgba8::new(b'\xFA', b'\xCC', b'\x15', b'\xFF'),
          },
          {
            offset: 1.0,
            color: @scene.Rgba8::new(b'\x22', b'\xC5', b'\x5E', b'\xFF'),
          },
        ],
      ),
    ),
    vnode(
      16UL,
      { x: 72.0, y: 420.0, w: 160.0, h: 2.0, },
      @scene.TextRule(
        x0=72.0,
        y0=420.0,
        x1=232.0,
        y1=420.0,
        thickness=1.2,
        color=@scene.Rgba8::new(b'\x33', b'\x41', b'\x55', b'\xFF'),
        integer_snap=false,
      ),
    ),
    vnode(
      17UL,
      { x: 72.0, y: 440.0, w: 120.0, h: 60.0, },
      @scene.ChartTile(
        chart_id=1UL,
        rect={ x: 72.0, y: 440.0, w: 120.0, h: 60.0, },
        bars=[
          {
            x: 72.0,
            y: 460.0,
            w: 30.0,
            h: 40.0,
            color: @scene.Rgba8::new(b'\x0E', b'\xA5', b'\xE9', b'\xFF'),
          },
          {
            x: 112.0,
            y: 440.0,
            w: 30.0,
            h: 60.0,
            color: @scene.Rgba8::new(b'\xF4', b'\x3F', b'\x5E', b'\xFF'),
          },
        ],
      ),
    ),
  ]
  let page2_nodes : ReadOnlyArray[@scene.DrawNode] = [
    vnode(
      100UL,
      { x: 72.0, y: 76.0, w: 200.0, h: 20.0, },
      @scene.Glyphs(
        face_id=11UL,
        face_ver=1UL,
        font_size=12.0,
        color=@scene.Rgba8::new(b'\x11', b'\x18', b'\x27', b'\xFF'),
        integer_snap=false,
        glyphs=glyphs2,
      ),
    ),
    vnode(
      101UL,
      { x: 72.0, y: 120.0, w: 64.0, h: 64.0, },
      @scene.Image(
        rect={ x: 72.0, y: 120.0, w: 64.0, h: 64.0, },
        img_id=50UL,
        img_ver=1UL,
        sample_mode=@scene.Nearest,
      ),
    ),
  ]
  let lic = @print.OutputFontLicense::from_os2(
    face_id=11UL,
    family="Helvetica",
    os2_version=Some(4),
    fs_type_raw=Some(0x0000),
  )
  let opts : @vectorpdf.VectorPdfOptions = {
    ..@vectorpdf.VectorPdfOptions::default(),
    title: Some("P58.8E Vector Export"),
    compress_streams: false,
    font_licenses: [lic],
  }
  let out = @vectorpdf.export_vector_pdf(
    [
      {
        page_width_pt: 612.0,
        page_height_pt: 792.0,
        scene_nodes: page1_nodes,
        text_runs: [
          {
            face_id: 11UL,
            font_size: 11.0,
            x: 72.0,
            y: 520.0,
            text: "Explicit Run",
            color: @scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
          },
        ],
        font_glyph_unicode: Some(Map([(11UL, umap1)])),
        images: [img],
      },
      {
        page_width_pt: 612.0,
        page_height_pt: 792.0,
        scene_nodes: page2_nodes,
        text_runs: [],
        font_glyph_unicode: Some(Map([(11UL, umap2)])),
        images: [img],
      },
    ],
    options=opts,
    font_env=Some(font_env),
    cancel=@base.CancellationToken::new(),
  )
  assert_eq(out.metrics.page_count, 2)
  assert_true(out.metrics.vector_path_ops >= 3)
  assert_true(out.metrics.vector_rect_ops >= 6)
  assert_true(out.metrics.text_draw_ops >= 3)
  assert_eq(out.metrics.image_xobjects, 1)
  assert_true(out.metrics.ext_gstate_count >= 2)
  assert_true(out.metrics.shading_count >= 1)
  assert_eq(out.metrics.full_page_raster_fallbacks, 0)
  let raw_ascii = bytes_to_ascii(out.pdf_bytes)
  assert_true(raw_ascii.has_prefix("%PDF-1.7\n"))
  assert_true(raw_ascii.contains("/ToUnicode"))
  assert_true(raw_ascii.contains("/SMask"))
  assert_true(
    raw_ascii.contains("/Type /Group /S /Transparency /CS /DeviceGray"),
  )
  assert_true(raw_ascii.contains("(Vector PDF Hello) Tj"))
  assert_true(raw_ascii.contains("(Explicit Run) Tj"))
  assert_true(raw_ascii.contains("%%EOF"))
  let container = @reader.PdfContainer::open_bytes(out.pdf_bytes)
  assert_eq(container.trailer().header_version, "1.7")
  assert_eq(container.pages().length(), 2)
  let p0 = container.pages()[0]
  assert_eq(p0.media_box.width(), 612.0)
  assert_eq(p0.media_box.height(), 792.0)
  let page0_obj = container.resolve_object(p0.obj_ref)
  let contents_ref = page0_obj.dict_get("Contents").unwrap().as_ref().unwrap()
  let contents_obj = container.resolve_object(contents_ref)
  let stream_ascii = bytes_to_ascii(container.decode_stream(contents_obj))
  assert_true(stream_ascii.contains("re f"))
  assert_true(stream_ascii.contains("re S"))
  assert_true(stream_ascii.contains("W n"))
  assert_true(stream_ascii.contains("gs"))
  assert_true(stream_ascii.contains("Do"))
  assert_true(stream_ascii.contains("sh"))
  assert_true(stream_ascii.contains("BT"))
  assert_true(stream_ascii.contains("ET"))
}

///|
test "FlateDecode compressed vector PDF round-trips through wasmoffice/pdf/reader" {
  let nodes : ReadOnlyArray[@scene.DrawNode] = [
    vnode(
      1UL,
      { x: 10.0, y: 10.0, w: 200.0, h: 100.0, },
      @scene.FillRect(
        rect={ x: 10.0, y: 10.0, w: 200.0, h: 100.0, },
        color=@scene.Rgba8::new(b'\x10', b'\x40', b'\x80', b'\xFF'),
      ),
    ),
  ]
  let img = make_rgba_image(1UL, 1UL, 8, 8)
  let out = @vectorpdf.export_vector_pdf(
    [
      {
        page_width_pt: 595.28,
        page_height_pt: 841.89,
        scene_nodes: [
          nodes[0],
          vnode(
            2UL,
            { x: 10.0, y: 120.0, w: 64.0, h: 64.0, },
            @scene.Image(
              rect={ x: 10.0, y: 120.0, w: 64.0, h: 64.0, },
              img_id=1UL,
              img_ver=1UL,
              sample_mode=@scene.Auto,
            ),
          ),
        ],
        text_runs: [
          {
            face_id: 1UL,
            font_size: 12.0,
            x: 20.0,
            y: 30.0,
            text: "Compressed stream check",
            color: @scene.Rgba8::new(b'\xFF', b'\xFF', b'\xFF', b'\xFF'),
          },
        ],
        font_glyph_unicode: None,
        images: [img],
      },
    ],
    options=@vectorpdf.VectorPdfOptions::default(),
    font_env=None,
    cancel=@base.CancellationToken::new(),
  )
  assert_true(bytes_to_ascii(out.pdf_bytes).contains("/Filter /FlateDecode"))
  let container = @reader.PdfContainer::open_bytes(out.pdf_bytes)
  assert_eq(container.pages().length(), 1)
  let page0 = container.resolve_object(container.pages()[0].obj_ref)
  let cref = page0.dict_get("Contents").unwrap().as_ref().unwrap()
  let decoded = bytes_to_ascii(
    container.decode_stream(container.resolve_object(cref)),
  )
  assert_true(decoded.contains("(Compressed stream check) Tj"))
}

///|
test "font export license rejects Restricted, BitmapOnly, and missing license when required" {
  let base_page : @vectorpdf.VectorPdfPageInput = {
    page_width_pt: 612.0,
    page_height_pt: 792.0,
    scene_nodes: [
      vnode(
        1UL,
        { x: 10.0, y: 10.0, w: 100.0, h: 20.0, },
        @scene.Glyphs(
          face_id=42UL,
          face_ver=1UL,
          font_size=12.0,
          color=@scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
          integer_snap=false,
          glyphs=[{ glyph_id: 65U, x: 10.0, y: 20.0, }],
        ),
      ),
    ],
    text_runs: [],
    font_glyph_unicode: None,
    images: [],
  }
  let restricted = @print.OutputFontLicense::from_os2(
    face_id=42UL,
    family="NoEmbedCorp",
    os2_version=Some(4),
    fs_type_raw=Some(0x0002),
  )
  try
    @vectorpdf.export_vector_pdf(
      [base_page],
      options={
        ..@vectorpdf.VectorPdfOptions::default(),
        font_licenses: [restricted],
      },
      font_env=None,
      cancel=@base.CancellationToken::new(),
    )
  catch {
    @base.PermissionDenied(detail~, ..) =>
      assert_true(detail.contains("font_export_not_licensed"))
    other =>
      fail("expected PermissionDenied for restricted font, got \{Repr(other)}")
  } noraise {
    _ => fail("expected restricted font export to fail")
  }
  let bitmap_only = @print.OutputFontLicense::from_os2(
    face_id=42UL,
    family="BitmapOnlyFont",
    os2_version=Some(4),
    fs_type_raw=Some(0x0200),
  )
  assert_true(!bitmap_only.embed_allowed)
  try
    @vectorpdf.export_vector_pdf(
      [base_page],
      options={
        ..@vectorpdf.VectorPdfOptions::default(),
        font_licenses: [bitmap_only],
      },
      font_env=None,
      cancel=@base.CancellationToken::new(),
    )
  catch {
    @base.PermissionDenied(..) => ()
    other => fail("expected PermissionDenied, got \{Repr(other)}")
  } noraise {
    _ => fail("expected bitmap-only font export to fail")
  }
  try
    @vectorpdf.export_vector_pdf(
      [base_page],
      options={
        ..@vectorpdf.VectorPdfOptions::default(),
        require_explicit_font_license: true,
      },
      font_env=None,
      cancel=@base.CancellationToken::new(),
    )
  catch {
    @base.PermissionDenied(..) => ()
    other => fail("expected PermissionDenied, got \{Repr(other)}")
  } noraise {
    _ => fail("expected missing license export to fail")
  }
}

///|
test "cancel abort and print-job-to-vectorpdf bridge work cleanly" {
  let src_pages : ReadOnlyArray[@print.PrintPageSource] = [
    {
      page_index: 0,
      source_width_pt: 720.0,
      source_height_pt: 405.0,
      scene_nodes: [
        vnode(
          1UL,
          { x: 0.0, y: 0.0, w: 720.0, h: 405.0, },
          @scene.FillRect(
            rect={ x: 0.0, y: 0.0, w: 720.0, h: 405.0, },
            color=@scene.Rgba8::new(b'\xF8', b'\xFA', b'\xFC', b'\xFF'),
          ),
        ),
      ],
      font_glyph_unicode: None,
      images: [],
    },
  ]
  let job = @print.prepare_print_job(
    src_pages,
    {
      ..@print.PrintJobConfig::default(),
      paper_size: @print.A4,
      orientation: @print.Landscape,
      scale: @print.FitToPage,
    },
    None,
    cancel=@base.CancellationToken::new(),
  )
  let exported = @vectorpdf.export_print_job_to_vector_pdf(
    job,
    options=@vectorpdf.VectorPdfOptions::default(),
    font_env=None,
    cancel=@base.CancellationToken::new(),
  )
  assert_eq(exported.metrics.page_count, 1)
  assert_eq(exported.metrics.full_page_raster_fallbacks, 0)
  let container = @reader.PdfContainer::open_bytes(exported.pdf_bytes)
  assert_eq(container.pages().length(), 1)
  assert_true((container.pages()[0].media_box.width() - 841.89).abs() < 0.05)
  assert_true((container.pages()[0].media_box.height() - 595.28).abs() < 0.05)
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="abort pdf")
  try
    @vectorpdf.export_print_job_to_vector_pdf(
      job,
      options=@vectorpdf.VectorPdfOptions::default(),
      font_env=None,
      cancel~,
    )
  catch {
    @base.Cancelled(reason~) => assert_eq(reason, "abort pdf")
    other => fail("expected Cancelled, got \{Repr(other)}")
  } noraise {
    _ => fail("expected cancelled export to fail")
  }
}

///|
fn t_u16(out : Array[Byte], v : Int32) -> Unit {
  out.push(((v >> 8) & 0xFF).to_byte())
  out.push((v & 0xFF).to_byte())
}

///|
fn t_u32(out : Array[Byte], v : UInt32) -> Unit {
  out.push(((v >> 24) & 0xFFU).to_byte())
  out.push(((v >> 16) & 0xFFU).to_byte())
  out.push(((v >> 8) & 0xFFU).to_byte())
  out.push((v & 0xFFU).to_byte())
}

///|
fn t_tag(out : Array[Byte], tag : String) -> Unit {
  for i in 0..<4 {
    out.push((tag[i].to_int() & 0xFF).to_byte())
  }
}

///|
fn build_test_ttf(fs_type : Int32) -> Bytes {
  let head : Array[Byte] = Array::make(54, b'\x00')
  head[0] = b'\x00'
  head[1] = b'\x01'
  head[18] = b'\x03'
  head[19] = b'\xE8' // upem = 1000
  head[38] = b'\xFF'
  head[39] = b'\x38' // yMin = -200
  head[40] = b'\x02'
  head[41] = b'\x58' // xMax = 600
  head[42] = b'\x03'
  head[43] = b'\x20' // yMax = 800
  let hhea : Array[Byte] = Array::make(36, b'\x00')
  hhea[1] = b'\x01'
  hhea[4] = b'\x03'
  hhea[5] = b'\x20' // ascent = 800
  hhea[6] = b'\xFF'
  hhea[7] = b'\x38' // descent = -200
  hhea[35] = b'\x05' // numHMetrics = 5
  let hmtx : Array[Byte] = []
  for adv in [500, 600, 400, 550, 300] {
    t_u16(hmtx, adv)
    t_u16(hmtx, 0)
  }
  let os2 : Array[Byte] = Array::make(96, b'\x00')
  os2[1] = b'\x04' // version 4
  os2[4] = b'\x01'
  os2[5] = b'\x90' // weight 400
  os2[7] = b'\x05' // width 5
  os2[8] = ((fs_type >> 8) & 0xFF).to_byte()
  os2[9] = (fs_type & 0xFF).to_byte()
  os2[63] = b'\x40' // regular
  os2[88] = b'\x02'
  os2[89] = b'\xBC' // sCapHeight = 700
  let post : Array[Byte] = Array::make(32, b'\x00')
  post[1] = b'\x03'
  let ps = "TestSans"
  let name_tbl : Array[Byte] = []
  t_u16(name_tbl, 0) // format
  t_u16(name_tbl, 1) // count
  t_u16(name_tbl, 18) // stringOffset
  t_u16(name_tbl, 3) // platformID = Windows
  t_u16(name_tbl, 1) // encodingID = Unicode BMP
  t_u16(name_tbl, 0x0409) // lang
  t_u16(name_tbl, 6) // PostScript name
  t_u16(name_tbl, ps.length() * 2)
  t_u16(name_tbl, 0)
  for ch in ps {
    t_u16(name_tbl, ch.to_int())
  }
  // cmap format 4 mapping: 0x20->4, 0x48('H')->1, 0x69('i')->2, 0xA0->4, 0xE9('é')->3
  let ends = [0x0020, 0x0048, 0x0069, 0x00A0, 0x00E9, 0xFFFF]
  let starts = [0x0020, 0x0048, 0x0069, 0x00A0, 0x00E9, 0xFFFF]
  let deltas = [4 - 0x0020, 1 - 0x0048, 2 - 0x0069, 4 - 0x00A0, 3 - 0x00E9, 1]
  let seg_count = ends.length()
  let fmt4_len = 16 + seg_count * 8
  let cmap : Array[Byte] = []
  t_u16(cmap, 0) // version
  t_u16(cmap, 1) // numTables
  t_u16(cmap, 3) // platform Windows
  t_u16(cmap, 1) // encoding BMP
  t_u32(cmap, 12U) // subtable offset
  t_u16(cmap, 4) // format 4
  t_u16(cmap, fmt4_len)
  t_u16(cmap, 0) // lang
  t_u16(cmap, seg_count * 2)
  t_u16(cmap, 8)
  t_u16(cmap, 2)
  t_u16(cmap, seg_count * 2 - 8)
  for v in ends {
    t_u16(cmap, v)
  }
  t_u16(cmap, 0) // reservedPad
  for v in starts {
    t_u16(cmap, v)
  }
  for v in deltas {
    t_u16(cmap, v & 0xFFFF)
  }
  for _ in 0..<seg_count {
    t_u16(cmap, 0) // idRangeOffset
  }
  let tables : Array[(String, Array[Byte])] = [
    ("OS/2", os2),
    ("cmap", cmap),
    ("head", head),
    ("hhea", hhea),
    ("hmtx", hmtx),
    ("name", name_tbl),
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
    let pad = (4 - pair.1.length() % 4) % 4
    cursor += pair.1.length() + pad
  }
  for pair in tables {
    for b in pair.1 {
      out.push(b)
    }
    let pad = (4 - pair.1.length() % 4) % 4
    for _ in 0..<pad {
      out.push(b'\x00')
    }
  }
  Bytes::from_array(out[:])
}

///|
test "missing DrawOp::Image asset fails closed with InvalidTarget" {
  let page : @vectorpdf.VectorPdfPageInput = {
    page_width_pt: 612.0,
    page_height_pt: 792.0,
    scene_nodes: [
      vnode(
        1UL,
        { x: 10.0, y: 10.0, w: 64.0, h: 64.0, },
        @scene.Image(
          rect={ x: 10.0, y: 10.0, w: 64.0, h: 64.0, },
          img_id=999UL,
          img_ver=1UL,
          sample_mode=@scene.Linear,
        ),
      ),
    ],
    text_runs: [],
    font_glyph_unicode: None,
    images: [],
  }
  try
    @vectorpdf.export_vector_pdf(
      [page],
      options=@vectorpdf.VectorPdfOptions::default(),
      font_env=None,
      cancel=@base.CancellationToken::new(),
    )
  catch {
    @base.InvalidTarget(reason~) =>
      assert_true(reason.contains("missing_image_asset"))
    other => fail("expected InvalidTarget, got \{Repr(other)}")
  } noraise {
    _ => fail("expected missing image asset to fail closed")
  }
}

///|
test "licensed TrueType font embedding emits Type0 Identity-H CIDFontType2 FontFile2 and reverse ToUnicode" {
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
  // Real OpenType GIDs (1='H', 2='i', 4=' ', 3='é') with font_glyph_unicode=None
  let page : @vectorpdf.VectorPdfPageInput = {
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
            { glyph_id: 2U, x: 79.2, y: 84.0, },
            { glyph_id: 4U, x: 84.0, y: 84.0, },
            { glyph_id: 3U, x: 87.6, y: 84.0, },
          ],
        ),
      ),
    ],
    text_runs: [],
    font_glyph_unicode: None,
    images: [],
  }
  let out = @vectorpdf.export_vector_pdf(
    [page],
    options={
      ..@vectorpdf.VectorPdfOptions::default(),
      compress_streams: false,
      embed_font_requested: true,
    },
    font_env=Some(font_env),
    font_programs=[{ face_id: 77UL, sfnt_bytes: ttf, face_index: 0, }],
    cancel=@base.CancellationToken::new(),
  )
  let raw = bytes_to_ascii(out.pdf_bytes)
  assert_true(raw.contains("/Subtype /Type0"))
  assert_true(raw.contains("/Encoding /Identity-H"))
  assert_true(raw.contains("/Subtype /CIDFontType2"))
  assert_true(raw.contains("/CIDToGIDMap /Identity"))
  assert_true(raw.contains("/FontDescriptor"))
  assert_true(raw.contains("/FontFile2"))
  assert_true(raw.contains("/BaseFont /TestSans"))
  assert_true(raw.contains("<0001000200040003> Tj"))
  assert_true(raw.contains("<0000> <FFFF>"))
  assert_true(raw.contains("<0001> <0048>"))
  assert_true(raw.contains("<0002> <0069>"))
  assert_true(raw.contains("<0003> <00E9>"))
  // U+0020 SPACE must win over U+00A0 NBSP for shared GID 4.
  assert_true(raw.contains("<0004> <0020>"))
  let container = @reader.PdfContainer::open_bytes(out.pdf_bytes)
  assert_eq(container.pages().length(), 1)
  // Automatic OS/2 fsType=0x0002 rejection WITHOUT explicit font_licenses.
  let restricted_ttf = build_test_ttf(0x0002)
  try
    @vectorpdf.export_vector_pdf(
      [page],
      options={
        ..@vectorpdf.VectorPdfOptions::default(),
        embed_font_requested: true,
      },
      font_env=Some(font_env),
      font_programs=[
        { face_id: 77UL, sfnt_bytes: restricted_ttf, face_index: 0, },
      ],
      cancel=@base.CancellationToken::new(),
    )
  catch {
    @base.PermissionDenied(detail~, ..) =>
      assert_true(detail.contains("font_export_not_licensed"))
    other => fail("expected PermissionDenied, got \{Repr(other)}")
  } noraise {
    _ => fail("expected restricted SFNT binary to be rejected automatically")
  }
  // BitmapOnly fsType=0x0200 rejected for embedding.
  let bitmap_ttf = build_test_ttf(0x0200)
  try
    @vectorpdf.export_vector_pdf(
      [page],
      options={
        ..@vectorpdf.VectorPdfOptions::default(),
        embed_font_requested: true,
      },
      font_env=Some(font_env),
      font_programs=[{ face_id: 77UL, sfnt_bytes: bitmap_ttf, face_index: 0, }],
      cancel=@base.CancellationToken::new(),
    )
  catch {
    @base.PermissionDenied(..) => ()
    other => fail("expected PermissionDenied, got \{Repr(other)}")
  } noraise {
    _ => fail("expected bitmap-only SFNT binary to be rejected for embedding")
  }
}

///|
test "WinAnsi without SFNT succeeds; non-WinAnsi fails closed by default, substitutes with lossy_fallback, and succeeds with covering SFNT" {
  let syn_face = @fonts.FontFaceMetrics::new(
    face_id=1UL,
    version=1UL,
    family="Helvetica",
    default_advance_units=Some(500),
    covers_unmapped=true,
  )
  let syn_env = @fonts.LayoutFontEnv::new(primary_family="Helvetica", faces=[
    syn_face,
  ])
  // 1. Pure ASCII + WinAnsi ("Hello café — 100€") without SFNT succeeds cleanly.
  let winansi_out = @vectorpdf.export_vector_pdf(
    [
      mk_glyph_page(
        1UL,
        make_synthetic_glyphs(syn_face, "Hello café — 100€"),
      ),
    ],
    options={
      ..@vectorpdf.VectorPdfOptions::default(),
      compress_streams: false,
    },
    font_env=Some(syn_env),
  )
  assert_eq(winansi_out.metrics.substituted_glyph_count, 0)
  assert_eq(winansi_out.metrics.missing_codepoints, [])
  let winansi_raw = bytes_to_ascii(winansi_out.pdf_bytes)
  assert_true(winansi_raw.contains("<E9> <00E9>"))
  assert_true(winansi_raw.contains("<97> <2014>"))
  assert_true(winansi_raw.contains("<80> <20AC>"))
  // 2. Non-WinAnsi ("Hello 中文测试 café Ω") without SFNT and default lossy_fallback=false FAILS CLOSED.
  let cjk_text = "Hello 中文测试 café Ω"
  let cjk_page = mk_glyph_page(1UL, make_synthetic_glyphs(syn_face, cjk_text))
  try
    @vectorpdf.export_vector_pdf(
      [cjk_page],
      options=@vectorpdf.VectorPdfOptions::default(),
      font_env=Some(syn_env),
    )
  catch {
    @base.UnsupportedConstruct(reason~) => {
      assert_true(reason.contains("missing_font_coverage_for_unicode"))
      assert_true(reason.contains("U+4E2D"))
      assert_true(reason.contains("U+03A9"))
    }
    other => fail("expected UnsupportedConstruct, got \{Repr(other)}")
  } noraise {
    _ => fail("expected non-WinAnsi without covering SFNT to fail closed")
  }
  // 3. Same non-WinAnsi with explicit lossy_fallback=true substitutes `?` and records metrics.
  let lossy_out = @vectorpdf.export_vector_pdf(
    [cjk_page],
    options={
      ..@vectorpdf.VectorPdfOptions::default(),
      compress_streams: false,
      lossy_fallback: true,
    },
    font_env=Some(syn_env),
  )
  assert_eq(lossy_out.metrics.substituted_glyph_count, 5)
  assert_eq(lossy_out.metrics.missing_codepoints, [
    0x4E2D, 0x6587, 0x6D4B, 0x8BD5, 0x03A9,
  ])
  assert_true(bytes_to_ascii(lossy_out.pdf_bytes).contains("<E9> <00E9>"))
  // 4. Covering SFNT embeds by default (Type0 + FontFile2) with 0 substitutions.
  let uni_ttf = build_unicode_test_ttf(unique_codepoints(cjk_text))
  let sfnt_face = @fonts.FontFaceMetrics::from_sfnt(
    uni_ttf[:],
    face_id=88UL,
    version=1UL,
    family_override="UniSans",
  )
  let sfnt_env = @fonts.LayoutFontEnv::new(primary_family="UniSans", faces=[
    sfnt_face,
  ])
  let sfnt_page = mk_glyph_page(
    88UL,
    make_synthetic_glyphs(sfnt_face, cjk_text),
  )
  let sfnt_prog : ReadOnlyArray[@vectorpdf.VectorPdfFontProgram] = [
    { face_id: 88UL, sfnt_bytes: uni_ttf, face_index: 0, },
  ]
  let out = @vectorpdf.export_vector_pdf(
    [sfnt_page],
    options={
      ..@vectorpdf.VectorPdfOptions::default(),
      compress_streams: false,
    },
    font_env=Some(sfnt_env),
    font_programs=sfnt_prog,
  )
  assert_eq(out.metrics.substituted_glyph_count, 0)
  assert_eq(out.metrics.missing_codepoints, [])
  let raw = bytes_to_ascii(out.pdf_bytes)
  for tok in ["<4E2D>", "<6587>", "<6D4B>", "<8BD5>", "<00E9>", "<03A9>"] {
    assert_true(raw.contains(tok))
  }
  assert_true(raw.contains("/Subtype /Type0") && raw.contains("/FontFile2"))
}

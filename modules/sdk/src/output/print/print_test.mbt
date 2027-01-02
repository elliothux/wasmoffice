///|
fn make_node(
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
fn make_sample_image(
  img_id : UInt64,
  width : Int32,
  height : Int32,
  alpha : Byte,
) -> @print.OutputImageAsset {
  let buf : Array[Byte] = []
  for _ in 0..<(width * height) {
    buf.push(b'\x20')
    buf.push(b'\x80')
    buf.push(b'\xE0')
    buf.push(alpha)
  }
  {
    img_id,
    img_ver: 1UL,
    width,
    height,
    rgba_pixels: Bytes::from_array(buf[:]),
  }
}

///|
fn make_source_page(
  index : Int32,
  width : Double,
  height : Double,
  face_id : UInt64,
) -> @print.PrintPageSource {
  let rect : @scene.Rect = { x: 20.0, y: 20.0, w: width - 40.0, h: 40.0, }
  let glyph_map : Map[UInt32, String] = Map([(1U, "P"), (2U, "g")])
  let by_face : Map[UInt64, Map[UInt32, String]] = Map([(face_id, glyph_map)])
  {
    page_index: index,
    source_width_pt: width,
    source_height_pt: height,
    scene_nodes: [
      make_node(
        1UL,
        rect,
        @scene.FillRect(
          rect~,
          color=@scene.Rgba8::new(b'\xEE', b'\xF2', b'\xFF', b'\xFF'),
        ),
      ),
      make_node(
        2UL,
        { x: 30.0, y: 45.0, w: 60.0, h: 14.0, },
        @scene.Glyphs(
          face_id~,
          face_ver=1UL,
          font_size=12.0,
          color=@scene.Rgba8::new(b'\x11', b'\x11', b'\x11', b'\xFF'),
          integer_snap=false,
          glyphs=[
            { glyph_id: 1U, x: 30.0, y: 45.0, },
            { glyph_id: 2U, x: 38.0, y: 45.0, },
          ],
        ),
      ),
    ],
    font_glyph_unicode: Some(by_face),
    images: [],
  }
}

///|
fn approx_eq(a : Double, b : Double, eps : Double) -> Bool {
  (a - b).abs() <= eps
}

///|
test "page_range All, Range, and Explicit select exact ordered pages" {
  let pages : ReadOnlyArray[@print.PrintPageSource] = [
    make_source_page(0, 612.0, 792.0, 1UL),
    make_source_page(1, 612.0, 792.0, 1UL),
    make_source_page(2, 612.0, 792.0, 1UL),
    make_source_page(3, 612.0, 792.0, 1UL),
  ]
  let cancel = @base.CancellationToken::new()
  let all_out = @print.prepare_print_job(
    pages,
    @print.PrintJobConfig::default(),
    None,
    cancel~,
  )
  assert_eq(all_out.total_source_pages, 4)
  assert_eq(all_out.selected_pages, 4)
  assert_eq(all_out.pages.length(), 4)
  let range_cfg : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    page_range: @print.Range(start_page=2, end_page=3),
  }
  let range_out = @print.prepare_print_job(pages, range_cfg, None, cancel~)
  assert_eq(range_out.total_source_pages, 4)
  assert_eq(range_out.selected_pages, 2)
  assert_eq(range_out.pages[0].layout.source_page_index, 1)
  assert_eq(range_out.pages[0].layout.output_page_number, 1)
  assert_eq(range_out.pages[1].layout.source_page_index, 2)
  assert_eq(range_out.pages[1].layout.output_page_number, 2)
  let exp_cfg : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    page_range: @print.Explicit([4, 1]),
  }
  let exp_out = @print.prepare_print_job(pages, exp_cfg, None, cancel~)
  assert_eq(exp_out.selected_pages, 2)
  assert_eq(exp_out.pages[0].layout.source_page_index, 3)
  assert_eq(exp_out.pages[1].layout.source_page_index, 0)
  let bad_cfg : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    page_range: @print.Range(start_page=3, end_page=5),
  }
  try @print.prepare_print_job(pages, bad_cfg, None, cancel~) catch {
    @base.OutOfBounds(..) => ()
    other => fail("expected OutOfBounds, got \{Repr(other)}")
  } noraise {
    _ => fail("expected invalid page range to fail")
  }
}

///|
test "Letter and A4 honor Portrait and Landscape orientation plus scale modes" {
  let pages : ReadOnlyArray[@print.PrintPageSource] = [
    make_source_page(0, 612.0, 792.0, 1UL),
  ]
  let cancel = @base.CancellationToken::new()
  let cfg_a4_land : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    paper_size: @print.A4,
    orientation: @print.Landscape,
    scale: @print.FitToPage,
    margin_pt: 20.0,
  }
  let out_a4 = @print.prepare_print_job(pages, cfg_a4_land, None, cancel~)
  let l = out_a4.pages[0].layout
  assert_true(approx_eq(l.paper_width_pt, 841.89, 0.01))
  assert_true(approx_eq(l.paper_height_pt, 595.28, 0.01))
  assert_true(approx_eq(l.scale_factor, 555.28 / 792.0, 0.0001))
  assert_true(approx_eq(l.offset_y_pt, 20.0, 0.01))
  let expected_ox = 20.0 + (801.89 - 612.0 * l.scale_factor) * 0.5
  assert_true(approx_eq(l.offset_x_pt, expected_ox, 0.01))
  let cfg_pct : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    paper_size: @print.Letter,
    orientation: @print.Portrait,
    scale: @print.Percent(50.0),
    margin_pt: 36.0,
  }
  let out_pct = @print.prepare_print_job(pages, cfg_pct, None, cancel~)
  let lp = out_pct.pages[0].layout
  assert_true(approx_eq(lp.paper_width_pt, 612.0, 0.01))
  assert_true(approx_eq(lp.paper_height_pt, 792.0, 0.01))
  assert_true(approx_eq(lp.scale_factor, 0.5, 0.0001))
  let bad_paper : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    paper_size: @print.Custom(width_pt=0.0, height_pt=792.0),
  }
  try @print.prepare_print_job(pages, bad_paper, None, cancel~) catch {
    @base.InvalidTarget(..) => ()
    other => fail("expected InvalidTarget, got \{Repr(other)}")
  } noraise {
    _ => fail("expected invalid paper size to fail")
  }
  let bad_scale : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    scale: @print.Percent(-10.0),
  }
  try @print.prepare_print_job(pages, bad_scale, None, cancel~) catch {
    @base.InvalidTarget(..) => ()
    other => fail("expected InvalidTarget, got \{Repr(other)}")
  } noraise {
    _ => fail("expected negative scale to fail")
  }
}

///|
test "worksheet_print_area, slide_dimensions, and pdf_rotation transform layout accurately" {
  let pages : ReadOnlyArray[@print.PrintPageSource] = [
    make_source_page(0, 800.0, 600.0, 1UL),
  ]
  let cancel = @base.CancellationToken::new()
  let ws_area : @scene.Rect = { x: 100.0, y: 50.0, w: 300.0, h: 200.0, }
  let ws_cfg : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    paper_size: @print.Letter,
    orientation: @print.Landscape,
    scale: @print.FitToPage,
    margin_pt: 0.0,
    worksheet_print_area: Some(ws_area),
  }
  let ws_out = @print.prepare_print_job(pages, ws_cfg, None, cancel~)
  let wsl = ws_out.pages[0].layout
  assert_eq(wsl.source_rect, ws_area)
  assert_eq(ws_out.pages[0].scene_nodes.length(), 8)
  assert_eq(ws_out.total_draw_ops, 8)
  let t = wsl.transform
  let tx = t.a * 100.0 + t.c * 50.0 + t.e
  let ty = t.b * 100.0 + t.d * 50.0 + t.f
  assert_true(approx_eq(tx, wsl.offset_x_pt, 0.001))
  assert_true(approx_eq(ty, wsl.offset_y_pt, 0.001))
  let rot_cfg : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    paper_size: @print.Letter,
    orientation: @print.Portrait,
    scale: @print.FitToPage,
    margin_pt: 0.0,
    slide_dimensions: Some((720.0, 405.0)),
    pdf_rotation: Some(90),
  }
  let rot_out = @print.prepare_print_job(pages, rot_cfg, None, cancel~)
  let rl = rot_out.pages[0].layout
  assert_eq(rl.pdf_rotation_deg, 90)
  assert_true(approx_eq(rl.source_rect.w, 720.0, 0.01))
  assert_true(approx_eq(rl.source_rect.h, 405.0, 0.01))
  assert_true(approx_eq(rl.scale_factor, 792.0 / 720.0, 0.0001))
  let bad_rot : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    pdf_rotation: Some(45),
  }
  try @print.prepare_print_job(pages, bad_rot, None, cancel~) catch {
    @base.InvalidTarget(..) => ()
    other => fail("expected InvalidTarget, got \{Repr(other)}")
  } noraise {
    _ => fail("expected non-90 rotation to fail")
  }
}

///|
test "font print license denies Restricted fsType and allows Preview & Print" {
  let pages : ReadOnlyArray[@print.PrintPageSource] = [
    make_source_page(0, 612.0, 792.0, 7UL),
    make_source_page(1, 612.0, 792.0, 99UL),
  ]
  let cancel = @base.CancellationToken::new()
  let restricted = @print.OutputFontLicense::from_os2(
    face_id=7UL,
    family="PrivateCorpSans",
    os2_version=Some(4),
    fs_type_raw=Some(0x0002),
  )
  assert_true(!restricted.print_allowed)
  assert_true(!restricted.embed_allowed)
  let denied_cfg : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    font_licenses: [restricted],
  }
  try @print.prepare_print_job(pages, denied_cfg, None, cancel~) catch {
    @base.PermissionDenied(detail~, ..) =>
      assert_true(detail.contains("font_print_not_licensed"))
    other => fail("expected PermissionDenied, got \{Repr(other)}")
  } noraise {
    _ => fail("expected restricted font print to fail")
  }
  let only_p2 : @print.PrintJobConfig = {
    ..denied_cfg,
    page_range: @print.Explicit([2]),
  }
  let p2_out = @print.prepare_print_job(pages, only_p2, None, cancel~)
  assert_eq(p2_out.selected_pages, 1)
  let preview = @print.OutputFontLicense::from_os2(
    face_id=7UL,
    family="PreviewPrintSans",
    os2_version=Some(4),
    fs_type_raw=Some(0x0004),
  )
  assert_true(preview.print_allowed)
  assert_true(preview.embed_allowed)
  let ok_cfg : @print.PrintJobConfig = {
    ..@print.PrintJobConfig::default(),
    font_licenses: [preview],
  }
  let ok_out = @print.prepare_print_job(pages, ok_cfg, None, cancel~)
  assert_eq(ok_out.selected_pages, 2)
}

///|
test "cancelled token aborts print job and validates corrupted image asset" {
  let pages : ReadOnlyArray[@print.PrintPageSource] = [
    make_source_page(0, 612.0, 792.0, 1UL),
  ]
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="user aborted print")
  try
    @print.prepare_print_job(
      pages,
      @print.PrintJobConfig::default(),
      None,
      cancel~,
    )
  catch {
    @base.Cancelled(reason~) => assert_eq(reason, "user aborted print")
    other => fail("expected Cancelled, got \{Repr(other)}")
  } noraise {
    _ => fail("expected cancelled job to fail")
  }
  let bad_img : @print.OutputImageAsset = {
    img_id: 10UL,
    img_ver: 1UL,
    width: 2,
    height: 2,
    rgba_pixels: b"\x00\x01\x02",
  }
  let bad_page : @print.PrintPageSource = { ..pages[0], images: [bad_img], }
  try
    @print.prepare_print_job(
      [bad_page],
      @print.PrintJobConfig::default(),
      None,
      cancel=@base.CancellationToken::new(),
    )
  catch {
    @base.CorruptFormat(..) => ()
    other => fail("expected CorruptFormat, got \{Repr(other)}")
  } noraise {
    _ => fail("expected bad image asset to fail")
  }
  let valid_img = make_sample_image(10UL, 2, 2, b'\x80')
  let ok_page : @print.PrintPageSource = { ..pages[0], images: [valid_img], }
  let ok_out = @print.prepare_print_job(
    [ok_page],
    @print.PrintJobConfig::default(),
    None,
    cancel=@base.CancellationToken::new(),
  )
  assert_eq(ok_out.selected_pages, 1)
}

///|
test "font_env family-level denial and merge_font_licenses prevent widening restricted licenses" {
  let face = @fonts.FontFaceMetrics::new(
    face_id=42UL,
    version=1UL,
    family="PrivateCorpSans",
  )
  let font_env = @fonts.LayoutFontEnv::new(primary_family="PrivateCorpSans", faces=[
    face,
  ])
  let pages : ReadOnlyArray[@print.PrintPageSource] = [
    make_source_page(0, 612.0, 792.0, 42UL),
  ]
  let family_denied = @print.OutputFontLicense::from_os2(
    face_id=999UL,
    family="privatecorpsans",
    os2_version=Some(4),
    fs_type_raw=Some(0x0002),
  )
  try
    @print.prepare_print_job(
      pages,
      { ..@print.PrintJobConfig::default(), font_licenses: [family_denied], },
      Some(font_env),
      cancel=@base.CancellationToken::new(),
    )
  catch {
    @base.PermissionDenied(detail~, ..) =>
      assert_true(detail.contains("PrivateCorpSans"))
    other => fail("expected PermissionDenied, got \{Repr(other)}")
  } noraise {
    _ => fail("expected family-level restricted font print to fail")
  }
  let base_restricted = @print.OutputFontLicense::from_os2(
    face_id=42UL,
    family="PrivateCorpSans",
    os2_version=Some(4),
    fs_type_raw=Some(0x0002),
  )
  let host_allow = @print.OutputFontLicense::from_permissions(
    face_id=42UL,
    family="PrivateCorpSans",
    permissions=@fonts.FontPermissions::all_allowed(),
    print_allowed=true,
    embed_allowed=true,
  )
  let merged = @print.merge_font_licenses([base_restricted], [host_allow])
  assert_eq(merged.length(), 1)
  assert_true(!merged[0].print_allowed)
  assert_true(!merged[0].embed_allowed)
}

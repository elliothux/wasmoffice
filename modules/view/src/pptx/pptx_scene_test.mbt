///|
/// Black-box tests for `wasmoffice/view/pptx`:
/// - 300-slide windowed projection (`last_visited_slides == 1`, unloaded slides untouched)
/// - Theme color propagation (`accent1`) with zero delta ops on explicit RGB shapes/series
/// - Single-shape edit minimal delta + exact node-for-node parity via `ScenePlayer`
/// - Chart cache projection, height scaling, and negative-control missing-point check
/// - Fast path + guarded `project_overlays_only` (`doc_version` mismatch, non-finite, budget)
/// - Font-env version bump and same-revision distinct `SlideData` cache invalidation

///|
fn make_pptx_test_font_env() -> (
  @fonts.LayoutFontEnv,
  ReadOnlyArray[@scene.ResourceRef],
) {
  let latin = @fonts.FontFaceMetrics::new(
    face_id=11UL,
    version=1UL,
    family="BodyFont",
    weight=400,
    italic=false,
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    languages=["en"],
    glyph_map=@fonts.glyph_range_map(0x20U, 0x7EU, 500, glyph_id_base=1U),
    default_advance_units=Some(500),
    covers_unmapped=false,
    glyph_id_salt=0U,
  )
  let env = @fonts.LayoutFontEnv::new(primary_family="BodyFont", faces=[latin])
  let refs : ReadOnlyArray[@scene.ResourceRef] = [
    @scene.ResourceRef::new(11UL, 1UL, @scene.FontFace),
  ]
  (env, refs)
}

///|
fn default_pptx_vp() -> @scene.ViewportSpec {
  {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 720.0,
    height: 540.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
}

///|
fn make_emu_bounds(
  x_pt : Int64,
  y_pt : Int64,
  w_pt : Int64,
  h_pt : Int64,
) -> @pmodel.ShapeBoundsEmu {
  @pmodel.ShapeBoundsEmu::new(
    x=x_pt * 12700L,
    y=y_pt * 12700L,
    cx=w_pt * 12700L,
    cy=h_pt * 12700L,
  ) catch {
    _ => abort("invalid test shape bounds")
  }
}

///|
fn make_theme(
  accent1~ : (Byte, Byte, Byte) = (b'\x25', b'\x63', b'\xEB'),
  revision~ : UInt64 = 0UL,
) -> @pmodel.ThemeModel {
  @pmodel.ThemeModel::new(
    part_path="ppt/theme/theme1.xml",
    colors=[
      ("dk1", b'\x10', b'\x18', b'\x28'),
      ("lt1", b'\xFF', b'\xFF', b'\xFF'),
      ("accent1", accent1.0, accent1.1, accent1.2),
      ("accent2", b'\x16', b'\xA3', b'\x4A'),
    ],
    major_font="BodyFont",
    minor_font="BodyFont",
    revision~,
  )
}

///|
fn make_test_chart_cache(
  s0_values : ReadOnlyArray[Double?],
  s1_values : ReadOnlyArray[Double?],
  chart_type~ : String = "bar",
  title~ : String = "Quarterly Sales",
) -> @pmodel.ChartCacheData {
  {
    title,
    chart_type,
    categories: ReadOnlyArray::from_array([Some("Q1"), Some("Q2"), Some("Q3")]),
    series: ReadOnlyArray::from_array([
      {
        name: "ThemeSeries",
        formula_ref: "Sheet1!$B$2:$B$4",
        plot_type: chart_type,
        values: s0_values,
        x_values: ReadOnlyArray::from_array([]),
        color: Some(@pmodel.ThemeScheme(slot="accent1")),
      },
      {
        name: "ExplicitSeries",
        formula_ref: "Sheet1!$C$2:$C$4",
        plot_type: chart_type,
        values: s1_values,
        x_values: ReadOnlyArray::from_array([]),
        color: Some(@pmodel.Rgb(r=b'\x00', g=b'\x80', b=b'\x40', a=b'\xFF')),
      },
    ]),
  }
}

///|
fn make_player(refs : ReadOnlyArray[@scene.ResourceRef]) -> @scene.ScenePlayer {
  let p = @scene.ScenePlayer::new()
  for r in refs {
    p.register_resource(r)
  }
  p
}

///|
fn assert_matches_full(
  player : @scene.ScenePlayer,
  projector : @pptx.PptxSlideProjector,
  state : @pmodel.PresentationState,
  slide_index : Int32,
  env : @fonts.LayoutFontEnv,
  vp : @scene.ViewportSpec,
  doc_version : UInt64,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  refs : ReadOnlyArray[@scene.ResourceRef],
  label : String,
) -> Unit raise {
  let full = match
    projector.project_full_slide_window(
      state,
      slide_index,
      env,
      vp,
      doc_version~,
      overlays~,
    ) {
    Ok(f) => f
    Err(e) => fail("\{label}: full projection failed: \{e}")
  }
  let p_full = make_player(refs)
  match p_full.apply_scene_frame(full) {
    @scene.Applied(..) => ()
    other => fail("\{label}: full apply failed: \{Repr(other)}")
  }
  assert_eq(
    player.snapshot_nodes_sorted(),
    p_full.snapshot_nodes_sorted(),
    msg="\{label}: node parity mismatch vs full reset",
  )
  assert_eq(
    player.overlays(),
    p_full.overlays(),
    msg="\{label}: overlay parity mismatch vs full reset",
  )
}

///|
fn fill_rect_nodes_with_color(
  nodes : ReadOnlyArray[@scene.DrawNode],
  color : @scene.Rgba8,
) -> Array[@scene.DrawNode] {
  let out : Array[@scene.DrawNode] = []
  for n in nodes {
    match n.op {
      @scene.FillRect(color=c, ..) if c == color => out.push(n)
      _ => ()
    }
  }
  out.sort_by((a, b) => a.bounds.x.compare(b.bounds.x))
  out
}

///|
fn node_ids_in_frame_ops(
  ops : ReadOnlyArray[@scene.SceneDeltaOp],
) -> Map[UInt64, Bool] {
  let touched : Map[UInt64, Bool] = Map([])
  for op in ops {
    match op {
      @scene.InsertNode(n) | @scene.UpdateNode(n) => touched[n.id] = true
      @scene.RemoveNode(node_id~) => touched[node_id] = true
      _ => ()
    }
  }
  touched
}

///|
fn make_rich_slide(
  slide_id : @base.NodeId,
  part_path : String,
  title_text : String,
  cache : @pmodel.ChartCacheData?,
  revision~ : UInt64 = 1UL,
) -> @pmodel.SlideData {
  let shapes : Array[@pmodel.ShapeModel] = [
    @pmodel.ShapeModel::new(
      shape_id=1U,
      name="TitleBox",
      kind=@pmodel.TextBox,
      bounds_emu=make_emu_bounds(36L, 24L, 648L, 60L),
      paragraphs=ReadOnlyArray::from_array([title_text]),
      fill=Some(@pmodel.ThemeScheme(slot="accent1")),
      stroke=Some(@pmodel.ThemeScheme(slot="dk1")),
      stroke_width_emu=12700L,
    ),
    @pmodel.ShapeModel::new(
      shape_id=2U,
      name="FixedRgbBox",
      kind=@pmodel.Rectangle,
      bounds_emu=make_emu_bounds(36L, 100L, 180L, 80L),
      paragraphs=ReadOnlyArray::from_array(["Static RGB"]),
      fill=Some(@pmodel.Rgb(r=b'\x11', g=b'\x22', b=b'\x33', a=b'\xFF')),
      stroke=Some(@pmodel.Rgb(r=b'\x44', g=b'\x55', b=b'\x66', a=b'\xFF')),
      stroke_width_emu=12700L,
    ),
    @pmodel.ShapeModel::new(
      shape_id=3U,
      name="RevenueChart",
      kind=@pmodel.Chart(
        rel_id="rId3",
        chart_part="ppt/charts/chart1.xml",
        embedded_xlsx_part=Some("ppt/embeddings/wb1.xlsx"),
        external_link=false,
        cache~,
      ),
      bounds_emu=make_emu_bounds(240L, 100L, 440L, 280L),
    ),
    @pmodel.ShapeModel::new(
      shape_id=4U,
      name="LogoImage",
      kind=@pmodel.Picture(rel_id="rId4", target_part="ppt/media/image1.png"),
      bounds_emu=make_emu_bounds(36L, 210L, 180L, 100L),
    ),
    @pmodel.ShapeModel::new(
      shape_id=5U,
      name="ProcessFlow",
      kind=@pmodel.SmartArt(
        data_part=Some("ppt/diagrams/data1.xml"),
        drawing_part=Some("ppt/diagrams/drawing1.xml"),
      ),
      bounds_emu=make_emu_bounds(36L, 330L, 180L, 100L),
    ),
  ]
  @pmodel.SlideData::new(
    slide_id~,
    part_path~,
    shapes=ReadOnlyArray::from_array(shapes),
    revision~,
  )
}

///|
test "300-slide deck projects only requested visible slide and rejects unloaded or out-of-bounds" {
  let (env, refs) = make_pptx_test_font_env()
  let vp = default_pptx_vp()
  let slots : Array[@pmodel.SlideSlot] = []
  for i in 0..<300 {
    let sid = @base.NodeId::new((i + 1).to_uint64())
    let part = "ppt/slides/slide\{i + 1}.xml"
    let loaded = if i == 299 {
      Some(
        make_rich_slide(
          sid,
          part,
          "Slide 300 Heading",
          Some(
            make_test_chart_cache(
              ReadOnlyArray::from_array([Some(10.0), Some(25.0), Some(15.0)]),
              ReadOnlyArray::from_array([Some(5.0), Some(10.0), Some(20.0)]),
            ),
          ),
        ),
      )
    } else {
      None
    }
    slots.push(
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path=part,
        rel_id="rId\{i + 1}",
        loaded~,
      ),
    )
  }
  let state = @pmodel.PresentationState::new(
    slides=slots,
    theme=make_theme(),
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
  )
  let projector = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)

  // Slides 0..298 are unloaded; requesting slide 299 must succeed without touching them.
  let frame = match
    projector.project_slide_window(state, 299, env, vp, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("slide 299 projection failed: \{e}")
  }
  assert_eq(projector.last_visited_slides(), 1)
  assert_eq(projector.last_affected_shapes(), 5)
  assert_true(projector.last_built_content_nodes() > 10)
  assert_eq(projector.last_slide_rev(), 1UL)
  assert_eq(projector.last_theme_rev(), 0UL)
  match player.apply_scene_frame(frame) {
    @scene.Applied(generation=1UL, overlay_only=false, ..) => ()
    other => fail("unexpected apply outcome: \{Repr(other)}")
  }
  assert_matches_full(
    player,
    projector,
    state,
    299,
    env,
    vp,
    1UL,
    [],
    refs,
    "slide_300_initial",
  )

  // Verify slide background matches 720x540pt (9144000/12700 x 6858000/12700).
  let nodes = player.snapshot_nodes_sorted()
  match nodes[0].op {
    @scene.FillRect(rect~, ..) => {
      assert_eq(rect.w, 720.0)
      assert_eq(rect.h, 540.0)
    }
    other => fail("expected slide background FillRect, got \{Repr(other)}")
  }

  // Unloaded slide and out-of-bounds slide fail without advancing generation.
  let gen = projector.current_generation()
  match projector.project_slide_window(state, 0, env, vp, doc_version=1UL) {
    Err(msg) => assert_true(msg.contains("slide_not_loaded"))
    Ok(_) => fail("expected slide_not_loaded error")
  }
  match projector.project_slide_window(state, 300, env, vp, doc_version=1UL) {
    Err(msg) => assert_true(msg.contains("slide_index_out_of_bounds"))
    Ok(_) => fail("expected slide_index_out_of_bounds error")
  }
  assert_eq(projector.current_generation(), gen)
}

///|
test "theme accent1 change updates theme-bound shape and chart series only (0 ops on explicit RGB)" {
  let (env, refs) = make_pptx_test_font_env()
  let vp = default_pptx_vp()
  let sid = @base.NodeId::new(1UL)
  let slide = make_rich_slide(
    sid,
    "ppt/slides/slide1.xml",
    "Theme Test",
    Some(
      make_test_chart_cache(
        ReadOnlyArray::from_array([Some(10.0), Some(20.0), Some(30.0)]),
        ReadOnlyArray::from_array([Some(5.0), Some(15.0), Some(25.0)]),
      ),
    ),
  )
  let state1 = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide),
      ),
    ],
    theme=make_theme(accent1=(b'\x25', b'\x63', b'\xEB')),
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
    theme_rev=1UL,
  )
  let projector = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)
  let f1 = match
    projector.project_slide_window(state1, 0, env, vp, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("initial theme projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(f1))

  let rgb_fill = @scene.Rgba8::new(b'\x11', b'\x22', b'\x33', b'\xFF')
  let rgb_series = @scene.Rgba8::new(b'\x00', b'\x80', b'\x40', b'\xFF')
  let blue = @scene.Rgba8::new(b'\x25', b'\x63', b'\xEB', b'\xFF')
  let red = @scene.Rgba8::new(b'\xDC', b'\x26', b'\x26', b'\xFF')

  let before_nodes = player.snapshot_nodes_sorted()
  let rgb_shape_nodes = fill_rect_nodes_with_color(before_nodes, rgb_fill)
  assert_eq(rgb_shape_nodes.length(), 1)
  let rgb_series_nodes = fill_rect_nodes_with_color(before_nodes, rgb_series)
  assert_eq(rgb_series_nodes.length(), 3)
  let blue_nodes = fill_rect_nodes_with_color(before_nodes, blue)
  // 1 theme-bound Rectangle/TextBox fill + 3 series-0 chart bars = 4 blue FillRect nodes.
  assert_eq(blue_nodes.length(), 4)

  // Change accent1 from blue to red.
  let next_theme = state1
    .theme()
    .with_color("accent1", b'\xDC', b'\x26', b'\x26')
  let state2 = state1.with_theme(
    next_theme,
    content_rev=@base.ContentRevision::new(1UL),
    theme_rev=2UL,
  )
  let f2 = match
    projector.project_slide_window(state2, 0, env, vp, doc_version=2UL) {
    Ok(f) => f
    Err(e) => fail("theme delta projection failed: \{e}")
  }
  assert_eq(projector.last_visited_slides(), 1)
  assert_eq(projector.last_theme_rev(), 2UL)
  // Only Shape 1 (TitleBox) and Shape 3 (RevenueChart) are bound to accent1.
  assert_eq(projector.last_affected_shapes(), 2)
  let touched = node_ids_in_frame_ops(f2.ops())
  assert_eq(touched.length(), 4)
  assert_true(!touched.contains(rgb_shape_nodes[0].id))
  for n in rgb_series_nodes {
    assert_true(!touched.contains(n.id))
  }
  for n in blue_nodes {
    assert_true(touched.contains(n.id))
  }

  match player.apply_scene_frame(f2) {
    @scene.Applied(generation=2UL, doc_version=2UL, ..) => ()
    other => fail("unexpected apply outcome on theme delta: \{Repr(other)}")
  }
  assert_eq(
    fill_rect_nodes_with_color(player.snapshot_nodes_sorted(), blue).length(),
    0,
  )
  assert_eq(
    fill_rect_nodes_with_color(player.snapshot_nodes_sorted(), red).length(),
    4,
  )
  assert_matches_full(
    player,
    projector,
    state2,
    0,
    env,
    vp,
    2UL,
    [],
    refs,
    "theme_accent1_red",
  )
}

///|
test "single shape text edit emits minimal delta and matches full reset node-for-node" {
  let (env, refs) = make_pptx_test_font_env()
  let vp = default_pptx_vp()
  let sid = @base.NodeId::new(1UL)
  let slide1 = make_rich_slide(sid, "ppt/slides/slide1.xml", "Original", None)
  let state1 = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide1),
      ),
    ],
    theme=make_theme(),
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
  )
  let projector = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)
  let ov_a : ReadOnlyArray[@scene.OverlayItem] = [
    {
      kind: @scene.Caret,
      x: 40.0,
      y: 30.0,
      w: 2.0,
      h: 16.0,
      color: @scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
    },
  ]
  let ov_b : ReadOnlyArray[@scene.OverlayItem] = [
    {
      kind: @scene.Selection,
      x: 40.0,
      y: 30.0,
      w: 80.0,
      h: 18.0,
      color: @scene.Rgba8::new(b'\x25', b'\x63', b'\xEB', b'\x40'),
    },
  ]
  let f1 = match
    projector.project_slide_window(
      state1,
      0,
      env,
      vp,
      doc_version=1UL,
      overlays=ov_a,
    ) {
    Ok(f) => f
    Err(e) => fail("initial projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(f1))
  // Move overlay via project_overlays_only so reverting to ov_a during rebuild is tested too.
  let f_ov = match
    projector.project_overlays_only(
      ov_b,
      doc_id=0UL,
      doc_version=1UL,
      state=state1,
    ) {
    Ok(f) => f
    Err(e) => fail("overlay update failed: \{e}")
  }
  ignore(player.apply_scene_frame(f_ov))

  // Edit ONLY Shape 1's paragraph text.
  let next_shapes : Array[@pmodel.ShapeModel] = []
  for sh in slide1.shapes {
    if sh.shape_id == 1U {
      next_shapes.push(
        sh.with_paragraphs(ReadOnlyArray::from_array(["Edited Title"])),
      )
    } else {
      next_shapes.push(sh)
    }
  }
  let slide2 = slide1.with_updates(
    shapes=ReadOnlyArray::from_array(next_shapes),
  )
  let slot2 = state1.slide_at(0).unwrap().with_loaded(slide2, dirty=true)
  let state2 = state1.replace_slide_slot(
    slot2,
    content_rev=@base.ContentRevision::new(1UL),
  )
  let f2 = match
    projector.project_slide_window(
      state2,
      0,
      env,
      vp,
      doc_version=2UL,
      overlays=ov_a,
    ) {
    Ok(f) => f
    Err(e) => fail("shape edit delta failed: \{e}")
  }
  assert_eq(projector.last_visited_slides(), 1)
  assert_eq(projector.last_affected_shapes(), 1)
  assert_eq(projector.last_slide_rev(), slide2.revision)
  match player.apply_scene_frame(f2) {
    @scene.Applied(generation=3UL, doc_version=2UL, ..) => ()
    other => fail("unexpected apply outcome: \{Repr(other)}")
  }
  assert_matches_full(
    player, projector, state2, 0, env, vp, 2UL, ov_a, refs, "single_shape_edit",
  )
}

///|
test "overlay fast path, project_overlays_only guards, font bump, and distinct same-rev slide" {
  let (env, refs) = make_pptx_test_font_env()
  let vp = default_pptx_vp()
  let sid = @base.NodeId::new(1UL)
  let slide_a = make_rich_slide(
    sid,
    "ppt/slides/slide1.xml",
    "Alpha",
    None,
    revision=0UL,
  )
  let slide_b = make_rich_slide(
    sid,
    "ppt/slides/slide1.xml",
    "Beta!",
    None,
    revision=0UL,
  )
  let theme = make_theme()
  let state_a = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide_a),
      ),
    ],
    theme~,
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
  )
  // Distinct PresentationState wrapper sharing the exact same SlideData and ThemeModel.
  let state_a_clone = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide_a),
      ),
    ],
    theme~,
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
  )
  let state_b = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide_b),
      ),
    ],
    theme~,
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
  )
  let ov1 : ReadOnlyArray[@scene.OverlayItem] = [
    {
      kind: @scene.Caret,
      x: 50.0,
      y: 30.0,
      w: 2.0,
      h: 14.0,
      color: @scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
    },
  ]
  let ov2 : ReadOnlyArray[@scene.OverlayItem] = [
    {
      kind: @scene.Selection,
      x: 50.0,
      y: 30.0,
      w: 120.0,
      h: 16.0,
      color: @scene.Rgba8::new(b'\x25', b'\x63', b'\xEB', b'\x30'),
    },
  ]
  let proj = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)

  // Before any window is published, project_overlays_only rejects cleanly.
  assert_eq(
    proj.project_overlays_only(ov1, doc_id=0UL, doc_version=1UL, state=state_a),
    Err("no_published_window"),
  )
  assert_eq(proj.current_generation(), 0UL)

  // Initial publish.
  let f1 = match
    proj.project_slide_window(
      state_a,
      0,
      env,
      vp,
      doc_version=1UL,
      overlays=ov1,
    ) {
    Ok(f) => f
    Err(e) => fail("initial publish failed: \{e}")
  }
  ignore(player.apply_scene_frame(f1))

  // Fast path #1: physical_equal state.
  let f2 = match
    proj.project_slide_window(
      state_a,
      0,
      env,
      vp,
      doc_version=1UL,
      overlays=ov2,
    ) {
    Ok(f) => f
    Err(e) => fail("physical_equal fast path failed: \{e}")
  }
  assert_eq(proj.last_visited_slides(), 0)
  assert_eq(proj.last_affected_shapes(), 0)
  assert_eq(proj.last_built_content_nodes(), 0)
  match player.apply_scene_frame(f2) {
    @scene.Applied(
      generation=2UL,
      content_ops=0,
      content_bytes=0,
      overlay_only=true,
      ..
    ) => ()
    other =>
      fail("expected overlay-only apply on same state, got \{Repr(other)}")
  }

  // Fast path #2: distinct state sharing physical_equal SlideData + ThemeModel.
  let f3 = match
    proj.project_slide_window(
      state_a_clone,
      0,
      env,
      vp,
      doc_version=1UL,
      overlays=ov1,
    ) {
    Ok(f) => f
    Err(e) => fail("shared SlideData/Theme fast path failed: \{e}")
  }
  assert_eq(proj.last_visited_slides(), 0)
  assert_eq(proj.last_built_content_nodes(), 0)
  match player.apply_scene_frame(f3) {
    @scene.Applied(
      generation=3UL,
      content_ops=0,
      content_bytes=0,
      overlay_only=true,
      ..
    ) => ()
    other =>
      fail("expected overlay-only apply on shared refs, got \{Repr(other)}")
  }

  // Explicit project_overlays_only on matching doc_id/doc_version/state.
  let f4 = match
    proj.project_overlays_only(ov2, doc_id=0UL, doc_version=1UL, state=state_a) {
    Ok(f) => f
    Err(e) => fail("project_overlays_only failed: \{e}")
  }
  assert_eq(proj.last_visited_slides(), 0)
  assert_eq(proj.last_affected_shapes(), 0)
  assert_eq(proj.last_built_content_nodes(), 0)
  match player.apply_scene_frame(f4) {
    @scene.Applied(
      generation=4UL,
      content_ops=0,
      content_bytes=0,
      overlay_only=true,
      ..
    ) => ()
    other => fail("expected overlay-only apply, got \{Repr(other)}")
  }
  assert_matches_full(
    player, proj, state_a, 0, env, vp, 1UL, ov2, refs, "overlay_only_parity",
  )

  // Guard: mismatched doc_version rejects with zero generation bump.
  let gen_before = proj.current_generation()
  assert_eq(
    proj.project_overlays_only(ov1, doc_id=0UL, doc_version=2UL, state=state_a),
    Err("doc_version_mismatch: published=1, got=2"),
  )
  assert_eq(proj.current_generation(), gen_before)

  // Guard: non-finite overlay rejects with zero generation bump.
  let bad_ov : ReadOnlyArray[@scene.OverlayItem] = [
    {
      kind: @scene.Caret,
      x: 0.0 / 0.0,
      y: 0.0,
      w: 2.0,
      h: 10.0,
      color: @scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
    },
  ]
  assert_eq(
    proj.project_overlays_only(
      bad_ov,
      doc_id=0UL,
      doc_version=1UL,
      state=state_a,
    ),
    Err("non_finite_overlay"),
  )
  assert_eq(proj.current_generation(), gen_before)

  // Guard: budget overflow rejects with zero generation bump.
  let tiny_budget : @scene.WindowBudget = {
    max_resident_nodes: 2,
    max_resident_resources: 16,
    max_resident_bytes: 65536,
    max_ops_per_frame: 512,
  }
  match
    proj.project_overlays_only(
      ov1,
      doc_id=0UL,
      doc_version=1UL,
      state=state_a,
      budget=tiny_budget,
    ) {
    Err(msg) => assert_true(msg.contains("window_over_budget"))
    Ok(_) => fail("expected window_over_budget error")
  }
  assert_eq(proj.current_generation(), gen_before)

  // Distinct SlideData with SAME revision=0 and SAME doc_version=1 MUST rebuild (no stale fast path).
  let f5 = match
    proj.project_slide_window(
      state_b,
      0,
      env,
      vp,
      doc_version=1UL,
      overlays=ov1,
    ) {
    Ok(f) => f
    Err(e) => fail("distinct same-rev rebuild failed: \{e}")
  }
  assert_eq(proj.last_visited_slides(), 1)
  assert_eq(proj.last_affected_shapes(), 1)
  assert_true(proj.last_built_content_nodes() > 0)
  ignore(player.apply_scene_frame(f5))
  assert_matches_full(
    player, proj, state_b, 0, env, vp, 1UL, ov1, refs, "distinct_same_rev_slide",
  )

  // Font face version bump invalidates fast path cleanly.
  let face_v2 = @fonts.FontFaceMetrics::new(
    face_id=11UL,
    version=2UL,
    family="BodyFont",
    weight=400,
    italic=false,
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    languages=["en"],
    glyph_map=@fonts.glyph_range_map(0x20U, 0x7EU, 500, glyph_id_base=1U),
    default_advance_units=Some(500),
    covers_unmapped=false,
    glyph_id_salt=0U,
  )
  let env_v2 = env.with_face(face_v2)
  player.register_resource(@scene.ResourceRef::new(11UL, 2UL, @scene.FontFace))
  let f6 = match
    proj.project_slide_window(
      state_b,
      0,
      env_v2,
      vp,
      doc_version=1UL,
      overlays=ov1,
    ) {
    Ok(f) => f
    Err(e) => fail("font v2 rebuild failed: \{e}")
  }
  assert_eq(proj.last_visited_slides(), 1)
  assert_true(proj.last_built_content_nodes() > 0)
  ignore(player.apply_scene_frame(f6))
  let refs_v2 : ReadOnlyArray[@scene.ResourceRef] = [
    @scene.ResourceRef::new(11UL, 2UL, @scene.FontFace),
  ]
  assert_matches_full(
    player, proj, state_b, 0, env_v2, vp, 1UL, ov1, refs_v2, "font_v2_rebuild",
  )
}

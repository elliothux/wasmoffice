///|
/// Regression tests for P58.5 Carbon Review #1 fixes in `wasmoffice/view/pptx`:
/// - P0-6: fallback chart label font deps tracked under `label_sig` (not `title_sig`)
/// - P0-3: sparse positional values/categories, scatterChart x/y, combo bar+line
/// - P0-4: high-bit 32-bit `cNvPr/@id` (`0x80000001U`) & duplicate `cNvPr/@id`
/// - P0-6: `slide_index >= 4096` distinct IDs, bounds check, cross-doc/ABA `project_overlays_only` guard

///|
test "P0-6: fallback chart label tracks label_faces/label_missed and invalidates when label fallback loads" {
  let ascii_face = @fonts.FontFaceMetrics::new(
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
  let cjk_face = @fonts.FontFaceMetrics::new(
    face_id=22UL,
    version=1UL,
    family="FallbackLabel",
    weight=400,
    italic=false,
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    languages=["zh"],
    glyph_map=@fonts.glyph_range_map(0x4E00U, 0x4E10U, 1000, glyph_id_base=1U),
    default_advance_units=None,
    covers_unmapped=false,
    glyph_id_salt=0U,
  )
  let env1 = @fonts.LayoutFontEnv::new(
    primary_family="BodyFont",
    fallback_families=["FallbackLabel"],
    faces=[ascii_face],
  )
  let env2 = env1.with_face(cjk_face)
  let spec : @pptx.PptxSlideViewSpec = {
    ..@pptx.PptxSlideViewSpec::default(),
    title_style: {
      ..@text.TextStyle::default(),
      font_family: "TitleOnly",
      weight: 700,
    },
    label_style: {
      ..@text.TextStyle::default(),
      font_family: "BodyFont",
      weight: 400,
    },
  }
  let sid = @base.NodeId::new(1UL)
  let slide = @pmodel.SlideData::new(
    slide_id=sid,
    part_path="ppt/slides/slide1.xml",
    shapes=ReadOnlyArray::from_array([
      @pmodel.ShapeModel::new(
        shape_id=5U,
        name="\u4E00",
        kind=@pmodel.Chart(
          rel_id="rId1",
          chart_part="ppt/charts/chart1.xml",
          embedded_xlsx_part=None,
          external_link=false,
          cache=None,
        ),
        bounds_emu=make_emu_bounds(20L, 20L, 200L, 120L),
      ),
    ]),
    revision=1UL,
  )
  let state = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide),
      ),
    ],
    theme=make_theme(),
  )
  let proj = @pptx.PptxSlideProjector::new(spec~)
  let vp = default_pptx_vp()
  let _ = proj.project_slide_window(
    state,
    0,
    env1,
    vp,
    doc_id=1UL,
    doc_version=1UL,
  )
  // Adding cjk_face for label_style MUST invalidate fast path (not hit stale title_sig cache)!
  let _ = proj.project_slide_window(
    state,
    0,
    env2,
    vp,
    doc_id=1UL,
    doc_version=1UL,
  )
  assert_eq(proj.last_visited_slides(), 1)
  assert_true(proj.last_built_content_nodes() > 0)
}

///|
test "P0-3: sparse bar stays in Q3 slot, scatterChart renders x/y markers, and combo chart renders both plots" {
  let (env, refs) = make_pptx_test_font_env()
  let vp = default_pptx_vp()
  let sid = @base.NodeId::new(1UL)
  let blue = @scene.Rgba8::new(b'\x25', b'\x63', b'\xEB', b'\xFF')
  let green = @scene.Rgba8::new(b'\x16', b'\xA3', b'\x4A', b'\xFF')
  let sparse_combo = @pmodel.ShapeModel::new(
    shape_id=10U,
    name="Combo",
    kind=@pmodel.Chart(
      rel_id="rId1",
      chart_part="ppt/charts/chart1.xml",
      embedded_xlsx_part=None,
      external_link=false,
      cache=Some({
        title: "Sparse",
        chart_type: "bar",
        categories: ReadOnlyArray::from_array([
          Some("Q1"),
          Some("Q2"),
          Some("Q3"),
        ]),
        series: ReadOnlyArray::from_array([
          {
            name: "Bars",
            formula_ref: "",
            plot_type: "bar",
            values: ReadOnlyArray::from_array([Some(10.0), None, Some(30.0)]),
            x_values: ReadOnlyArray::from_array([]),
            color: Some(@pmodel.ThemeScheme(slot="accent1")),
          },
          {
            name: "Line",
            formula_ref: "",
            plot_type: "line",
            values: ReadOnlyArray::from_array([None, Some(20.0), None]),
            x_values: ReadOnlyArray::from_array([]),
            color: Some(@pmodel.ThemeScheme(slot="accent2")),
          },
        ]),
      }),
    ),
    bounds_emu=make_emu_bounds(0L, 0L, 360L, 200L),
  )
  let scatter = @pmodel.ShapeModel::new(
    shape_id=11U,
    name="Scatter",
    kind=@pmodel.Chart(
      rel_id="rId2",
      chart_part="ppt/charts/chart2.xml",
      embedded_xlsx_part=None,
      external_link=false,
      cache=Some({
        title: "XY",
        chart_type: "scatter",
        categories: ReadOnlyArray::from_array([]),
        series: ReadOnlyArray::from_array([
          {
            name: "Points",
            formula_ref: "",
            plot_type: "scatter",
            values: ReadOnlyArray::from_array([Some(5.0), Some(25.0)]),
            x_values: ReadOnlyArray::from_array([Some(0.0), Some(10.0)]),
            color: Some(@pmodel.ThemeScheme(slot="accent1")),
          },
        ]),
      }),
    ),
    bounds_emu=make_emu_bounds(380L, 0L, 300L, 200L),
  )
  let slide = @pmodel.SlideData::new(
    slide_id=sid,
    part_path="ppt/slides/slide1.xml",
    shapes=ReadOnlyArray::from_array([sparse_combo, scatter]),
    revision=1UL,
  )
  let state = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide),
      ),
    ],
    theme=make_theme(),
  )
  let proj = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)
  let frame = match
    proj.project_slide_window(state, 0, env, vp, doc_id=1UL, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("sparse/scatter/combo projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(frame))
  let blue_nodes = fill_rect_nodes_with_color(
    player.snapshot_nodes_sorted(),
    blue,
  )
  // 2 sparse bar nodes + 2 scatter marker nodes = 4 blue FillRect nodes.
  assert_eq(blue_nodes.length(), 4)
  // Bar at index 2 (Q3) sits roughly 2 slot-widths to the right of bar at index 0 (Q1)!
  let bar0_x = blue_nodes[0].bounds.x
  let bar2_x = blue_nodes[1].bounds.x
  let green_nodes = fill_rect_nodes_with_color(
    player.snapshot_nodes_sorted(),
    green,
  )
  assert_eq(green_nodes.length(), 1)
  // Line marker at index 1 (Q2) sits STRICTLY between Q1 bar and Q3 bar!
  assert_true(green_nodes[0].bounds.x > bar0_x)
  assert_true(green_nodes[0].bounds.x < bar2_x)
  // Scatter markers are ordered left-to-right (x=0.0 before x=10.0).
  assert_true(blue_nodes[3].bounds.x > blue_nodes[2].bounds.x)
}

///|
test "P0-4 & P0-6: high-bit/duplicate shape_id, slide_index>=4096, and cross-doc/ABA project_overlays_only guards" {
  let (env, refs) = make_pptx_test_font_env()
  let vp = default_pptx_vp()
  let sid = @base.NodeId::new(1UL)
  let slide = @pmodel.SlideData::new(
    slide_id=sid,
    part_path="ppt/slides/slide1.xml",
    shapes=ReadOnlyArray::from_array([
      @pmodel.ShapeModel::new(
        shape_id=0x80000001U,
        name="HighBit",
        kind=@pmodel.TextBox,
        bounds_emu=make_emu_bounds(10L, 10L, 100L, 40L),
        paragraphs=ReadOnlyArray::from_array(["High"]),
      ),
      @pmodel.ShapeModel::new(
        shape_id=2U,
        name="Dup1",
        kind=@pmodel.TextBox,
        bounds_emu=make_emu_bounds(10L, 60L, 100L, 40L),
        paragraphs=ReadOnlyArray::from_array(["D1"]),
      ),
      @pmodel.ShapeModel::new(
        shape_id=2U,
        name="Dup2",
        kind=@pmodel.TextBox,
        bounds_emu=make_emu_bounds(10L, 110L, 100L, 40L),
        paragraphs=ReadOnlyArray::from_array(["D2"]),
      ),
    ]),
    revision=1UL,
  )
  let state_doc1 = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide),
      ),
    ],
    theme=make_theme(),
  )
  let state_doc2 = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide),
      ),
    ],
    theme=make_theme(),
  )
  let proj = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)
  let f1 = match
    proj.project_slide_window(
      state_doc1,
      0,
      env,
      vp,
      doc_id=101UL,
      doc_version=1UL,
    ) {
    Ok(f) => f
    Err(e) => fail("high-bit/dup projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(f1))
  let ov : ReadOnlyArray[@scene.OverlayItem] = [
    {
      kind: @scene.Caret,
      x: 12.0,
      y: 12.0,
      w: 2.0,
      h: 12.0,
      color: @scene.Rgba8::new(b'\x00', b'\x00', b'\x00', b'\xFF'),
    },
  ]
  // Cross-document collision rejected!
  match
    proj.project_overlays_only(
      ov,
      doc_id=202UL,
      doc_version=1UL,
      state=state_doc1,
    ) {
    Err(msg) => assert_true(msg.contains("doc_id_mismatch"))
    Ok(_) => fail("expected doc_id_mismatch")
  }
  // Same doc_id & doc_version but distinct PresentationState pointer (ABA / cross-session) rejected!
  match
    proj.project_overlays_only(
      ov,
      doc_id=101UL,
      doc_version=1UL,
      state=state_doc2,
    ) {
    Err(msg) => assert_true(msg.contains("state_identity_mismatch"))
    Ok(_) => fail("expected state_identity_mismatch")
  }
  // Slide indices 4096 and 4097 produce distinct node IDs without 12-bit wrap!
  let slots : Array[@pmodel.SlideSlot] = []
  for i in 0..<4098 {
    let slot_id = @base.NodeId::new((i + 1).to_uint64())
    slots.push(
      @pmodel.SlideSlot::new(
        slide_id=slot_id,
        part_path="ppt/slides/slide\{i + 1}.xml",
        rel_id="rId\{i + 1}",
        loaded=if i == 0 || i == 4096 { Some(slide) } else { None },
      ),
    )
  }
  let big_state = @pmodel.PresentationState::new(
    slides=slots,
    theme=make_theme(),
  )
  let f_s0 = match
    proj.project_full_slide_window(big_state, 0, env, vp, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("slide 0 failed: \{e}")
  }
  let f_s4096 = match
    proj.project_full_slide_window(big_state, 4096, env, vp, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("slide 4096 failed: \{e}")
  }
  let first_insert_id = (ops : ReadOnlyArray[@scene.SceneDeltaOp]) => {
    for op in ops {
      if op is @scene.InsertNode(n) {
        return Some(n.id)
      }
    }
    None
  }
  let id0 = first_insert_id(f_s0.ops()).unwrap()
  let id4096 = first_insert_id(f_s4096.ops()).unwrap()
  assert_true(id0 != id4096)
}

///|
/// Chart projection tests for `wasmoffice/view/pptx`:
/// - Proportional bar height scaling on `ChartCacheData` updates
/// - Negative-control verification that dropping one chart point removes a
///   distinct `FillRect` node and breaks node-for-node parity cleanly
/// - Line chart point markers and negative bar values

///|
test "chart cache updates scale bar heights and dropping one chart point breaks parity cleanly" {
  let (env, refs) = make_pptx_test_font_env()
  let vp = default_pptx_vp()
  let sid = @base.NodeId::new(1UL)
  let chart_shape = @pmodel.ShapeModel::new(
    shape_id=10U,
    name="SalesChart",
    kind=@pmodel.Chart(
      rel_id="rId1",
      chart_part="ppt/charts/chart1.xml",
      embedded_xlsx_part=Some("ppt/embeddings/wb1.xlsx"),
      external_link=false,
      cache=Some(
        make_test_chart_cache(
          ReadOnlyArray::from_array([Some(10.0), Some(25.0), Some(15.0)]),
          ReadOnlyArray::from_array([Some(5.0), Some(10.0), Some(20.0)]),
        ),
      ),
    ),
    bounds_emu=make_emu_bounds(60L, 60L, 500L, 300L),
  )
  let slide1 = @pmodel.SlideData::new(
    slide_id=sid,
    part_path="ppt/slides/slide1.xml",
    shapes=ReadOnlyArray::from_array([chart_shape]),
    revision=1UL,
  )
  let state1 = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide1),
      ),
    ],
    theme=make_theme(accent1=(b'\x25', b'\x63', b'\xEB')),
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
  )
  let blue = @scene.Rgba8::new(b'\x25', b'\x63', b'\xEB', b'\xFF')
  let projector = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)
  let f1 = match
    projector.project_slide_window(state1, 0, env, vp, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("chart v1 projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(f1))
  let bars1 = fill_rect_nodes_with_color(player.snapshot_nodes_sorted(), blue)
  assert_eq(bars1.length(), 3)
  // Value 25.0 is max_value, so point 1 is taller than point 0 (10.0) and point 2 (15.0).
  assert_true(bars1[1].bounds.h > bars1[2].bounds.h)
  assert_true(bars1[2].bounds.h > bars1[0].bounds.h)
  let ratio1 = bars1[0].bounds.h / bars1[1].bounds.h
  assert_true((ratio1 - 0.4).abs() < 1.0e-6)

  // Update ChartCacheData so series 0 point 1 doubles from 25.0 to 50.0.
  let chart_shape2 = chart_shape.with_chart_cache(
    make_test_chart_cache(
      ReadOnlyArray::from_array([Some(10.0), Some(50.0), Some(15.0)]),
      ReadOnlyArray::from_array([Some(5.0), Some(10.0), Some(20.0)]),
    ),
  )
  let slide2 = slide1.with_updates(
    shapes=ReadOnlyArray::from_array([chart_shape2]),
  )
  let state2 = state1.replace_slide_slot(
    state1.slide_at(0).unwrap().with_loaded(slide2, dirty=true),
    content_rev=@base.ContentRevision::new(1UL),
  )
  let f2 = match
    projector.project_slide_window(state2, 0, env, vp, doc_version=2UL) {
    Ok(f) => f
    Err(e) => fail("chart v2 projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(f2))
  let bars2 = fill_rect_nodes_with_color(player.snapshot_nodes_sorted(), blue)
  assert_eq(bars2.length(), 3)
  let ratio2 = bars2[0].bounds.h / bars2[1].bounds.h
  assert_true((ratio2 - 0.2).abs() < 1.0e-6)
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
    "chart_height_update",
  )

  // Negative-control: dropping one chart point removes its distinct FillRect node.
  let chart_shape3 = chart_shape2.with_chart_cache(
    make_test_chart_cache(
      ReadOnlyArray::from_array([Some(10.0), Some(50.0)]),
      ReadOnlyArray::from_array([Some(5.0), Some(10.0), Some(20.0)]),
    ),
  )
  let slide3 = slide2.with_updates(
    shapes=ReadOnlyArray::from_array([chart_shape3]),
  )
  let state3 = state2.replace_slide_slot(
    state2.slide_at(0).unwrap().with_loaded(slide3, dirty=true),
    content_rev=@base.ContentRevision::new(2UL),
  )
  let f3 = match
    projector.project_slide_window(state3, 0, env, vp, doc_version=3UL) {
    Ok(f) => f
    Err(e) => fail("chart drop-point projection failed: \{e}")
  }
  let mut removed_missing_bar = false
  for op in f3.ops() {
    match op {
      @scene.RemoveNode(node_id~) if node_id == bars2[2].id =>
        removed_missing_bar = true
      _ => ()
    }
  }
  assert_true(removed_missing_bar)
  ignore(player.apply_scene_frame(f3))
  assert_matches_full(
    player,
    projector,
    state3,
    0,
    env,
    vp,
    3UL,
    [],
    refs,
    "chart_dropped_point",
  )

  // Negative-control against full 3-point reference: omitting 1 bar breaks parity.
  let full2 = match
    projector.project_full_slide_window(state2, 0, env, vp, doc_version=2UL) {
    Ok(f) => f
    Err(e) => fail("full2 failed: \{e}")
  }
  let omitted_ops : Array[@scene.SceneDeltaOp] = []
  for op in full2.ops() {
    match op {
      @scene.InsertNode(n) if n.id == bars2[2].id => ()
      other => omitted_ops.push(other)
    }
  }
  let mutated_frame = @scene.Reset(
    generation=1UL,
    doc_version=2UL,
    required_resources=full2.required_resources(),
    ops=ReadOnlyArray::from_array(omitted_ops),
  )
  let p_ref = make_player(refs)
  let p_mut = make_player(refs)
  ignore(p_ref.apply_scene_frame(full2))
  ignore(p_mut.apply_scene_frame(mutated_frame))
  assert_true(p_ref.snapshot_nodes_sorted() != p_mut.snapshot_nodes_sorted())
  assert_eq(p_ref.resident_node_count() - p_mut.resident_node_count(), 1)
}

///|
test "line chart and negative bar values project cleanly" {
  let (env, refs) = make_pptx_test_font_env()
  let vp = default_pptx_vp()
  let sid = @base.NodeId::new(1UL)
  let line_shape = @pmodel.ShapeModel::new(
    shape_id=20U,
    name="TrendLine",
    kind=@pmodel.Chart(
      rel_id="rId1",
      chart_part="ppt/charts/chart2.xml",
      embedded_xlsx_part=None,
      external_link=false,
      cache=Some(
        make_test_chart_cache(
          ReadOnlyArray::from_array([Some(-10.0), Some(20.0), Some(5.0)]),
          ReadOnlyArray::from_array([Some(0.0), Some(15.0), Some(-5.0)]),
          chart_type="line",
          title="Trend",
        ),
      ),
    ),
    bounds_emu=make_emu_bounds(60L, 60L, 500L, 300L),
  )
  let bar_neg_shape = @pmodel.ShapeModel::new(
    shape_id=21U,
    name="DeltaBar",
    kind=@pmodel.Chart(
      rel_id="rId2",
      chart_part="ppt/charts/chart3.xml",
      embedded_xlsx_part=None,
      external_link=false,
      cache=Some(
        make_test_chart_cache(
          ReadOnlyArray::from_array([Some(-10.0), Some(10.0)]),
          ReadOnlyArray::from_array([]),
          chart_type="bar",
          title="Delta",
        ),
      ),
    ),
    bounds_emu=make_emu_bounds(60L, 370L, 500L, 150L),
  )
  let slide = @pmodel.SlideData::new(
    slide_id=sid,
    part_path="ppt/slides/slide1.xml",
    shapes=ReadOnlyArray::from_array([line_shape, bar_neg_shape]),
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
    theme=make_theme(accent1=(b'\x25', b'\x63', b'\xEB')),
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
  )
  let proj = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)
  let frame = match
    proj.project_slide_window(state, 0, env, vp, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("line/neg chart failed: \{e}")
  }
  ignore(player.apply_scene_frame(frame))
  let blue = @scene.Rgba8::new(b'\x25', b'\x63', b'\xEB', b'\xFF')
  let blue_nodes = fill_rect_nodes_with_color(
    player.snapshot_nodes_sorted(),
    blue,
  )
  assert_eq(blue_nodes.length(), 5)
  assert_matches_full(
    player,
    proj,
    state,
    0,
    env,
    vp,
    1UL,
    [],
    refs,
    "line_and_neg_chart",
  )
}

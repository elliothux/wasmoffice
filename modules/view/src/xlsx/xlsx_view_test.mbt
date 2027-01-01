///|
fn make_xlsx_test_font_env() -> (
  @fonts.LayoutFontEnv,
  ReadOnlyArray[@scene.ResourceRef],
) {
  let face = @fonts.FontFaceMetrics::new(
    face_id=7UL,
    version=1UL,
    family="GridFont",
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
  let env = @fonts.LayoutFontEnv::new(primary_family="GridFont", faces=[face])
  (env, [@scene.ResourceRef::new(7UL, 1UL, @scene.FontFace)])
}

///|
fn make_xlsx_spec() -> @xlsx.SheetViewSpec {
  {
    default_row_height: 20.0,
    default_col_width: 88.0,
    max_rows: @store.MAX_ROW,
    max_cols: @store.MAX_COL,
    region_rows: 16,
    region_cols: 8,
    text_style: {
      font_family: "GridFont",
      font_size_pt: 11.0,
      weight: 400,
      italic: false,
      line_height_mult: 1.2,
      letter_spacing_pt: 0.0,
      tab_stop_pt: 36.0,
      base_direction: @text.Ltr,
    },
  }
}

///|
fn register_xlsx_refs(
  player : @scene.ScenePlayer,
  refs : ReadOnlyArray[@scene.ResourceRef],
) -> Unit {
  for r in refs {
    player.register_resource(r)
  }
}

///|
fn populate_grid(
  total_rows : Int32,
  marker_value : String,
) -> @store.SheetGrid raise @base.CoreError {
  let mut grid = @store.SheetGrid::with_dimensions(rows=total_rows, cols=16)
  // Populate rows near top (1..10), middle (5000..5005), and far row (total_rows - 2..total_rows).
  let sample_rows : Array[Int32] = [1, 2, 3, 4, 5, 10]
  if total_rows >= 10000 {
    sample_rows.push(10000)
    sample_rows.push(10001)
  }
  if total_rows > 20 {
    sample_rows.push(total_rows - 1)
    sample_rows.push(total_rows)
  }
  for r in sample_rows {
    let text = if r == 2 { marker_value } else { "R\{r}C1" }
    let coord = @store.CellCoord::new(row=r, col=1)
    let (g1, _) = grid.set_cell(
      r,
      1,
      @store.CellRecord::new(coord~, value=@store.Text(text)),
    )
    let coord2 = @store.CellCoord::new(row=r, col=2)
    let (g2, _) = g1.set_cell(
      r,
      2,
      @store.CellRecord::new(coord=coord2, value=@store.Number(r.to_double())),
    )
    grid = g2
  }
  // Merge A1:B1 and add a covered non-master cell B1 that must not emit text.
  grid = grid.merge_cells(
    @store.MergeRange::new(
      @store.CellCoord::new(row=1, col=1),
      @store.CellCoord::new(row=1, col=2),
    ),
  )
  grid
}

///|
fn assert_xlsx_matches_full(
  player : @scene.ScenePlayer,
  projector : @xlsx.XlsxWindowProjector,
  grid : @store.SheetGrid,
  vp : @scene.ViewportSpec,
  env : @fonts.LayoutFontEnv,
  doc_version : UInt64,
  calc : @formula.CalcWorkbook?,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  refs : ReadOnlyArray[@scene.ResourceRef],
  label : String,
) -> Unit raise {
  let full = match
    projector.project_grid_full_window(
      grid,
      vp,
      env,
      doc_version~,
      calc~,
      overlays~,
    ) {
    Ok(f) => f
    Err(e) => fail("\{label}: full projection failed: \{e}")
  }
  let full_player = @scene.ScenePlayer::new()
  register_xlsx_refs(full_player, refs)
  match full_player.apply_scene_frame(full) {
    @scene.Applied(..) => ()
    other => fail("\{label}: full replay failed: \{Repr(other)}")
  }
  assert_eq(
    player.snapshot_nodes_sorted(),
    full_player.snapshot_nodes_sorted(),
    msg="\{label}: nodes mismatch",
  )
  assert_eq(
    player.overlays(),
    full_player.overlays(),
    msg="\{label}: overlays mismatch",
  )
}

///|
test "XLSX windowed projection: pan, jump to row 10000, zoom, edit/undo, reverse scroll, calc, and selection-only 0 bytes" {
  let (env, refs) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let mut grid_v1 = populate_grid(20000, "Alpha")
  // Add a live formula cell C3 = B2 + B3 evaluated via CalcWorkbook.
  let c3 = @store.CellCoord::new(row=3, col=3)
  let b2 = @store.CellCoord::new(row=2, col=2)
  let b3 = @store.CellCoord::new(row=3, col=2)
  let fc = @store.FormulaCell::from_xml(
    expr="=B2+B3",
    raw_f_xml="B2+B3",
    cached_value=@store.Number(0.0),
  )
  let (g_formula, _) = grid_v1.set_cell(
    3,
    3,
    @store.CellRecord::new(coord=c3, value=@store.Number(0.0), formula=Some(fc)),
  )
  grid_v1 = g_formula
  let calc = @formula.CalcWorkbook::new()
  ignore(calc.add_sheet("Sheet1", grid=grid_v1))
  calc.set_value("Sheet1", b2, @store.Number(10.0))
  calc.set_value("Sheet1", b3, @store.Number(32.0))
  ignore(calc.set_formula("Sheet1", c3, "=B2+B3"))
  ignore(calc.recalculate())
  assert_eq(calc.get_value("Sheet1", c3), @store.Number(42.0))
  let (grid_v2, _) = grid_v1.set_cell(
    2,
    1,
    @store.CellRecord::new(
      coord=@store.CellCoord::new(row=2, col=1),
      value=@store.Text("Beta"),
    ),
  )
  let projector = @xlsx.XlsxWindowProjector::new(spec~)
  let player = @scene.ScenePlayer::new()
  register_xlsx_refs(player, refs)
  let apply_step = (
    grid : @store.SheetGrid,
    vp : @scene.ViewportSpec,
    ver : UInt64,
    ov : ReadOnlyArray[@scene.OverlayItem],
    label : String,
  ) => {
    let frame = match
      projector.project_grid_window(
        grid,
        vp,
        env,
        doc_version=ver,
        calc=Some(calc),
        overlays=ov,
      ) {
      Ok(f) => f
      Err(e) => fail("\{label}: project_grid_window failed: \{e}")
    }
    let wire = match @scene.encode_scene_frame(frame) {
      Ok(b) => b
      Err(e) => fail("\{label}: encode failed: \{e}")
    }
    let outcome = player.apply_wosc_bytes(wire)
    assert_xlsx_matches_full(
      player,
      projector,
      grid,
      vp,
      env,
      ver,
      Some(calc),
      ov,
      refs,
      label,
    )
    outcome
  }
  let vp0 : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 352.0,
    height: 160.0,
    zoom: 1.0,
    prefetch_margin: 40.0,
  }
  match apply_step(grid_v1, vp0, 1UL, [], "initial") {
    @scene.Applied(generation=1UL, overlay_only=false, ..) => ()
    other => fail("initial expected Applied, got \{Repr(other)}")
  }
  // Verify merge A1:B1 emitted border StrokeRect and Glyph nodes exist.
  let nodes0 = player.snapshot_nodes_sorted()
  assert_true(
    nodes0.any(n => n.op is @scene.StrokeRect(..)),
    msg="expected merged cell StrokeRect",
  )
  assert_true(
    nodes0.any(n => n.op is @scene.Glyphs(..)),
    msg="expected cell text Glyphs",
  )
  // Selection-only updates must emit 0 content ops and 0 content bytes!
  let sel1 = @xlsx.SheetSelection::single(b2).to_overlays(spec)
  match apply_step(grid_v1, vp0, 1UL, sel1, "sel_single") {
    @scene.Applied(content_ops=0, content_bytes=0, overlay_only=true, ..) => ()
    other => fail("sel_single expected zero content bytes, got \{Repr(other)}")
  }
  let sel2 = @xlsx.SheetSelection::range(b2, c3).to_overlays(spec)
  match apply_step(grid_v1, vp0, 1UL, sel2, "sel_range") {
    @scene.Applied(content_ops=0, content_bytes=0, overlay_only=true, ..) => ()
    other => fail("sel_range expected zero content bytes, got \{Repr(other)}")
  }
  // Edit + Undo + Pan + Jump to row 10,000 + Zoom + Reverse Scroll to row 1.
  ignore(apply_step(grid_v2, vp0, 2UL, sel2, "edit_a2"))
  ignore(apply_step(grid_v1, vp0, 3UL, sel2, "undo_a2"))
  let vp_jump : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 9999.0 * spec.default_row_height,
    width: 352.0,
    height: 160.0,
    zoom: 1.0,
    prefetch_margin: 40.0,
  }
  match apply_step(grid_v1, vp_jump, 3UL, [], "jump_r10000") {
    @scene.Applied(evicted_nodes~, ..) =>
      assert_true(evicted_nodes > 0, msg="expected evictions jumping to r10000")
    other => fail("jump_r10000 expected Applied, got \{Repr(other)}")
  }
  let vp_zoom : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 9999.0 * spec.default_row_height,
    width: 352.0,
    height: 160.0,
    zoom: 1.25,
    prefetch_margin: 40.0,
  }
  ignore(apply_step(grid_v1, vp_zoom, 3UL, [], "zoom_r10000"))
  ignore(apply_step(grid_v1, vp0, 3UL, [], "reverse_scroll_r1"))
}

///|
test "XLSX 100x row scaling keeps resident nodes/resources constant and rejects single-tile over budget" {
  let (env, refs) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let grid_1k = populate_grid(1000, "S1k")
  let grid_100k = populate_grid(100000, "S100k")
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 352.0,
    height: 160.0,
    zoom: 1.0,
    prefetch_margin: 20.0,
  }
  let budget : @scene.WindowBudget = {
    max_resident_nodes: 256,
    max_resident_resources: 4,
    max_resident_bytes: 65536,
    max_ops_per_frame: 512,
  }
  let proj_1k = @xlsx.XlsxWindowProjector::new(spec~)
  let p_1k = @scene.ScenePlayer::new(budget~)
  register_xlsx_refs(p_1k, refs)
  let f_1k = match
    proj_1k.project_grid_window(grid_1k, vp, env, doc_version=1UL, budget~) {
    Ok(f) => f
    Err(e) => fail("1k failed: \{e}")
  }
  ignore(p_1k.apply_scene_frame(f_1k))
  let proj_100k = @xlsx.XlsxWindowProjector::new(spec~)
  let p_100k = @scene.ScenePlayer::new(budget~)
  register_xlsx_refs(p_100k, refs)
  let f_100k = match
    proj_100k.project_grid_window(grid_100k, vp, env, doc_version=1UL, budget~) {
    Ok(f) => f
    Err(e) => fail("100k failed: \{e}")
  }
  ignore(p_100k.apply_scene_frame(f_100k))
  assert_eq(proj_1k.last_visited_cells(), proj_100k.last_visited_cells())
  assert_eq(proj_1k.last_visited_tiles(), proj_100k.last_visited_tiles())
  assert_eq(p_1k.resident_node_count(), p_100k.resident_node_count())
  assert_eq(p_1k.resident_resource_count(), p_100k.resident_resource_count())
  // Single-tile over budget fails explicitly.
  let tiny : @scene.WindowBudget = {
    max_resident_nodes: 5,
    max_resident_resources: 4,
    max_resident_bytes: 65536,
    max_ops_per_frame: 512,
  }
  match
    proj_1k.project_grid_window(grid_1k, vp, env, doc_version=1UL, budget=tiny) {
    Err(msg) =>
      assert_true(
        msg.has_prefix("single_tile_over_budget:"),
        msg="unexpected error: \{msg}",
      )
    Ok(_) => fail("expected single_tile_over_budget error")
  }
}

///|
test "XLSX SheetState path projects visible window and matches full window" {
  let (env, refs) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let mut sheet = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  )
  let a1 = @store.CellCoord::new(row=1, col=1)
  sheet = sheet.with_cell(
    @store.CellRecord::new(coord=a1, value=@store.Text("Hello")),
    dirty=true,
  )
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 176.0,
    height: 80.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let proj = @xlsx.XlsxWindowProjector::new(spec~)
  let p1 = @scene.ScenePlayer::new()
  register_xlsx_refs(p1, refs)
  let f1 = match proj.project_window(sheet, vp, env, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail(e)
  }
  ignore(p1.apply_scene_frame(f1))
  let f_full = match proj.project_full_window(sheet, vp, env, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail(e)
  }
  let p_full = @scene.ScenePlayer::new()
  register_xlsx_refs(p_full, refs)
  ignore(p_full.apply_scene_frame(f_full))
  assert_eq(p1.snapshot_nodes_sorted(), p_full.snapshot_nodes_sorted())
}

///|
fn find_xlsx_spatial_matrix(
  frame : @scene.SceneFrame,
  spatial_id : UInt32,
) -> @scene.Mat2D? {
  let mut found : @scene.Mat2D? = None
  for op in frame.ops() {
    match op {
      @scene.UpsertSpatial(spatial_id=id, matrix~) if id == spatial_id =>
        found = Some(matrix)
      _ => ()
    }
  }
  found
}

///|
fn transform_xlsx_rect(m : @scene.Mat2D, r : @scene.Rect) -> @scene.Rect {
  {
    x: m.a * r.x + m.c * r.y + m.e,
    y: m.b * r.x + m.d * r.y + m.f,
    w: m.a * r.w,
    h: m.d * r.h,
  }
}

///|
fn assert_xlsx_rect_in_viewport(
  r : @scene.Rect,
  vp : @scene.ViewportSpec,
  label : String,
) -> Unit raise {
  assert_true(
    r.x >= 0.0 && r.y >= 0.0 && r.x + r.w <= vp.width && r.y + r.h <= vp.height,
    msg="\{label}: rect \{Repr(r)} outside viewport [0..\{vp.width}, 0..\{vp.height}]",
  )
}

///|
test "XLSX viewport spatial transform maps row 5000, col 20, zoom 1.25, selection overlays, and reverse scroll into screen coords" {
  let (env, refs) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let a1 = @store.CellCoord::new(row=1, col=1)
  let a5000 = @store.CellCoord::new(row=5000, col=1)
  let t5000 = @store.CellCoord::new(row=5000, col=20)
  let u5001 = @store.CellCoord::new(row=5001, col=21)
  let g0 = @store.SheetGrid::with_dimensions(rows=6000, cols=32)
  let (g1, _) = g0.set_cell(
    1,
    1,
    @store.CellRecord::new(coord=a1, value=@store.Text("TopLeft")),
  )
  let (g2, _) = g1.set_cell(
    5000,
    1,
    @store.CellRecord::new(coord=a5000, value=@store.Text("Row5000")),
  )
  let (grid, _) = g2.set_cell(
    5000,
    20,
    @store.CellRecord::new(coord=t5000, value=@store.Text("R5000C20")),
  )
  // Document-space helper remains unchanged.
  let a5000_doc_ov = @xlsx.SheetSelection::single(a5000).to_overlays(spec)
  assert_eq(a5000_doc_ov[0].y, 99980.0)
  assert_eq(a5000_doc_ov[1].y, 99980.0)
  let projector = @xlsx.XlsxWindowProjector::new(spec~)
  let player = @scene.ScenePlayer::new()
  register_xlsx_refs(player, refs)
  let step = (
    vp : @scene.ViewportSpec,
    ov : ReadOnlyArray[@scene.OverlayItem],
    label : String,
  ) => {
    let frame = match
      projector.project_grid_window(grid, vp, env, doc_version=1UL, overlays=ov) {
      Ok(f) => f
      Err(e) => fail("\{label}: project_grid_window failed: \{e}")
    }
    let outcome = player.apply_scene_frame(frame)
    assert_xlsx_matches_full(
      player,
      projector,
      grid,
      vp,
      env,
      1UL,
      None,
      ov,
      refs,
      label,
    )
    (frame, outcome)
  }
  let vp0 : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 352.0,
    height: 160.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let (f0, _) = step(vp0, [], "initial_r1")
  assert_eq(find_xlsx_spatial_matrix(f0, 1U), Some(vp0.to_spatial_matrix()))
  // Jump to row 5,000 (scroll_y = 99,980.0) with A5000 selection.
  let vp_r5000 : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 99980.0,
    width: 352.0,
    height: 160.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let (f_r5k, _) = step(vp_r5000, a5000_doc_ov, "jump_r5000")
  let m_r5k = match find_xlsx_spatial_matrix(f_r5k, 1U) {
    Some(m) => m
    None => fail("jump_r5000: expected UpsertSpatial(1U)")
  }
  assert_eq(m_r5k, vp_r5000.to_spatial_matrix())
  let mut saw_a5000_glyph = false
  for n in player.snapshot_nodes_sorted() {
    if n.op is @scene.Glyphs(..) {
      saw_a5000_glyph = true
      assert_xlsx_rect_in_viewport(
        transform_xlsx_rect(m_r5k, n.bounds),
        vp_r5000,
        "a5000_glyph",
      )
    }
  }
  assert_true(saw_a5000_glyph, msg="expected A5000 glyph node")
  let expected_a5000_screen = @xlsx.SheetSelection::single(a5000).to_overlays_for_viewport(
    spec, vp_r5000,
  )
  assert_eq(player.overlays(), expected_a5000_screen)
  assert_eq(player.overlays()[0].y, 0.0)
  assert_eq(player.overlays()[1].y, 0.0)
  // Horizontal scroll to col 20 + zoom 1.25.
  let vp_r5k_c20 : @scene.ViewportSpec = {
    scroll_x: 19.0 * spec.default_col_width,
    scroll_y: 99980.0,
    width: 352.0,
    height: 160.0,
    zoom: 1.25,
    prefetch_margin: 0.0,
  }
  let t5000_doc_ov = @xlsx.SheetSelection::single(t5000).to_overlays(spec)
  let (f_c20, _) = step(vp_r5k_c20, t5000_doc_ov, "jump_r5000_c20_z125")
  let m_c20 = match find_xlsx_spatial_matrix(f_c20, 1U) {
    Some(m) => m
    None => fail("jump_r5000_c20_z125: expected UpsertSpatial(1U)")
  }
  assert_eq(m_c20, vp_r5k_c20.to_spatial_matrix())
  assert_eq(m_c20, {
    a: 1.25,
    b: 0.0,
    c: 0.0,
    d: 1.25,
    e: -2090.0,
    f: -124975.0,
  })
  let mut saw_t5000_glyph = false
  for n in player.snapshot_nodes_sorted() {
    if n.op is @scene.Glyphs(..) {
      saw_t5000_glyph = true
      assert_xlsx_rect_in_viewport(
        transform_xlsx_rect(m_c20, n.bounds),
        vp_r5k_c20,
        "t5000_glyph",
      )
    }
  }
  assert_true(saw_t5000_glyph, msg="expected T5000 glyph node")
  let t5000_screen = @xlsx.SheetSelection::single(t5000).to_overlays_for_viewport(
    spec, vp_r5k_c20,
  )
  assert_eq(player.overlays(), t5000_screen)
  assert_eq(player.overlays()[0].x, 0.0)
  assert_eq(player.overlays()[0].y, 0.0)
  assert_eq(player.overlays()[0].w, 110.0)
  assert_eq(player.overlays()[0].h, 25.0)
  // Overlay-only selection change at row 5000, col 20, zoom 1.25 emits 0 content ops/bytes.
  let range_doc_ov = @xlsx.SheetSelection::range(t5000, u5001).to_overlays(spec)
  let (_, range_out) = step(vp_r5k_c20, range_doc_ov, "overlay_only_r5k_c20")
  match range_out {
    @scene.Applied(content_ops=0, content_bytes=0, overlay_only=true, ..) => ()
    other =>
      fail("overlay_only_r5k_c20 expected overlay_only, got \{Repr(other)}")
  }
  assert_eq(player.overlays()[0].x, 0.0)
  assert_eq(player.overlays()[0].y, 0.0)
  assert_eq(player.overlays()[0].w, 220.0)
  assert_eq(player.overlays()[0].h, 50.0)
  // SheetState project_window / project_full_window path also transforms spatials & overlays.
  let mut sheet = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  )
  sheet = sheet.with_cell(
    @store.CellRecord::new(coord=t5000, value=@store.Text("R5000C20")),
    dirty=true,
  )
  let s_proj = @xlsx.XlsxWindowProjector::new(spec~)
  let s_player = @scene.ScenePlayer::new()
  register_xlsx_refs(s_player, refs)
  let sf = match
    s_proj.project_window(
      sheet,
      vp_r5k_c20,
      env,
      doc_version=1UL,
      overlays=t5000_doc_ov,
    ) {
    Ok(f) => f
    Err(e) => fail("sheet project_window failed: \{e}")
  }
  assert_eq(
    find_xlsx_spatial_matrix(sf, 1U),
    Some(vp_r5k_c20.to_spatial_matrix()),
  )
  ignore(s_player.apply_scene_frame(sf))
  assert_eq(s_player.overlays(), t5000_screen)
  let sf_full = match
    s_proj.project_full_window(
      sheet,
      vp_r5k_c20,
      env,
      doc_version=1UL,
      overlays=t5000_doc_ov,
    ) {
    Ok(f) => f
    Err(e) => fail("sheet project_full_window failed: \{e}")
  }
  let s_full_player = @scene.ScenePlayer::new()
  register_xlsx_refs(s_full_player, refs)
  ignore(s_full_player.apply_scene_frame(sf_full))
  assert_eq(s_player.overlays(), s_full_player.overlays())
  // Reverse scroll back to row 1 / col 1.
  let a1_doc_ov = @xlsx.SheetSelection::single(a1).to_overlays(spec)
  let (f_back, _) = step(vp0, a1_doc_ov, "reverse_r1")
  let m_back = match find_xlsx_spatial_matrix(f_back, 1U) {
    Some(m) => m
    None => fail("reverse_r1: expected UpsertSpatial(1U)")
  }
  assert_eq(m_back, vp0.to_spatial_matrix())
  let mut saw_a1_glyph = false
  for n in player.snapshot_nodes_sorted() {
    if n.op is @scene.Glyphs(..) {
      saw_a1_glyph = true
      assert_xlsx_rect_in_viewport(
        transform_xlsx_rect(m_back, n.bounds),
        vp0,
        "a1_glyph",
      )
    }
  }
  assert_true(saw_a1_glyph, msg="expected A1 glyph after reverse scroll")
  assert_eq(player.overlays()[0].x, 0.0)
  assert_eq(player.overlays()[0].y, 0.0)
  assert_eq(player.overlays()[0].w, 88.0)
  assert_eq(player.overlays()[0].h, 20.0)
}

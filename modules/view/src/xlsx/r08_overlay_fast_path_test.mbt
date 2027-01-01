///|
/// R08 overlay fast-path tests verifying zero text shaping and zero content node
/// builds on selection/caret updates, exact overlay parity, cache invalidation,
/// and atomic failure handling.

///|
fn r08_cc(row : Int32, col : Int32) -> @store.CellCoord {
  @store.CellCoord::new(row~, col~) catch {
    _ => abort("invalid R08 test coord")
  }
}

///|
fn make_50x20_grid(label_prefix : String) -> @store.SheetGrid {
  let mut grid = @store.SheetGrid::with_dimensions(rows=60, cols=24)
  for r in 1..<=50 {
    for c in 1..<=20 {
      let coord = r08_cc(r, c)
      let (next_g, _) = grid.set_cell(
        r,
        c,
        @store.CellRecord::new(
          coord~,
          value=@store.Text("\{label_prefix}_\{r}_\{c}"),
        ),
      )
      grid = next_g
    }
  }
  grid
}

///|
fn assert_overlays_match_full(
  player : @scene.ScenePlayer,
  projector : @xlsx.XlsxWindowProjector,
  view : @formula.EffectiveSheetView,
  vp : @scene.ViewportSpec,
  env : @fonts.LayoutFontEnv,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  refs : ReadOnlyArray[@scene.ResourceRef],
  label : String,
) -> Unit raise {
  let full = match
    projector.project_effective_full_window(view, vp, env, overlays~) {
    Ok(f) => f
    Err(e) => fail("\{label}: full projection failed: \{e}")
  }
  let p_full = @scene.ScenePlayer::new()
  register_xlsx_refs(p_full, refs)
  ignore(p_full.apply_scene_frame(full))
  assert_eq(
    player.overlays(),
    p_full.overlays(),
    msg="\{label}: overlay geometry mismatch vs full projection",
  )
  assert_eq(
    player.snapshot_nodes_sorted(),
    p_full.snapshot_nodes_sorted(),
    msg="\{label}: content nodes mismatch vs full projection",
  )
}

///|
test "R08 REVIEW.md counterexample: 50x20 text cells shapes 1000 initially and 0 on selection/drag/caret" {
  let (env, refs) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 20.0 * spec.default_col_width,
    height: 50.0 * spec.default_row_height,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let grid = make_50x20_grid("T")
  let view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    grid,
    content_version=1UL,
    calc_version=0UL,
  )
  let proj = @xlsx.XlsxWindowProjector::new(spec~)
  let player = @scene.ScenePlayer::new()
  register_xlsx_refs(player, refs)

  let sel_a1 = @xlsx.SheetSelection::single(r08_cc(1, 1)).to_overlays(spec)
  let f1 = match proj.project_effective_window(view, vp, env, overlays=sel_a1) {
    Ok(f) => f
    Err(e) => fail("initial projection failed: \{e}")
  }
  assert_eq(proj.last_shape_calls(), 1000)
  assert_true(proj.last_built_content_nodes() > 1000)
  let init_shapes = proj.last_shape_calls()
  let init_nodes = proj.last_built_content_nodes()
  match player.apply_scene_frame(f1) {
    @scene.Applied(generation=1UL, overlay_only=false, ..) => ()
    other => fail("unexpected initial apply outcome: \{Repr(other)}")
  }

  // 1) Move selection to B2 via auto fast path.
  let sel_b2 = @xlsx.SheetSelection::single(r08_cc(2, 2)).to_overlays(spec)
  let f2 = match proj.project_effective_window(view, vp, env, overlays=sel_b2) {
    Ok(f) => f
    Err(e) => fail("selection move B2 failed: \{e}")
  }
  assert_eq(proj.last_shape_calls(), 0)
  assert_eq(proj.last_built_content_nodes(), 0)
  assert_eq(proj.last_visited_cells(), 0)
  assert_eq(proj.last_visited_tiles(), 0)
  match player.apply_scene_frame(f2) {
    @scene.Applied(
      generation=2UL,
      content_ops=0,
      content_bytes=0,
      overlay_only=true,
      ..
    ) => ()
    other => fail("expected overlay-only frame on B2, got \{Repr(other)}")
  }
  assert_overlays_match_full(
    player, proj, view, vp, env, sel_b2, refs, "sel_b2",
  )

  // 2) Drag selection A1:C4 via auto fast path (fresh EffectiveSheetView wrapper).
  let view_same = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    grid,
    content_version=1UL,
    calc_version=0UL,
  )
  let sel_drag = @xlsx.SheetSelection::range(r08_cc(1, 1), r08_cc(4, 3)).to_overlays(
    spec,
  )
  let f3 = match
    proj.project_effective_window(view_same, vp, env, overlays=sel_drag) {
    Ok(f) => f
    Err(e) => fail("drag selection failed: \{e}")
  }
  assert_eq(proj.last_shape_calls(), 0)
  assert_eq(proj.last_built_content_nodes(), 0)
  match player.apply_scene_frame(f3) {
    @scene.Applied(
      generation=3UL,
      content_ops=0,
      content_bytes=0,
      overlay_only=true,
      ..
    ) => ()
    other => fail("expected overlay-only frame on drag, got \{Repr(other)}")
  }
  assert_overlays_match_full(
    player, proj, view_same, vp, env, sel_drag, refs, "sel_drag",
  )

  // 3) Caret blink via explicit project_overlays_only.
  let empty_ov : ReadOnlyArray[@scene.OverlayItem] = []
  let f4 = match proj.project_overlays_only(empty_ov, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("caret blink off failed: \{e}")
  }
  assert_eq(proj.last_shape_calls(), 0)
  assert_eq(proj.last_built_content_nodes(), 0)
  match player.apply_scene_frame(f4) {
    @scene.Applied(
      generation=4UL,
      content_ops=0,
      content_bytes=0,
      overlay_only=true,
      ..
    ) => ()
    other =>
      fail("expected overlay-only frame on caret blink, got \{Repr(other)}")
  }
  assert_overlays_match_full(
    player, proj, view, vp, env, empty_ov, refs, "blink_off",
  )
  println(
    "R08 50x20: init shape_calls=\{init_shapes} content_nodes=\{init_nodes}; B2/drag/blink shape_calls=0 content_nodes=0 content_bytes=0",
  )
}

///|
test "R08 cache invalidates on scroll, zoom, content/calc version, stale grid ref, font env, and keeps gen on failure" {
  let (env, refs) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 4.0 * spec.default_col_width,
    height: 4.0 * spec.default_row_height,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let a1 = r08_cc(1, 1)
  let c1 = r08_cc(1, 3)
  let (grid1, _) = @store.SheetGrid::with_dimensions(rows=10, cols=6).set_cell(
    1,
    1,
    @store.CellRecord::new(coord=a1, value=@store.Text("Hello")),
  )
  let (grid2, _) = grid1.set_cell(
    1,
    1,
    @store.CellRecord::new(coord=a1, value=@store.Text("World")),
  )
  let sel_a1 = @xlsx.SheetSelection::single(a1).to_overlays(spec)
  let sel_b2 = @xlsx.SheetSelection::single(r08_cc(2, 2)).to_overlays(spec)

  let proj = @xlsx.XlsxWindowProjector::new(spec~)
  let player = @scene.ScenePlayer::new()
  register_xlsx_refs(player, refs)

  // Baseline via project_grid_window -> same grid hits fast path; different grid WITHOUT doc_version bump MUST rebuild!
  let fg1 = match
    proj.project_grid_window(grid1, vp, env, doc_version=1UL, overlays=sel_a1) {
    Ok(f) => f
    Err(e) => fail("grid1 failed: \{e}")
  }
  ignore(player.apply_scene_frame(fg1))
  assert_eq(proj.last_shape_calls(), 1)
  let fg1_ov = match
    proj.project_grid_window(grid1, vp, env, doc_version=1UL, overlays=sel_b2) {
    Ok(f) => f
    Err(e) => fail("grid1 overlay fast path failed: \{e}")
  }
  assert_eq(proj.last_shape_calls(), 0)
  assert_eq(proj.last_built_content_nodes(), 0)
  match player.apply_scene_frame(fg1_ov) {
    @scene.Applied(overlay_only=true, content_ops=0, content_bytes=0, ..) => ()
    other => fail("expected overlay-only on same grid, got \{Repr(other)}")
  }
  // Mutated grid2 with SAME doc_version=1UL must NOT hit stale cache, and reverting overlay to sel_a1 must update player.overlays()!
  let fg2 = match
    proj.project_grid_window(grid2, vp, env, doc_version=1UL, overlays=sel_a1) {
    Ok(f) => f
    Err(e) => fail("grid2 rebuild failed: \{e}")
  }
  assert_eq(proj.last_shape_calls(), 1)
  assert_true(proj.last_built_content_nodes() > 0)
  ignore(player.apply_scene_frame(fg2))
  assert_overlays_match_full(
    player,
    proj,
    @formula.EffectiveSheetView::from_grid(
      "Sheet1",
      grid2,
      content_version=1UL,
      calc_version=0UL,
    ),
    vp,
    env,
    sel_a1,
    refs,
    "grid2_revert_overlay",
  )

  // EffectiveSheetView invalidations: scroll, zoom, content_version, calc_version, font_env.
  let view_v1 = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    grid2,
    content_version=1UL,
    calc_version=0UL,
  )
  ignore(proj.project_effective_window(view_v1, vp, env, overlays=sel_a1))
  // P0-02/R08: project_grid_window and project_effective_window share the same
  // EffectiveSheetView::same_source identity, so identical grid2 hits cache (0 shapes).
  assert_eq(proj.last_shape_calls(), 0)
  // Scroll invalidates.
  let vp_scroll = { ..vp, scroll_y: 20.0, }
  ignore(
    proj.project_effective_window(view_v1, vp_scroll, env, overlays=sel_a1),
  )
  assert_true(proj.last_built_content_nodes() > 0)
  // Return to scroll_y=0 so A1 ("World") is visible for shaping invalidation assertions.
  let vp_zoom = { ..vp, zoom: 1.5, }
  ignore(proj.project_effective_window(view_v1, vp_zoom, env, overlays=sel_a1))
  assert_eq(proj.last_shape_calls(), 1)
  assert_true(proj.last_built_content_nodes() > 0)
  // Verify fast path works at zoom=1.5 too before invalidating further.
  ignore(proj.project_effective_window(view_v1, vp_zoom, env, overlays=sel_b2))
  assert_eq(proj.last_shape_calls(), 0)
  assert_eq(proj.last_built_content_nodes(), 0)
  // content_version bump invalidates.
  let view_v2 = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    grid2,
    content_version=2UL,
    calc_version=0UL,
  )
  ignore(proj.project_effective_window(view_v2, vp_zoom, env, overlays=sel_a1))
  assert_eq(proj.last_shape_calls(), 1)
  // calc_version bump invalidates.
  let calc = @formula.CalcWorkbook::new()
  ignore(calc.add_sheet("Sheet1", grid=grid2))
  calc.set_value("Sheet1", c1, @store.Number(7.0))
  let view_calc = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    grid2,
    calc=Some(calc),
    content_version=2UL,
    calc_version=calc.calc_revision(),
  )
  ignore(
    proj.project_effective_window(view_calc, vp_zoom, env, overlays=sel_a1),
  )
  assert_eq(proj.last_shape_calls(), 1)
  // Font face version bump invalidates.
  let face_v2 = @fonts.FontFaceMetrics::new(
    face_id=7UL,
    version=2UL,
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
  let env_v2 = env.with_face(face_v2)
  ignore(
    proj.project_effective_window(view_calc, vp_zoom, env_v2, overlays=sel_a1),
  )
  assert_eq(proj.last_shape_calls(), 1)
  // Font language change invalidates.
  let env_lang = env_v2.with_language("zh-CN")
  ignore(
    proj.project_effective_window(view_calc, vp_zoom, env_lang, overlays=sel_a1),
  )
  assert_eq(proj.last_shape_calls(), 1)
  // Missed-codepoint fallback installation invalidates.
  let (grid_miss, _) = grid2.set_cell(
    1,
    1,
    @store.CellRecord::new(coord=a1, value=@store.Text("Hi\u4e2d")),
  )
  let view_miss = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    grid_miss,
    content_version=3UL,
    calc_version=0UL,
  )
  ignore(proj.project_effective_window(view_miss, vp, env_v2, overlays=sel_a1))
  assert_eq(proj.last_shape_calls(), 1)
  let cjk_face = @fonts.FontFaceMetrics::new(
    face_id=9UL,
    version=1UL,
    family="FallbackCjk",
    weight=400,
    italic=false,
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    languages=["zh-CN"],
    glyph_map=@fonts.glyph_range_map(0x4e2dU, 0x4e2dU, 1000, glyph_id_base=1U),
    default_advance_units=Some(1000),
    covers_unmapped=false,
    glyph_id_salt=0U,
  )
  let env_cjk = env_v2
    .with_fallback_chain({
      primary_family: "GridFont",
      fallback_families: ["FallbackCjk"],
    })
    .with_face(cjk_face)
  ignore(proj.project_effective_window(view_miss, vp, env_cjk, overlays=sel_a1))
  assert_eq(proj.last_shape_calls(), 1)
  // SheetState fast path via project_window.
  let sheet = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_cell(
    @store.CellRecord::new(coord=a1, value=@store.Text("SheetCell")),
    dirty=false,
  )
  ignore(proj.project_window(sheet, vp, env, doc_version=4UL, overlays=sel_a1))
  assert_eq(proj.last_shape_calls(), 1)
  ignore(proj.project_window(sheet, vp, env, doc_version=4UL, overlays=sel_b2))
  assert_eq(proj.last_shape_calls(), 0)
  assert_eq(proj.last_built_content_nodes(), 0)

  // Over-budget and non-finite overlay failures MUST NOT advance generation!
  let gen_before = proj.current_generation()
  let bad_ov : ReadOnlyArray[@scene.OverlayItem] = [
    {
      kind: @scene.Caret,
      x: 0.0 / 0.0,
      y: 0.0,
      w: 10.0,
      h: 10.0,
      color: { r: b'\x00', g: b'\x00', b: b'\x00', a: b'\xFF', },
    },
  ]
  assert_eq(
    proj.project_overlays_only(bad_ov, doc_version=4UL),
    Err("non_finite_overlay"),
  )
  assert_eq(proj.current_generation(), gen_before)
  let tiny_nodes : @scene.WindowBudget = {
    max_resident_nodes: 2,
    max_resident_resources: 16,
    max_resident_bytes: 65536,
    max_ops_per_frame: 512,
  }
  match proj.project_overlays_only(sel_b2, doc_version=4UL, budget=tiny_nodes) {
    Err(msg) => assert_true(msg.contains("over_budget"))
    Ok(_) => fail("expected over-budget error")
  }
  assert_eq(proj.current_generation(), gen_before)
  // Recovery frame chains cleanly from gen_before at matching doc_version=4UL.
  let rec_frame = match proj.project_overlays_only(sel_b2, doc_version=4UL) {
    Ok(f) => f
    Err(e) => fail("recovery overlay frame failed: \{e}")
  }
  assert_eq(rec_frame.base_generation(), gen_before)
  assert_eq(rec_frame.target_generation(), gen_before + 1UL)
}

///|
test "P0-02 Anti-Examples B & C: stale EffectiveSheetView rejected and Alpha/Beta never alias" {
  let (env, _) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 400.0,
    height: 200.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let a1 = r08_cc(1, 1)
  let c1 = r08_cc(1, 3)
  let sel = @xlsx.SheetSelection::single(a1).to_overlays(spec)

  // Anti-Example B: retained old EffectiveSheetView after CalcWorkbook mutation.
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  wb.set_value("Sheet1", c1, @store.Number(2.0))
  assert_eq(wb.set_formula("Sheet1", a1, "=SEQUENCE(C1,1,10,5)"), Ok(()))
  let stale_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.calc_revision(),
  )
  let proj = @xlsx.XlsxWindowProjector::new(spec~)
  assert_true(
    proj.project_effective_window(stale_view, vp, env, overlays=sel) is Ok(_),
  )
  let gen_before = proj.current_generation()
  wb.set_value("Sheet1", c1, @store.Number(3.0))
  assert_eq(
    proj.project_effective_window(stale_view, vp, env, overlays=sel),
    Err("stale_effective_sheet_view"),
  )
  assert_eq(
    proj.project_effective_full_window(stale_view, vp, env, overlays=sel),
    Err("stale_effective_sheet_view"),
  )
  assert_eq(proj.current_generation(), gen_before)

  // Anti-Example C: two distinct workbooks with identical sheet name, content_version=1, calc_version=1.
  let wb_alpha = @formula.CalcWorkbook::new()
  ignore(wb_alpha.add_sheet("Sheet1"))
  wb_alpha.set_value("Sheet1", a1, @store.Text("Alpha"))
  let wb_beta = @formula.CalcWorkbook::new()
  ignore(wb_beta.add_sheet("Sheet1"))
  wb_beta.set_value("Sheet1", a1, @store.Text("Beta!"))
  assert_true(wb_alpha.workbook_id() != wb_beta.workbook_id())
  let view_alpha = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb_alpha.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb_alpha),
    content_version=1UL,
    calc_version=1UL,
  )
  let view_beta = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb_beta.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb_beta),
    content_version=1UL,
    calc_version=1UL,
  )
  let ab_proj = @xlsx.XlsxWindowProjector::new(spec~)
  let f_alpha = match
    ab_proj.project_effective_window(view_alpha, vp, env, overlays=sel) {
    Ok(f) => f
    Err(e) => fail("alpha projection failed: \{e}")
  }
  assert_eq(ab_proj.last_shape_calls(), 1)
  let f_beta = match
    ab_proj.project_effective_window(view_beta, vp, env, overlays=sel) {
    Ok(f) => f
    Err(e) => fail("beta projection failed: \{e}")
  }
  assert_eq(ab_proj.last_shape_calls(), 1)
  assert_true(ab_proj.last_built_content_nodes() > 0)
  assert_true(f_alpha != f_beta)
  let mut saw_non_overlay_op = false
  for op in f_beta.ops() {
    if !op.is_overlay() {
      saw_non_overlay_op = true
    }
  }
  assert_true(saw_non_overlay_op)

  // Also verify distinct grids with calc=None never hit EffectiveOnly cache.
  let (g_alpha, _) = @store.SheetGrid::empty().set_cell(
    1,
    1,
    @store.CellRecord::new(coord=a1, value=@store.Text("One")),
  )
  let (g_beta, _) = @store.SheetGrid::empty().set_cell(
    1,
    1,
    @store.CellRecord::new(coord=a1, value=@store.Text("Two")),
  )
  let va = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    g_alpha,
    content_version=1UL,
    calc_version=1UL,
  )
  let vb = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    g_beta,
    content_version=1UL,
    calc_version=1UL,
  )
  let none_proj = @xlsx.XlsxWindowProjector::new(spec~)
  ignore(none_proj.project_effective_window(va, vp, env, overlays=sel))
  assert_eq(none_proj.last_shape_calls(), 1)
  ignore(none_proj.project_effective_window(vb, vp, env, overlays=sel))
  assert_eq(none_proj.last_shape_calls(), 1)
}

///|
test "P0-02 snapshot restore ABA rejects stale view and never aliases PublishedWindowKey" {
  let (env, _) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 400.0,
    height: 200.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let a1 = r08_cc(1, 1)
  let a2 = r08_cc(2, 1)
  let sel = @xlsx.SheetSelection::single(a1).to_overlays(spec)

  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  let snap = wb.snapshot()
  assert_eq(wb.set_formula("Sheet1", a1, "=SEQUENCE(2,1,10,5)"), Ok(()))
  let rev_before = wb.calc_revision()
  assert_eq(rev_before, 3UL)
  let view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.read_epoch(),
  )
  let proj = @xlsx.XlsxWindowProjector::new(spec~)
  let f1 = match proj.project_effective_window(view, vp, env, overlays=sel) {
    Ok(f) => f
    Err(e) => fail("initial projection failed: \{e}")
  }
  assert_eq(proj.last_shape_calls(), 2)
  let gen_before = proj.current_generation()

  // Restore snapshot and re-apply SEQUENCE(2,1,40,5), colliding on calc_revision == 3UL.
  wb.restore(snap)
  assert_eq(wb.set_formula("Sheet1", a1, "=SEQUENCE(2,1,40,5)"), Ok(()))
  assert_eq(wb.calc_revision(), rev_before)
  assert_true(!view.is_fresh())
  let res_cell : Result[@store.CellValue, @base.CoreError] = Ok(
    view.cell_display(a2),
  ) catch {
    err => Err(err)
  }
  assert_true(res_cell is Err(@base.InvalidTarget(..)))
  assert_eq(
    proj.project_effective_window(view, vp, env, overlays=sel),
    Err("stale_effective_sheet_view"),
  )
  assert_eq(
    proj.project_effective_full_window(view, vp, env, overlays=sel),
    Err("stale_effective_sheet_view"),
  )
  assert_eq(proj.current_generation(), gen_before)

  // Fresh view after restore+re-edit MUST rebuild instead of hitting the pre-restore cache.
  let view_after = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.read_epoch(),
  )
  let f2 = match
    proj.project_effective_window(view_after, vp, env, overlays=sel) {
    Ok(f) => f
    Err(e) => fail("post-restore projection failed: \{e}")
  }
  assert_eq(proj.last_shape_calls(), 2)
  assert_true(proj.last_built_content_nodes() > 0)
  assert_true(f1 != f2)
}

///|
test "P0-01 project_overlays_only rejects doc_version mismatch and stale source without mutation" {
  let (env, refs) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 400.0,
    height: 200.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let a1 = r08_cc(1, 1)
  let sel_a1 = @xlsx.SheetSelection::single(a1).to_overlays(spec)
  let sel_b2 = @xlsx.SheetSelection::single(r08_cc(2, 2)).to_overlays(spec)

  // (a) Fresh source + mismatched doc_version (2UL vs published 1UL).
  let wb_fresh = @formula.CalcWorkbook::new()
  ignore(wb_fresh.add_sheet("Sheet1"))
  assert_eq(wb_fresh.set_formula("Sheet1", a1, "=SEQUENCE(2,1,10,5)"), Ok(()))
  let view_fresh = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb_fresh.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb_fresh),
    content_version=1UL,
    calc_version=wb_fresh.read_epoch(),
  )
  let proj_a = @xlsx.XlsxWindowProjector::new(spec~)
  let player_a = @scene.ScenePlayer::new()
  register_xlsx_refs(player_a, refs)
  let fa1 = match
    proj_a.project_effective_window(view_fresh, vp, env, overlays=sel_a1) {
    Ok(f) => f
    Err(e) => fail("fresh initial projection failed: \{e}")
  }
  ignore(player_a.apply_scene_frame(fa1))
  let gen_a = proj_a.current_generation()
  let shapes_a = proj_a.last_shape_calls()
  let nodes_a = proj_a.last_built_content_nodes()
  let cells_a = proj_a.last_visited_cells()
  let tiles_a = proj_a.last_visited_tiles()
  assert_eq(
    proj_a.project_overlays_only(sel_b2, doc_version=2UL),
    Err("doc_version_mismatch: published=1, got=2"),
  )
  assert_eq(proj_a.current_generation(), gen_a)
  assert_eq(proj_a.last_shape_calls(), shapes_a)
  assert_eq(proj_a.last_built_content_nodes(), nodes_a)
  assert_eq(proj_a.last_visited_cells(), cells_a)
  assert_eq(proj_a.last_visited_tiles(), tiles_a)
  // Verify prev_overlays stayed sel_a1: a content-version bump with sel_b2 must emit UpdateOverlay.
  let view_fresh_v2 = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb_fresh.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb_fresh),
    content_version=2UL,
    calc_version=wb_fresh.read_epoch(),
  )
  let fa2 = match
    proj_a.project_effective_window(view_fresh_v2, vp, env, overlays=sel_b2) {
    Ok(f) => f
    Err(e) => fail("fresh v2 projection failed: \{e}")
  }
  assert_eq(fa2.base_generation(), gen_a)
  assert_eq(fa2.target_generation(), gen_a + 1UL)
  ignore(player_a.apply_scene_frame(fa2))
  assert_overlays_match_full(
    player_a, proj_a, view_fresh_v2, vp, env, sel_b2, refs, "p0_01_fresh_v2",
  )

  // (b) & (c) Direct formula mutation (10,15 -> 40,45) invalidates published source_view.
  let wb_mut = @formula.CalcWorkbook::new()
  ignore(wb_mut.add_sheet("Sheet1"))
  assert_eq(wb_mut.set_formula("Sheet1", a1, "=SEQUENCE(2,1,10,5)"), Ok(()))
  let view_mut = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb_mut.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb_mut),
    content_version=1UL,
    calc_version=wb_mut.read_epoch(),
  )
  let proj_m = @xlsx.XlsxWindowProjector::new(spec~)
  let player_m = @scene.ScenePlayer::new()
  register_xlsx_refs(player_m, refs)
  let fm1 = match
    proj_m.project_effective_window(view_mut, vp, env, overlays=sel_a1) {
    Ok(f) => f
    Err(e) => fail("mut initial projection failed: \{e}")
  }
  ignore(player_m.apply_scene_frame(fm1))
  let gen_m = proj_m.current_generation()
  let shapes_m = proj_m.last_shape_calls()
  let nodes_m = proj_m.last_built_content_nodes()
  let cells_m = proj_m.last_visited_cells()
  let tiles_m = proj_m.last_visited_tiles()
  assert_eq(wb_mut.set_formula("Sheet1", a1, "=SEQUENCE(2,1,40,5)"), Ok(()))
  assert_true(!view_mut.is_fresh())
  // (b) Same doc_version=1UL with stale source must fail.
  assert_eq(
    proj_m.project_overlays_only(sel_b2, doc_version=1UL),
    Err("stale_effective_sheet_view"),
  )
  assert_eq(proj_m.current_generation(), gen_m)
  assert_eq(proj_m.last_shape_calls(), shapes_m)
  assert_eq(proj_m.last_built_content_nodes(), nodes_m)
  assert_eq(proj_m.last_visited_cells(), cells_m)
  assert_eq(proj_m.last_visited_tiles(), tiles_m)
  // (c) New doc_version=2UL with stale source must never publish old 10,15 content under v2.
  assert_eq(
    proj_m.project_overlays_only(sel_b2, doc_version=2UL),
    Err("doc_version_mismatch: published=1, got=2"),
  )
  assert_eq(proj_m.current_generation(), gen_m)
  assert_eq(proj_m.last_shape_calls(), shapes_m)
  assert_eq(proj_m.last_built_content_nodes(), nodes_m)
  assert_eq(proj_m.last_visited_cells(), cells_m)
  assert_eq(proj_m.last_visited_tiles(), tiles_m)
  // Fresh view after mutation rebuilds with 40,45 and emits sel_b2 overlay cleanly.
  let view_mut_v2 = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb_mut.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb_mut),
    content_version=2UL,
    calc_version=wb_mut.read_epoch(),
  )
  let fm2 = match
    proj_m.project_effective_window(view_mut_v2, vp, env, overlays=sel_b2) {
    Ok(f) => f
    Err(e) => fail("mut recovery projection failed: \{e}")
  }
  assert_eq(fm2.base_generation(), gen_m)
  assert_eq(fm2.target_generation(), gen_m + 1UL)
  assert_eq(proj_m.last_shape_calls(), 2)
  ignore(player_m.apply_scene_frame(fm2))
  assert_overlays_match_full(
    player_m, proj_m, view_mut_v2, vp, env, sel_b2, refs, "p0_01_mut_v2",
  )

  // (b) & (c) Snapshot restore ABA collision (calc_revision collides, 10,15 -> 40,45).
  let wb_aba = @formula.CalcWorkbook::new()
  ignore(wb_aba.add_sheet("Sheet1"))
  let snap = wb_aba.snapshot()
  assert_eq(wb_aba.set_formula("Sheet1", a1, "=SEQUENCE(2,1,10,5)"), Ok(()))
  let rev_before = wb_aba.calc_revision()
  let view_aba = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb_aba.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb_aba),
    content_version=1UL,
    calc_version=wb_aba.read_epoch(),
  )
  let proj_aba = @xlsx.XlsxWindowProjector::new(spec~)
  let player_aba = @scene.ScenePlayer::new()
  register_xlsx_refs(player_aba, refs)
  let fr1 = match
    proj_aba.project_effective_window(view_aba, vp, env, overlays=sel_a1) {
    Ok(f) => f
    Err(e) => fail("aba initial projection failed: \{e}")
  }
  ignore(player_aba.apply_scene_frame(fr1))
  let gen_aba = proj_aba.current_generation()
  let shapes_aba = proj_aba.last_shape_calls()
  let nodes_aba = proj_aba.last_built_content_nodes()
  let cells_aba = proj_aba.last_visited_cells()
  let tiles_aba = proj_aba.last_visited_tiles()
  wb_aba.restore(snap)
  assert_eq(wb_aba.set_formula("Sheet1", a1, "=SEQUENCE(2,1,40,5)"), Ok(()))
  assert_eq(wb_aba.calc_revision(), rev_before)
  assert_true(!view_aba.is_fresh())
  assert_eq(
    proj_aba.project_overlays_only(sel_b2, doc_version=1UL),
    Err("stale_effective_sheet_view"),
  )
  assert_eq(
    proj_aba.project_overlays_only(sel_b2, doc_version=2UL),
    Err("doc_version_mismatch: published=1, got=2"),
  )
  assert_eq(proj_aba.current_generation(), gen_aba)
  assert_eq(proj_aba.last_shape_calls(), shapes_aba)
  assert_eq(proj_aba.last_built_content_nodes(), nodes_aba)
  assert_eq(proj_aba.last_visited_cells(), cells_aba)
  assert_eq(proj_aba.last_visited_tiles(), tiles_aba)
  let view_aba_v2 = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb_aba.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb_aba),
    content_version=2UL,
    calc_version=wb_aba.read_epoch(),
  )
  let fr2 = match
    proj_aba.project_effective_window(view_aba_v2, vp, env, overlays=sel_b2) {
    Ok(f) => f
    Err(e) => fail("aba recovery projection failed: \{e}")
  }
  assert_eq(fr2.base_generation(), gen_aba)
  assert_eq(fr2.target_generation(), gen_aba + 1UL)
  assert_eq(proj_aba.last_shape_calls(), 2)
  ignore(player_aba.apply_scene_frame(fr2))
  assert_overlays_match_full(
    player_aba, proj_aba, view_aba_v2, vp, env, sel_b2, refs, "p0_01_aba_v2",
  )
}

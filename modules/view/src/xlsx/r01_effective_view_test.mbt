///|
/// R01 dynamic-array projection consistency tests:
/// - Exact REVIEW.md R01 counterexample (raw `SheetGrid` lacking physical A2)
/// - Spill expand, shrink, `#SPILL!` block, unblock, undo, redo
/// - Manual calculation mode (`is_stale_manual`, preserved cache, post-recalc update)
/// - Negative control detecting missing `A2`

///|
fn r01_cc(row : Int32, col : Int32) -> @store.CellCoord {
  @store.CellCoord::new(row~, col~) catch {
    _ => abort("bad test coord")
  }
}

///|
fn decode_projected_cell_texts(
  nodes : ReadOnlyArray[@scene.DrawNode],
  spec : @xlsx.SheetViewSpec,
) -> Result[Array[((Int32, Int32), String)], String] {
  let out : Array[((Int32, Int32), String)] = []
  let seen : Map[(Int32, Int32), Bool] = Map([])
  for n in nodes {
    match n.op {
      @scene.Glyphs(glyphs~, ..) => {
        let row = ((n.bounds.y - 2.0) / spec.default_row_height + 0.5).to_int() +
          1
        let col = ((n.bounds.x - 2.0) / spec.default_col_width + 0.5).to_int() +
          1
        let key = (row, col)
        if seen.contains(key) {
          return Err("duplicate_coord:(\{row},\{col})")
        }
        seen[key] = true
        let buf = StringBuilder()
        for g in glyphs {
          let code = 0x20 + g.glyph_id.reinterpret_as_int() - 1
          buf.write_char(Int32::unsafe_to_char(code))
        }
        out.push((key, buf.to_string()))
      }
      _ => ()
    }
  }
  out.sort_by((a, b) => Compare::compare(a.0, b.0))
  Ok(out)
}

///|
fn assert_projected_displays(
  nodes : ReadOnlyArray[@scene.DrawNode],
  spec : @xlsx.SheetViewSpec,
  expected : Array[((Int32, Int32), String)],
  label : String,
) -> Unit raise {
  match decode_projected_cell_texts(nodes, spec) {
    Ok(actual) =>
      assert_eq(actual, expected, msg="\{label}: projected display mismatch")
    Err(msg) => fail("\{label}: \{msg}")
  }
}

///|
fn project_and_replay(
  projector : @xlsx.XlsxWindowProjector,
  player : @scene.ScenePlayer,
  view : @formula.EffectiveSheetView,
  vp : @scene.ViewportSpec,
  env : @fonts.LayoutFontEnv,
  refs : ReadOnlyArray[@scene.ResourceRef],
  label : String,
) -> ReadOnlyArray[@scene.DrawNode] raise {
  let frame = match projector.project_effective_window(view, vp, env) {
    Ok(f) => f
    Err(e) => fail("\{label}: project_effective_window failed: \{e}")
  }
  let full = match projector.project_effective_full_window(view, vp, env) {
    Ok(f) => f
    Err(e) => fail("\{label}: project_effective_full_window failed: \{e}")
  }
  ignore(player.apply_scene_frame(frame))
  let p_full = @scene.ScenePlayer::new()
  register_xlsx_refs(p_full, refs)
  ignore(p_full.apply_scene_frame(full))
  assert_eq(
    player.snapshot_nodes_sorted(),
    p_full.snapshot_nodes_sorted(),
    msg="\{label}: incremental vs full mismatch",
  )
  player.snapshot_nodes_sorted()
}

///|
test "R01 REVIEW.md counterexample: raw SheetGrid + CalcWorkbook emits A1=10 and A2=15 with zero duplicates and negative control" {
  let (env, refs) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 352.0,
    height: 160.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let a1 = r01_cc(1, 1)
  let a2 = r01_cc(2, 1)
  let a3 = r01_cc(3, 1)
  let a4 = r01_cc(4, 1)
  let fc = @store.FormulaCell::from_xml(
    expr="=SEQUENCE(2,1,10,5)",
    raw_f_xml="SEQUENCE(2,1,10,5)",
    cached_value=@store.Number(10.0),
  )
  let (raw_grid, _) = @store.SheetGrid::with_dimensions(rows=10, cols=4).set_cell(
    1,
    1,
    @store.CellRecord::new(
      coord=a1,
      value=@store.Number(10.0),
      formula=Some(fc),
    ),
  )
  assert_eq(raw_grid.get_cell(2, 1), None)

  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1", grid=raw_grid))
  assert_eq(wb.set_formula("Sheet1", a1, "=SEQUENCE(2,1,10,5)"), Ok(()))
  assert_eq(wb.get_value("Sheet1", a2), @store.Number(15.0))

  // 1) Primary project_effective_window on raw SheetGrid matches calc.sheet_grid.
  let proj_raw = @xlsx.XlsxWindowProjector::new(spec~)
  let p_raw = @scene.ScenePlayer::new()
  register_xlsx_refs(p_raw, refs)
  let raw_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_grid,
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.calc_revision(),
  )
  let nodes_raw = project_and_replay(
    proj_raw, p_raw, raw_view, vp, env, refs, "raw_effective",
  )
  assert_projected_displays(
    nodes_raw,
    spec,
    [((1, 1), "10"), ((2, 1), "15")],
    "raw_effective",
  )

  let proj_calc = @xlsx.XlsxWindowProjector::new(spec~)
  let p_calc = @scene.ScenePlayer::new()
  register_xlsx_refs(p_calc, refs)
  let calc_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.calc_revision(),
  )
  let nodes_calc = project_and_replay(
    proj_calc, p_calc, calc_view, vp, env, refs, "calc_effective",
  )
  assert_eq(nodes_raw, nodes_calc)

  // 2) Legacy project_grid_window(raw_grid, ..., calc=Some(wb)) delegates to EffectiveSheetView.
  let proj_legacy = @xlsx.XlsxWindowProjector::new(spec~)
  let f_legacy = match
    proj_legacy.project_grid_window(
      raw_grid,
      vp,
      env,
      doc_version=1UL,
      calc=Some(wb),
    ) {
    Ok(f) => f
    Err(e) => fail("legacy project_grid_window failed: \{e}")
  }
  let p_legacy = @scene.ScenePlayer::new()
  register_xlsx_refs(p_legacy, refs)
  ignore(p_legacy.apply_scene_frame(f_legacy))
  assert_projected_displays(
    p_legacy.snapshot_nodes_sorted(),
    spec,
    [((1, 1), "10"), ((2, 1), "15")],
    "legacy_raw_grid",
  )

  // 3) Negative control: drop A2 glyph node and assert verification catches the missing A2!
  let nodes_missing_a2 : Array[@scene.DrawNode] = []
  for n in nodes_raw {
    let keep = match n.op {
      @scene.Glyphs(..) => {
        let row = ((n.bounds.y - 2.0) / spec.default_row_height + 0.5).to_int() +
          1
        let col = ((n.bounds.x - 2.0) / spec.default_col_width + 0.5).to_int() +
          1
        !(row == 2 && col == 1)
      }
      _ => true
    }
    if keep {
      nodes_missing_a2.push(n)
    }
  }
  assert_true(nodes_missing_a2.length() < nodes_raw.length())
  match
    decode_projected_cell_texts(
      ReadOnlyArray::from_array(nodes_missing_a2),
      spec,
    ) {
    Ok(decoded) =>
      assert_true(
        decoded != [((1, 1), "10"), ((2, 1), "15")],
        msg="negative control failed to detect missing A2",
      )
    Err(e) => fail("unexpected decode error in negative control: \{e}")
  }

  // 4) Spill expand (2->4), shrink (4->1), block (#SPILL!), unblock, undo & redo.
  let proj_seq = @xlsx.XlsxWindowProjector::new(spec~)
  let p_seq = @scene.ScenePlayer::new()
  register_xlsx_refs(p_seq, refs)
  assert_eq(wb.set_formula("Sheet1", a1, "=SEQUENCE(4,1,10,5)"), Ok(()))
  let snap_exp = wb.snapshot()
  let nodes_exp = project_and_replay(
    proj_seq,
    p_seq,
    @formula.EffectiveSheetView::from_grid(
      "Sheet1",
      raw_grid,
      calc=Some(wb),
      content_version=2UL,
      calc_version=wb.calc_revision(),
    ),
    vp,
    env,
    refs,
    "expand_4",
  )
  assert_projected_displays(
    nodes_exp,
    spec,
    [((1, 1), "10"), ((2, 1), "15"), ((3, 1), "20"), ((4, 1), "25")],
    "expand_4",
  )

  assert_eq(wb.set_formula("Sheet1", a1, "=SEQUENCE(1,1,10,5)"), Ok(()))
  let snap_shrunk = wb.snapshot()
  let nodes_shrunk = project_and_replay(
    proj_seq,
    p_seq,
    @formula.EffectiveSheetView::from_grid(
      "Sheet1",
      wb.sheet_grid("Sheet1").unwrap(),
      calc=Some(wb),
      content_version=3UL,
      calc_version=wb.calc_revision(),
    ),
    vp,
    env,
    refs,
    "shrink_1",
  )
  assert_projected_displays(nodes_shrunk, spec, [((1, 1), "10")], "shrink_1")

  // Undo to expanded, block at A2, verify #SPILL! + blocker 99, unblock, redo to shrunk.
  wb.restore(snap_exp)
  wb.set_value("Sheet1", a2, @store.Number(99.0))
  let nodes_blk = project_and_replay(
    proj_seq,
    p_seq,
    @formula.EffectiveSheetView::from_grid(
      "Sheet1",
      wb.sheet_grid("Sheet1").unwrap(),
      calc=Some(wb),
      content_version=4UL,
      calc_version=wb.calc_revision(),
    ),
    vp,
    env,
    refs,
    "blocked",
  )
  assert_projected_displays(
    nodes_blk,
    spec,
    [((1, 1), "#SPILL!"), ((2, 1), "99")],
    "blocked",
  )

  wb.clear_cell("Sheet1", a2)
  let nodes_unblk = project_and_replay(
    proj_seq,
    p_seq,
    @formula.EffectiveSheetView::from_grid(
      "Sheet1",
      raw_grid,
      calc=Some(wb),
      content_version=5UL,
      calc_version=wb.calc_revision(),
    ),
    vp,
    env,
    refs,
    "unblocked",
  )
  assert_projected_displays(
    nodes_unblk,
    spec,
    [((1, 1), "10"), ((2, 1), "15"), ((3, 1), "20"), ((4, 1), "25")],
    "unblocked",
  )
  assert_eq(wb.get_value("Sheet1", a3), @store.Number(20.0))
  assert_eq(wb.get_value("Sheet1", a4), @store.Number(25.0))

  wb.restore(snap_shrunk)
  let nodes_redo = project_and_replay(
    proj_seq,
    p_seq,
    @formula.EffectiveSheetView::from_grid(
      "Sheet1",
      raw_grid,
      calc=Some(wb),
      content_version=6UL,
      calc_version=wb.calc_revision(),
    ),
    vp,
    env,
    refs,
    "redo_shrink",
  )
  assert_projected_displays(nodes_redo, spec, [((1, 1), "10")], "redo_shrink")
}

///|
test "R01 manual mode stale indicator preserves cached projection until recalc" {
  let (env, refs) = make_xlsx_test_font_env()
  let spec = make_xlsx_spec()
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 352.0,
    height: 160.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let a1 = r01_cc(1, 1)
  let c1 = r01_cc(1, 3)

  // Manual mode: stale flag + preserved cached projection until recalc.
  let wb_man = @formula.CalcWorkbook::new()
  ignore(wb_man.add_sheet("Sheet1"))
  wb_man.set_value("Sheet1", c1, @store.Number(10.0))
  assert_eq(wb_man.set_formula("Sheet1", a1, "=SEQUENCE(2,1,C1,5)"), Ok(()))
  wb_man.set_calc_mode(@formula.CalcMode::Manual)
  wb_man.set_value("Sheet1", c1, @store.Number(100.0))
  let raw_empty = @store.SheetGrid::with_dimensions(rows=5, cols=5)
  let stale_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_empty,
    calc=Some(wb_man),
    content_version=1UL,
    calc_version=wb_man.calc_revision(),
  )
  assert_eq(stale_view.is_stale_manual(), true)
  let proj_man = @xlsx.XlsxWindowProjector::new(spec~)
  let p_man = @scene.ScenePlayer::new()
  register_xlsx_refs(p_man, refs)
  let nodes_stale = project_and_replay(
    proj_man, p_man, stale_view, vp, env, refs, "manual_stale",
  )
  assert_projected_displays(
    nodes_stale,
    spec,
    [((1, 1), "10"), ((2, 1), "15")],
    "manual_stale",
  )
  ignore(wb_man.recalculate())
  let fresh_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_empty,
    calc=Some(wb_man),
    content_version=2UL,
    calc_version=wb_man.calc_revision(),
  )
  assert_eq(fresh_view.is_stale_manual(), false)
  let nodes_fresh = project_and_replay(
    proj_man, p_man, fresh_view, vp, env, refs, "manual_recalc",
  )
  assert_projected_displays(
    nodes_fresh,
    spec,
    [((1, 1), "100"), ((2, 1), "105")],
    "manual_recalc",
  )
}

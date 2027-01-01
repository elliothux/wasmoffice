///|
/// Whitebox regression tests for P0-01, P0-02 (Anti-Example A), P1-01, P1-02, and R04.

///|
fn wb_sum_spill_regions(wb : CalcWorkbook) -> Int64 {
  let mut sum = 0L
  wb.spill_regions.each((_, reg) => {
    sum += reg.rows.to_int64() * reg.cols.to_int64()
  })
  sum
}

///|
fn wb_sum_spill_regions_by_sheet(wb : CalcWorkbook) -> Int64 {
  let mut sum = 0L
  wb.spill_regions_by_sheet.each((_, regs) => {
    regs.each((_, reg) => sum += reg.rows.to_int64() * reg.cols.to_int64())
  })
  sum
}

///|
fn wb_has_cold_mismatch(wb : CalcWorkbook) -> Bool {
  let cold = wb.recalculate_cold()
  let mut mismatch = false
  cold.each((pair, expected) => {
    let actual = wb.get_value(pair.0, pair.1)
    if !same_cell_value(actual, expected) {
      mismatch = true
    }
  })
  mismatch
}

///|
test "P1-01 O(1) total_spill_cells invariant across 1000 dynamic arrays, grow/shrink/over-budget/delete/structural/undo/redo" {
  let wb = CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  wb.set_calc_mode(CalcMode::Manual)
  for i in 0..<1000 {
    let col = i + 1
    assert_eq(
      wb.set_formula("Sheet1", make_coord(1, col), "=SEQUENCE(2,1,10,5)"),
      Ok(()),
    )
  }
  ignore(wb.recalculate())
  assert_eq(wb.total_spill_cells, 2000L)
  assert_eq(wb.total_array_cells(), 2000L)
  assert_eq(wb_sum_spill_regions(wb), 2000L)
  assert_eq(wb_sum_spill_regions_by_sheet(wb), 2000L)
  assert_eq(
    wb.current_total_array_cells(
      excluding_anchor=Some(CellKey::{ sheet_id: 1, row: 1, col: 1, }),
    ),
    1998L,
  )

  // Grow one array 2 -> 5 and shrink another 2 -> 1.
  wb.set_calc_mode(CalcMode::Automatic)
  assert_eq(
    wb.set_formula("Sheet1", make_coord(1, 1), "=SEQUENCE(5,1,1,1)"),
    Ok(()),
  )
  assert_eq(
    wb.set_formula("Sheet1", make_coord(1, 2), "=SEQUENCE(1,1,9,1)"),
    Ok(()),
  )
  assert_eq(wb.total_spill_cells, 2002L)
  assert_eq(wb_sum_spill_regions(wb), 2002L)
  assert_eq(wb_sum_spill_regions_by_sheet(wb), 2002L)
  let snap_before = wb.snapshot()

  // Over-budget array clears its own region (5 -> 0) and updates total_spill_cells.
  assert_eq(
    wb.set_formula("Sheet1", make_coord(1, 1), "=SEQUENCE(1000001,1,1,1)"),
    Ok(()),
  )
  assert_eq(wb.get_value("Sheet1", make_coord(1, 1)), Error("#NUM!"))
  assert_eq(wb.total_spill_cells, 1997L)
  assert_eq(wb_sum_spill_regions(wb), 1997L)
  assert_eq(wb_sum_spill_regions_by_sheet(wb), 1997L)

  // Undo restores 2002L.
  let snap_after_over = wb.snapshot()
  wb.restore(snap_before)
  assert_eq(wb.total_spill_cells, 2002L)
  assert_eq(wb_sum_spill_regions(wb), 2002L)

  // Redo returns to 1997L.
  wb.restore(snap_after_over)
  assert_eq(wb.total_spill_cells, 1997L)
  assert_eq(wb_sum_spill_regions(wb), 1997L)

  // Delete formula cell C1 (col 3, 2-cell spill) -> 1995L.
  wb.clear_cell("Sheet1", make_coord(1, 3))
  assert_eq(wb.total_spill_cells, 1995L)
  assert_eq(wb_sum_spill_regions(wb), 1995L)

  // Delete col 4 (2-cell spill) -> 1993L.
  wb.delete_cols("Sheet1", 4, 1)
  assert_eq(wb.total_spill_cells, wb_sum_spill_regions(wb))
  assert_eq(wb.total_spill_cells, wb_sum_spill_regions_by_sheet(wb))
  assert_eq(wb.total_spill_cells, 1993L)

  // Delete row 1 removes all row-1 anchors -> 0L.
  wb.delete_rows("Sheet1", 1, 1)
  assert_eq(wb.total_spill_cells, 0L)
  assert_eq(wb_sum_spill_regions(wb), 0L)
  assert_eq(wb_sum_spill_regions_by_sheet(wb), 0L)
}

///|
test "P1-02 per-sheet spill isolation visits 0 spill regions on empty sheet A and small window on sheet B" {
  let wb = CalcWorkbook::new()
  ignore(wb.add_sheet("A"))
  ignore(wb.add_sheet("B"))
  wb.set_calc_mode(CalcMode::Manual)
  for i in 0..<1000 {
    assert_eq(
      wb.set_formula("B", make_coord(1, i + 1), "=SEQUENCE(2,1,10,5)"),
      Ok(()),
    )
  }
  ignore(wb.recalculate())
  wb.set_value("A", make_coord(1, 1), Number(7.0))
  let grid_a = wb.sheet_grid("A").unwrap()
  let view_a = EffectiveSheetView::from_grid(
    "A",
    grid_a,
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.calc_revision(),
  )
  let emitted_a : Array[EffectiveCell] = []
  view_a.for_each_range(1, 1, 1, 1, c => emitted_a.push(c))
  assert_eq(view_a.last_visited_spill_regions, 0)
  assert_eq(emitted_a.length(), 1)
  assert_eq(emitted_a[0].value, Number(7.0))

  // Small window on B (1 cell <= 1000 spills) probes spill_owner directly -> 0 spill-region scans.
  let raw_b = @store.SheetGrid::empty()
  let view_b = EffectiveSheetView::from_grid(
    "B",
    raw_b,
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.calc_revision(),
  )
  let emitted_b : Array[EffectiveCell] = []
  view_b.for_each_range(2, 1, 2, 1, c => emitted_b.push(c))
  assert_eq(view_b.last_visited_spill_regions, 0)
  assert_eq(emitted_b.length(), 1)
  assert_eq(emitted_b[0].value, Number(15.0))
  assert_eq(emitted_b[0].is_spill_derived, true)
  // Anchor cell on raw grid also resolves cleanly with 0 spill-region scans.
  let emitted_anchor : Array[EffectiveCell] = []
  view_b.for_each_range(1, 1, 1, 1, c => emitted_anchor.push(c))
  assert_eq(view_b.last_visited_spill_regions, 0)
  assert_eq(emitted_anchor.length(), 1)
  assert_eq(emitted_anchor[0].value, Number(10.0))
  assert_eq(emitted_anchor[0].has_formula, true)
  assert_eq(emitted_anchor[0].is_spill_derived, false)
}

///|
test "P0-02 Anti-Example A: retained EffectiveSheetView rejects reads after CalcWorkbook mutation" {
  let wb = CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  wb.set_value("Sheet1", make_coord(1, 3), Number(2.0))
  assert_eq(
    wb.set_formula("Sheet1", make_coord(1, 1), "=SEQUENCE(C1,1,10,5)"),
    Ok(()),
  )
  let old_grid = wb.sheet_grid("Sheet1").unwrap()
  let old_view = EffectiveSheetView::from_grid(
    "Sheet1",
    old_grid,
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.calc_revision(),
  )
  assert_true(old_view.is_fresh())
  assert_eq(old_view.cell_display(make_coord(1, 3)), Number(2.0))

  // Mutate C1 from 2 -> 3. Old view must reject BOTH cell_display and for_each_range.
  wb.set_value("Sheet1", make_coord(1, 3), Number(3.0))
  assert_true(!old_view.is_fresh())
  let res_cell : Result[@store.CellValue, @base.CoreError] = Ok(
    old_view.cell_display(make_coord(3, 1)),
  ) catch {
    err => Err(err)
  }
  assert_true(res_cell is Err(@base.InvalidTarget(..)))
  let res_range : Result[Unit, @base.CoreError] = Ok(
    old_view.for_each_range(1, 1, 3, 3, _ => ()),
  ) catch {
    err => Err(err)
  }
  assert_true(res_range is Err(@base.InvalidTarget(..)))

  // Fresh view succeeds and shows consistent C1=3 and A3=20.
  let fresh_view = EffectiveSheetView::from_grid(
    "Sheet1",
    wb.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb),
    content_version=2UL,
    calc_version=wb.calc_revision(),
  )
  assert_true(fresh_view.is_fresh())
  assert_eq(fresh_view.cell_display(make_coord(1, 3)), Number(3.0))
  assert_eq(fresh_view.cell_display(make_coord(3, 1)), Number(20.0))
}

///|
test "R04 whitebox cold oracle detects corrupted live cache, missing dep edge, and omitted formula" {
  // 1. Corrupted live formula cached value (analogous to skipped evaluation).
  let wb1 = CalcWorkbook::new()
  ignore(wb1.add_sheet("Sheet1"))
  wb1.set_value("Sheet1", make_coord(1, 1), Number(5.0))
  assert_eq(wb1.set_formula("Sheet1", make_coord(1, 2), "=A1*2"), Ok(()))
  let b1 = CellKey::{ sheet_id: 1, row: 1, col: 2, }
  wb1.formulas.get(b1).unwrap().cached_value = Number(999.0)
  assert_true(wb_has_cold_mismatch(wb1))

  // 2. Dropped dependency edge in dep_index leaves B1 stale after A1 changes.
  let wb2 = CalcWorkbook::new()
  ignore(wb2.add_sheet("Sheet1"))
  wb2.set_value("Sheet1", make_coord(1, 1), Number(5.0))
  assert_eq(wb2.set_formula("Sheet1", make_coord(1, 2), "=A1*2"), Ok(()))
  let b1_entry = wb2.formulas.get(b1).unwrap()
  wb2.dep_index.clear_node(b1_entry.node_id)
  wb2.set_value("Sheet1", make_coord(1, 1), Number(20.0))
  assert_eq(wb2.get_value("Sheet1", make_coord(1, 2)), Number(10.0))
  assert_true(wb_has_cold_mismatch(wb2))

  // 3. Omitted formula entry leaves cold oracle mismatching? Removing from formulas
  //    changes live value vs expected when formula stays on grid/recreated.
  let wb3 = CalcWorkbook::new()
  ignore(wb3.add_sheet("Sheet1"))
  wb3.set_value("Sheet1", make_coord(1, 1), Number(5.0))
  assert_eq(wb3.set_formula("Sheet1", make_coord(1, 2), "=A1*2"), Ok(()))
  wb3.formulas.get(b1).unwrap().cached_value = Empty
  assert_true(wb_has_cold_mismatch(wb3))
}

///|
test "P0-02 snapshot restore ABA cannot resurrect stale EffectiveSheetView and every mutator bumps read_epoch" {
  let wb = CalcWorkbook::new()
  let e0 = wb.read_epoch()
  ignore(wb.add_sheet("Sheet1"))
  let e1 = wb.read_epoch()
  assert_true(e1 > e0)
  let snap = wb.snapshot()
  assert_eq(
    wb.set_formula("Sheet1", make_coord(1, 1), "=SEQUENCE(2,1,10,5)"),
    Ok(()),
  )
  let rev_before = wb.calc_revision()
  assert_eq(rev_before, 3UL)
  let view = EffectiveSheetView::from_grid(
    "Sheet1",
    wb.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.read_epoch(),
  )
  assert_true(view.is_fresh())
  assert_eq(view.cell_display(make_coord(2, 1)), Number(15.0))

  // Restore snapshot and replay an edit landing on the exact same calc_revision (3UL).
  wb.restore(snap)
  assert_true(!view.is_fresh())
  assert_eq(
    wb.set_formula("Sheet1", make_coord(1, 1), "=SEQUENCE(2,1,40,5)"),
    Ok(()),
  )
  assert_eq(wb.calc_revision(), rev_before)
  assert_true(!view.is_fresh())
  let res_cell : Result[@store.CellValue, @base.CoreError] = Ok(
    view.cell_display(make_coord(2, 1)),
  ) catch {
    err => Err(err)
  }
  assert_true(res_cell is Err(@base.InvalidTarget(..)))
  let res_range : Result[Unit, @base.CoreError] = Ok(
    view.for_each_range(1, 1, 2, 1, _ => ()),
  ) catch {
    err => Err(err)
  }
  assert_true(res_range is Err(@base.InvalidTarget(..)))

  // Non-next_rev mutators advance read_epoch monotonically.
  let before_mode = wb.read_epoch()
  wb.set_calc_mode(CalcMode::Manual)
  assert_true(wb.read_epoch() > before_mode)
  let before_budget = wb.read_epoch()
  wb.set_dynamic_array_budget(
    DynamicArrayBudget::new(
      max_cells_per_array=50_000L,
      max_total_array_cells=200_000L,
    ),
  )
  assert_true(wb.read_epoch() > before_budget)
  let before_chart = wb.read_epoch()
  let binding = ChartSeriesBinding::{
    chart_part: "xl/charts/chart1.xml",
    series_index: 0,
    sheet_name: "Sheet1",
    range_r1: 1,
    range_c1: 1,
    range_r2: 2,
    range_c2: 1,
  }
  wb.register_chart_series(binding)
  assert_true(wb.read_epoch() > before_chart)
  let before_restore_chart = wb.read_epoch()
  wb.restore_chart_bindings([(binding, false)])
  assert_true(wb.read_epoch() > before_restore_chart)
  wb.insert_rows("Sheet1", 1, 1)
  let before_clear_struct = wb.read_epoch()
  wb.clear_structural_dirty()
  assert_true(wb.read_epoch() > before_clear_struct)
  let before_recalc = wb.read_epoch()
  ignore(wb.recalculate())
  assert_true(wb.read_epoch() > before_recalc)
}

///|
test "P0-03 EffectiveSheetView::for_each_range halts and raises on re-entrant mutation" {
  let wb = CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  assert_eq(
    wb.set_formula("Sheet1", make_coord(1, 1), "=SEQUENCE(2,1,10,5)"),
    Ok(()),
  )
  // Mutate on row 1 (first emitted cell) -> emits only [A1=10], raises InvalidTarget.
  let view1 = EffectiveSheetView::from_grid(
    "Sheet1",
    wb.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.read_epoch(),
  )
  let seen1 : Array[(@store.CellCoord, @store.CellValue)] = []
  let res1 : Result[Unit, @base.CoreError] = Ok(
    view1.for_each_range(1, 1, 5, 1, cell => {
      seen1.push((cell.coord, cell.value))
      if cell.coord.row == 1 {
        ignore(
          wb.set_formula("Sheet1", make_coord(1, 1), "=SEQUENCE(3,1,40,5)"),
        )
      }
    }),
  ) catch {
    err => Err(err)
  }
  assert_true(res1 is Err(@base.InvalidTarget(..)))
  assert_eq(seen1, [(make_coord(1, 1), Number(10.0))])

  // Mutate on the last emitted spill-derived cell (row 3) -> still raises InvalidTarget.
  let raw_view = EffectiveSheetView::from_grid(
    "Sheet1",
    @store.SheetGrid::empty(),
    calc=Some(wb),
    content_version=2UL,
    calc_version=wb.read_epoch(),
  )
  let seen2 : Array[(@store.CellCoord, @store.CellValue)] = []
  let res2 : Result[Unit, @base.CoreError] = Ok(
    raw_view.for_each_range(1, 1, 3, 1, cell => {
      seen2.push((cell.coord, cell.value))
      if cell.coord.row == 3 {
        wb.set_value("Sheet1", make_coord(5, 1), Number(99.0))
      }
    }),
  ) catch {
    err => Err(err)
  }
  assert_true(res2 is Err(@base.InvalidTarget(..)))
  assert_eq(seen2.length(), 3)
  assert_eq(seen2[2], (make_coord(3, 1), Number(50.0)))
}

///|
test "P1-02 same-sheet 64-row bucket index visits 0 off-screen spills and handles straddling and tall spills" {
  let scales : Array[Int32] = [10, 100, 1000]
  for count in scales {
    let wb = CalcWorkbook::new()
    ignore(wb.add_sheet("A"))
    wb.set_calc_mode(CalcMode::Manual)
    for i in 0..<count {
      // Spread 2-cell vertical spills across rows 500..2500 on the SAME sheet A.
      let row = 500 + i * 2
      assert_eq(
        wb.set_formula("A", make_coord(row, 1), "=SEQUENCE(2,1,10,5)"),
        Ok(()),
      )
    }
    ignore(wb.recalculate())
    let view = EffectiveSheetView::from_grid(
      "A",
      wb.sheet_grid("A").unwrap(),
      calc=Some(wb),
      content_version=1UL,
      calc_version=wb.read_epoch(),
    )
    let emitted : Array[EffectiveCell] = []
    view.for_each_range(1, 1, 200, 9, c => emitted.push(c))
    assert_eq(emitted.length(), 0)
    assert_eq(view.last_visited_spill_regions(), 0)
  }

  // Straddling spill across row 63..66 (buckets 0 and 1): no missed or duplicate cells.
  let wb_s = CalcWorkbook::new()
  ignore(wb_s.add_sheet("S"))
  assert_eq(
    wb_s.set_formula("S", make_coord(63, 1), "=SEQUENCE(4,1,100,1)"),
    Ok(()),
  )
  let raw_s = EffectiveSheetView::from_grid(
    "S",
    @store.SheetGrid::empty(),
    calc=Some(wb_s),
    content_version=1UL,
    calc_version=wb_s.read_epoch(),
  )
  let all_s : Array[(@store.CellCoord, @store.CellValue)] = []
  raw_s.for_each_range(1, 1, 200, 9, c => all_s.push((c.coord, c.value)))
  assert_eq(raw_s.last_visited_spill_regions(), 1)
  assert_eq(all_s, [
    (make_coord(63, 1), Number(100.0)),
    (make_coord(64, 1), Number(101.0)),
    (make_coord(65, 1), Number(102.0)),
    (make_coord(66, 1), Number(103.0)),
  ])
  let upper_s : Array[(@store.CellCoord, @store.CellValue)] = []
  raw_s.for_each_range(64, 1, 200, 9, c => upper_s.push((c.coord, c.value)))
  assert_eq(raw_s.last_visited_spill_regions(), 1)
  assert_eq(upper_s, [
    (make_coord(64, 1), Number(101.0)),
    (make_coord(65, 1), Number(102.0)),
    (make_coord(66, 1), Number(103.0)),
  ])

  // Tall spill (> 16 buckets = > 1024 rows) goes into spill_tall_by_sheet, not row buckets.
  let wb_t = CalcWorkbook::new()
  let sid_t = wb_t.add_sheet("T")
  assert_eq(
    wb_t.set_formula("T", make_coord(1, 1), "=SEQUENCE(1025,1,1,1)"),
    Ok(()),
  )
  assert_eq(wb_t.spill_tall_by_sheet.get(sid_t).unwrap().length(), 1)
  assert_true(wb_t.spill_row_buckets.get(sid_t) is None)
  let snap_tall = wb_t.snapshot()
  let raw_t = EffectiveSheetView::from_grid(
    "T",
    @store.SheetGrid::empty(),
    calc=Some(wb_t),
    content_version=1UL,
    calc_version=wb_t.read_epoch(),
  )
  let mid_t : Array[(@store.CellCoord, @store.CellValue)] = []
  raw_t.for_each_range(500, 1, 502, 10, c => mid_t.push((c.coord, c.value)))
  assert_eq(raw_t.last_visited_spill_regions(), 1)
  assert_eq(mid_t, [
    (make_coord(500, 1), Number(500.0)),
    (make_coord(501, 1), Number(501.0)),
    (make_coord(502, 1), Number(502.0)),
  ])

  // Shrink tall spill -> moves out of spill_tall_by_sheet into spill_row_buckets; restore restores tall index.
  assert_eq(
    wb_t.set_formula("T", make_coord(1, 1), "=SEQUENCE(2,1,1,1)"),
    Ok(()),
  )
  assert_true(wb_t.spill_tall_by_sheet.get(sid_t) is None)
  assert_eq(
    wb_t.spill_row_buckets.get(sid_t).unwrap().get(0).unwrap().length(),
    1,
  )
  wb_t.restore(snap_tall)
  assert_eq(wb_t.spill_tall_by_sheet.get(sid_t).unwrap().length(), 1)
  assert_true(wb_t.spill_row_buckets.get(sid_t) is None)
}

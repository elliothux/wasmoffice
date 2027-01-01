///|
/// Regression tests for REVIEW.md Batch 1 items R01 (`EffectiveSheetView`) and
/// R02 (`DynamicArrayBudget` + `checked_rect_area` pre-allocation checks).

///|
fn r12_cc(row : Int32, col : Int32) -> @store.CellCoord {
  @store.CellCoord::new(row~, col~) catch {
    _ => abort("bad test coord")
  }
}

///|
fn collect_effective_cells(
  view : @formula.EffectiveSheetView,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> Array[@formula.EffectiveCell] raise @base.CoreError {
  let out : Array[@formula.EffectiveCell] = []
  view.for_each_range(r1, c1, r2, c2, cell => out.push(cell))
  out
}

///|
fn assert_no_duplicate_coords(
  cells : Array[@formula.EffectiveCell],
) -> Unit raise {
  let seen : Map[@store.CellCoord, Bool] = Map([])
  for cell in cells {
    assert_true(
      !seen.contains(cell.coord),
      msg="duplicate EffectiveCell coord \{cell.coord.to_a1()}",
    )
    seen[cell.coord] = true
  }
}

///|
test "R01 EffectiveSheetView merges raw SheetGrid with active spill cells and avoids duplicates" {
  let a1 = r12_cc(1, 1)
  let a2 = r12_cc(2, 1)
  let a3 = r12_cc(3, 1)
  let a4 = r12_cc(4, 1)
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
  assert_eq(wb.get_value("Sheet1", a1), @store.Number(10.0))
  assert_eq(wb.get_value("Sheet1", a2), @store.Number(15.0))

  // Raw SheetGrid lacking physical A2 still reports A1=10 and A2=15 with zero duplicates.
  let raw_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_grid,
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.calc_revision(),
  )
  assert_eq(raw_view.sheet_name(), "Sheet1")
  assert_eq(raw_view.content_version(), 1UL)
  assert_eq(raw_view.calc_version(), wb.calc_revision())
  assert_eq(raw_view.is_stale_manual(), false)
  assert_eq(raw_view.cell_display(a1), @store.Number(10.0))
  assert_eq(raw_view.cell_display(a2), @store.Number(15.0))
  let raw_cells = collect_effective_cells(raw_view, 1, 1, 5, 5)
  assert_no_duplicate_coords(raw_cells)
  assert_eq(raw_cells.length(), 2)
  assert_eq(raw_cells[0].coord, a1)
  assert_eq(raw_cells[0].value, @store.Number(10.0))
  assert_eq(raw_cells[0].has_formula, true)
  assert_eq(raw_cells[0].is_spill_derived, false)
  assert_eq(raw_cells[1].coord, a2)
  assert_eq(raw_cells[1].value, @store.Number(15.0))
  assert_eq(raw_cells[1].has_formula, false)
  assert_eq(raw_cells[1].is_spill_derived, true)

  // Materialized CalcWorkbook grid emits the exact same two cells without duplicates.
  let calc_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.calc_revision(),
  )
  let calc_cells = collect_effective_cells(calc_view, 1, 1, 5, 5)
  assert_no_duplicate_coords(calc_cells)
  assert_eq(calc_cells, raw_cells)

  // Viewport scrolled past the spill region visits zero cells.
  assert_eq(collect_effective_cells(raw_view, 100, 1, 110, 5).length(), 0)

  // Expand (2 -> 4), snapshot, shrink (4 -> 1), block (#SPILL!), unblock, undo & redo.
  assert_eq(wb.set_formula("Sheet1", a1, "=SEQUENCE(4,1,10,5)"), Ok(()))
  let snap_expanded = wb.snapshot()
  let expanded_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_grid,
    calc=Some(wb),
    content_version=2UL,
    calc_version=wb.calc_revision(),
  )
  assert_eq(expanded_view.cell_display(a4), @store.Number(25.0))
  assert_eq(collect_effective_cells(expanded_view, 1, 1, 5, 1).length(), 4)

  assert_eq(wb.set_formula("Sheet1", a1, "=SEQUENCE(1,1,10,5)"), Ok(()))
  let snap_shrunk = wb.snapshot()
  let shrunk_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb),
    content_version=3UL,
    calc_version=wb.calc_revision(),
  )
  assert_eq(shrunk_view.cell_display(a1), @store.Number(10.0))
  assert_eq(shrunk_view.cell_display(a2), @store.Empty)
  assert_eq(shrunk_view.cell_display(a3), @store.Empty)

  // Undo back to expanded, then block at A2 (#SPILL!), then unblock.
  wb.restore(snap_expanded)
  wb.set_value("Sheet1", a2, @store.Number(99.0))
  let blocked_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    wb.sheet_grid("Sheet1").unwrap(),
    calc=Some(wb),
    content_version=4UL,
    calc_version=wb.calc_revision(),
  )
  assert_eq(blocked_view.cell_display(a1), @store.Error("#SPILL!"))
  assert_eq(blocked_view.cell_display(a2), @store.Number(99.0))
  wb.clear_cell("Sheet1", a2)
  let unblocked_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_grid,
    calc=Some(wb),
    content_version=5UL,
    calc_version=wb.calc_revision(),
  )
  assert_eq(unblocked_view.cell_display(a1), @store.Number(10.0))
  assert_eq(unblocked_view.cell_display(a2), @store.Number(15.0))
  assert_eq(unblocked_view.cell_display(a4), @store.Number(25.0))

  // Redo to shrunk state.
  wb.restore(snap_shrunk)
  let redo_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_grid,
    calc=Some(wb),
    content_version=6UL,
    calc_version=wb.calc_revision(),
  )
  assert_eq(redo_view.cell_display(a1), @store.Number(10.0))
  assert_eq(redo_view.cell_display(a2), @store.Empty)

  // SheetState-backed view works identically.
  let sheet = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_cell(
    @store.CellRecord::new(
      coord=a1,
      value=@store.Number(10.0),
      formula=Some(fc),
    ),
    dirty=true,
  )
  wb.restore(snap_expanded)
  let sheet_view = @formula.EffectiveSheetView::from_sheet(
    sheet,
    calc=Some(wb),
    content_version=7UL,
    calc_version=wb.calc_revision(),
  )
  assert_eq(sheet_view.cell_display(a1), @store.Number(10.0))
  assert_eq(sheet_view.cell_display(a4), @store.Number(25.0))
  let sheet_cells = collect_effective_cells(sheet_view, 1, 1, 5, 1)
  assert_no_duplicate_coords(sheet_cells)
  assert_eq(sheet_cells.length(), 4)
}

///|
test "R01 EffectiveSheetView manual calc mode tracks is_stale_manual and preserves cache until recalc" {
  let c1 = r12_cc(1, 3)
  let a1 = r12_cc(1, 1)
  let a2 = r12_cc(2, 1)
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  wb.set_value("Sheet1", c1, @store.Number(10.0))
  assert_eq(wb.set_formula("Sheet1", a1, "=SEQUENCE(2,1,C1,5)"), Ok(()))
  let raw_grid = @store.SheetGrid::with_dimensions(rows=5, cols=5)

  let fresh_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_grid,
    calc=Some(wb),
    content_version=1UL,
    calc_version=wb.calc_revision(),
  )
  assert_eq(fresh_view.is_stale_manual(), false)
  assert_eq(fresh_view.cell_display(a1), @store.Number(10.0))
  assert_eq(fresh_view.cell_display(a2), @store.Number(15.0))

  wb.set_calc_mode(@formula.CalcMode::Manual)
  wb.set_value("Sheet1", c1, @store.Number(100.0))
  let stale_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_grid,
    calc=Some(wb),
    content_version=2UL,
    calc_version=wb.calc_revision(),
  )
  assert_eq(stale_view.is_stale_manual(), true)
  assert_eq(stale_view.cell_display(a1), @store.Number(10.0))
  assert_eq(stale_view.cell_display(a2), @store.Number(15.0))

  ignore(wb.recalculate())
  let recalc_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_grid,
    calc=Some(wb),
    content_version=3UL,
    calc_version=wb.calc_revision(),
  )
  assert_eq(recalc_view.is_stale_manual(), false)
  assert_eq(recalc_view.cell_display(a1), @store.Number(100.0))
  assert_eq(recalc_view.cell_display(a2), @store.Number(105.0))
}

///|
test "R02 checked_rect_area and DynamicArrayBudget enforce per-array, cumulative, huge-range, and cancel limits" {
  // Wide Int64 area calculation handles full XLSX sheet (17.18B cells) cleanly.
  assert_eq(
    @formula.checked_rect_area(1, 1, @store.MAX_ROW, @store.MAX_COL),
    (1_048_576L, 16_384L, 17_179_869_184L),
  )
  let oob_row : Result[(Int64, Int64, Int64), @base.CoreError] = Ok(
    @formula.checked_rect_area(0, 1, 2, 2),
  ) catch {
    err => Err(err)
  }
  assert_true(oob_row is Err(@base.OutOfBounds(..)))
  let oob_max : Result[(Int64, Int64, Int64), @base.CoreError] = Ok(
    @formula.checked_rect_area(1, 1, @store.MAX_ROW + 1, 1),
  ) catch {
    err => Err(err)
  }
  assert_true(oob_max is Err(@base.OutOfBounds(..)))

  let tiny = @formula.DynamicArrayBudget::new(
    max_cells_per_array=6L,
    max_total_array_cells=10L,
  )
  let wb = @formula.CalcWorkbook::new(dynamic_array_budget=tiny)
  ignore(wb.add_sheet("Sheet1"))

  // Exact limit (2x3 = 6) succeeds.
  wb.register_initial_spill_footprint("Sheet1", r12_cc(1, 1), 1, 1, 2, 3)
  assert_eq(wb.last_array_visited_coords(), 6L)
  assert_eq(wb.total_array_cells(), 6L)

  // Limit + 1 (1x7 = 7) rejects pre-allocation with 0 visited coords.
  let res_over : Result[Unit, @base.CoreError] = Ok(
    wb.register_initial_spill_footprint("Sheet1", r12_cc(1, 5), 1, 5, 1, 11),
  ) catch {
    err => Err(err)
  }
  match res_over {
    Err(@base.BudgetExceeded(kind="dynamic_array_cells", actual=7, limit=6)) =>
      ()
    other => fail("expected BudgetExceeded(7/6), got \{Repr(other)}")
  }
  assert_eq(wb.last_array_visited_coords(), 0L)
  assert_eq(wb.total_array_cells(), 6L)

  // Full-sheet rectangle (17.18B cells) rejects immediately with 0 visited coords.
  let res_full : Result[Unit, @base.CoreError] = Ok(
    wb.register_initial_spill_footprint(
      "Sheet1",
      r12_cc(1, 1),
      1,
      1,
      @store.MAX_ROW,
      @store.MAX_COL,
    ),
  ) catch {
    err => Err(err)
  }
  match res_full {
    Err(
      @base.BudgetExceeded(
        kind="dynamic_array_cells",
        actual=2_147_483_647,
        limit=6,
      ),
    ) => ()
    other => fail("expected BudgetExceeded for full sheet, got \{Repr(other)}")
  }
  assert_eq(wb.last_array_visited_coords(), 0L)
  assert_eq(wb.spill_range_of("Sheet1", r12_cc(1, 1)), Some((1, 1, 2, 3)))

  // Cumulative overflow (6 + 6 = 12 > 10) rejects cleanly; first region untouched.
  let res_cum : Result[Unit, @base.CoreError] = Ok(
    wb.register_initial_spill_footprint("Sheet1", r12_cc(1, 5), 1, 5, 2, 7),
  ) catch {
    err => Err(err)
  }
  match res_cum {
    Err(
      @base.BudgetExceeded(
        kind="dynamic_array_total_cells",
        actual=12,
        limit=10,
      ),
    ) => ()
    other =>
      fail("expected cumulative BudgetExceeded(12/10), got \{Repr(other)}")
  }
  assert_eq(wb.last_array_visited_coords(), 0L)
  assert_eq(wb.total_array_cells(), 6L)
  assert_eq(wb.spill_range_of("Sheet1", r12_cc(1, 5)), None)

  // Cancelled token rejects cleanly before mutating workbook.
  let tok = @base.CancellationToken::new()
  tok.cancel(reason="abort test")
  let res_cancel : Result[Unit, @base.CoreError] = Ok(
    wb.register_initial_spill_footprint(
      "Sheet1",
      r12_cc(5, 1),
      5,
      1,
      5,
      2,
      cancel=tok,
    ),
  ) catch {
    err => Err(err)
  }
  match res_cancel {
    Err(@base.Cancelled(reason="abort test")) => ()
    other => fail("expected Cancelled, got \{Repr(other)}")
  }
  assert_eq(wb.last_array_visited_coords(), 0L)
  assert_eq(wb.spill_range_of("Sheet1", r12_cc(5, 1)), None)

  // SEQUENCE evaluation also enforces cumulative budget atomically via recalculate_checked.
  wb.set_calc_mode(@formula.CalcMode::Manual)
  assert_eq(
    wb.set_formula("Sheet1", r12_cc(1, 5), "=SEQUENCE(2,3,10,1)"),
    Ok(()),
  )
  let res_recalc_cum : Result[@formula.CalcStats, @base.CoreError] = Ok(
    wb.recalculate_checked(),
  ) catch {
    err => Err(err)
  }
  match res_recalc_cum {
    Err(
      @base.BudgetExceeded(
        kind="dynamic_array_total_cells",
        actual=12,
        limit=10,
      ),
    ) => ()
    other =>
      fail("expected cumulative SEQUENCE BudgetExceeded, got \{Repr(other)}")
  }
  assert_eq(wb.last_array_visited_coords(), 0L)
  assert_eq(wb.spill_range_of("Sheet1", r12_cc(1, 1)), Some((1, 1, 2, 3)))
  assert_eq(wb.spill_range_of("Sheet1", r12_cc(1, 5)), None)

  // Cancelled recalculate_checked leaves session usable for subsequent valid edits.
  let res_recalc_cancel : Result[@formula.CalcStats, @base.CoreError] = Ok(
    wb.recalculate_checked(cancel=tok),
  ) catch {
    err => Err(err)
  }
  match res_recalc_cancel {
    Err(@base.Cancelled(reason="abort test")) => ()
    other => fail("expected Cancelled recalc, got \{Repr(other)}")
  }
  wb.set_calc_mode(@formula.CalcMode::Automatic)
  assert_eq(
    wb.set_formula("Sheet1", r12_cc(1, 5), "=SEQUENCE(2,1,10,5)"),
    Ok(()),
  )
  assert_eq(wb.get_value("Sheet1", r12_cc(1, 5)), @store.Number(10.0))
  assert_eq(wb.get_value("Sheet1", r12_cc(2, 5)), @store.Number(15.0))
  assert_eq(wb.total_array_cells(), 8L)

  // Huge SEQUENCE(100000, 1000) under default budget rejects pre-allocation.
  let wb_big = @formula.CalcWorkbook::new()
  ignore(wb_big.add_sheet("Sheet1"))
  assert_eq(
    wb_big.set_formula("Sheet1", r12_cc(1, 1), "=SEQUENCE(100000,1000)"),
    Ok(()),
  )
  assert_eq(wb_big.last_array_visited_coords(), 0L)
  match wb_big.last_array_error() {
    Some(
      @base.BudgetExceeded(
        kind="dynamic_array_cells",
        actual=100_000_000,
        limit=1_000_000,
      ),
    ) => ()
    other =>
      fail(
        "expected BudgetExceeded(100M/1M) for SEQUENCE(100000,1000), got \{Repr(other)}",
      )
  }
  assert_eq(wb_big.get_value("Sheet1", r12_cc(1, 1)), @store.Error("#NUM!"))
  // Workbook remains fully usable for valid dynamic arrays.
  assert_eq(
    wb_big.set_formula("Sheet1", r12_cc(1, 2), "=SEQUENCE(2,1,10,5)"),
    Ok(()),
  )
  assert_eq(wb_big.get_value("Sheet1", r12_cc(1, 2)), @store.Number(10.0))
  assert_eq(wb_big.get_value("Sheet1", r12_cc(2, 2)), @store.Number(15.0))
}

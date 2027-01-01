///|
/// R02 XLSX hydration and save budget tests verifying that declared `array_ref`
/// ranges are checked via wide-integer area arithmetic before any expansion or allocation.

///|
fn make_r02_xlsx_bytes(sheet1_xml : String) -> Bytes raise @base.CoreError {
  make_r4_xlsx_bytes(sheet1_xml)
}

///|
test "R02 build_calc_workbook checks array_ref per-array, cumulative, huge-range, and cancel before expansion" {
  let tiny = @formula.DynamicArrayBudget::new(
    max_cells_per_array=6L,
    max_total_array_cells=10L,
  )

  // 1) Exact per-array limit (A1:B3 = 6 cells) succeeds cleanly.
  let ok_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f t=\"array\" ref=\"A1:B3\">SEQUENCE(3,2,1,1)</f><v>1</v></c></row></sheetData></worksheet>"
  let ok_c = @xlsx.XlsxContainer::open_bytes(make_r02_xlsx_bytes(ok_xml))
  let ok_h = ok_c.build_calc_workbook(
    ok_c.initial_state(),
    dynamic_array_budget=tiny,
  )
  assert_eq(ok_h.workbook.total_array_cells(), 6L)
  assert_eq(
    ok_h.workbook.get_value("Sheet1", @store.CellCoord::parse_a1("B3")),
    @store.Number(6.0),
  )

  // 2) Limit + 1 (A1:G1 = 7 cells) raises BudgetExceeded immediately.
  let over1_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f t=\"array\" ref=\"A1:G1\">SEQUENCE(1,7,1,1)</f><v>1</v></c></row></sheetData></worksheet>"
  let over1_c = @xlsx.XlsxContainer::open_bytes(make_r02_xlsx_bytes(over1_xml))
  let err_over1 : @base.CoreError? = try {
    ignore(
      over1_c.build_calc_workbook(
        over1_c.initial_state(),
        dynamic_array_budget=tiny,
      ),
    )
    None
  } catch {
    err => Some(err)
  }
  match err_over1 {
    Some(@base.BudgetExceeded(kind="dynamic_array_cells", actual=7, limit=6)) =>
      ()
    other => fail("expected BudgetExceeded(7/6), got \{Repr(other)}")
  }

  // 3) Full-sheet sparse array_ref (A1:XFD1048576 = 17.18B cells) rejects with zero expansion.
  let huge_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f t=\"array\" ref=\"A1:XFD1048576\">SEQUENCE(1048576,16384)</f><v>1</v></c></row></sheetData></worksheet>"
  let huge_c = @xlsx.XlsxContainer::open_bytes(make_r02_xlsx_bytes(huge_xml))
  let err_huge : @base.CoreError? = try {
    ignore(
      huge_c.build_calc_workbook(
        huge_c.initial_state(),
        dynamic_array_budget=tiny,
      ),
    )
    None
  } catch {
    err => Some(err)
  }
  match err_huge {
    Some(
      @base.BudgetExceeded(
        kind="dynamic_array_cells",
        actual=2_147_483_647,
        limit=6,
      ),
    ) => ()
    other =>
      fail("expected BudgetExceeded for A1:XFD1048576, got \{Repr(other)}")
  }
  // Container remains usable for normal load/save after rejected hydration.
  let (loaded_huge, _) = huge_c.load_sheet(huge_c.initial_state().sheet_at(0))
  let updated_huge = loaded_huge.with_cell(
    @store.CellRecord::new(
      coord=@store.CellCoord::parse_a1("B1"),
      value=@store.Number(42.0),
      dirty=true,
    ),
    dirty=true,
  )
  let (_, metrics_huge) = huge_c.save(
    huge_c.initial_state().with_sheet_at(0, updated_huge),
  )
  assert_eq(metrics_huge.serialized_xml_parts, 1)

  // 4) Multi-region cumulative overflow (6 + 6 = 12 > 10) rejects cleanly.
  let cum_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f t=\"array\" ref=\"A1:B3\">SEQUENCE(3,2,1,1)</f><v>1</v></c><c r=\"D1\"><f t=\"array\" ref=\"D1:E3\">SEQUENCE(3,2,10,1)</f><v>10</v></c></row></sheetData></worksheet>"
  let cum_c = @xlsx.XlsxContainer::open_bytes(make_r02_xlsx_bytes(cum_xml))
  let err_cum : @base.CoreError? = try {
    ignore(
      cum_c.build_calc_workbook(
        cum_c.initial_state(),
        dynamic_array_budget=tiny,
      ),
    )
    None
  } catch {
    err => Some(err)
  }
  match err_cum {
    Some(
      @base.BudgetExceeded(
        kind="dynamic_array_total_cells",
        actual=12,
        limit=10,
      ),
    ) => ()
    other =>
      fail("expected cumulative BudgetExceeded(12/10), got \{Repr(other)}")
  }

  // 5) Cancelled token rejects both build_calc_workbook and save_with_calc.
  let tok = @base.CancellationToken::new()
  tok.cancel(reason="user cancel")
  let err_cancel_build : @base.CoreError? = try {
    ignore(
      ok_c.build_calc_workbook(
        ok_c.initial_state(),
        dynamic_array_budget=tiny,
        cancel=tok,
      ),
    )
    None
  } catch {
    err => Some(err)
  }
  assert_eq(err_cancel_build, Some(@base.Cancelled(reason="user cancel")))
  let res_cancel_save : Result[(Bytes, @xlsx.XlsxSaveMetrics), @base.CoreError] = Ok(
    ok_c.save_with_calc(ok_c.initial_state(), ok_h, cancel=tok),
  ) catch {
    err => Err(err)
  }
  assert_eq(res_cancel_save, Err(@base.Cancelled(reason="user cancel")))
}

///|
test "R01 save and reopen roundtrip confirms A1=10 and A2=15 agree across EffectiveSheetView, saved XML, and reopened sheet" {
  let a1 = @store.CellCoord::parse_a1("A1")
  let a2 = @store.CellCoord::parse_a1("A2")
  let seed_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>0</v></c></row></sheetData></worksheet>"
  let container = @xlsx.XlsxContainer::open_bytes(make_r02_xlsx_bytes(seed_xml))
  let state = container.initial_state()
  let hydrated = container.build_calc_workbook(state)
  assert_eq(
    hydrated.workbook.set_formula("Sheet1", a1, "=SEQUENCE(2,1,10,5)"),
    Ok(()),
  )
  let raw_grid = @store.SheetGrid::with_dimensions(rows=5, cols=5)
  let pre_view = @formula.EffectiveSheetView::from_grid(
    "Sheet1",
    raw_grid,
    calc=Some(hydrated.workbook),
    content_version=1UL,
    calc_version=hydrated.workbook.calc_revision(),
  )
  assert_eq(pre_view.cell_display(a1), @store.Number(10.0))
  assert_eq(pre_view.cell_display(a2), @store.Number(15.0))
  let dirty_formulas : Map[(String, @store.CellCoord), String?] = Map([])
  dirty_formulas[("Sheet1", a1)] = Some("=SEQUENCE(2,1,10,5)")
  let (saved_bytes, _) = container.save_with_calc(
    state,
    hydrated,
    dirty_formulas~,
  )
  let saved_xml = @xml.XmlDocument::parse_bytes(
    @opc.OpcPackage::open_bytes(saved_bytes).read_part(
      "xl/worksheets/sheet1.xml",
    ),
  ).source()
  assert_true(
    saved_xml.contains("<f t=\"array\" ref=\"A1:A2\">SEQUENCE(2,1,10,5)</f>"),
  )
  let reopened = @xlsx.XlsxContainer::open_bytes(saved_bytes)
  let (re_sheet, _) = reopened.load_sheet(reopened.initial_state().sheet_at(0))
  assert_eq(re_sheet.cell_value(a1), @store.Number(10.0))
  assert_eq(re_sheet.cell_value(a2), @store.Number(15.0))
  let re_hydrated = reopened.build_calc_workbook(reopened.initial_state())
  let re_view = @formula.EffectiveSheetView::from_sheet(
    re_sheet,
    calc=Some(re_hydrated.workbook),
    content_version=1UL,
    calc_version=re_hydrated.workbook.calc_revision(),
  )
  assert_eq(re_view.cell_display(a1), @store.Number(10.0))
  assert_eq(re_view.cell_display(a2), @store.Number(15.0))
  let emitted : Array[@formula.EffectiveCell] = []
  re_view.for_each_range(1, 1, 5, 5, cell => emitted.push(cell))
  assert_eq(emitted.length(), 2)
  assert_eq(emitted[0].coord, a1)
  assert_eq(emitted[0].value, @store.Number(10.0))
  assert_eq(emitted[1].coord, a2)
  assert_eq(emitted[1].value, @store.Number(15.0))
}

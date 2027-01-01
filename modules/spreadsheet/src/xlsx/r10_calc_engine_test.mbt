///|
/// R10/R11 tests for `CalcWorkbook` O(1) dirty/external-recalc flags (including
/// multi-series chart part refcounting) and `XlsxCalcEngine` domain sync.

///|
fn make_r10_engine_xlsx(
  sheet1_xml : String,
  sheet2_xml : String,
  chart1_xml : String,
) -> Bytes raise @base.CoreError {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Other\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/></Relationships>"
  build_zip_bytes([
    ("[Content_Types].xml", utf8(ct)),
    ("_rels/.rels", utf8(root_rels)),
    ("xl/workbook.xml", utf8(wb)),
    ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
    ("xl/worksheets/sheet1.xml", utf8(sheet1_xml)),
    ("xl/worksheets/sheet2.xml", utf8(sheet2_xml)),
    ("xl/charts/chart1.xml", utf8(chart1_xml)),
  ])
}

///|
test "R11 CalcWorkbook O(1) has_dirty_outputs tracks multi-series chart refcounts and snapshot restore" {
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Data"))
  wb.set_calc_mode(@formula.CalcMode::Manual)
  wb.set_value("Data", @store.CellCoord::parse_a1("A1"), @store.Number(1.0))
  wb.set_value("Data", @store.CellCoord::parse_a1("B1"), @store.Number(2.0))
  wb.register_chart_series(@formula.ChartSeriesBinding::{
    chart_part: "xl/charts/chart1.xml",
    series_index: 0,
    sheet_name: "Data",
    range_r1: 1,
    range_c1: 1,
    range_r2: 1,
    range_c2: 1,
  })
  wb.register_chart_series(@formula.ChartSeriesBinding::{
    chart_part: "xl/charts/chart1.xml",
    series_index: 1,
    sheet_name: "Data",
    range_r1: 1,
    range_c1: 2,
    range_r2: 1,
    range_c2: 2,
  })
  assert_true(!wb.has_dirty_outputs())
  assert_true(!wb.has_external_recalc_needed())

  // Dirty both series on the same chart part (refcount = 2).
  wb.set_value("Data", @store.CellCoord::parse_a1("A1"), @store.Number(10.0))
  wb.set_value("Data", @store.CellCoord::parse_a1("B1"), @store.Number(20.0))
  assert_true(wb.has_dirty_outputs())
  assert_eq(wb.dirty_chart_parts(), ["xl/charts/chart1.xml"])
  let snap_two_dirty = wb.snapshot()

  // Re-registering series 0 clears only series 0 (refcount = 1 -> still dirty).
  wb.register_chart_series(@formula.ChartSeriesBinding::{
    chart_part: "xl/charts/chart1.xml",
    series_index: 0,
    sheet_name: "Data",
    range_r1: 1,
    range_c1: 1,
    range_r2: 1,
    range_c2: 1,
  })
  assert_true(wb.has_dirty_outputs())
  assert_eq(wb.dirty_chart_parts(), ["xl/charts/chart1.xml"])

  // Re-registering series 1 drops refcount to 0 -> clean.
  wb.register_chart_series(@formula.ChartSeriesBinding::{
    chart_part: "xl/charts/chart1.xml",
    series_index: 1,
    sheet_name: "Data",
    range_r1: 1,
    range_c1: 2,
    range_r2: 1,
    range_c2: 2,
  })
  assert_true(!wb.has_dirty_outputs())
  assert_eq(wb.dirty_chart_parts(), [])

  // Restoring snapshot brings refcount back to 2 accurately.
  wb.restore(snap_two_dirty)
  assert_true(wb.has_dirty_outputs())
  assert_eq(wb.dirty_chart_parts(), ["xl/charts/chart1.xml"])
  ignore(wb.recalculate())
  assert_true(!wb.has_dirty_outputs())

  // Unsupported formula invalidated by structural change sets has_external_recalc_needed().
  assert_eq(
    wb.set_formula(
      "Data",
      @store.CellCoord::parse_a1("C1"),
      "=FUTUREFUNC(A1)",
      initial_cached_value=@store.Number(99.0),
      is_initial_from_file=true,
    ),
    Ok(()),
  )
  assert_true(!wb.has_external_recalc_needed())
  wb.insert_rows("Data", 1, 1)
  assert_true(wb.has_external_recalc_needed())
}

///|
test "R10 XlsxCalcEngine syncs edits, undo/redo, fork, manual->auto, structural metrics, and save" {
  let s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>A1*2</f><v>20</v></c></row><row r=\"2\"><c r=\"A2\"><v>5</v></c><c r=\"B2\"><f>A2+3</f><v>8</v></c></row></sheetData></worksheet>"
  let s2 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>Data!B1+1</f><v>21</v></c></row><row r=\"2\"><c r=\"A2\"><v>100</v></c><c r=\"B2\"><f>A2*3</f><v>300</v></c></row></sheetData></worksheet>"
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$B$1:$B$2</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>20</c:v></c:pt><c:pt idx=\"1\"><c:v>8</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let c = @xlsx.XlsxContainer::open_bytes(make_r10_engine_xlsx(s1, s2, chart1))
  let init_state = c.initial_state()
  let engine = @xlsx.XlsxCalcEngine::hydrate(
    c,
    init_state,
    mode=@formula.CalcMode::Automatic,
    from_baseline=false,
  )
  let a1 = @store.CellCoord::parse_a1("A1")
  let b1 = @store.CellCoord::parse_a1("B1")
  let c1 = @store.CellCoord::parse_a1("C1")
  let (loaded_data, _) = c.load_sheet(init_state.sheet_at(0))
  let prev_a1 = loaded_data.cell(a1)

  // Value write + formula validation & edit.
  engine.sync_set_number("Data", a1, 15.0)
  let norm_expr = @xlsx.XlsxCalcEngine::validate_formula_expr("B1+5")
  assert_eq(norm_expr, "=B1+5")
  engine.sync_set_formula("Data", c1, norm_expr)
  assert_eq(engine.cell_value("Data", b1), @store.Number(30.0))
  assert_eq(engine.cell_value("Data", c1), @store.Number(35.0))
  assert_eq(
    engine
    .effective_sheet_view(loaded_data, content_version=2UL)
    .cell_display(c1),
    @store.Number(35.0),
  )

  // Structural insert on Data reports target=3, cross=1, rewritten=4.
  engine.sync_structural_transform(
    "Data",
    @xlsx.XlsxCalcStructuralOp::InsertRows(at=1, count=1),
    undo_depth=3,
  )
  assert_eq(engine.last_structural_visited_formulas(), 4)
  let metrics = engine.last_structural_metrics()
  assert_eq(metrics.target_sheet_formulas, 3)
  assert_eq(metrics.cross_sheet_candidates, 1)
  assert_eq(metrics.rewritten_formulas, 4)

  // Undo structural insert and fork with a Manual-mode edit + switch back to Auto.
  engine.sync_undo(
    init_state,
    @xlsx.XlsxCalcEditOp::InsertRows(sheet_name="Data", at=1, count=1),
    prev_record=None,
    deleted_cells=ReadOnlyArray::from_array([]),
    prev_depth=3,
  )
  assert_eq(engine.cell_value("Data", c1), @store.Number(35.0))
  assert_true(!engine.set_calc_mode(@formula.CalcMode::Manual))
  engine.sync_set_number("Data", a1, 20.0)
  assert_true(engine.has_dirty_outputs())
  assert_true(engine.set_calc_mode(@formula.CalcMode::Automatic))
  assert_true(!engine.has_dirty_outputs())
  assert_eq(engine.cell_value("Data", b1), @store.Number(40.0))
  assert_eq(engine.cell_value("Data", c1), @store.Number(45.0))

  // Undo formula & value edits cleanly back to initial state, then redo.
  engine.sync_undo(
    init_state,
    @xlsx.XlsxCalcEditOp::SetNumber(sheet_name="Data", coord=a1, value=20.0),
    prev_record=Some(
      @store.CellRecord::new(coord=a1, value=@store.Number(15.0)),
    ),
    deleted_cells=ReadOnlyArray::from_array([]),
    prev_depth=3,
  )
  engine.sync_undo(
    init_state,
    @xlsx.XlsxCalcEditOp::SetFormula(sheet_name="Data", coord=c1, expr="=B1+5"),
    prev_record=None,
    deleted_cells=ReadOnlyArray::from_array([]),
    prev_depth=2,
  )
  engine.sync_undo(
    init_state,
    @xlsx.XlsxCalcEditOp::SetNumber(sheet_name="Data", coord=a1, value=15.0),
    prev_record=prev_a1,
    deleted_cells=ReadOnlyArray::from_array([]),
    prev_depth=1,
  )
  assert_eq(engine.cell_value("Data", b1), @store.Number(20.0))
  engine.sync_redo(
    @xlsx.XlsxCalcEditOp::SetNumber(sheet_name="Data", coord=a1, value=25.0),
    undo_depth=1,
  )
  assert_eq(engine.cell_value("Data", b1), @store.Number(50.0))
  assert_eq(
    engine.chart_series_values("xl/charts/chart1.xml", 0),
    ReadOnlyArray::from_array([@store.Number(50.0), @store.Number(8.0)]),
  )

  // Save via engine produces exact recalculated XML matching cold oracle.
  let (saved, _) = engine.save_with_calc(
    c,
    init_state,
    cancel=@base.CancellationToken::new(),
  )
  let re_c = @xlsx.XlsxContainer::open_bytes(saved)
  let (re_s1, _) = re_c.load_sheet(re_c.initial_state().sheet_at(0))
  assert_eq(re_s1.cell_value(b1), @store.Number(50.0))
  let cold = engine.workbook().recalculate_cold()
  assert_eq(cold.get(("Data", b1)), Some(@store.Number(50.0)))
}

///|
test "R02 XlsxCalcEngine records pending_spill_rects lazily and enforces budget/cancellation on save" {
  let s1_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>0</v></c></row></sheetData></worksheet>"
  let s2_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData/></worksheet>"
  let chart1_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart/></c:plotArea></c:chart></c:chartSpace>"
  let zip = make_r10_engine_xlsx(s1_xml, s2_xml, chart1_xml)
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let init_state = c.initial_state()
  let engine = @xlsx.XlsxCalcEngine::hydrate(
    c,
    init_state,
    mode=@formula.CalcMode::Automatic,
  )
  let a1 = @store.CellCoord::parse_a1("A1")
  let a2 = @store.CellCoord::parse_a1("A2")
  let a3 = @store.CellCoord::parse_a1("A3")
  engine.sync_set_formula("Data", a1, "=SEQUENCE(3,1,10,5)")
  let (saved1, _) = engine.save_with_calc(
    c,
    init_state,
    cancel=@base.CancellationToken::new(),
  )
  let r1 = @xlsx.XlsxContainer::open_bytes(saved1)
  let (rs1, _) = r1.load_sheet(r1.initial_state().sheet_at(0))
  assert_eq(rs1.cell_value(a1), @store.Number(10.0))
  assert_eq(rs1.cell_value(a2), @store.Number(15.0))
  assert_eq(rs1.cell_value(a3), @store.Number(20.0))

  // Shrink spill 3 -> 2 and verify A3 is cleared on save.
  engine.sync_set_formula("Data", a1, "=SEQUENCE(2,1,10,5)")
  let (saved2, _) = engine.save_with_calc(
    c,
    init_state,
    cancel=@base.CancellationToken::new(),
  )
  let r2 = @xlsx.XlsxContainer::open_bytes(saved2)
  let (rs2, _) = r2.load_sheet(r2.initial_state().sheet_at(0))
  assert_eq(rs2.cell_value(a1), @store.Number(10.0))
  assert_eq(rs2.cell_value(a2), @store.Number(15.0))
  assert_eq(rs2.cell_value(a3), @store.Empty)

  // Clear spill anchor and verify all prior spill cells are cleared.
  engine.sync_clear_cell("Data", a1)
  let (saved3, _) = engine.save_with_calc(
    c,
    init_state,
    cancel=@base.CancellationToken::new(),
  )
  let r3 = @xlsx.XlsxContainer::open_bytes(saved3)
  let (rs3, _) = r3.load_sheet(r3.initial_state().sheet_at(0))
  assert_eq(rs3.cell_value(a1), @store.Empty)
  assert_eq(rs3.cell_value(a2), @store.Empty)
  assert_eq(rs3.cell_value(a3), @store.Empty)

  // Cancellation token is enforced when expanding pending_spill_rects on save.
  let cancelled = @base.CancellationToken::new()
  cancelled.cancel(reason="test_cancel")
  let cancel_res : Result[(Bytes, @xlsx.XlsxSaveMetrics), @base.CoreError] = Ok(
    engine.save_with_calc(c, init_state, cancel=cancelled),
  ) catch {
    e => Err(e)
  }
  assert_true(cancel_res is Err(@base.Cancelled(..)))

  // DynamicArrayBudget is enforced on save when expanding pending_spill_rects.
  let tight_c = @xlsx.XlsxContainer::open_bytes(zip)
  let tight_state = tight_c.initial_state()
  let tight_engine = @xlsx.XlsxCalcEngine::hydrate(
    tight_c,
    tight_state,
    mode=@formula.CalcMode::Automatic,
    dynamic_array_budget=@formula.DynamicArrayBudget::new(
      max_cells_per_array=2L,
      max_total_array_cells=2L,
    ),
  )
  tight_engine.sync_set_formula("Data", a1, "=SEQUENCE(3,1,10,5)")
  let budget_res : Result[(Bytes, @xlsx.XlsxSaveMetrics), @base.CoreError] = Ok(
    tight_engine.save_with_calc(
      tight_c,
      tight_state,
      cancel=@base.CancellationToken::new(),
    ),
  ) catch {
    e => Err(e)
  }
  // If evaluation already rejected the 3-cell spill against budget=2, the anchor
  // holds an error with no active spill rect; otherwise save rejects it with ResourceViolation.
  match budget_res {
    Err(@base.ResourceViolation(..)) => ()
    Ok(_) =>
      assert_true(
        tight_engine.cell_value("Data", a1) is @store.Error(_) &&
        tight_engine.workbook().spill_range_of("Data", a1) is None,
      )
    Err(other) => fail("unexpected error under tight budget: \{Repr(other)}")
  }
}

///|
/// R10 SDK calculation-session sync tests covering value/formula/structural edits,
/// manual->auto switch, undo/redo, branch/fork after undo, save confirmation,
/// fault rollback, incremental unrelated edits, and structural propagation metrics.

///|
fn r10_cc(a1 : String) -> @store.CellCoord raise @base.CoreError {
  @store.CellCoord::parse_a1(a1)
}

///|
fn r10_values_eq(a : @store.CellValue, b : @store.CellValue) -> Bool {
  match (a, b) {
    (Empty, Empty) => true
    (Number(x), Number(y)) =>
      if x.is_nan() && y.is_nan() {
        true
      } else if x == 0.0 && y == 0.0 {
        true
      } else {
        x.reinterpret_as_uint64() == y.reinterpret_as_uint64()
      }
    (Text(x), Text(y)) => x == y
    (Bool(x), Bool(y)) => x == y
    (Error(x), Error(y)) => x == y
    _ => false
  }
}

///|
fn r10_assert_parity(
  session : XlsxSession,
  sheet_names : Array[String],
  max_row : Int32,
  max_col : Int32,
  chart_part : String,
  series_index : Int32,
  expect_chart : Bool,
  label : String,
) -> Unit raise {
  let mismatches = session.verify_calc_oracle()
  if !mismatches.is_empty() {
    fail("[\{label}] cold oracle mismatches: \{Repr(mismatches)}")
  }
  let engine = session.require_calc_engine()
  let wb = engine.workbook()
  let cold = wb.recalculate_cold()
  for sname in sheet_names {
    let view = session.effective_sheet_view(sname)
    let ranged : Map[@store.CellCoord, @store.CellValue] = Map([])
    view.for_each_range(1, 1, max_row, max_col, cell => {
      if ranged.contains(cell.coord) {
        abort(
          "[\{label}] duplicate coord in for_each_range: \{cell.coord.to_a1()}",
        )
      }
      ranged[cell.coord] = cell.value
    })
    for r in 1..<=max_row {
      for c in 1..<=max_col {
        let coord = @store.CellCoord::new(row=r, col=c)
        let view_v = view.cell_display(coord)
        let snap_v = session.get_cell(sname, coord.to_a1()).value
        if !r10_values_eq(view_v, snap_v) {
          fail(
            "[\{label}] view!=get_cell at \{sname}!\{coord.to_a1()}: view=\{Repr(view_v)} cell=\{Repr(snap_v)}",
          )
        }
        let range_v = ranged.get(coord).unwrap_or(@store.CellValue::Empty)
        if !r10_values_eq(view_v, range_v) {
          fail(
            "[\{label}] view!=for_each_range at \{sname}!\{coord.to_a1()}: view=\{Repr(view_v)} range=\{Repr(range_v)}",
          )
        }
        if cold.get((sname, coord)) is Some(expected_v) {
          if !r10_values_eq(view_v, expected_v) {
            fail(
              "[\{label}] view!=cold at \{sname}!\{coord.to_a1()}: view=\{Repr(view_v)} cold=\{Repr(expected_v)}",
            )
          }
        }
      }
    }
  }
  if expect_chart && engine.calc_mode() == @formula.CalcMode::Automatic {
    if wb.chart_binding(chart_part, series_index) is Some(b) {
      let actual_pts = session.chart_series_values(chart_part, series_index)
      let expected_pts : Array[@store.CellValue] = []
      if !wb.is_chart_series_invalidated(chart_part, series_index) {
        let bview = session.effective_sheet_view(b.sheet_name)
        for r in b.range_r1..<=b.range_r2 {
          for c in b.range_c1..<=b.range_c2 {
            expected_pts.push(
              bview.cell_display(@store.CellCoord::new(row=r, col=c)),
            )
          }
        }
      }
      if actual_pts.length() != expected_pts.length() {
        fail(
          "[\{label}] chart point count mismatch: actual=\{actual_pts.length()} expected=\{expected_pts.length()}",
        )
      }
      for i in 0..<actual_pts.length() {
        if !r10_values_eq(actual_pts[i], expected_pts[i]) {
          fail(
            "[\{label}] chart pt[\{i}] mismatch: actual=\{Repr(actual_pts[i])} expected=\{Repr(expected_pts[i])}",
          )
        }
      }
    }
  }
}

///|
fn make_r10_three_sheet_xlsx(
  data_xml : String,
  notes_xml : String,
  big_xml : String,
  chart1_xml : String?,
) -> Bytes raise @base.CoreError {
  let chart_override = match chart1_xml {
    Some(_) =>
      "<Override PartName=\"/xl/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/>"
    None => ""
  }
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet3.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>\{chart_override}</Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Notes\" sheetId=\"2\" r:id=\"rId2\"/><sheet name=\"Big\" sheetId=\"3\" r:id=\"rId3\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet3.xml\"/></Relationships>"
  let entries : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(data_xml)),
    ("xl/worksheets/sheet2.xml", @utf8.encode(notes_xml)),
    ("xl/worksheets/sheet3.xml", @utf8.encode(big_xml)),
  ]
  if chart1_xml is Some(c) {
    entries.push(("xl/charts/chart1.xml", @utf8.encode(c)))
  }
  make_zip(entries)
}

///|
test "R10 session sync: edits, structural ops, manual->auto, undo/redo/fork, save confirm, and fault rollback" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>A1+5</f><v>15</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c><c r=\"B2\"><f>A2*2</f><v>40</v></c></row><row r=\"3\"><c r=\"A3\"><v>30</v></c><c r=\"B3\"><f>SUM(A1:A3)</f><v>60</v></c></row></sheetData></worksheet>"
  let sheet2 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>Data!B1*10</f><v>150</v></c></row></sheetData></worksheet>"
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$B$1:$B$2</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>15</c:v></c:pt><c:pt idx=\"1\"><c:v>40</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let (zip, _) = make_calc_xlsx(
    sheet1,
    sheet2_xml=sheet2,
    chart1_xml=Some(chart1),
  )
  let session = XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  let sheets = ["Data", "Notes"]
  let chart = "xl/charts/chart1.xml"
  r10_assert_parity(session, sheets, 8, 6, chart, 0, true, "init")

  // 1. Value writes (number, string, bool, clear).
  session.set_cell_number("Data", "A1", 25.0)
  session.set_cell_string("Data", "D1", "ok")
  session.set_cell_bool("Data", "D2", true)
  session.set_cell_number("Data", "D3", 7.0)
  session.clear_cell("Data", "D3")
  assert_eq(
    session.effective_sheet_view("Notes").cell_display(r10_cc("A1")),
    @store.CellValue::Number(300.0),
  )
  r10_assert_parity(session, sheets, 8, 6, chart, 0, true, "value-writes")

  // 2. Formula edit (including dynamic spill).
  session.set_cell_formula("Data", "E1", "=SEQUENCE(3,1,10,5)")
  assert_eq(
    session.effective_sheet_view("Data").cell_display(r10_cc("E3")),
    @store.CellValue::Number(20.0),
  )
  r10_assert_parity(session, sheets, 8, 6, chart, 0, true, "formula-spill")

  // 3. Structural edits: insert_rows, delete_rows, move_rows, insert_cols, delete_cols.
  session.insert_rows("Data", 2, 1)
  r10_assert_parity(session, sheets, 8, 6, chart, 0, true, "insert-rows")
  session.delete_rows("Data", 2, 1)
  r10_assert_parity(session, sheets, 8, 6, chart, 0, true, "delete-rows")
  session.move_rows("Data", 1, 1, 3)
  r10_assert_parity(session, sheets, 8, 6, chart, 0, true, "move-rows")
  session.insert_cols("Data", 1, 1)
  r10_assert_parity(session, sheets, 8, 8, chart, 0, true, "insert-cols")
  session.delete_cols("Data", 1, 1)
  r10_assert_parity(session, sheets, 8, 6, chart, 0, true, "delete-cols")

  // 4. Manual -> Automatic switch.
  let chart_before_manual = session.chart_series_values(chart, 0)
  session.set_calc_mode(@formula.CalcMode::Manual)
  session.set_cell_number("Data", "A1", 100.0)
  assert_true(session.require_calc_engine().has_dirty_outputs())
  assert_true(session.effective_sheet_view("Data").is_stale_manual())
  // Chart stays at pre-edit cache until recalc / mode switch.
  assert_eq(session.chart_series_values(chart, 0), chart_before_manual)
  session.set_calc_mode(@formula.CalcMode::Automatic)
  assert_true(!session.require_calc_engine().has_dirty_outputs())
  assert_true(!session.effective_sheet_view("Data").is_stale_manual())
  r10_assert_parity(session, sheets, 8, 6, chart, 0, true, "manual-to-auto")

  // 5. Undo step by step back to initial state, verifying parity at each step.
  let mut undo_steps = 0
  while session.can_undo() {
    assert_true(session.undo())
    undo_steps += 1
    r10_assert_parity(
      session,
      sheets,
      8,
      8,
      chart,
      0,
      true,
      "undo-\{undo_steps}",
    )
  }
  assert_eq(undo_steps, 12)
  assert_true(!session.can_undo())
  // `Manual -> Automatic` incremented `output_epoch`, keeping save dirty until confirmed.
  assert_true(session.is_dirty())

  // 6. Redo forward step by step, verifying parity at each step.
  let mut redo_steps = 0
  while session.can_redo() {
    assert_true(session.redo())
    redo_steps += 1
    r10_assert_parity(
      session,
      sheets,
      8,
      8,
      chart,
      0,
      true,
      "redo-\{redo_steps}",
    )
  }
  assert_eq(redo_steps, 12)

  // 7. Branch/fork after undo across structural edits.
  for _ in 0..<4 {
    assert_true(session.undo())
  }
  session.set_cell_number("Data", "A1", 42.0)
  assert_true(!session.can_redo())
  session.set_cell_formula("Data", "C1", "=A1+100")
  r10_assert_parity(session, sheets, 8, 8, chart, 0, true, "branch-fork")

  // 8. Fault rollback: invalid formula, invalid XML char, move_cols, overflow, cancel.
  let before_fault_rev = session.content_revision()
  let before_fault_view = session
    .effective_sheet_view("Data")
    .cell_display(r10_cc("C1"))
  let mut saw_invalid_f = false
  session.set_cell_formula("Data", "C1", "=SUM((") catch {
    @base.InvalidTarget(..) => saw_invalid_f = true
    _ => ()
  }
  assert_true(saw_invalid_f)
  let mut saw_bad_xml = false
  session.set_cell_formula("Data", "C1", "=\"bad\u{0000}\"") catch {
    @base.InvalidTarget(..) => saw_bad_xml = true
    _ => ()
  }
  assert_true(saw_bad_xml)
  let mut saw_move_cols = false
  session.move_cols("Data", 1, 1, 2) catch {
    @base.ResourceViolation(reason~, ..) =>
      saw_move_cols = reason.contains("move_cols_calc_not_supported")
    _ => ()
  }
  assert_true(saw_move_cols)
  let mut saw_bad_bounds = false
  session.insert_rows("Data", @store.MAX_ROW + 1, 1) catch {
    @base.InvalidTarget(..) => saw_bad_bounds = true
    _ => ()
  }
  assert_true(saw_bad_bounds)
  let tok = @base.CancellationToken::new()
  tok.cancel(reason="abort edit")
  let mut saw_cancel_val = false
  session.set_cell_number("Data", "A1", 999.0, cancel=tok) catch {
    @base.Cancelled(..) => saw_cancel_val = true
    _ => ()
  }
  assert_true(saw_cancel_val)
  let mut saw_cancel_struct = false
  session.insert_rows("Data", 1, 1, cancel=tok) catch {
    @base.Cancelled(..) => saw_cancel_struct = true
    _ => ()
  }
  assert_true(saw_cancel_struct)
  assert_eq(session.content_revision(), before_fault_rev)
  assert_eq(
    session.effective_sheet_view("Data").cell_display(r10_cc("C1")),
    before_fault_view,
  )
  r10_assert_parity(session, sheets, 8, 8, chart, 0, true, "after-faults")

  // 9. Save & confirmation + reopen parity.
  let req = session.prepare_save(target=@common.SaveTarget::Primary("primary"))
  assert_eq(session.verify_saved_bytes_oracle(req.output_bytes()), [])
  assert_true(session.is_dirty())
  let receipt = @common.SaveReceipt::new(
    request_seq=req.request_seq(),
    doc_id=req.doc_id(),
    source_id=req.source_id(),
    target=req.target(),
    version_id=req.version_id(),
    content_hash=req.content_hash(),
    outcome=@common.SaveOutcome::Confirmed,
  )
  assert_eq(session.acknowledge_save(receipt), @common.AckResult::DirtyCleared)
  assert_true(!session.is_dirty())
  let re = XlsxSession::open_bytes(
    req.output_bytes(),
    calc_mode=@formula.CalcMode::Automatic,
  )
  r10_assert_parity(re, sheets, 8, 8, chart, 0, true, "reopened")
}

///|
test "R10 incremental unrelated edit and structural propagation metrics exclude unrelated sheet" {
  let d_rows = StringBuilder()
  for r in 1..<=100 {
    d_rows.write_string(
      "<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v></c><c r=\"B\{r}\"><f>A\{r}*2</f><v>\{r * 2}</v></c></row>",
    )
  }
  let data_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>\{d_rows.to_string()}</sheetData></worksheet>"
  let notes_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>Data!B1+Data!B2</f><v>6</v></c><c r=\"A2\"><f>Data!B100+1</f><v>201</v></c></row></sheetData></worksheet>"
  let b_rows = StringBuilder()
  for r in 1..<=200 {
    b_rows.write_string(
      "<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v></c><c r=\"B\{r}\"><f>A\{r}+10</f><v>\{r + 10}</v></c></row>",
    )
  }
  let big_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>\{b_rows.to_string()}</sheetData></worksheet>"
  let zip = make_r10_three_sheet_xlsx(data_xml, notes_xml, big_xml, None)
  let session = XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )

  // Unrelated single-cell edit triggers zero formula evaluations.
  session.set_cell_number("Data", "Z1", 77.0)
  let wb = session.require_calc_engine().workbook()
  assert_eq(wb.last_stats().evaluated_cells, 0)
  assert_eq(wb.last_recalc_touched_formula_count(), 0)
  assert_eq(
    session.effective_sheet_view("Data").cell_display(r10_cc("Z1")),
    @store.CellValue::Number(77.0),
  )
  assert_true(!session.require_calc_engine().has_dirty_outputs())

  // Structural insert on Data reports exact target-sheet vs cross-sheet vs rewritten counts
  // and visits ZERO formulas on Big (200 formulas).
  session.insert_rows("Data", 1, 1)
  assert_eq(session.last_structural_visited_formulas(), 102)
  match session.last_structural_metrics() {
    Some(m) => {
      assert_eq(m.target_sheet_formulas, 100)
      assert_eq(m.cross_sheet_candidates, 2)
      assert_eq(m.rewritten_formulas, 102)
    }
    None => fail("expected structural metrics in calc mode")
  }
  assert_eq(session.verify_calc_oracle(), [])
}

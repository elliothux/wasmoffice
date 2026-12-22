///|
test "R8 P1 #1 out-of-window aggregate data validation keeps window bounded" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData><dataValidations count=\"1\"><dataValidation type=\"custom\" errorStyle=\"stop\" showErrorMessage=\"1\" sqref=\"A1\"><formula1>SUM(A1)&lt;5</formula1></dataValidation></dataValidations></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 61)
  assert_true(
    !s.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1")),
  )
  let rev0 = s.current_revision()
  let rejected = try {
    ignore(s.replace(rev0, "xl/worksheets/sheet1.xml", "A1", [["7"]]))
    false
  } catch {
    @failure.Failure(code="validation-stop", ..) => true
    err => raise err
  }
  assert_true(rejected)
  assert_eq(s.current_revision(), rev0)
  assert_true(s.sheets[0].cells.get("A1") is None)
  ignore(s.replace(rev0, "xl/worksheets/sheet1.xml", "A1", [["3"]]))
  assert_eq(s.current_revision(), rev0 + 1)
  assert_true(s.sheets[0].cells.get("A1") is None)
  let (cells, _, _) = s.read_sparse_rect(0, Range::parse("A1"))
  assert_true(cells.get((1, 1)).map(c => c.value) == Some(Number(3.0)))
}

///|
test "R8 P1 #2 materialized undo validates selection atomically before mutating state" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=4097 {
    sb.write_string("<row r=\"")
    sb.write_string(r.to_string())
    sb.write_string("\"><c r=\"A")
    sb.write_string(r.to_string())
    sb.write_string("\"><v>1</v></c></row>")
  }
  sb.write_string("</sheetData></worksheet>")
  let opc = @opc.Package::open(
    wb_reg_zip_opc(sb.to_string(), styles_xml=wb_reg2_locked_styles()),
    budget,
  )
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 4097)
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [[""]]),
  )
  // A1:A4097 stays at 4097 effective cells even after clearing A1.
  let over_sparse = try {
    ignore(s.read_sparse_rect(0, Range::parse("A1:A4097"), max_cells=4096))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(over_sparse)
  // Force an edit whose restored selection spans 4097 cells on a materialized sheet.
  s.selection = ("xl/worksheets/sheet1.xml", Range::parse("A1:A4097"))
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A2", [["9"]]),
  )
  s.finish_row_blocks()
  assert_true(!s.is_sparse_sheet("xl/worksheets/sheet1.xml"))
  assert_eq(s.sheets[0].cells.length(), 4097)
  let rev_before = s.current_revision()
  let hist_before = s.history.length()
  let redo_before = s.redo.length()
  let undo_rejected = try {
    ignore(s.undo(rev_before))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(undo_rejected)
  assert_eq(s.current_revision(), rev_before)
  assert_eq(s.history.length(), hist_before)
  assert_eq(s.redo.length(), redo_before)
}

///|
test "R8 P1 #3 and P2 #9 ignore foreign row tags and match non-ASCII sheetData close" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:u=\"urn:foreign\"><sheetData><u:row r=\"1\"><c r=\"A1\"><v>999</v></c></u:row><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c><c r=\"B2\"><f>SUM(A1:A2)</f><v>3</v></c></row>" +
    wb_reg3_padded_tail(3, 60) +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg3_stored_zip(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 62)
  let (cells, _, _) = s.read_sparse_rect(0, Range::parse("A1:B2"))
  assert_true(cells.get((1, 1)).map(c => c.value) == Some(Number(1.0)))
  assert_true(cells.get((2, 1)).map(c => c.value) == Some(Number(2.0)))
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["4"]]),
  )
  let (after, _, _) = s.read_sparse_rect(0, Range::parse("B2"))
  assert_true(after.get((2, 2)).map(c => c.value) == Some(Number(6.0)))
  let merged = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc, "xl/worksheets/sheet1.xml", [
        {
          row: 1,
          column: 1,
          address: "A1",
          kind: ReplaceValue(Number(4.0), None),
        },
      ]),
    )[:],
  )
  assert_true(
    merged.contains("<u:row r=\"1\"><c r=\"A1\"><v>999</v></c></u:row>"),
  )
  assert_true(merged.contains("<row r=\"1\"><c r=\"A1\"><v>4</v></c></row>"))
  // P2 #9: UTF-8 byte offset in is_sheet_data_end handles multi-byte prefixes.
  let close_bytes = @utf8.encode("</表:sheetData>")
  assert_true(is_sheet_data_end(close_bytes, 0))
  let ns_xml = "<表:worksheet xmlns:表=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><表:sheetData><表:row r=\"1\"><表:c r=\"A1\"><表:v>10</表:v></表:c></表:row></表:sheetData></表:worksheet>"
  let opc_ns = @opc.Package::open(wb_reg_zip_opc(ns_xml), budget)
  let s_ns = Session::open_indexed(opc_ns, budget)
  defer s_ns.close()
  wb_p25_pump_to(s_ns, 1)
  ignore(
    s_ns.replace(s_ns.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
      ["25"],
    ]),
  )
  let saved = s_ns.save()
  let opc_re = @opc.Package::open(saved, budget)
  let s_re = Session::open_indexed(opc_re, budget)
  defer s_re.close()
  wb_p25_pump_to(s_re, 1)
  let (re_cells, _, _) = s_re.read_sparse_rect(0, Range::parse("A1"))
  assert_true(re_cells.get((1, 1)).map(c => c.value) == Some(Number(25.0)))
}

///|
test "R8 P1 #4 and P2 #5 persist FormulaWork across retries and isolate rect_scan cache keys" {
  let budget = @archive.Budget::default()
  let pad = "p".repeat(60_000)
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"C1\"><v>5</v></c><c r=\"D1\"><f>A1+C1</f><v>6</v></c><!--\{pad}--></row><row r=\"2\"><c r=\"C2\"><v>6</v></c><c r=\"D2\"><f>A1+C2</f><v>7</v></c><!--\{pad}--></row>" +
    wb_reg3_padded_tail(3, 60) +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg3_stored_zip(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 62)
  let blocks = s.row_blocks.unwrap()
  let work_ok = s.formula_work()
  let scan_state : SparseRectScanState = {
    range: Range::parse("A1:C2"),
    max_cells: 16,
    cache_tag: 4,
    wanted_coords: Some(Set([(1, 3), (2, 3)])),
    collect_row_heights: false,
    collect_row_meta: false,
    extra_meta_rows: None,
    revision: s.revision,
    window_version: blocks.window_version,
    next_idx: 0,
    active_stream: None,
    run_start_offset: 0L,
    run_end_offset: 0L,
    run_end_idx: 0,
    carry: b"",
    prev_row: 0,
    sheet_depth: 0,
    result: {
      cells: Map([]),
      row_styles: Map([]),
      hidden_rows: Set([]),
      row_heights: Map([]),
      existing_rows: Set([]),
      work_units: 100,
    },
  }
  blocks.rect_scan = Some(scan_state)
  // P2 #5: different cache_tag / wanted_coords must NOT reuse cached scan_state.
  let diff_tag_work = s.formula_work()
  let diff_before = diff_tag_work.remaining
  ignore(
    s.read_sparse_rect_raw(
      0,
      Range::parse("A1:C2"),
      max_cells=16,
      wanted_coords=Some(Set([(1, 3), (2, 3)])),
      work=Some(diff_tag_work),
      cache_tag=2,
    ),
  )
  // Cache miss replaced scan_state; work spent is far below 100.
  assert_true(diff_before - diff_tag_work.remaining < 100)
  // Matching key deducts persisted work_units and rejects when remaining < work_units.
  blocks.rect_scan = Some(scan_state)
  work_ok.remaining = 50
  let work_rejected = try {
    ignore(
      s.read_sparse_rect_raw(
        0,
        Range::parse("A1:C2"),
        max_cells=16,
        wanted_coords=Some(Set([(1, 3), (2, 3)])),
        work=Some(work_ok),
        cache_tag=4,
      ),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(work_rejected)
  // Persisted candidate_point_work is deducted on sparse_evaluate retry.
  blocks.rect_scan = None
  blocks.candidate_rev = s.current_revision()
  blocks.candidate_deltas = [(1, 1, Number(9.0))]
  blocks.candidate_point_work = 1_048_576
  let eval_rejected = try {
    ignore(
      s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["9"]]),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(eval_rejected)
}

///|
test "R8 P2 #6 lazy IF dead branch avoids eager unsupported-formula rejection" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>2</v></c><c r=\"B1\"><f>IF(A1&gt;0,A1,C1)</f><v>2</v></c><c r=\"C1\" t=\"d\"><v>2025-01-01</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 61)
  assert_true(
    !s.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1:C1")),
  )
  // Live branch A1=5 avoids reading C1 -> succeeds on sparse fast path.
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["5"]]),
  )
  assert_true(s.is_sparse_sheet("xl/worksheets/sheet1.xml"))
  let (after_pos, _, _) = s.read_sparse_rect(0, Range::parse("B1"))
  assert_true(after_pos.get((1, 2)).map(c => c.value) == Some(Number(5.0)))
  // Taking branch C1 hits unsupported_points and falls back cleanly to engine rejection.
  let rev_pos = s.current_revision()
  let neg_rejected = try {
    ignore(s.replace(rev_pos, "xl/worksheets/sheet1.xml", "A1", [["-1"]]))
    false
  } catch {
    @failure.Failure(code="unsupported-formula", ..) => true
    err => raise err
  }
  assert_true(neg_rejected)
  assert_eq(s.current_revision(), rev_pos)
}

///|
test "R8 P2 #7 cleared explicit style 0 cell keeps unlocked status on locked row" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" s=\"1\" customFormat=\"1\"><c r=\"A1\" s=\"0\"><v>5</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData><sheetProtection sheet=\"1\"/></worksheet>"
  let opc = @opc.Package::open(
    wb_reg_zip_opc(xml, styles_xml=wb_reg2_locked_styles()),
    budget,
  )
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 61)
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [[""]]),
  )
  let q = s.query(sheet=Some("xl/worksheets/sheet1.xml"), range=Some("A1"))
  guard q is Object(qo) && qo.get("cells") is Some(Array([Object(cell_obj)])) else {
    fail("expected single cell query")
  }
  assert_eq(cell_obj.get("style"), Some(Json::number(0.0)))
  assert_eq(cell_obj.get("readOnlyReason"), Some(Json::string("")))
  // Editing again succeeds without protected-content.
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["8"]]),
  )
  let saved = s.save()
  let opc_re = @opc.Package::open(saved, budget)
  let s_re = Session::open_indexed(opc_re, budget)
  defer s_re.close()
  wb_p25_pump_to(s_re, 1)
  let (re_cells, _, _) = s_re.read_sparse_rect(0, Range::parse("A1"))
  assert_eq(re_cells.get((1, 1)).map(c => c.style), Some(0))
  assert_true(re_cells.get((1, 1)).map(c => c.value) == Some(Number(8.0)))
}

///|
test "R8 P2 #8 evicted frozen rows retain hidden state and custom height" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"2\" topLeftCell=\"A3\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><sheetData><row r=\"1\" hidden=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\" ht=\"40\" customHeight=\"1\"><c r=\"A2\"><v>2</v></c></row>" +
    wb_reg3_padded_tail(3, 60) +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 62)
  assert_true(
    !s.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1:A2")),
  )
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let font_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  ) catch {
    _ => fail("font load failed")
  }
  ignore(probe.add_font(font_bytes, "latin"))
  let vp = s.viewport(
    "xl/worksheets/sheet1.xml",
    0.0,
    1200.0,
    400.0,
    160.0,
    probe,
    Map([("Calibri", "latin")]),
  )
  let dims = s.grid.unwrap().dimensions
  assert_eq(dims.rows.size(1), 0.0)
  assert_eq(dims.rows.size(2), 40.0)
  assert_true(vp.stringify().contains("\"row\":2"))
}

///|
test "R8 P2 #10 wide blank query avoids per-row metadata allocations" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=500 {
    sb.write_string(
      "<row r=\"\{r}\" s=\"1\" customFormat=\"1\" hidden=\"1\"><c r=\"A\{r}\"><v>\{r}</v></c></row>",
    )
  }
  sb.write_string(wb_reg3_padded_tail(501, 60))
  sb.write_string("</sheetData></worksheet>")
  let opc = @opc.Package::open(
    wb_reg_zip_opc(sb.to_string(), styles_xml=wb_reg2_locked_styles()),
    budget,
  )
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 560)
  let raw = s.read_sparse_rect_raw(0, Range::parse("Z1:Z500"), max_cells=4096)
  assert_true(raw.cells.is_empty())
  assert_true(raw.row_styles.is_empty())
  assert_true(raw.hidden_rows.is_empty())
  assert_true(raw.row_heights.is_empty())
  // Resident multi-area query over A1:A1048576 completes directly from row_styles map.
  let small_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" s=\"1\" customFormat=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let opc_sm = @opc.Package::open(
    wb_reg_zip_opc(small_xml, styles_xml=wb_reg2_locked_styles()),
    budget,
  )
  let s_sm = Session::open_indexed(opc_sm, budget)
  defer s_sm.close()
  wb_p25_pump_to(s_sm, 1)
  let (area_cells, area_styles, _) = s_sm.read_sparse_areas(0, [
    Range::parse("A1:A1048576"),
  ])
  assert_eq(area_cells.length(), 1)
  assert_eq(area_styles.get(1), Some(1))
}

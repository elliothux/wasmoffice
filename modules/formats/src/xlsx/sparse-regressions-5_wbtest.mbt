///|
test "R5 P1 #1 #2 #3 undo multi-area prefetch, resumable save compare, and read_sparse_areas" {
  // P1 #1: multi-area undo restoring distinct evicted prior area A1 with active A60 succeeds with accurate statistics.
  let rows = wb_reg2_evicted_rows(60)
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    rows +
    "</sheetData></worksheet>"
  let zip = wb_reg_zip_opc(xml)
  wb_reg2_run_with_ranges(zip, [
    s => s.pump_rows(Some(1)),
    s => {
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
          ["11"],
        ]),
      )
    },
    s => s.pump_rows(Some(60)),
    s => {
      s.prior_areas = [Range::parse("A1")]
      s.selection = ("xl/worksheets/sheet1.xml", Range::parse("A60"))
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A60", [
          ["99"],
        ]),
      )
    },
    s => {
      let r1 = s.current_revision()
      let res = s.undo(r1)
      assert_eq(s.current_revision(), r1 + 1)
      guard res is Object(obj) else { fail("expected object") }
      guard obj.get("statistics") is Some(Object(st)) else {
        fail("expected statistics")
      }
      assert_eq(st.get("count"), Some(Json::number(2.0)))
      assert_eq(st.get("sum"), Some(Json::number(71.0)))
    },
  ]) catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code}: \{message} (\{part})")
    err => raise err
  }
  // P1 #2: output_plan_stream on TWO materialized stored sheets uses resumable XML reader + compare cache.
  let d_s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><!--" +
    "s".repeat(600_000) +
    "--></row></sheetData></worksheet>"
  let d_s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>2</v></c><!--" +
    "t".repeat(600_000) +
    "--></row></sheetData></worksheet>"
  let d_zip = wb_reg4_stored_two_sheets(d_s1, d_s2)
  wb_reg2_run_with_ranges(d_zip, [
    s => s.pump_rows(Some(1)),
    s => s.load_deferred_sheet(1),
    s => s.finish_row_blocks(),
    s => {
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
          ["9"],
        ]),
      )
    },
    s => {
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet2.xml", "A1", [
          ["8"],
        ]),
      )
    },
    s => {
      let (_, _, streamed) = s.output_plan_stream()
      assert_true(streamed.is_empty())
      assert_eq(s.save_compare_cache.1.length(), 2)
    },
  ]) catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code}: \{message} (\{part})")
    err => raise err
  }
  // P1 #3: read_sparse_areas preserves completed area 0 when area 1 pauses on evicted range.
  let a_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><!--" +
    "a".repeat(600_000) +
    "--></row><row r=\"2\"><c r=\"A2\"><v>20</v></c><!--" +
    "b".repeat(600_000) +
    "--></row><row r=\"3\"><c r=\"A3\"><v>30</v></c><!--" +
    "c".repeat(600_000) +
    "--></row></sheetData></worksheet>"
  let a_zip = wb_reg3_stored_zip(a_xml)
  wb_reg2_run_with_ranges(a_zip, [
    s => s.pump_rows(Some(3)),
    s => {
      let (cells, _, _) = s.read_sparse_areas(
        0,
        [Range::parse("A1"), Range::parse("A2")],
        max_cells=10,
      )
      assert_eq(cells.length(), 2)
      assert_true(cells.get((1, 1)).unwrap().value == Number(10.0))
      assert_true(cells.get((2, 1)).unwrap().value == Number(20.0))
    },
  ]) catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code}: \{message} (\{part})")
    err => raise err
  }
}

///|
test "R5 P1 #4 #5 #6 #7 and P2 #8 row prefix, long escapes, entity attr, fatal latch, validation" {
  let budget = @archive.Budget::default()
  // P1 #4: inserting into <y:row xmlns:x="urn:foreign"> emits <y:c>, never shadowed <x:c>.
  let sh_xml = "<x:worksheet xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:y=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:sheetData><y:row r=\"1\" xmlns:x=\"urn:foreign\"><y:c r=\"A1\"><y:v>1</y:v></y:c></y:row></x:sheetData></x:worksheet>"
  let opc_sh = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(sh_xml), false),
    budget,
  )
  defer opc_sh.close()
  let merged_sh = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc_sh, "xl/worksheets/sheet1.xml", [
        {
          row: 1,
          column: 2,
          address: "B1",
          kind: ReplaceValue(Number(9.0), None),
        },
      ]),
    )[:],
  )
  assert_true(merged_sh.contains("<y:c r=\"B1\"><y:v>9</y:v></y:c>"))
  assert_true(!merged_sh.contains("<x:c"))
  // P1 #5: "_x0041_".repeat(3000) (21k units -> 39k encoded) saves and reopens cleanly.
  let lit_esc = "_x0041_".repeat(3000)
  let s_esc = Session::open(
    wb_reg_zip_opc(
      "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>",
    ),
    budget,
  )
  defer s_esc.close()
  ignore(
    s_esc.replace(
      s_esc.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A1",
      [[lit_esc]],
      literal=true,
    ),
  )
  let saved_esc = s_esc.save()
  let reopened_esc = Session::open(saved_esc, budget)
  defer reopened_esc.close()
  assert_true(
    reopened_esc.sheets[0].cells.get("A1").unwrap().value == Text(lit_esc),
  )
  let sparse_esc = parse_xml_cell_value(
    @utf8.encode(
      "<c r=\"A1\" t=\"inlineStr\"><is><t>\{encoded_text(lit_esc)}</t></is></c>",
    ),
    [],
  )
  assert_true(sparse_esc == Text(lit_esc))
  // P1 #6: entity-encoded coordinate r="B&#50;" parses as column 2, and fatal row error latches.
  assert_eq(
    parse_cell_column(@utf8.encode("<c r=\"B&#50;\"><v>1</v></c>"), 0),
    2,
  )
  let bad_row_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"B&#x110000;\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row></sheetData></worksheet>"
  let opc_bad = @opc.Package::open(wb_reg_zip_opc(bad_row_xml), budget)
  let s_bad = Session::open_indexed(opc_bad, budget)
  defer s_bad.close()
  let fail1 = try {
    s_bad.pump_rows(Some(1))
    false
  } catch {
    @failure.Failure(..) => true
  }
  let fail2 = try {
    s_bad.pump_rows(Some(2))
    false
  } catch {
    @failure.Failure(..) => true
  }
  assert_true(fail1)
  assert_true(fail2)
  // P2 #8: overlapping data validations respect first-match `seen` precedence.
  let dv_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData><dataValidations count=\"2\"><dataValidation type=\"none\" showErrorMessage=\"0\" sqref=\"A1\"/><dataValidation type=\"whole\" operator=\"between\" errorStyle=\"stop\" showErrorMessage=\"1\" sqref=\"A1\"><formula1>100</formula1><formula2>200</formula2></dataValidation></dataValidations></worksheet>"
  let opc_dv = @opc.Package::open(wb_reg_zip_opc(dv_xml), budget)
  let s_dv = Session::open_indexed(opc_dv, budget)
  defer s_dv.close()
  wb_p25_pump_to(s_dv, 61)
  ignore(
    s_dv.replace(s_dv.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
      ["5"],
    ]),
  )
  let (dv_cells, _, _) = s_dv.read_sparse_rect(
    0,
    Range::parse("A1"),
    max_cells=1,
  )
  assert_true(dv_cells.get((1, 1)).unwrap().value == Number(5.0))
  // P1 #7: shared FormulaWork budget rejects excessive rules * cells in validate_sparse_inputs.
  let rules_sb = StringBuilder()
  for _ in 0..<300 {
    rules_sb.write_string(
      "<dataValidation type=\"whole\" errorStyle=\"stop\" showErrorMessage=\"1\" sqref=\"Z1:Z1\"><formula1>1</formula1></dataValidation>",
    )
  }
  let budget_dv_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData><dataValidations count=\"300\">" +
    rules_sb.to_string() +
    "</dataValidations></worksheet>"
  let opc_bdv = @opc.Package::open(wb_reg_zip_opc(budget_dv_xml), budget)
  let s_bdv = Session::open_indexed(opc_bdv, budget)
  defer s_bdv.close()
  wb_p25_pump_to(s_bdv, 61)
  let big_vals : Array[Array[String]] = []
  for _ in 0..<256 {
    big_vals.push(Array::make(16, "1"))
  }
  let dv_limited = try {
    ignore(
      s_bdv.replace(
        s_bdv.current_revision(),
        "xl/worksheets/sheet1.xml",
        "C1:R256",
        big_vals,
      ),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(dv_limited)
}

///|
test "R5 P2 #9-#17 shared rect, is ns, dims, hidden prior, bands, self-close, empty shared, metrics, save limit" {
  let budget = @archive.Budget::default()
  // P2 #9: evicted shared formula member read via read_sparse_rect expands shifted formula.
  let sh_sb = StringBuilder()
  let sh_pad = "P".repeat(22_000)
  sh_sb.write_string(
    "<row r=\"1\"><c r=\"A1\"><v>2</v></c><c r=\"B1\"><f t=\"shared\" ref=\"B1:B60\" si=\"0\">A1*2</f><v>4</v></c><c r=\"C1\" t=\"inlineStr\"><is><t>",
  )
  sh_sb.write_string(sh_pad)
  sh_sb.write_string("</t></is></c></row>")
  for r in 2..<=60 {
    sh_sb.write_string("<row r=\"")
    sh_sb.write_string(r.to_string())
    sh_sb.write_string("\"><c r=\"A")
    sh_sb.write_string(r.to_string())
    sh_sb.write_string("\"><v>")
    sh_sb.write_string(r.to_string())
    sh_sb.write_string("</v></c><c r=\"B")
    sh_sb.write_string(r.to_string())
    sh_sb.write_string("\"><f t=\"shared\" si=\"0\"/><v>")
    sh_sb.write_string((r * 2).to_string())
    sh_sb.write_string("</v></c><c r=\"C")
    sh_sb.write_string(r.to_string())
    sh_sb.write_string("\" t=\"inlineStr\"><is><t>")
    sh_sb.write_string(sh_pad)
    sh_sb.write_string("</t></is></c></row>")
  }
  let opc_sh = @opc.Package::open(
    wb_reg_zip_opc(
      "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
      sh_sb.to_string() +
      "</sheetData></worksheet>",
    ),
    budget,
  )
  let s_sh = Session::open_indexed(opc_sh, budget)
  defer s_sh.close()
  wb_p25_pump_to(s_sh, 60)
  wb_p25_pump_to(s_sh, 1)
  let (b60_map, _, _) = s_sh.read_sparse_rect(
    0,
    Range::parse("B60"),
    max_cells=4,
  )
  assert_eq(b60_map.get((60, 2)).unwrap().formula, Some("A60*2"))
  // P2 #10: <is xmlns:y="..."><y:t>Hello</y:t></is> inherits namespace on <is>.
  let is_ns = parse_xml_cell_value(
    @utf8.encode(
      "<c r=\"A1\" t=\"inlineStr\"><is xmlns:y=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><y:t>Hello</y:t></is></c>",
    ),
    [],
  )
  assert_true(is_ns == Text("Hello"))
  // P2 #11: omitted r on revisited block applies hidden/ht to last_row+1 (row 3), not row 1.
  let dim_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v><!--" +
    "p".repeat(300_000) +
    "--></c></row><row r=\"2\"><c r=\"A2\"><v>2</v><!--" +
    "q".repeat(300_000) +
    "--></c></row><row hidden=\"1\" ht=\"30\" customHeight=\"1\"><c><v>123</v><!--" +
    "r".repeat(300_000) +
    "--></c></row><row r=\"4\"><c r=\"A4\"><v>4</v><!--" +
    "s".repeat(300_000) +
    "--></c></row></sheetData></worksheet>"
  let opc_dim = @opc.Package::open(wb_reg_zip_opc(dim_xml), budget)
  let s_dim = Session::open_indexed(opc_dim, budget)
  defer s_dim.close()
  wb_p25_pump_to(s_dim, 4)
  wb_p25_pump_to(s_dim, 3)
  assert_true(s_dim.sheets[0].dimensions.rows.size(3) == 0.0)
  assert_true(s_dim.sheets[0].dimensions.rows.size(1) != 0.0)
  // P2 #12: multi-area selection_statistics skips evicted hidden="1" row in prior area.
  let hid_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" hidden=\"1\"><c r=\"A1\"><v>100</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "<row r=\"62\"><c r=\"A62\"><v>7</v></c></row></sheetData></worksheet>"
  let opc_hid = @opc.Package::open(wb_reg_zip_opc(hid_xml), budget)
  let s_hid = Session::open_indexed(opc_hid, budget)
  defer s_hid.close()
  wb_p25_pump_to(s_hid, 62)
  let a62 = s_hid.sheets[0].cells.get("A62").unwrap()
  let st_hid = s_hid.selection_statistics(0, Range::parse("A62"), [a62], prior=[
    Range::parse("A1"),
  ])
  assert_eq(st_hid.count, 1)
  assert_true(st_hid.sum.value == Some(7.0))
  // P2 #13: frozen-column viewport scrolled far right reads A1 and GJL1 as disjoint bands without 4096-cell blowup.
  let band_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView workbookViewId=\"0\"><pane xSplit=\"1\" ySplit=\"1\" topLeftCell=\"B2\" activePane=\"bottomRight\" state=\"frozen\"/></sheetView></sheetViews><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"GJL1\"><v>5000</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let opc_b = @opc.Package::open(wb_reg_zip_opc(band_xml), budget)
  let s_b = Session::open_indexed(opc_b, budget)
  defer s_b.close()
  wb_p25_pump_to(s_b, 61)
  assert_true(
    !s_b.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1")),
  )
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let font_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  ) catch {
    _ => fail("font load failed")
  }
  ignore(probe.add_font(font_bytes, "latin"))
  s_b.selection = ("xl/worksheets/sheet1.xml", Range::parse("GJL61"))
  s_b.focus = Address::parse("GJL61")
  let vp = s_b.viewport(
    "xl/worksheets/sheet1.xml",
    0.0,
    1200.0,
    400.0,
    120.0,
    probe,
    Map([("Calibri", "latin")]),
    reveal=true,
  ) catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("viewport \{code}: \{message} (\{part})")
  }
  let vp_json = vp.stringify()
  assert_true(vp_json.contains("\"A1\""))
  assert_true(vp_json.contains("\"GJL1\""))
  // P2 #14: self-closing <row .../> expansion near 1 MiB (1_048_552 + 21 <= 1 MiB, + 5 close > 1 MiB) rejects accurately.
  let sc_head = "<row r=\"1\" spans=\"1:1\" "
  let sc_tail = "/>"
  let sc_attr = "a=\"" +
    "x".repeat(1_048_552 - sc_head.length() - sc_tail.length() - 4) +
    "\""
  let sc_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    sc_head +
    sc_attr +
    sc_tail +
    "</sheetData></worksheet>"
  let opc_sc = @opc.Package::open(wb_reg_zip_opc(sc_xml), budget)
  let s_sc = Session::open_indexed(opc_sc, budget)
  defer s_sc.close()
  wb_p25_pump_to(s_sc, 1)
  let sc_rejected = try {
    ignore(
      s_sc.replace(s_sc.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
        ["1"],
      ]),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(sc_rejected)
  // P2 #15: 40,000 empty shared formula members keep formulas empty and set has_shared_formulas.
  let em_scan = SparseScanState::new()
  for r in 1..<=40_000 {
    em_scan.observe_row(
      @utf8.encode(
        "<row r=\"\{r}\"><c r=\"B\{r}\"><f t=\"shared\" si=\"0\"/></c></row>",
      ),
      r,
    )
  }
  assert_true(em_scan.has_shared_formulas)
  assert_eq(em_scan.formulas.length(), 0)
  // P2 #16: sparse_rect_result_bytes includes real cell string payload length.
  let big_cell : Cell = {
    address: { row: 1, column: 1, },
    node: -1,
    style: 0,
    value: Text("Z".repeat(20_000)),
    formula: None,
    group: None,
    shared: None,
    read_only: "",
    calculation_supported: true,
    dynamic_range: None,
    legacy_array_range: None,
  }
  let res_bytes = sparse_rect_result_bytes({
    cells: Map([((1, 1), big_cell)]),
    row_styles: Map([]),
    hidden_rows: Set([]),
    row_heights: Map([]),
    existing_rows: Set([]),
    work_units: 0,
  })
  assert_true(res_bytes > 40_000)
  // P2 #17: join_raw_bytes enforces caller-provided limit independently of MaxMaterializeBytes.
  let chunk100 = Bytes::make(100, b'a')
  let ok_join = join_raw_bytes([chunk100, chunk100], limit=200L)
  assert_eq(ok_join.length(), 200)
  let bad_join = try {
    ignore(join_raw_bytes([chunk100, chunk100], limit=150L))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(bad_join)
}

///|
test "R6 P1 #1 #2 #3 undo stats atomicity, unified multi-area prefetch, and multi-sheet save cache" {
  let budget = @archive.Budget::default()
  // P1 #1: undo whose restored prior area (4096) + active area (1) exceeds 4096 fails BEFORE mutating history/rev.
  let sb1 = StringBuilder()
  sb1.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=4095 {
    sb1.write_string("<row r=\"")
    sb1.write_string(r.to_string())
    sb1.write_string("\"><c r=\"A")
    sb1.write_string(r.to_string())
    sb1.write_string("\"><v>1</v></c>")
    if r == 1 {
      sb1.write_string("<c r=\"C1\"><v>9</v></c>")
    }
    sb1.write_string("</row>")
  }
  sb1.write_string("</sheetData></worksheet>")
  let opc1 = @opc.Package::open(wb_reg_zip_opc(sb1.to_string()), budget)
  let s1 = Session::open_indexed(opc1, budget)
  defer s1.close()
  wb_p25_pump_to(s1, 4095)
  s1.prior_areas = [Range::parse("A1:A4096")]
  s1.selection = ("xl/worksheets/sheet1.xml", Range::parse("C1"))
  ignore(
    s1.replace(s1.current_revision(), "xl/worksheets/sheet1.xml", "A4096", [
      ["7"],
    ]),
  )
  s1.prior_areas = [Range::parse("A1:A4096")]
  s1.selection = ("xl/worksheets/sheet1.xml", Range::parse("C1"))
  ignore(
    s1.replace(s1.current_revision(), "xl/worksheets/sheet1.xml", "C1", [["10"]]),
  )
  // Now undo of C1 restores selection (prior=A1:A4096, active=C1) while A4096 is still written (4096 + 1 = 4097).
  let rev_before = s1.current_revision()
  let hist_before = s1.history.length()
  let undo_rejected = try {
    ignore(s1.undo(rev_before))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(undo_rejected)
  assert_eq(s1.current_revision(), rev_before)
  assert_eq(s1.history.length(), hist_before)
  // P1 #2 + P2 #7: unified multi-area query and undo over distinct evicted areas return restored original value.
  let ma_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><!--" +
    "a".repeat(600_000) +
    "--></row><row r=\"2\"><c r=\"A2\"><v>20</v></c><!--" +
    "b".repeat(600_000) +
    "--></row><row r=\"3\"><c r=\"A3\"><v>30</v></c><!--" +
    "c".repeat(600_000) +
    "--></row></sheetData></worksheet>"
  let ma_zip = wb_reg3_stored_zip(ma_xml)
  wb_reg2_run_with_ranges(ma_zip, [
    s => s.pump_rows(Some(3)),
    s => {
      s.prior_areas = [Range::parse("A1")]
      s.selection = ("xl/worksheets/sheet1.xml", Range::parse("A3"))
      let q = s.query()
      guard q is Object(qo) && qo.get("statistics") is Some(Object(st)) else {
        fail("expected statistics")
      }
      assert_eq(st.get("count"), Some(Json::number(2.0)))
      assert_eq(st.get("sum"), Some(Json::number(40.0)))
    },
    s => {
      s.prior_areas = [Range::parse("A1")]
      s.selection = ("xl/worksheets/sheet1.xml", Range::parse("A3"))
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
          ["50"],
        ]),
      )
    },
    s => {
      let r = s.current_revision()
      let res = s.undo(r)
      guard res is Object(ro) && ro.get("statistics") is Some(Object(st)) else {
        fail("expected statistics")
      }
      assert_eq(st.get("count"), Some(Json::number(2.0)))
      assert_eq(st.get("sum"), Some(Json::number(40.0)))
    },
  ]) catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code}: \{message} (\{part})")
    err => raise err
  }
  // P1 #3: two modified large stored sheets complete output_plan_stream without restarting sheet1.
  let s1_big = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><!--" +
    "x".repeat(600_000) +
    "--></row></sheetData></worksheet>"
  let s2_big = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>2</v></c><!--" +
    "y".repeat(600_000) +
    "--></row></sheetData></worksheet>"
  wb_reg2_run_with_ranges(wb_reg4_stored_two_sheets(s1_big, s2_big), [
    s => s.pump_rows(Some(1)),
    s => s.load_deferred_sheet(1),
    s => s.finish_row_blocks(),
    s => {
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
          ["5"],
        ]),
      )
    },
    s => {
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet2.xml", "A1", [
          ["6"],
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
}

///|
test "R6 P1 #4 #5 #6 extLst nested cells, long-prefix row budget, and entity-encoded xmlns" {
  let budget = @archive.Budget::default()
  // P1 #4: nested <c> inside <extLst> is ignored by observe_row, read_sparse_rect, agg, and merge stream.
  let ext_row = "<row r=\"1\"><c r=\"A1\"><v>5</v></c><extLst><ext uri=\"{0}\"><c r=\"B1\"><f>A1*2</f><v>10</v></c></ext></extLst></row>"
  let ext_scan = SparseScanState::new()
  ext_scan.observe_row(@utf8.encode(ext_row), 1)
  assert_eq(ext_scan.formulas.length(), 0)
  assert_eq(ext_scan.max_col, 1)
  let ext_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    ext_row +
    "<row r=\"2\"><c r=\"D2\"><f>SUM(A1:C1)</f><v>5</v></c></row>" +
    wb_reg3_padded_tail(3, 60) +
    "</sheetData></worksheet>"
  let opc_ext = @opc.Package::open(wb_reg_zip_opc(ext_xml), budget)
  let s_ext = Session::open_indexed(opc_ext, budget)
  defer s_ext.close()
  wb_p25_pump_to(s_ext, 62)
  let (ext_cells, _, _) = s_ext.read_sparse_rect(
    0,
    Range::parse("A1:C1"),
    max_cells=4,
  )
  assert_eq(ext_cells.length(), 1)
  assert_true(ext_cells.get((1, 2)) is None)
  ignore(
    s_ext.replace(s_ext.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
      ["8"],
    ]),
  )
  let (d2_cells, _, _) = s_ext.read_sparse_rect(
    0,
    Range::parse("D2"),
    max_cells=1,
  )
  assert_true(d2_cells.get((2, 4)).unwrap().value == Number(8.0))
  let merged_ext = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(s_ext.opc, "xl/worksheets/sheet1.xml", [
        {
          row: 1,
          column: 1,
          address: "A1",
          kind: ReplaceValue(Number(8.0), None),
        },
        {
          row: 1,
          column: 3,
          address: "C1",
          kind: ReplaceValue(Number(3.0), None),
        },
      ]),
    )[:],
  )
  assert_true(
    merged_ext.contains(
      "<ext uri=\"{0}\"><c r=\"B1\"><f>A1*2</f><v>10</v></c></ext>",
    ),
  )
  assert_true(merged_ext.contains("<c r=\"C1\"><v>3</v></c><extLst>"))
  // P1 #5: long-prefix self-closing row near 1 MiB accurately charges actual closing tag bytes.
  let lp = "longprefixlongprefix:"
  let lp_head = "<\{lp}row r=\"1\" spans=\"1:1\" "
  let lp_tail = "/>"
  let lp_attr = "a=\"" +
    "x".repeat(1_048_460 - lp_head.length() - lp_tail.length() - 4) +
    "\""
  let lp_xml = "<\{lp}worksheet xmlns:longprefixlongprefix=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><\{lp}sheetData>" +
    lp_head +
    lp_attr +
    lp_tail +
    "</\{lp}sheetData></\{lp}worksheet>"
  let opc_lp = @opc.Package::open(wb_reg_zip_opc(lp_xml), budget)
  let s_lp = Session::open_indexed(opc_lp, budget)
  defer s_lp.close()
  wb_p25_pump_to(s_lp, 1)
  let lp_rejected = try {
    ignore(
      s_lp.replace(s_lp.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
        ["1"],
      ]),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(lp_rejected)
  // P1 #6: entity-encoded namespace URI detects <y:f> and recalculates cache.
  let ent_xml = "<x:worksheet xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:sheetData><x:row r=\"1\" xmlns:y=\"http://schemas.openxmlformats.org/spreadsheetml/2006/mai&#110;\"><x:c r=\"A1\"><x:v>3</x:v></x:c><x:c r=\"B1\"><y:f>A1*5</y:f><y:v>15</y:v></x:c></x:row></x:sheetData></x:worksheet>"
  let opc_ent = @opc.Package::open(wb_reg_zip_opc(ent_xml), budget)
  let s_ent = Session::open_indexed(opc_ent, budget)
  defer s_ent.close()
  s_ent.pump_rows(Some(1))
  ignore(
    s_ent.replace(s_ent.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
      ["7"],
    ]),
  )
  let saved_ent = s_ent.save()
  let re_ent = Session::open(saved_ent, budget)
  defer re_ent.close()
  assert_true(re_ent.sheets[0].cells.get("B1").unwrap().value == Number(35.0))
}

///|
test "R6 P2 #8-#16 hidden single-area, empty style, entities, gap span, progress, stream buf, metrics, cap, shared" {
  let budget = @archive.Budget::default()
  // P2 #8: single-area query and undo on evicted hidden="1" row skip hidden row in statistics without reloading row 1.
  let hid_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" hidden=\"1\" s=\"1\"><c r=\"A1\"><v>100</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let opc_h = @opc.Package::open(
    wb_reg_zip_opc(hid_xml, styles_xml=wb_reg3_frozen_styles()),
    budget,
  )
  let s_h = Session::open_indexed(opc_h, budget)
  defer s_h.close()
  wb_p25_pump_to(s_h, 61)
  assert_true(
    !s_h.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1")),
  )
  s_h.selection = ("xl/worksheets/sheet1.xml", Range::parse("A1"))
  let q_hid = s_h.query()
  assert_true(
    !s_h.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1")),
  )
  guard q_hid is Object(qho) && qho.get("statistics") is Some(Object(hst)) else {
    fail("expected stats")
  }
  assert_eq(hst.get("count"), Some(Json::number(0.0)))
  ignore(
    s_h.replace(s_h.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
      ["250"],
    ]),
  )
  assert_true(
    !s_h.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1")),
  )
  let u_hid = s_h.undo(s_h.current_revision())
  guard u_hid is Object(uho) && uho.get("statistics") is Some(Object(uhst)) else {
    fail("expected undo stats")
  }
  assert_eq(uhst.get("count"), Some(Json::number(0.0)))
  // P2 #9: querying empty cell C1 on evicted row 1 with s="1" returns style == 1 while staying evicted.
  s_h.selection = ("xl/worksheets/sheet1.xml", Range::parse("C1"))
  let q_c1 = s_h.query()
  assert_true(
    !s_h.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("C1")),
  )
  guard q_c1 is Object(qco) &&
    qco.get("cells") is Some(Array(qcc)) &&
    qcc.length() == 1 &&
    qcc[0] is Object(c1_obj) else {
    fail("expected empty C1")
  }
  assert_eq(c1_obj.get("style"), Some(Json::number(1.0)))
  // P2 #10: entity-encoded row number r="&#50;" and shared string attr t="&#115;".
  assert_eq(parse_row_number(@utf8.encode("<row r=\"&#50;\">"), 0, 1), 2)
  let ent_ss = SparseScanState::new()
  ent_ss.observe_row(
    @utf8.encode("<row r=\"1\"><c r=\"A1\" t=\"&#115;\"><v>0</v></c></row>"),
    1,
  )
  assert_eq(ent_ss.shared_refs, 1)
  // P2 #11: two small rows separated by > 1 MiB comments split blocks, evict, and revisit cleanly.
  let gap_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><!--" +
    "g".repeat(600_000) +
    "--><!--" +
    "h".repeat(600_000) +
    "--><row r=\"2\"><c r=\"A2\"><v>2</v></c></row>" +
    wb_reg3_padded_tail(3, 60) +
    "</sheetData></worksheet>"
  let opc_g = @opc.Package::open(wb_reg_zip_opc(gap_xml), budget)
  let s_g = Session::open_indexed(opc_g, budget)
  defer s_g.close()
  wb_p25_pump_to(s_g, 62)
  assert_true(
    !s_g.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1")),
  )
  assert_true(
    !s_g.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A2")),
  )
  wb_p25_pump_to(s_g, 1)
  assert_true(s_g.sheets[0].cells.get("A1").unwrap().value == Number(1.0))
  wb_p25_pump_to(s_g, 2)
  assert_true(s_g.sheets[0].cells.get("A2").unwrap().value == Number(2.0))
  // P2 #12: row-index-required progress key includes stream byte offset and advances across 5 MiB whitespace.
  let ws_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
    " ".repeat(5_000_000) +
    "<row r=\"2\"><c r=\"A2\"><v>2</v></c></row></sheetData></worksheet>"
  let opc_ws = @opc.Package::open(wb_reg3_stored_zip(ws_xml), budget)
  let s_ws = Session::open_indexed(opc_ws, budget)
  defer s_ws.close()
  let parts : Array[String] = []
  for _ in 0..<2 {
    try {
      s_ws.pump_rows(Some(2))
      break
    } catch {
      @failure.Failure(code="row-index-required", part~, ..) => parts.push(part)
      err => raise err
    }
  }
  assert_eq(parts.length(), 2)
  assert_true(parts[0].contains(":"))
  assert_true(parts[1].contains(":"))
  assert_true(parts[0] != parts[1])
  // P2 #13: streaming edit on 600 KiB self-closing row keeps peak output buffer <= 262144 bytes.
  let big_sc_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" a=\"" +
    "z".repeat(600_000) +
    "\"/></sheetData></worksheet>"
  let opc_bsc = @opc.Package::open(wb_reg3_stored_zip(big_sc_xml), budget)
  defer opc_bsc.close()
  @archive.start_reader_metrics()
  let merged_bsc = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc_bsc, "xl/worksheets/sheet1.xml", [
        {
          row: 1,
          column: 1,
          address: "A1",
          kind: ReplaceValue(Number(42.0), None),
        },
      ]),
    )[:],
  )
  assert_true(merged_bsc.contains("><c r=\"A1\"><v>42</v></c></row>"))
  assert_true(@archive.reader_metrics().peak_output_buffer_bytes <= 262144)
  // P2 #14: point_cache update reflects in blocks.audit_resident_bytes.
  let pt_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><f>A1+1</f><v>2</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let opc_pt = @opc.Package::open(wb_reg_zip_opc(pt_xml), budget)
  let s_pt = Session::open_indexed(opc_pt, budget)
  defer s_pt.close()
  wb_p25_pump_to(s_pt, 61)
  let audit_pt = s_pt.ensure_sparse_audit(0)
  let b0 = s_pt.row_blocks.unwrap().audit_resident_bytes
  let _ = s_pt.sparse_read_point(
    0,
    Address::parse("A1"),
    audit_pt,
    Map([]),
    s_pt.formula_work(),
  )
  assert_true(s_pt.row_blocks.unwrap().audit_resident_bytes > b0)
  // P2 #15: out-of-window sparse edit is NOT installed into sheet.cells when window moves.
  let ow_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let opc_ow = @opc.Package::open(wb_reg_zip_opc(ow_xml), budget)
  let s_ow = Session::open_indexed(opc_ow, budget)
  defer s_ow.close()
  wb_p25_pump_to(s_ow, 1)
  ignore(
    s_ow.replace(s_ow.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
      ["77"],
    ]),
  )
  wb_p25_pump_to(s_ow, 61)
  assert_true(s_ow.sheets[0].cells.get("A1") is None)
  // Sequential legal edits hitting MaxSparseOverlayBytes reject limit-exceeded in commit_sparse_cells.
  let big_txt = "M".repeat(32_000)
  let mut cap_rejected = false
  for i in 0..<40 {
    let row = 62 + i
    let ok = try {
      ignore(
        s_ow.replace(
          s_ow.current_revision(),
          "xl/worksheets/sheet1.xml",
          "A\{row}:D\{row}",
          [[big_txt, big_txt, big_txt, big_txt]],
          literal=true,
        ),
      )
      true
    } catch {
      @failure.Failure(code="limit-exceeded", ..) => {
        cap_rejected = true
        false
      }
      err => raise err
    }
    if !ok {
      break
    }
  }
  assert_true(cap_rejected)
  // P2 #16: shared formula member with missing anchor parses as read-only Unsupported formula group.
  let orphan = parse_sparse_cell(
    @utf8.encode("<c r=\"B2\"><f t=\"shared\" si=\"99\"/><v>4</v></c>"),
    2,
    2,
    None,
    [],
    [],
    1,
    known_shared=Map([]),
  )
  assert_eq(orphan.formula, None)
  assert_eq(orphan.read_only, "Unsupported formula group")
}

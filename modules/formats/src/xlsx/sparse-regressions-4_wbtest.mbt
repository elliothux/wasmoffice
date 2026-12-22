///|
fn wb_reg4_stored_two_sheets(s1 : String, s2 : String) -> Bytes {
  let types = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>"
  let wb = "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Sheet2\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId4\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
  wb_p25_zip([
    ("[Content_Types].xml", @utf8.encode(types), false),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
      false,
    ),
    ("xl/workbook.xml", @utf8.encode(wb), false),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels), false),
    ("xl/worksheets/sheet1.xml", @utf8.encode(s1), false),
    ("xl/worksheets/sheet2.xml", @utf8.encode(s2), false),
    ("xl/styles.xml", empty_cell_styles(), false),
  ])
}

///|
test "R4 P1 #1 #2 #3 pre-commit calc atomicity, multi-agg call_id, and point_cache retention" {
  let budget = @archive.Budget::default()
  // P1 #1: real pre-commit calculate_for_sheets failure rolls back without mutating revision, history, or sheets.
  let small_sb = StringBuilder()
  small_sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>5</v></c><c r=\"B1\"><f>SUM(A1)</f><v>5</v></c></row>",
  )
  for r in 2..<=300 {
    small_sb.write_string("<row r=\"")
    small_sb.write_string(r.to_string())
    small_sb.write_string("\"><c r=\"B")
    small_sb.write_string(r.to_string())
    small_sb.write_string("\"><f>SUM(A1)</f><v>5</v></c></row>")
  }
  small_sb.write_string("</sheetData></worksheet>")
  let opc_s = @opc.Package::open(wb_reg_zip_opc(small_sb.to_string()), budget)
  let s_small = Session::open_indexed(opc_s, budget)
  defer s_small.close()
  s_small.pump_rows(Some(300))
  let rev0 = s_small.current_revision()
  let hist0 = s_small.history.length()
  let grid_4096 : Array[Array[String]] = []
  for _ in 0..<256 {
    grid_4096.push(Array::make(16, "1"))
  }
  let commit_failed = try {
    ignore(
      s_small.replace(rev0, "xl/worksheets/sheet1.xml", "C1:R256", grid_4096),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(commit_failed)
  assert_eq(s_small.current_revision(), rev0)
  assert_eq(s_small.history.length(), hist0)
  assert_true(s_small.sheets[0].cells.get("C1") is None)
  assert_true(
    s_small.calculation.unwrap().values.get((0, { row: 1, column: 2, })) ==
    Some(Number(5.0)),
  )
  // P1 #2: SUM(1,Sheet1!A1:A2)+SUM(2,Sheet1!A1:A2) with A1=10, A2 -> 5 => 16 + 17 = 33.
  let s1_agg = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row><row r=\"2\"><c r=\"A2\"><v>0</v></c></row>" +
    wb_reg3_padded_tail(3, 60) +
    "</sheetData></worksheet>"
  let s2_agg = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"B1\"><f>SUM(1,Sheet1!A1:A2)+SUM(2,Sheet1!A1:A2)</f><v>23</v></c></row></sheetData></worksheet>"
  let opc_agg = @opc.Package::open(
    wb_reg_zip_opc(s1_agg, sheet2_xml=Some(s2_agg)),
    budget,
  )
  let sess_agg = Session::open_indexed(opc_agg, budget)
  defer sess_agg.close()
  sess_agg.pump_rows(Some(62))
  ignore(
    sess_agg.replace(
      sess_agg.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A2",
      [["5"]],
    ),
  )
  assert_true(sess_agg.sheets[1].cells.get("B1").unwrap().value == Number(33.0))
  // P1 #3: point_cache is retained across range retries for the same candidate.
  let p_s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>3</v></c><!--" +
    "a".repeat(600_000) +
    "--></row><row r=\"2\"><c r=\"A2\"><v>4</v></c><!--" +
    "b".repeat(600_000) +
    "--></row><row r=\"3\"><c r=\"A3\"><v>5</v></c><!--" +
    "c".repeat(600_000) +
    "--></row></sheetData></worksheet>"
  let p_s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"B1\"><f>Sheet1!A1+Sheet1!A2+Sheet1!A3</f><v>12</v></c></row></sheetData></worksheet>"
  let p_zip = wb_reg4_stored_two_sheets(p_s1, p_s2)
  wb_reg2_run_with_ranges(p_zip, [
    s => s.pump_rows(Some(3)),
    s => ignore(s.ensure_sparse_audit(0)),
    s => {
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
          ["10"],
        ]),
      )
      assert_true(s.sheets[1].cells.get("B1").unwrap().value == Number(19.0))
    },
  ]) catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code}: \{message} (\{part})")
    err => raise err
  }
}

///|
test "R4 P1 #4 #5 #6 #7 resumable Sheet2, scoped xmlns, row s attr, and unsorted coords" {
  let budget = @archive.Budget::default()
  // P1 #4: load_deferred_sheet streams multi-chunk stored Sheet2 without restarting evicted ranges.
  let d_s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let d_s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>21</v></c><!--" +
    "d".repeat(600_000) +
    "--></row></sheetData></worksheet>"
  let d_zip = wb_reg4_stored_two_sheets(d_s1, d_s2)
  wb_reg2_run_with_ranges(d_zip, [
    s => {
      s.load_deferred_sheet(1)
      assert_true(!s.sheets[1].deferred)
      assert_true(s.sheets[1].cells.get("A1").unwrap().value == Number(21.0))
    },
  ]) catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code}: \{message} (\{part})")
    err => raise err
  }
  // P1 #5: xmlns:y declared on <row> detects <y:f>, updates cache on edit, saves, and reopens preserving foreign <x:v>.
  let scoped_xml = "<x:worksheet xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:sheetData><x:row r=\"1\" xmlns:y=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:c r=\"A1\"><x:v>2</x:v></x:c><x:c r=\"B1\"><y:f>A1*4</y:f><y:v>8</y:v></x:c><x:c r=\"C1\"><x:v xmlns:x=\"urn:foreign\">keep</x:v><x:v>1</x:v></x:c></x:row></x:sheetData></x:worksheet>"
  let sc_scan = SparseScanState::new()
  sc_scan.observe_row(
    @utf8.encode(
      "<x:row r=\"1\" xmlns:y=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:c r=\"A1\"><x:v>2</x:v></x:c><x:c r=\"B1\"><y:f>A1*4</y:f><y:v>8</y:v></x:c></x:row>",
    ),
    1,
    sml_prefixes=Set(["x:"]),
  )
  assert_eq(sc_scan.formulas.length(), 1)
  assert_eq(sc_scan.formulas[0].source, "A1*4")
  let rebind_raw = @utf8.encode(
    "<x:c r=\"A2\"><x:v xmlns:x=\"urn:foreign\">keep</x:v><x:v>1</x:v></x:c>",
  )
  let rebind_out = @utf8.decode_lossy(
    rewrite_cell_bytes(
      rebind_raw,
      {
        row: 2,
        column: 1,
        address: "A2",
        kind: ReplaceValue(Number(9.0), None),
      },
      "x:",
      sml_prefixes=Set(["x:"]),
    )[:],
  )
  assert_true(rebind_out.contains("<x:v xmlns:x=\"urn:foreign\">keep</x:v>"))
  assert_true(rebind_out.contains("<x:v>9</x:v>"))
  let opc_sc = @opc.Package::open(wb_reg_zip_opc(scoped_xml), budget)
  let s_sc = Session::open_indexed(opc_sc, budget)
  defer s_sc.close()
  s_sc.pump_rows(Some(1))
  ignore(
    s_sc.replace(s_sc.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
      ["5"],
    ]),
  )
  let saved_sc = s_sc.save()
  let re_opc = @opc.Package::open(saved_sc, budget)
  let re_xml = @utf8.decode_lossy(re_opc.read("xl/worksheets/sheet1.xml")[:])
  re_opc.close()
  assert_true(re_xml.contains("xmlns:x=\"urn:foreign\">keep<"))
  let s_re = Session::open(saved_sc, budget)
  defer s_re.close()
  assert_true(s_re.sheets[0].cells.get("B1").unwrap().value == Number(20.0))
  // P1 #6: row s="1" WITHOUT customFormat="1" still blocks editing A61 on protected sheet.
  let locked_rows = wb_reg2_evicted_rows(
      60,
      row1_prefix="<c r=\"A1\"><v>1</v></c>",
    ) +
    "<row r=\"61\" s=\"1\"/>"
  let lock_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetProtection sheet=\"1\" objects=\"1\" scenarios=\"1\"/><cols><col min=\"1\" max=\"1\" style=\"0\"/></cols><sheetData>" +
    locked_rows +
    "</sheetData></worksheet>"
  let opc_lock = @opc.Package::open(
    wb_reg_zip_opc(lock_xml, styles_xml=wb_reg2_locked_styles()),
    budget,
  )
  let s_lock = Session::open_indexed(opc_lock, budget)
  defer s_lock.close()
  s_lock.pump_rows(Some(1))
  let blocked = try {
    ignore(
      s_lock.replace(
        s_lock.current_revision(),
        "xl/worksheets/sheet1.xml",
        "A61",
        [["x"]],
      ),
    )
    false
  } catch {
    @failure.Failure(code="protected-content", ..) => true
    err => raise err
  }
  assert_true(blocked)
  // P1 #7: unsorted cells set has_unsorted_coords and force requires_full_check.
  let unsorted_row = "<row r=\"1\"><c r=\"B1\"><v>2</v></c><c r=\"A1\"><v>1</v></c></row>"
  let u_scan = SparseScanState::new()
  u_scan.observe_row(@utf8.encode(unsorted_row), 1)
  assert_true(u_scan.has_unsorted_coords)
  let u_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    unsorted_row +
    "</sheetData></worksheet>"
  let opc_u = @opc.Package::open(wb_reg_zip_opc(u_xml), budget)
  let s_u = Session::open_indexed(opc_u, budget)
  defer s_u.close()
  s_u.pump_rows(Some(1))
  assert_true(s_u.ensure_sparse_audit(0).requires_full_check)
}

///|
test "R4 P1 #8 #9 #10 oversized row fatal latch, cleared omitted-r budget, and work billing" {
  let budget = @archive.Budget::default()
  // P1 #8: oversized row > 1 MiB stays latched on subsequent pump_rows calls.
  let huge_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v><!--" +
    "h".repeat(1_050_000) +
    "--></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row></sheetData></worksheet>"
  let opc_huge = @opc.Package::open(wb_reg_zip_opc(huge_xml), budget)
  let s_huge = Session::open_indexed(opc_huge, budget)
  defer s_huge.close()
  let first_fail = try {
    s_huge.pump_rows(Some(1))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  let second_fail = try {
    s_huge.pump_rows(Some(2))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(first_fail)
  assert_true(second_fail)
  // P1 #9: clearing omitted-r cell on near-1 MiB row 100000 pushes <c r="A100000"></c> over 1 MiB.
  let head = "<row r=\"100000\"><c><v>1</v></c><c r=\"B100000\"><v>1</v><!--"
  let tail = "--></c></row>"
  let pad_len = 1_048_575 - head.length() - tail.length()
  let near_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    head +
    "n".repeat(pad_len) +
    tail +
    "</sheetData></worksheet>"
  let opc_near = @opc.Package::open(wb_reg_zip_opc(near_xml), budget)
  let s_near = Session::open_indexed(opc_near, budget)
  defer s_near.close()
  s_near.pump_rows(Some(100000))
  let near_rev = s_near.current_revision()
  let near_rejected = try {
    ignore(
      s_near.replace(near_rev, "xl/worksheets/sheet1.xml", "A100000", [[""]]),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(near_rejected)
  assert_eq(s_near.current_revision(), near_rev)
  // P1 #10: non-sparse SUM(Sheet2!Z:Z) bills non-matching cells, and point_cache hits bill work.
  let w_s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let w_s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row><row r=\"3\"><c r=\"A3\"><v>3</v></c></row><row r=\"4\"><c r=\"A4\"><v>4</v></c></row><row r=\"5\"><c r=\"A5\"><v>5</v></c></row></sheetData></worksheet>"
  let opc_w = @opc.Package::open(
    wb_reg_zip_opc(w_s1, sheet2_xml=Some(w_s2)),
    budget,
  )
  let s_w = Session::open_indexed(opc_w, budget)
  defer s_w.close()
  wb_p25_pump_to(s_w, 61)
  s_w.load_deferred_sheet(1)
  let w_audit = s_w.ensure_sparse_audit(0)
  let work_ns = s_w.formula_work()
  let before_ns = work_ns.remaining
  s_w.sparse_eval_range_agg(
    w_audit,
    (0, { row: 1, column: 3, }),
    0,
    1,
    Range::parse("Z1:Z5"),
    SparseAggAcc::new("SUM"),
    Map([]),
    work_ns,
    _ => None,
  )
  assert_true(before_ns - work_ns.remaining >= 5)
  let wp1 = s_w.formula_work()
  ignore(
    s_w.sparse_read_point(0, { row: 1, column: 1, }, w_audit, Map([]), wp1),
  )
  let wp2 = s_w.formula_work()
  let before_hit = wp2.remaining
  ignore(
    s_w.sparse_read_point(0, { row: 1, column: 1, }, w_audit, Map([]), wp2),
  )
  assert_true(before_hit - wp2.remaining >= 1)
}

///|
test "R4 P2 #11 #12 #13 #14 #15 #16 #17 streaming cell edit, shared anchor, overrides, stats, meta limit, overflow, t=d" {
  let run = () => {
    let budget = @archive.Budget::default()
    // P2 #11: editing <c r="A1"> containing a 600 KiB comment streams with peak_output_buffer_bytes <= 524,288.
    let cmt600 = "K".repeat(600_000)
    let cell_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v><!--" +
      cmt600 +
      "--></c></row></sheetData></worksheet>"
    let opc_c = @opc.Package::open(
      wb_p25_minimal_opc(@utf8.encode(cell_xml), true),
      budget,
    )
    defer opc_c.close()
    @archive.start_reader_metrics()
    let out_c = @utf8.decode_lossy(
      wb_p25_drain_merger(
        SheetMergeStream::new(opc_c, "xl/worksheets/sheet1.xml", [
          {
            row: 1,
            column: 1,
            address: "A1",
            kind: ReplaceValue(Number(9.0), None),
          },
        ]),
      )[:],
    )
    assert_true(@archive.reader_metrics().peak_output_buffer_bytes <= 524_288)
    assert_true(out_c.contains("<c r=\"A1\"><v>9</v><!--"))
    assert_true(out_c.contains(cmt600))
    // P2 #12: shared formula anchor evicted at row 1 still expands member at row 60.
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
    let sh_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
      sh_sb.to_string() +
      "</sheetData></worksheet>"
    let opc_sh = @opc.Package::open(wb_reg_zip_opc(sh_xml), budget)
    let s_sh = Session::open_indexed(opc_sh, budget)
    defer s_sh.close()
    wb_p25_pump_to(s_sh, 60)
    assert_eq(s_sh.sheets[0].cells.get("B60").unwrap().formula, Some("A60*2"))
    // P2 #13: Sheet::query_cell honors cell_override and style_override for evicted frozen row.
    let fr_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><sheetProtection sheet=\"1\" objects=\"1\" scenarios=\"1\"/><sheetData><row r=\"1\"><c r=\"A1\" s=\"1\"><v>45000</v></c><c r=\"B1\" s=\"2\"><f>A1+1</f><v>45001</v></c></row>" +
      wb_reg3_padded_tail(2, 60) +
      "</sheetData></worksheet>"
    let opc_fr = @opc.Package::open(
      wb_reg_zip_opc(fr_xml, styles_xml=wb_reg3_frozen_styles()),
      budget,
    )
    let s_fr = Session::open_indexed(opc_fr, budget)
    defer s_fr.close()
    wb_p25_pump_to(s_fr, 61)
    let (extra, _, _) = s_fr.read_sparse_rect(
      0,
      Range::parse("A1:B1"),
      max_cells=4,
    )
    let b1 = extra.get((1, 2)).unwrap()
    let q_cell = s_fr.sheets[0].query_cell(
      { row: 1, column: 2, },
      "",
      None,
      hide_formula=s_fr.styles[b1.style].formula_hidden,
      calculation_reason="",
      cell_override=Some(b1),
      style_override=Some(b1.style),
    )
    assert_eq(q_cell.style, 2)
    assert_eq(q_cell.input, "")
    assert_true(q_cell.formula.value is None)
    // P2 #14: multi-area selection_statistics includes evicted prior area.
    let st_rows = wb_reg2_evicted_rows(60)
    let st_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
      st_rows +
      "</sheetData></worksheet>"
    let opc_st = @opc.Package::open(wb_reg_zip_opc(st_xml), budget)
    let s_st = Session::open_indexed(opc_st, budget)
    defer s_st.close()
    wb_p25_pump_to(s_st, 60)
    assert_true(
      !s_st.sparse_range_resident(
        "xl/worksheets/sheet1.xml",
        Range::parse("A1"),
      ),
    )
    let a60 = s_st.sheets[0].cells.get("A60").unwrap()
    let stats = s_st.selection_statistics(0, Range::parse("A60"), [a60], prior=[
      Range::parse("A1"),
    ])
    assert_eq(stats.count, 2)
    assert_true(stats.sum.value == Some(61.0))
    // P2 #15: metadata exceeding SheetMetaBudget (4 MiB) rejects with limit-exceeded.
    let cmt900 = "<!--" + "m".repeat(900_000) + "-->"
    let meta_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
      cmt900.repeat(5) +
      "<sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
    let opc_meta = @opc.Package::open(wb_reg_zip_opc(meta_xml), budget)
    let s_meta = Session::open_indexed(opc_meta, budget)
    defer s_meta.close()
    let meta_rejected = try {
      wb_p25_pump_to(s_meta, 1)
      false
    } catch {
      @failure.Failure(code="limit-exceeded", ..) => true
      err => raise err
    }
    assert_true(meta_rejected)
    // P2 #16: join_raw_bytes rejects total > MaxMaterializeBytes without Int32 overflow.
    let one_mib = Bytes::make(1048576, b'x')
    let join_rejected = try {
      ignore(join_raw_bytes(Array::make(129, one_mib)))
      false
    } catch {
      @failure.Failure(code="limit-exceeded", ..) => true
      err => raise err
    }
    assert_true(join_rejected)
    // P2 #17: parse_sparse_cell and parse_xml_cell_calc_value flag t="d" as unsupported for calc.
    let date_raw = @utf8.encode("<c r=\"A1\" t=\"d\"><v>2026-01-01</v></c>")
    let parsed_d = parse_sparse_cell(date_raw, 1, 1, None, [], [], 1)
    assert_true(!parsed_d.calculation_supported)
    let (_, calc_ok) = parse_xml_cell_calc_value(date_raw, [])
    assert_true(!calc_ok)
  }
  run() catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code}: \{message} (\{part})")
    err => raise err
  }
}

///|
test "R7 P1 #1 #2 #3 #4 #5 post-overlay budget, cell xmlns prefix, foreign row child, batched points" {
  let budget = @archive.Budget::default()
  // P1 #1: A2:A4097 raw (4096 cells), A1 written then cleared (None -> 4096) can be selected, edited, and undone.
  let sb1 = StringBuilder()
  sb1.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 2..<=4097 {
    sb1.write_string("<row r=\"")
    sb1.write_string(r.to_string())
    sb1.write_string("\"><c r=\"A")
    sb1.write_string(r.to_string())
    sb1.write_string("\"><v>1</v></c></row>")
  }
  sb1.write_string("</sheetData></worksheet>")
  let opc1 = @opc.Package::open(wb_reg_zip_opc(sb1.to_string()), budget)
  let s1 = Session::open_indexed(opc1, budget)
  defer s1.close()
  wb_p25_pump_to(s1, 4097)
  ignore(
    s1.replace(s1.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["1"]]),
  )
  ignore(
    s1.replace(s1.current_revision(), "xl/worksheets/sheet1.xml", "A1", [[""]]),
  )
  s1.prior_areas = [Range::parse("A1:A4097")]
  s1.selection = ("xl/worksheets/sheet1.xml", Range::parse("A2"))
  ignore(
    s1.replace(s1.current_revision(), "xl/worksheets/sheet1.xml", "A2", [["5"]]),
  )
  let r_undo = s1.current_revision()
  let res_undo = s1.undo(r_undo)
  assert_eq(s1.current_revision(), r_undo + 1)
  guard res_undo is Object(uo) && uo.get("statistics") is Some(Object(ust)) else {
    fail("expected undo stats")
  }
  assert_eq(ust.get("count"), Some(Json::number(4096.0)))
  // P1 #2: non-resident single-area query rejects when raw (4096) + sparse Written (1) > 4096.
  let sb2 = StringBuilder()
  sb2.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=4096 {
    sb2.write_string("<row r=\"")
    sb2.write_string(r.to_string())
    sb2.write_string("\"><c r=\"A")
    sb2.write_string(r.to_string())
    sb2.write_string("\"><v>1</v></c></row>")
  }
  sb2.write_string(wb_reg3_padded_tail(4097, 60))
  sb2.write_string("</sheetData></worksheet>")
  let opc2 = @opc.Package::open(wb_reg_zip_opc(sb2.to_string()), budget)
  let s2 = Session::open_indexed(opc2, budget)
  defer s2.close()
  wb_p25_pump_to(s2, 4156)
  ignore(
    s2.replace(s2.current_revision(), "xl/worksheets/sheet1.xml", "B1", [["9"]]),
  )
  assert_true(
    !s2.sparse_range_resident(
      "xl/worksheets/sheet1.xml",
      Range::parse("A1:B4096"),
    ),
  )
  let over_rejected = try {
    ignore(s2.read_sparse_rect(0, Range::parse("A1:B4096"), max_cells=4096))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(over_rejected)
  // P1 #3: cell-local long xmlns prefix updates max_cell_prefix_bytes in fast and full paths.
  let lp = "longcellprefix123456:"
  let lp_scan = SparseScanState::new()
  lp_scan.observe_row(
    @utf8.encode(
      "<row r=\"1\"><\{lp}c r=\"A1\" xmlns:longcellprefix123456=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><\{lp}v>1</\{lp}v></\{lp}c></row>",
    ),
    1,
  )
  assert_true(lp_scan.max_cell_prefix_bytes >= lp.length())
  let lp_head = "<row r=\"1\" spans=\"1:1\" "
  let lp_cell = "<\{lp}c r=\"A1\" xmlns:longcellprefix123456=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><\{lp}v>1</\{lp}v></\{lp}c>"
  let lp_tail = "</row>"
  let pad_len = 1_048_540 -
    lp_head.length() -
    lp_cell.length() -
    lp_tail.length() -
    4
  let lp_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    lp_head +
    "a=\"" +
    "x".repeat(pad_len) +
    "\">" +
    lp_cell +
    lp_tail +
    "</sheetData></worksheet>"
  let opc_lp = @opc.Package::open(wb_reg_zip_opc(lp_xml), budget)
  let s_lp = Session::open_indexed(opc_lp, budget)
  defer s_lp.close()
  wb_p25_pump_to(s_lp, 1)
  let cell_lp_rejected = try {
    ignore(
      s_lp.replace(
        s_lp.current_revision(),
        "xl/worksheets/sheet1.xml",
        "A1",
        [["hello"]],
        literal=true,
      ),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(cell_lp_rejected)
  // P1 #4: foreign <u:c/> before <c r="A1"> does not cause duplicate A1 in SheetMergeStream.
  let fr_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:u=\"urn:foreign\"><sheetData><row r=\"1\"><u:c/><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let opc_fr = @opc.Package::open(wb_reg3_stored_zip(fr_xml), budget)
  defer opc_fr.close()
  let merged_fr = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc_fr, "xl/worksheets/sheet1.xml", [
        {
          row: 1,
          column: 1,
          address: "A1",
          kind: ReplaceValue(Number(9.0), None),
        },
      ]),
    )[:],
  )
  assert_eq(merged_fr.split("r=\"A1\"").collect().length(), 2)
  assert_true(merged_fr.contains("<u:c/><c r=\"A1\"><v>9</v></c>"))
  // P1 #5: real edit recalculates formulas across evicted blocks via batched point prefetch with bounded reread.
  let pt_pad = "p".repeat(60_000)
  let pt_sb = StringBuilder()
  pt_sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  pt_sb.write_string(
    "<row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"C1\"><v>2</v></c><c r=\"D1\"><f>A1+C1</f><v>12</v></c><!--\{pt_pad}--></row>",
  )
  pt_sb.write_string(
    "<row r=\"2\"><c r=\"C2\"><v>3</v></c><c r=\"D2\"><f>A1+C2</f><v>13</v></c><!--\{pt_pad}--></row>",
  )
  pt_sb.write_string(
    "<row r=\"3\"><c r=\"C3\"><v>4</v></c><c r=\"D3\"><f>A1+C3</f><v>14</v></c><!--\{pt_pad}--></row>",
  )
  pt_sb.write_string(wb_reg3_padded_tail(4, 60))
  pt_sb.write_string("</sheetData></worksheet>")
  let pt_zip = wb_reg3_stored_zip(pt_sb.to_string())
  let mut pt_reread_bytes = 0L
  wb_reg2_run_with_ranges(pt_zip, [
    s_pt => s_pt.pump_rows(Some(63)),
    s_pt => {
      assert_true(
        !s_pt.sparse_range_resident(
          "xl/worksheets/sheet1.xml",
          Range::parse("A1:D3"),
        ),
      )
      @archive.start_reader_metrics()
      ignore(
        s_pt.replace(
          s_pt.current_revision(),
          "xl/worksheets/sheet1.xml",
          "A1",
          [["20"]],
        ),
      )
      pt_reread_bytes = @archive.reader_metrics().reread_inflated_bytes
      assert_eq(s_pt.row_blocks.unwrap().candidate_point_work, 0)
    },
    s_pt => {
      let (cells, _, _) = s_pt.read_sparse_rect(0, Range::parse("D1:D3"))
      assert_true(cells.get((1, 4)).map(c => c.value) == Some(Number(22.0)))
      assert_true(cells.get((2, 4)).map(c => c.value) == Some(Number(23.0)))
      assert_true(cells.get((3, 4)).map(c => c.value) == Some(Number(24.0)))
    },
  ])
  // Three formulas in one block should not re-read the block three times.
  assert_true(pt_reread_bytes > 0L && pt_reread_bytes < 1_000_000L)
}

///|
test "R7 P2 #6-#11 revisit evict, nested row tag, huge sheetData, new-row prefix, commit window, clear_scans" {
  let budget = @archive.Budget::default()
  // P2 #7: nested custom <row xmlns="urn:custom">...</row> does not truncate outer row.
  let nested_row = @utf8.encode(
    "<row r=\"1\"><c r=\"A1\"><v>1</v></c><extLst><row xmlns=\"urn:custom\"><x/></row></extLst><c r=\"B1\"><v>2</v></c></row>",
  )
  assert_eq(row_element_end(nested_row, 0), Some(nested_row.length()))
  // P2 #8: huge self-closing <sheetData .../> and </row ...> stream within 256 KiB output buffer.
  let huge_sd_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData " +
    " ".repeat(600_000) +
    "/></worksheet>"
  let opc_sd = @opc.Package::open(wb_reg3_stored_zip(huge_sd_xml), budget)
  defer opc_sd.close()
  @archive.start_reader_metrics()
  let merged_sd = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc_sd, "xl/worksheets/sheet1.xml", [
        {
          row: 1,
          column: 1,
          address: "A1",
          kind: ReplaceValue(Number(7.0), None),
        },
      ]),
    )[:],
  )
  assert_true(
    merged_sd.contains(
      "><row r=\"1\"><c r=\"A1\"><v>7</v></c></row></sheetData>",
    ),
  )
  assert_true(@archive.reader_metrics().peak_output_buffer_bytes <= 262144)
  let huge_close_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row" +
    " ".repeat(600_000) +
    "></sheetData></worksheet>"
  let opc_cl = @opc.Package::open(wb_reg3_stored_zip(huge_close_xml), budget)
  defer opc_cl.close()
  @archive.start_reader_metrics()
  let merged_cl = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc_cl, "xl/worksheets/sheet1.xml", [
        {
          row: 1,
          column: 2,
          address: "B1",
          kind: ReplaceValue(Number(8.0), None),
        },
      ]),
    )[:],
  )
  assert_true(merged_cl.contains("<c r=\"B1\"><v>8</v></c></row"))
  assert_true(@archive.reader_metrics().peak_output_buffer_bytes <= 262144)
  // P2 #9: unrelated 64-char alias on row 1 does NOT reject writing 4096 digits to new row 2.
  let long_ns = "a".repeat(64)
  let nr_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" xmlns:\{long_ns}=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let opc_nr = @opc.Package::open(wb_reg_zip_opc(nr_xml), budget)
  let s_nr = Session::open_indexed(opc_nr, budget)
  defer s_nr.close()
  wb_p25_pump_to(s_nr, 1)
  let row4096 : Array[String] = Array::make(4096, "1")
  let end_addr = Address::{ row: 2, column: 4096, }.name()
  ignore(
    s_nr.replace(
      s_nr.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A2:\{end_addr}",
      [row4096],
    ),
  )
  assert_true(s_nr.sheets[0].cells.get("A2").unwrap().value == Number(1.0))
  // P2 #10: direct commit on far out-of-window row does NOT insert into sheet.cells.
  let far_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let opc_f = @opc.Package::open(wb_reg_zip_opc(far_xml), budget)
  let s_f = Session::open_indexed(opc_f, budget)
  defer s_f.close()
  wb_p25_pump_to(s_f, 61)
  assert_true(
    !s_f.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1")),
  )
  ignore(
    s_f.replace(s_f.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
      ["77"],
    ]),
  )
  assert_true(s_f.sheets[0].cells.get("A1") is None)
  // P2 #6: multi-block revisit chooses 2 adjacent blocks (<= 524288 bytes) and evicts per block mid-revisit.
  let rev_sb = StringBuilder()
  let small_pad = "r".repeat(900)
  let big_pad = "R".repeat(230_000)
  rev_sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=512 {
    rev_sb.write_string(
      "<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v><!--\{small_pad}--></c></row>",
    )
  }
  for r in 513..<=516 {
    rev_sb.write_string(
      "<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v><!--\{big_pad}--></c></row>",
    )
  }
  rev_sb.write_string("</sheetData></worksheet>")
  let opc_rev = @opc.Package::open(
    wb_reg3_stored_zip(rev_sb.to_string()),
    budget,
  )
  let s_rev = Session::open_indexed(opc_rev, budget)
  defer s_rev.close()
  wb_p25_pump_to(s_rev, 516)
  let rev_blocks = s_rev.row_blocks.unwrap()
  assert_true(rev_blocks.blocks[0].xml is None)
  assert_true(rev_blocks.blocks[1].xml is None)
  assert_true(rev_blocks.begin_revisit(opc_rev, 1))
  assert_eq(rev_blocks.revisit.unwrap().target_blocks.length(), 2)
  let mut paused_after_first = false
  while rev_blocks.revisit is Some(st) {
    ignore(rev_blocks.step_revisit())
    assert_true(rev_blocks.row_bytes_used <= RowBlockBudget)
    if rev_blocks.revisit is Some(st2) && st2.current_idx == 1 {
      paused_after_first = true
    }
    ignore(st)
  }
  assert_true(paused_after_first)
  assert_true(rev_blocks.row_bytes_used <= RowBlockBudget)
  // P2 #11: failed sparse commit calling clear_scans() resets audit_resident_bytes after candidate prefetch populated point_cache.
  let cs_dv_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><f>A1+C1</f><v>4</v></c><c r=\"C1\"><v>3</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData><dataValidations count=\"1\"><dataValidation type=\"whole\" operator=\"between\" errorStyle=\"stop\" showErrorMessage=\"1\" sqref=\"A1\"><formula1>10</formula1><formula2>20</formula2></dataValidation></dataValidations></worksheet>"
  let opc_dv = @opc.Package::open(wb_reg_zip_opc(cs_dv_xml), budget)
  let s_dv = Session::open_indexed(opc_dv, budget)
  defer s_dv.close()
  wb_p25_pump_to(s_dv, 61)
  let audit_dv = s_dv.ensure_sparse_audit(0)
  let base_dv = s_dv.row_blocks.unwrap().audit_resident_bytes
  let dv_failed = try {
    ignore(
      s_dv.replace(s_dv.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
        ["5"],
      ]),
    )
    false
  } catch {
    @failure.Failure(code="validation-stop", ..) => true
    err => raise err
  }
  assert_true(dv_failed)
  assert_true(audit_dv.point_cache.is_empty())
  assert_eq(s_dv.row_blocks.unwrap().audit_resident_bytes, base_dv)
}

///|
fn wb_p25_pump_to(
  session : Session,
  row : Int32,
) -> Unit raise @failure.Failure {
  for _ in 0..<2000 {
    let mut need_more = false
    session.pump_rows(Some(row)) catch {
      @failure.Failure(code="row-index-required", ..) => need_more = true
      error => raise error
    }
    if !need_more {
      return
    }
  }
  @failure.reject("test-failed", "pump_rows did not converge to target row")
}

///|
fn wb_p25_large_workbook(
  row_count : Int32,
  deflate~ : Bool = true,
  with_formula~ : Bool = true,
  with_cross_sheet~ : Bool = false,
  protected_sheet~ : Bool = false,
) -> Bytes {
  let b = StringBuilder()
  b.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:B",
  )
  b.write_string(row_count.to_string())
  b.write_string("\"/><sheetData>")
  for row in 1..<=row_count {
    b.write_string("<row r=\"")
    b.write_string(row.to_string())
    b.write_string("\"><c r=\"A")
    b.write_string(row.to_string())
    b.write_string("\"><v>")
    b.write_string(row.to_string())
    b.write_string("</v></c>")
    if with_formula && row == row_count {
      b.write_string("<c r=\"B")
      b.write_string(row.to_string())
      b.write_string("\"><f>A2*3</f><v>6</v></c>")
    }
    b.write_string("</row>")
  }
  b.write_string("</sheetData>")
  if protected_sheet {
    b.write_string(
      "<sheetProtection sheet=\"1\" objects=\"1\" scenarios=\"1\"/>",
    )
  }
  b.write_string("</worksheet>")
  let sheet2_override = if with_cross_sheet {
    "<Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
  } else {
    ""
  }
  let sheet2_decl = if with_cross_sheet {
    "<sheet name=\"Summary\" sheetId=\"2\" r:id=\"sheet2\"/>"
  } else {
    ""
  }
  let sheet2_rel = if with_cross_sheet {
    "<Relationship Id=\"sheet2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/>"
  } else {
    ""
  }
  let entries : Array[(String, Bytes, Bool)] = [
    (
      "[Content_Types].xml",
      @utf8.encode(
        "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" +
        sheet2_override +
        "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>",
      ),
      false,
    ),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
      false,
    ),
    (
      "xl/workbook.xml",
      @utf8.encode(
        "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"sheet1\"/>" +
        sheet2_decl +
        "</sheets></workbook>",
      ),
      false,
    ),
    (
      "xl/_rels/workbook.xml.rels",
      @utf8.encode(
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"sheet1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/>" +
        sheet2_rel +
        "<Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>",
      ),
      false,
    ),
    ("xl/worksheets/sheet1.xml", @utf8.encode(b.to_string()), deflate),
    ("xl/styles.xml", empty_cell_styles(), false),
  ]
  if with_cross_sheet {
    entries.push(
      (
        "xl/worksheets/sheet2.xml",
        @utf8.encode(
          "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A2\"/><sheetData><row r=\"1\"><c r=\"A1\"><f>Sheet1!A2*3</f><v>6</v></c></row><row r=\"2\"><c r=\"A2\"><f>SUM(Sheet1!A:A)</f><v>20100</v></c></row></sheetData></worksheet>",
        ),
        false,
      ),
    )
  }
  wb_p25_zip(entries)
}

///|
fn wb_p25_num_value(
  session : Session,
  sheet_idx : Int32,
  addr : Address,
) -> Double raise @failure.Failure {
  match session.sheets[sheet_idx].effective_cell(addr) {
    Some({ value: Number(n), .. }) => n
    other =>
      @failure.reject(
        "test-failed",
        "Expected number at \{addr.name()}, got \{other is Some(_)}",
      )
  }
}

///|
test "sparse edit, far jump, formula recalc, undo/redo, and save/reopen on 100k compressed workbook" {
  let row_count = 100_000
  let budget = @archive.Budget::range_file()
  let bytes = wb_p25_large_workbook(row_count, deflate=true, with_formula=true)
  @archive.start_reader_metrics()
  let opc = @opc.Package::open(bytes, budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  wb_p25_pump_to(session, 10)
  // Cold-start local edit A2: 2 -> 7, formula B100000 = A2*3 -> 21.
  ignore(
    session.replace(
      session.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A2",
      [["7"]],
    ),
  )
  assert_true(!@archive.reader_metrics().materialized_sheet)
  assert_eq(wb_p25_num_value(session, 0, { row: 2, column: 1, }), 7.0)
  // Jump to last row, verify formula cache edit is visible, then revisit A2.
  wb_p25_pump_to(session, row_count)
  assert_true(!@archive.reader_metrics().materialized_sheet)
  assert_eq(wb_p25_num_value(session, 0, { row: row_count, column: 2, }), 21.0)
  wb_p25_pump_to(session, 2)
  assert_eq(wb_p25_num_value(session, 0, { row: 2, column: 1, }), 7.0)
  // Undo restores A2=2 and B100000=6; redo restores 7 and 21.
  ignore(session.undo(session.current_revision()))
  assert_eq(wb_p25_num_value(session, 0, { row: 2, column: 1, }), 2.0)
  wb_p25_pump_to(session, row_count)
  assert_eq(wb_p25_num_value(session, 0, { row: row_count, column: 2, }), 6.0)
  ignore(session.undo(session.current_revision(), redo=true))
  assert_eq(wb_p25_num_value(session, 0, { row: row_count, column: 2, }), 21.0)
  assert_true(!@archive.reader_metrics().materialized_sheet)
  // Save -> reopen -> edit A2 again -> second save.
  let saved1 = session.save()
  let opc2 = @opc.Package::open(saved1, budget)
  let session2 = Session::open_indexed(opc2, budget)
  defer session2.close()
  wb_p25_pump_to(session2, 10)
  assert_eq(wb_p25_num_value(session2, 0, { row: 2, column: 1, }), 7.0)
  ignore(
    session2.replace(
      session2.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A2",
      [["10"]],
    ),
  )
  let saved2 = session2.save()
  let opc3 = @opc.Package::open(saved2, budget)
  defer opc3.close()
  let sheet_text = @utf8.decode_lossy(opc3.read("xl/worksheets/sheet1.xml")[:])
  assert_true(sheet_text.contains("<c r=\"A2\"><v>10</v></c>"))
  assert_true(sheet_text.contains("<c r=\"B100000\"><f>A2*3</f><v>30</v></c>"))
}

///|
test "revisit uses recovery points on stored and compressed 100k sheets and survives tight budget" {
  let row_count = 100_000
  let budget = @archive.Budget::range_file()
  for deflate in [false, true] {
    let bytes = wb_p25_large_workbook(row_count, deflate~, with_formula=false)
    @archive.start_reader_metrics()
    let opc = @opc.Package::open(bytes, budget)
    let session = Session::open_indexed(opc, budget)
    defer session.close()
    wb_p25_pump_to(session, 50_000)
    wb_p25_pump_to(session, row_count)
    wb_p25_pump_to(session, 50_000)
    let metrics = @archive.reader_metrics()
    assert_true(!metrics.materialized_sheet)
    assert_true(metrics.recovery_hits > 0)
    assert_true(metrics.reread_inflated_bytes < metrics.inflated_bytes)
    assert_eq(
      wb_p25_num_value(session, 0, { row: 50_000, column: 1, }),
      50_000.0,
    )
  }
  // Tight checkpoint budget forces checkpoint thinning/skipping and real block eviction/revisit.
  let compressed = wb_p25_large_workbook(
    30_000,
    deflate=true,
    with_formula=false,
  )
  let opc_tight = @opc.Package::open(compressed, budget)
  defer opc_tight.close()
  let seq_bytes = opc_tight.xml("xl/worksheets/sheet1.xml").source()
  let seq_session = Session::open(compressed, budget)
  defer seq_session.close()
  let tight_session = Session::open_indexed(opc_tight, budget)
  defer tight_session.close()
  tight_session.row_blocks = Some(
    RowBlocks::new(
      "xl/worksheets/sheet1.xml",
      opc_tight.entry_is_stored("xl/worksheets/sheet1.xml"),
      opc_tight.open_entry_stream("xl/worksheets/sheet1.xml"),
      checkpoint_budget=16,
    ),
  )
  wb_p25_pump_to(tight_session, 15_000)
  wb_p25_pump_to(tight_session, 30_000)
  let tight_blocks = tight_session.row_blocks.unwrap()
  assert_true(tight_blocks.checkpoints.is_empty())
  assert_true(tight_blocks.blocks[0].xml is None)
  wb_p25_pump_to(tight_session, 5_000)
  assert_eq(
    wb_p25_num_value(tight_session, 0, { row: 5_000, column: 1, }),
    wb_p25_num_value(seq_session, 0, { row: 5_000, column: 1, }),
  )
  assert_true(seq_bytes.length() > 0)
  // Also exercise non-zero thinning budget (keeps checkpoints strictly <= budget).
  let opc_mid = @opc.Package::open(compressed, budget)
  defer opc_mid.close()
  let mid_session = Session::open_indexed(opc_mid, budget)
  defer mid_session.close()
  mid_session.row_blocks = Some(
    RowBlocks::new(
      "xl/worksheets/sheet1.xml",
      opc_mid.entry_is_stored("xl/worksheets/sheet1.xml"),
      opc_mid.open_entry_stream("xl/worksheets/sheet1.xml"),
      checkpoint_budget=40_000,
    ),
  )
  wb_p25_pump_to(mid_session, 30_000)
  let mid_blocks = mid_session.row_blocks.unwrap()
  assert_true(mid_blocks.dict_bytes_used <= 40_000)
  wb_p25_pump_to(mid_session, 5_000)
  assert_eq(
    wb_p25_num_value(mid_session, 0, { row: 5_000, column: 1, }),
    wb_p25_num_value(seq_session, 0, { row: 5_000, column: 1, }),
  )
}

///|
test "sparse edits recalc cross-sheet and whole-column deps, reject protected sheets, and clean up blanks" {
  let budget = @archive.Budget::range_file()
  // Cross-sheet + whole-column SUM(Sheet1!A:A)
  let cross_bytes = wb_p25_large_workbook(
    200,
    deflate=true,
    with_formula=false,
    with_cross_sheet=true,
  )
  let opc_cross = @opc.Package::open(cross_bytes, budget)
  let cross_session = Session::open_indexed(opc_cross, budget)
  defer cross_session.close()
  wb_p25_pump_to(cross_session, 10)
  ignore(
    cross_session.replace(
      cross_session.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A2",
      [["7"]],
    ),
  )
  assert_eq(wb_p25_num_value(cross_session, 1, { row: 1, column: 1, }), 21.0)
  // Expected sum of 1..200 is 20100; changing A2 from 2 to 7 adds 5 -> 20105.
  assert_eq(wb_p25_num_value(cross_session, 1, { row: 2, column: 1, }), 20105.0)
  ignore(cross_session.undo(cross_session.current_revision()))
  assert_eq(wb_p25_num_value(cross_session, 1, { row: 1, column: 1, }), 6.0)
  assert_eq(wb_p25_num_value(cross_session, 1, { row: 2, column: 1, }), 20100.0)
  // Protected sheet rejects edit without altering revision, history, or overlay.
  let prot_bytes = wb_p25_large_workbook(
    200,
    deflate=true,
    with_formula=false,
    protected_sheet=true,
  )
  let opc_prot = @opc.Package::open(prot_bytes, budget)
  let prot_session = Session::open_indexed(opc_prot, budget)
  defer prot_session.close()
  wb_p25_pump_to(prot_session, 10)
  let rev_before = prot_session.current_revision()
  let rejected = try {
    ignore(
      prot_session.replace(rev_before, "xl/worksheets/sheet1.xml", "A2", [["9"]]),
    )
    false
  } catch {
    @failure.Failure(code="protected-content", ..) => true
    err => raise err
  }
  assert_true(rejected)
  assert_eq(prot_session.current_revision(), rev_before)
  assert_true(prot_session.sheets[0].sparse_edits.is_empty())
  // Blank/text/clear edits and undo cleanup of sparse overlay.
  let plain_bytes = wb_p25_large_workbook(
    200,
    deflate=false,
    with_formula=false,
  )
  let opc_plain = @opc.Package::open(plain_bytes, budget)
  let plain = Session::open_indexed(opc_plain, budget)
  defer plain.close()
  wb_p25_pump_to(plain, 10)
  ignore(
    plain.replace(plain.current_revision(), "xl/worksheets/sheet1.xml", "C5", [
      ["hello"],
    ]),
  )
  assert_true(!plain.sheets[0].sparse_edits.is_empty())
  ignore(
    plain.replace(plain.current_revision(), "xl/worksheets/sheet1.xml", "A3", [
      [""],
    ]),
  )
  assert_true(
    plain.sheets[0].effective_cell({ row: 3, column: 1, }).map(c => c.value) ==
    Some(Blank),
  )
  ignore(plain.undo(plain.current_revision()))
  ignore(plain.undo(plain.current_revision()))
  assert_true(plain.sheets[0].sparse_edits.is_empty())
}

///|
test "prefixed x:sheetData supports sparse edits and navigate without materializing" {
  let budget = @archive.Budget::range_file()
  let rows = StringBuilder()
  for row in 1..<=200 {
    rows.write_string("<x:row r=\"")
    rows.write_string(row.to_string())
    rows.write_string("\"><x:c r=\"A")
    rows.write_string(row.to_string())
    rows.write_string("\"><x:v>")
    rows.write_string(row.to_string())
    rows.write_string("</x:v></x:c></x:row>")
  }
  let sheet_xml = "<x:worksheet xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:dimension ref=\"A1:A200\"/><x:sheetData>" +
    rows.to_string() +
    "</x:sheetData></x:worksheet>"
  let zip = wb_p25_zip([
    (
      "[Content_Types].xml", b"<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/items.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>",
      false,
    ),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
      false,
    ),
    (
      "xl/workbook.xml", b"<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Items\" sheetId=\"1\" r:id=\"items\"/></sheets></workbook>",
      false,
    ),
    (
      "xl/_rels/workbook.xml.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"items\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/items.xml\"/><Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>",
      false,
    ),
    ("xl/worksheets/items.xml", @utf8.encode(sheet_xml), true),
    ("xl/styles.xml", empty_cell_styles(), false),
  ])
  @archive.start_reader_metrics()
  let opc = @opc.Package::open(zip, budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  wb_p25_pump_to(session, 10)
  ignore(
    session.replace(
      session.current_revision(),
      "xl/worksheets/items.xml",
      "A2",
      [["7"]],
    ),
  )
  ignore(session.navigate(session.current_revision(), "down", false))
  assert_true(!@archive.reader_metrics().materialized_sheet)
  assert_eq(wb_p25_num_value(session, 0, { row: 2, column: 1, }), 7.0)
}

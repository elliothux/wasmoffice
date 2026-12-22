///|
fn row_blocks_test_workbook(row_count : Int32) -> Map[String, Bytes] {
  let builder = StringBuilder()
  builder.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A",
  )
  builder.write_string(row_count.to_string())
  builder.write_string("\"/><sheetData>")
  for row in 1..<=row_count {
    builder.write_string("<row r=\"")
    builder.write_string(row.to_string())
    builder.write_string("\"><c r=\"A")
    builder.write_string(row.to_string())
    builder.write_string("\"><v>")
    builder.write_string(row.to_string())
    builder.write_string("</v></c></row>")
  }
  builder.write_string("</sheetData></worksheet>")
  Map::from_array([
    (
      "[Content_Types].xml", b"<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>",
    ),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
    ),
    (
      "xl/workbook.xml", b"<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"sheet1\"/></sheets></workbook>",
    ),
    (
      "xl/_rels/workbook.xml.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"sheet1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>",
    ),
    ("xl/worksheets/sheet1.xml", @utf8.encode(builder.to_string())),
    ("xl/styles.xml", empty_cell_styles()),
  ])
}

///|
test "pump_rows after finish_row_blocks preserves edited cells and save output" {
  let row_count = 30000
  let budget = @archive.Budget::default()
  let opc = @opc.Package::create(row_blocks_test_workbook(row_count), budget)
  @archive.start_reader_metrics()
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  for _ in 0..<1000 {
    let mut need_more = false
    session.pump_rows(Some(row_count)) catch {
      @failure.Failure(code="row-index-required", ..) => need_more = true
      error => raise error
    }
    if !need_more {
      break
    }
  }
  assert_true(session.row_blocks_complete())
  ignore(
    session.replace(
      session.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A30000",
      [["42"]],
    ),
  )
  // Sparse path: edit stays in streamed overlay without materializing the sheet.
  assert_true(!@archive.reader_metrics().materialized_sheet)
  session.pump_rows(Some(1))
  session.pump_rows(Some(row_count))
  let cell = session.sheets[0]
    .effective_cell({ row: 30000, column: 1, })
    .unwrap()
  guard cell.value is Number(v) && v == 42.0 else {
    fail("Expected A30000 to equal 42 on sparse path")
  }
  let (sparse_replacements, _sparse_removed, sparse_streamed) = session.output_plan_stream()
  assert_true(sparse_streamed.contains("xl/worksheets/sheet1.xml"))
  assert_true(!sparse_replacements.contains("xl/worksheets/sheet1.xml"))
  if sparse_streamed.get("xl/worksheets/sheet1.xml") is Some(rep) {
    (rep.cancel)()
  }
  let saved_sparse = session.save()
  let reopened_sparse = @opc.Package::open(saved_sparse, budget)
  defer reopened_sparse.close()
  let saved_sparse_sheet = @utf8.decode_lossy(
    reopened_sparse.read("xl/worksheets/sheet1.xml")[:],
  )
  assert_true(saved_sparse_sheet.contains("<c r=\"A30000\"><v>42</v></c>"))
  assert_true(saved_sparse_sheet.contains("<c r=\"A1\"><v>1</v></c>"))
  // Materialized path: finish_row_blocks merges sparse edits and pump_rows stays a no-op.
  session.finish_row_blocks()
  session.pump_rows(Some(1))
  session.pump_rows(Some(row_count))
  let materialized_cell = session.sheets[0].cells.get("A30000").unwrap()
  guard materialized_cell.value is Number(mv) && mv == 42.0 else {
    fail("Expected A30000 to equal 42 after finish_row_blocks")
  }
  let (replacements, _removed, streamed) = session.output_plan_stream()
  assert_true(!streamed.contains("xl/worksheets/sheet1.xml"))
  let planned = replacements.get("xl/worksheets/sheet1.xml").unwrap()
  let planned_text = @utf8.decode_lossy(planned[:])
  assert_true(planned_text.contains("<c r=\"A30000\"><v>42</v></c>"))
  let saved = session.save()
  let reopened = @opc.Package::open(saved, budget)
  defer reopened.close()
  let saved_sheet = @utf8.decode_lossy(
    reopened.read("xl/worksheets/sheet1.xml")[:],
  )
  assert_true(saved_sheet.contains("<c r=\"A30000\"><v>42</v></c>"))
  assert_true(saved_sheet.contains("<c r=\"A1\"><v>1</v></c>"))
}

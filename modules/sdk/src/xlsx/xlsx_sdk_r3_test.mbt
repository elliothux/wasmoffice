///|
/// Codex Round 3 XLSX counterexample regression tests for `wasmoffice/sdk/xlsx`.

///|
fn make_r3_xlsx(
  sheet1_xml : String,
  sst_xml~ : String? = None,
) -> Bytes raise @base.CoreError {
  let sst_override = match sst_xml {
    Some(_) =>
      "<Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/>"
    None => ""
  }
  let sst_rel = match sst_xml {
    Some(_) =>
      "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/>"
    None => ""
  }
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>\{sst_override}</Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/>\{sst_rel}</Relationships>"
  let entries : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1_xml)),
  ]
  if sst_xml is Some(sst) {
    entries.push(("xl/sharedStrings.xml", @utf8.encode(sst)))
  }
  make_zip(entries)
}

///|
test "R3 P0-01: clearing or editing cells preserves implicit <c> and <row> coordinates" {
  // 1) Exact counterexample: <c r='A1'><v>10</v></c><c><v>20</v></c> -> clear A1 -> B1 stays 20.
  let zip1 = make_r3_xlsx(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c><v>20</v></c></row></sheetData></worksheet>",
  )
  let s1 = @xlsx.XlsxSession::open_bytes(zip1)
  s1.clear_cell("Sheet1", "A1")
  let saved1 = s1
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let re1 = @xlsx.XlsxSession::open_bytes(saved1)
  assert_eq(re1.get_cell("Sheet1", "A1").value, @store.CellValue::Empty)
  assert_eq(re1.get_cell("Sheet1", "B1").value, @store.CellValue::Number(20.0))

  // 2) Consecutive omitted-r cells and implicit <row>: clear A1 & B1 -> C1 stays 30, row 2 stays row 2.
  let zip2 = make_r3_xlsx(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row><c><v>10</v></c><c><v>20</v></c><c><v>30</v></c></row><row><c><v>40</v></c></row></sheetData></worksheet>",
  )
  let s2 = @xlsx.XlsxSession::open_bytes(zip2)
  s2.clear_cell("Sheet1", "A1")
  s2.clear_cell("Sheet1", "B1")
  let saved2 = s2
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let re2 = @xlsx.XlsxSession::open_bytes(saved2)
  assert_eq(re2.get_cell("Sheet1", "A1").value, @store.CellValue::Empty)
  assert_eq(re2.get_cell("Sheet1", "B1").value, @store.CellValue::Empty)
  assert_eq(re2.get_cell("Sheet1", "C1").value, @store.CellValue::Number(30.0))
  assert_eq(re2.get_cell("Sheet1", "A2").value, @store.CellValue::Number(40.0))

  // 3) Clear A1 while fast-patching B1 = 25 -> A1 Empty, B1 25, C1 30.
  let s3 = @xlsx.XlsxSession::open_bytes(zip2)
  s3.clear_cell("Sheet1", "A1")
  s3.set_cell_number("Sheet1", "B1", 25.0)
  let saved3 = s3
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let re3 = @xlsx.XlsxSession::open_bytes(saved3)
  assert_eq(re3.get_cell("Sheet1", "A1").value, @store.CellValue::Empty)
  assert_eq(re3.get_cell("Sheet1", "B1").value, @store.CellValue::Number(25.0))
  assert_eq(re3.get_cell("Sheet1", "C1").value, @store.CellValue::Number(30.0))
  assert_eq(re3.get_cell("Sheet1", "A2").value, @store.CellValue::Number(40.0))

  // 4) Insert a row before an out-of-order row that omits `r` -> explicit `r` injected safely.
  let zip4 = make_r3_xlsx(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"5\"><c r=\"A5\"><v>50</v></c></row><row><c><v>60</v></c></row></sheetData></worksheet>",
  )
  let s4 = @xlsx.XlsxSession::open_bytes(zip4)
  s4.set_cell_number("Sheet1", "A2", 20.0)
  let saved4 = s4
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let re4 = @xlsx.XlsxSession::open_bytes(saved4)
  assert_eq(re4.get_cell("Sheet1", "A2").value, @store.CellValue::Number(20.0))
  assert_eq(re4.get_cell("Sheet1", "A5").value, @store.CellValue::Number(50.0))
  assert_eq(re4.get_cell("Sheet1", "A6").value, @store.CellValue::Number(60.0))
}

///|
test "R3 P0-03: insertion-parent namespace resolution handles shadowed default xmlns across rows, cells, and sst" {
  // 1) Exact counterexample: <x:row xmlns:x='...spreadsheetml...' xmlns='urn:custom' r='1'>
  let zip1 = make_r3_xlsx(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><x:row xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns=\"urn:custom\" r=\"1\"><x:c r=\"A1\"><x:v>10</x:v></x:c></x:row></sheetData></worksheet>",
  )
  let s1 = @xlsx.XlsxSession::open_bytes(zip1)
  s1.set_cell_number("Sheet1", "B1", 77.0)
  let saved1 = s1
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved1, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml1.contains("<x:c r=\"B1\"><x:v>77</x:v></x:c>"))
  let re1 = @xlsx.XlsxSession::open_bytes(saved1)
  assert_eq(re1.get_cell("Sheet1", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(re1.get_cell("Sheet1", "B1").value, @store.CellValue::Number(77.0))

  // 2) Foreign shadowed <row xmlns='urn:custom'> with NO SpreadsheetML prefix is untouched and new row resolves cleanly.
  let zip2 = make_r3_xlsx(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" xmlns=\"urn:custom\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>",
  )
  let s2 = @xlsx.XlsxSession::open_bytes(zip2)
  s2.set_cell_number("Sheet1", "B1", 77.0)
  let saved2 = s2
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let re2 = @xlsx.XlsxSession::open_bytes(saved2)
  assert_eq(re2.get_cell("Sheet1", "B1").value, @store.CellValue::Number(77.0))

  // 3) Empty shadowed <x:row/> and empty shadowed <x:sheetData/> expansions.
  let zip3 = make_r3_xlsx(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><x:row xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns=\"urn:custom\" r=\"1\"/></sheetData></worksheet>",
  )
  let s3 = @xlsx.XlsxSession::open_bytes(zip3)
  s3.set_cell_number("Sheet1", "C1", 33.0)
  let saved3 = s3
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml3 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved3, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml3.contains("<x:c r=\"C1\"><x:v>33</x:v></x:c>"))
  let re3 = @xlsx.XlsxSession::open_bytes(saved3)
  assert_eq(re3.get_cell("Sheet1", "C1").value, @store.CellValue::Number(33.0))

  let zip4 = make_r3_xlsx(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:sheetData xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns=\"urn:custom\"/></worksheet>",
  )
  let s4 = @xlsx.XlsxSession::open_bytes(zip4)
  s4.set_cell_number("Sheet1", "A1", 11.0)
  let saved4 = s4
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml4 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved4, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(
    xml4.contains("<x:row r=\"1\"><x:c r=\"A1\"><x:v>11</x:v></x:c></x:row>"),
  )
  let re4 = @xlsx.XlsxSession::open_bytes(saved4)
  assert_eq(re4.get_cell("Sheet1", "A1").value, @store.CellValue::Number(11.0))

  // 4) Shadowed <x:sst xmlns:x='...spreadsheetml...' xmlns='urn:custom'>.
  let zip5 = make_r3_xlsx(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>",
    sst_xml=Some(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?><x:sst xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns=\"urn:custom\" count=\"0\" uniqueCount=\"0\"/>",
    ),
  )
  let s5 = @xlsx.XlsxSession::open_bytes(zip5)
  s5.set_cell_string("Sheet1", "A1", "NamespacedSST")
  let saved5 = s5
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sst5 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved5, "xl/sharedStrings.xml"),
  ).source()
  assert_true(sst5.contains("<x:si><x:t>NamespacedSST</x:t></x:si>"))
  let re5 = @xlsx.XlsxSession::open_bytes(saved5)
  assert_eq(
    re5.get_cell("Sheet1", "A1").value,
    @store.CellValue::Text("NamespacedSST"),
  )
}

///|
test "R3 P0-04: _x0041\\rB and hello_x001A\\rWorld round-trip through XlsxSession save and reopen" {
  let (zip, _, _, _) = make_fixture_xlsx()
  let session = @xlsx.XlsxSession::open_bytes(zip)
  session.set_cell_string("Sheet1", "E1", "_x0041\rB")
  session.set_cell_string("Sheet1", "E2", "hello_x001A\rWorld")
  let saved = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sst_xml = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_xml.contains("<si><t>_x005F_x0041_x000D_B</t></si>"))
  assert_true(sst_xml.contains("<si><t>hello_x005F_x001A_x000D_World</t></si>"))
  let reopened = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(
    reopened.get_cell("Sheet1", "E1").value,
    @store.CellValue::Text("_x0041\rB"),
  )
  assert_eq(
    reopened.get_cell("Sheet1", "E2").value,
    @store.CellValue::Text("hello_x001A\rWorld"),
  )
}

///|
test "R3 P0-02: save-time SST planning leaks zero drafts, deduplicates identical strings, and skips untouched SST" {
  let (zip, orig_sst_bytes, _, _) = make_fixture_xlsx()
  let session = @xlsx.XlsxSession::open_bytes(zip)
  for i in 0..<500 {
    session.set_cell_string("Sheet1", "A1", "private-draft-\{i}")
  }
  session.set_cell_string("Sheet1", "A1", "public-final")
  let saved_final = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sst_final = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_final, "xl/sharedStrings.xml"),
  ).source()
  assert_false(sst_final.contains("private-draft-"))
  assert_true(sst_final.contains("<si><t>public-final</t></si>"))
  assert_true(sst_final.contains("uniqueCount=\"2\""))
  assert_true(sst_final.contains("count=\"2\""))
  let re_final = @xlsx.XlsxSession::open_bytes(saved_final)
  assert_eq(
    re_final.get_cell("Sheet1", "A1").value,
    @store.CellValue::Text("public-final"),
  )

  // Undo once back to private-draft-499 -> emits ONLY private-draft-499.
  assert_true(session.undo())
  let saved_undo = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sst_undo = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_undo, "xl/sharedStrings.xml"),
  ).source()
  assert_false(sst_undo.contains("public-final"))
  assert_false(sst_undo.contains("private-draft-498"))
  assert_true(sst_undo.contains("<si><t>private-draft-499</t></si>"))
  let re_undo = @xlsx.XlsxSession::open_bytes(saved_undo)
  assert_eq(
    re_undo.get_cell("Sheet1", "A1").value,
    @store.CellValue::Text("private-draft-499"),
  )

  // Overwriting string draft with a number skips rewriting sharedStrings.xml completely.
  let s_num = @xlsx.XlsxSession::open_bytes(zip)
  s_num.set_cell_string("Sheet1", "E1", "never-persisted-secret")
  s_num.set_cell_number("Sheet1", "E1", 123.0)
  let saved_num = s_num
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s_num.last_save_metrics().unwrap().serialized_xml_parts, 1)
  assert_eq(read_zip_entry(saved_num, "xl/sharedStrings.xml"), orig_sst_bytes)

  // Editing two cells to the SAME new string deduplicates into 1 <si> entry.
  let s_dedup = @xlsx.XlsxSession::open_bytes(zip)
  s_dedup.set_cell_string("Sheet1", "E1", "SharedNew")
  s_dedup.set_cell_string("Sheet1", "E2", "SharedNew")
  let saved_dedup = s_dedup
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sst_dedup = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_dedup, "xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_dedup.contains("uniqueCount=\"2\""))
  assert_true(sst_dedup.contains("count=\"4\""))
  let first_pos = sst_dedup.find("SharedNew").unwrap()
  assert_eq(sst_dedup[first_pos + 9:].find("SharedNew"), None)
  let re_dedup = @xlsx.XlsxSession::open_bytes(saved_dedup)
  assert_eq(
    re_dedup.get_cell("Sheet1", "E1").value,
    @store.CellValue::Text("SharedNew"),
  )
  assert_eq(
    re_dedup.get_cell("Sheet1", "E2").value,
    @store.CellValue::Text("SharedNew"),
  )
  assert_eq(
    re_dedup.get_cell("Sheet1", "E1").shared_string_index,
    re_dedup.get_cell("Sheet1", "E2").shared_string_index,
  )
}

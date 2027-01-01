///|
/// Codex Round 4 XLSX counterexample regression tests for `wasmoffice/sdk/xlsx`.

///|
fn count_sdk_occurrences(haystack : String, needle : String) -> Int32 {
  let mut count = 0
  let mut pos = 0
  while pos <= haystack.length() - needle.length() {
    match haystack[pos:].find(needle) {
      Some(rel) => {
        count += 1
        pos = pos + rel + needle.length()
      }
      None => break
    }
  }
  count
}

///|
test "R4 P1-01: XlsxSession decrements count, reuses existing plain <si>, and skips SST on numeric edit" {
  let (zip, orig_sst_bytes, _, _) = make_fixture_xlsx()

  // Counterexample 1: changing Sheet1!A1 (one of two SharedLabel refs) to 55.0 sets count="1" uniqueCount="1".
  let s_dec = @xlsx.XlsxSession::open_bytes(zip)
  s_dec.set_cell_number("Sheet1", "A1", 55.0)
  let saved_dec = s_dec
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s_dec.last_save_metrics().unwrap().serialized_xml_parts, 2)
  let sst_dec = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_dec, "xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_dec.contains("count=\"1\""))
  assert_true(sst_dec.contains("uniqueCount=\"1\""))
  assert_eq(count_sdk_occurrences(sst_dec, "<si>"), 1)

  // Counterexample 2: writing "SharedLabel" to numeric cell B1 reuses index 0 and sets count="3" uniqueCount="1".
  let s_reuse = @xlsx.XlsxSession::open_bytes(zip)
  s_reuse.set_cell_string("Sheet1", "B1", "SharedLabel")
  let saved_reuse = s_reuse
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sst_reuse = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_reuse, "xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_reuse.contains("count=\"3\""))
  assert_true(sst_reuse.contains("uniqueCount=\"1\""))
  assert_eq(count_sdk_occurrences(sst_reuse, "SharedLabel"), 1)
  let re_reuse = @xlsx.XlsxSession::open_bytes(saved_reuse)
  assert_eq(re_reuse.get_cell("Sheet1", "B1").shared_string_index, Some(0))
  assert_eq(
    re_reuse.get_cell("Sheet1", "B1").value,
    @store.CellValue::Text("SharedLabel"),
  )

  // Numeric-only edit on unreferenced cell B1 preserves sharedStrings.xml passthrough.
  let s_num = @xlsx.XlsxSession::open_bytes(zip)
  s_num.set_cell_number("Sheet1", "B1", 99.0)
  let saved_num = s_num
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s_num.last_save_metrics().unwrap().serialized_xml_parts, 1)
  assert_eq(read_zip_entry(saved_num, "xl/sharedStrings.xml"), orig_sst_bytes)
}

///|
test "R4 P1-01: rich-text and phonetic <si> entries are not reused as plain text via XlsxSession" {
  let sst = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"2\" uniqueCount=\"2\"><si><r><rPr><b/></rPr><t>Bold</t></r></si><si><t>Kana</t><rPh sb=\"0\" eb=\"4\"><t>kana</t></rPh><phoneticPr fontId=\"1\"/></si></sst>"
  let sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"A2\" t=\"s\"><v>1</v></c></row></sheetData></worksheet>"
  let zip = make_r3_xlsx(sheet, sst_xml=Some(sst))
  let s = @xlsx.XlsxSession::open_bytes(zip)
  s.set_cell_string("Sheet1", "B1", "Bold")
  s.set_cell_string("Sheet1", "B2", "Kana")
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sst_out = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_out.contains("count=\"4\""))
  assert_true(sst_out.contains("uniqueCount=\"4\""))
  assert_true(sst_out.contains("<si><t>Bold</t></si>"))
  assert_true(sst_out.contains("<si><t>Kana</t></si>"))
  let re = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Sheet1", "B1").shared_string_index, Some(2))
  assert_eq(re.get_cell("Sheet1", "B2").shared_string_index, Some(3))
}

///|
test "R4 P0-02: inserting cells and shared strings stays before extLst and mc:AlternateContent extLst" {
  // Counterexample 3: inserting B1 / E1 into <row> with <extLst>, empty <row> with <extLst>, and mc:AlternateContent extLst.
  let sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><extLst><ext uri=\"{R1}\"><a/></ext></extLst></row><row r=\"2\"><extLst><ext uri=\"{R2}\"><b/></ext></extLst></row><row r=\"3\"><c r=\"A3\"><v>30</v></c><mc:AlternateContent><mc:Choice Requires=\"mc\"><extLst><ext uri=\"{R3}\"><c/></ext></extLst></mc:Choice></mc:AlternateContent></row></sheetData></worksheet>"
  let sst = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"1\" uniqueCount=\"1\"><si><t>Seed</t></si><extLst><ext uri=\"{SST}\"><s/></ext></extLst></sst>"
  let zip = make_r3_xlsx(sheet, sst_xml=Some(sst))
  let s = @xlsx.XlsxSession::open_bytes(zip)
  s.set_cell_number("Sheet1", "B1", 20.0)
  s.set_cell_number("Sheet1", "E1", 50.0)
  s.set_cell_number("Sheet1", "A2", 25.0)
  s.set_cell_string("Sheet1", "B3", "Appended")
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let out_sheet = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(
    out_sheet.contains(
      "<c r=\"A1\"><v>10</v></c><c r=\"B1\"><v>20</v></c><c r=\"E1\"><v>50</v></c><extLst><ext uri=\"{R1}\"><a/></ext></extLst>",
    ),
  )
  assert_true(
    out_sheet.contains(
      "<row r=\"2\"><c r=\"A2\"><v>25</v></c><extLst><ext uri=\"{R2}\"><b/></ext></extLst></row>",
    ),
  )
  assert_true(
    out_sheet.contains(
      "<c r=\"A3\"><v>30</v></c><c r=\"B3\" t=\"s\"><v>1</v></c><mc:AlternateContent>",
    ),
  )
  let out_sst = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/sharedStrings.xml"),
  ).source()
  assert_true(
    out_sst.contains(
      "<si><t>Seed</t></si><si><t>Appended</t></si><extLst><ext uri=\"{SST}\"><s/></ext></extLst>",
    ),
  )
  let re = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Sheet1", "B1").value, @store.CellValue::Number(20.0))
  assert_eq(re.get_cell("Sheet1", "E1").value, @store.CellValue::Number(50.0))
  assert_eq(re.get_cell("Sheet1", "A2").value, @store.CellValue::Number(25.0))
  assert_eq(
    re.get_cell("Sheet1", "B3").value,
    @store.CellValue::Text("Appended"),
  )
}

///|
test "R4 O(Delta): clearing 40 consecutive omitted-r cells preserves AO1 and AP1" {
  let cells_xml = StringBuilder()
  for i in 1..<=42 {
    cells_xml.write_string("<c><v>\{i}</v></c>")
  }
  let sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\">\{cells_xml.to_string()}</row></sheetData></worksheet>"
  let zip = make_r3_xlsx(sheet)
  let s = @xlsx.XlsxSession::open_bytes(zip)
  for col in 1..<=40 {
    let ref_a1 = @store.CellCoord::new(row=1, col~).to_a1()
    s.clear_cell("Sheet1", ref_a1)
  }
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let out_sheet = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(out_sheet.contains("<c r=\"AO1\"><v>41</v></c>"))
  let re = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Sheet1", "A1").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Sheet1", "AN1").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Sheet1", "AO1").value, @store.CellValue::Number(41.0))
  assert_eq(re.get_cell("Sheet1", "AP1").value, @store.CellValue::Number(42.0))
}

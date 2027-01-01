///|
/// Codex Round 4 XLSX regression tests for `wasmoffice/spreadsheet/xlsx`.

///|
fn make_r4_xlsx_bytes(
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
    ("[Content_Types].xml", utf8(ct)),
    ("_rels/.rels", utf8(root_rels)),
    ("xl/workbook.xml", utf8(wb)),
    ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
    ("xl/worksheets/sheet1.xml", utf8(sheet1_xml)),
  ]
  if sst_xml is Some(sst) {
    entries.push(("xl/sharedStrings.xml", utf8(sst)))
  }
  build_zip_bytes(entries)
}

///|
fn count_occurrences(haystack : String, needle : String) -> Int32 {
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
test "R4 P1-01: decrementing SST ref updates count, reusing plain <si> avoids duplicates, numeric edit skips SST" {
  let entries = make_multi_sheet_xlsx_entries()
  let raw_sst = entries[4].1
  let zip = build_zip_bytes(entries)
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let s0 = c.initial_state()
  let (loaded1, newly_sst) = c.load_sheet(s0.sheet_at(0))
  let mut wb = s0.with_loaded_shared_strings(newly_sst.unwrap())
  wb = wb.with_sheet_at(0, loaded1)

  // 1) Numeric-to-numeric edit (C1: 10 -> 42) skips rewriting sharedStrings.xml.
  let c1 = @store.CellCoord::parse_a1("C1")
  let wb_num = wb.with_sheet_at(
    0,
    loaded1.with_cell(
      @store.CellRecord::new(
        coord=c1,
        value=@store.CellValue::Number(42.0),
        dirty=true,
      ),
      dirty=true,
    ),
  )
  let (saved_num, m_num) = c.save(wb_num)
  assert_eq(m_num.serialized_xml_parts, 1)
  assert_eq(
    @opc.OpcPackage::open_bytes(saved_num).read_part("xl/sharedStrings.xml"),
    raw_sst,
  )

  // 2) Changing Sheet1!A1 from SharedLabel to 55.0 decrements count="2" -> count="1" while keeping uniqueCount="1".
  let a1 = @store.CellCoord::parse_a1("A1")
  let wb_dec = wb.with_sheet_at(
    0,
    loaded1.with_cell(
      @store.CellRecord::new(
        coord=a1,
        value=@store.CellValue::Number(55.0),
        style_index=Some(1),
        dirty=true,
      ),
      dirty=true,
    ),
  )
  let (saved_dec, m_dec) = c.save(wb_dec)
  assert_eq(m_dec.serialized_xml_parts, 2)
  let sst_dec = @xml.XmlDocument::parse_bytes(
    @opc.OpcPackage::open_bytes(saved_dec).read_part("xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_dec.contains("count=\"1\""))
  assert_true(sst_dec.contains("uniqueCount=\"1\""))
  assert_eq(count_occurrences(sst_dec, "<si>"), 1)

  // 3) Writing "SharedLabel" to numeric cell B1 reuses index 0 and bumps count="2" -> count="3".
  let b1 = @store.CellCoord::parse_a1("B1")
  let wb_reuse = wb.with_sheet_at(
    0,
    loaded1.with_cell(
      @store.CellRecord::new(
        coord=b1,
        value=@store.CellValue::Text("SharedLabel"),
        dirty=true,
      ),
      dirty=true,
    ),
  )
  let (saved_reuse, m_reuse) = c.save(wb_reuse)
  assert_eq(m_reuse.serialized_xml_parts, 2)
  let sst_reuse = @xml.XmlDocument::parse_bytes(
    @opc.OpcPackage::open_bytes(saved_reuse).read_part("xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_reuse.contains("count=\"3\""))
  assert_true(sst_reuse.contains("uniqueCount=\"1\""))
  assert_eq(count_occurrences(sst_reuse, "SharedLabel"), 1)
  let re_reuse = @xlsx.XlsxContainer::open_bytes(saved_reuse)
  let (re_s1, _) = re_reuse.load_sheet(re_reuse.initial_state().sheet_at(0))
  assert_eq(re_s1.cell(b1).unwrap().shared_string_index, Some(0))

  // 4) When <sst> has no count attribute, decrementing an SST ref skips rewriting sharedStrings.xml.
  let sst_no_count = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" uniqueCount=\"1\"><si><t>Only</t></si></sst>"
  let sheet_no_count = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row></sheetData></worksheet>"
  let zip_nc = make_r4_xlsx_bytes(sheet_no_count, sst_xml=Some(sst_no_count))
  let c_nc = @xlsx.XlsxContainer::open_bytes(zip_nc)
  let (s1_nc, sst_entries_nc) = c_nc.load_sheet(
    c_nc.initial_state().sheet_at(0),
  )
  let wb_nc = c_nc
    .initial_state()
    .with_loaded_shared_strings(sst_entries_nc.unwrap())
    .with_sheet_at(
      0,
      s1_nc.with_cell(
        @store.CellRecord::new(
          coord=a1,
          value=@store.CellValue::Number(55.0),
          dirty=true,
        ),
        dirty=true,
      ),
    )
  let (saved_nc, m_nc) = c_nc.save(wb_nc)
  assert_eq(m_nc.serialized_xml_parts, 1)
  assert_eq(
    @opc.OpcPackage::open_bytes(saved_nc).read_part("xl/sharedStrings.xml"),
    utf8(sst_no_count),
  )
}

///|
test "R4 P1-01: rich-text, phonetic, extLst, and annotated <si> entries are never reused as plain text" {
  let sst = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:x=\"urn:vendor\" count=\"5\" uniqueCount=\"5\"><si><r><rPr><b/></rPr><t>Bold</t></r></si><si><t>Kana</t><rPh sb=\"0\" eb=\"4\"><t>kana</t></rPh><phoneticPr fontId=\"1\"/></si><si><t>WithExt</t><extLst><ext uri=\"{SI-EXT}\"><flag/></ext></extLst></si><si><t x:tag=\"1\">VendorAttr</t></si><si><t xml:space=\"preserve\">  Spaced  </t></si></sst>"
  let sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"A2\" t=\"s\"><v>1</v></c><c r=\"A3\" t=\"s\"><v>2</v></c><c r=\"A4\" t=\"s\"><v>3</v></c><c r=\"A5\" t=\"s\"><v>4</v></c></row></sheetData></worksheet>"
  let zip = make_r4_xlsx_bytes(sheet, sst_xml=Some(sst))
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let (loaded, newly_sst) = c.load_sheet(c.initial_state().sheet_at(0))
  let mut s1 = loaded
  let writes : Array[(String, String)] = [
    ("B1", "Bold"),
    ("B2", "Kana"),
    ("B3", "WithExt"),
    ("B4", "VendorAttr"),
    ("B5", "  Spaced  "),
  ]
  for item in writes {
    s1 = s1.with_cell(
      @store.CellRecord::new(
        coord=@store.CellCoord::parse_a1(item.0),
        value=@store.CellValue::Text(item.1),
        dirty=true,
      ),
      dirty=true,
    )
  }
  let wb = c
    .initial_state()
    .with_loaded_shared_strings(newly_sst.unwrap())
    .with_sheet_at(0, s1)
  let (saved, _) = c.save(wb)
  let sst_out = @xml.XmlDocument::parse_bytes(
    @opc.OpcPackage::open_bytes(saved).read_part("xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_out.contains("count=\"10\""))
  assert_true(sst_out.contains("uniqueCount=\"9\""))
  assert_true(sst_out.contains("<si><r><rPr><b/></rPr><t>Bold</t></r></si>"))
  assert_true(sst_out.contains("<si><t>Bold</t></si>"))
  assert_true(sst_out.contains("<si><t>Kana</t></si>"))
  assert_true(sst_out.contains("<si><t>WithExt</t></si>"))
  assert_true(sst_out.contains("<si><t>VendorAttr</t></si>"))
  assert_eq(count_occurrences(sst_out, "  Spaced  "), 1)
  let re = @xlsx.XlsxContainer::open_bytes(saved)
  let (re_s1, _) = re.load_sheet(re.initial_state().sheet_at(0))
  assert_eq(
    re_s1.cell(@store.CellCoord::parse_a1("B1")).unwrap().shared_string_index,
    Some(5),
  )
  assert_eq(
    re_s1.cell(@store.CellCoord::parse_a1("B2")).unwrap().shared_string_index,
    Some(6),
  )
  assert_eq(
    re_s1.cell(@store.CellCoord::parse_a1("B3")).unwrap().shared_string_index,
    Some(7),
  )
  assert_eq(
    re_s1.cell(@store.CellCoord::parse_a1("B4")).unwrap().shared_string_index,
    Some(8),
  )
  assert_eq(
    re_s1.cell(@store.CellCoord::parse_a1("B5")).unwrap().shared_string_index,
    Some(4),
  )
}

///|
test "R4 self-review: unpreserved whitespace <si> is never reused and AlternateContent Choice extLst stays last" {
  // 1) Whitespace-sensitive <si> entries missing xml:space="preserve" (or set to "default")
  // must not be indexed for reuse, so newly written values receive preserved <si> entries.
  let sst_ws = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" xmlns:u=\"http://example.com/unsupported\" count=\"2\" uniqueCount=\"2\"><si><t>  hi  </t></si><si><t xml:space=\"default\">  default  </t></si><mc:AlternateContent><mc:Choice Requires=\"u\"><extLst><ext uri=\"{SST-CHOICE-EXT}\"><s/></ext></extLst></mc:Choice><mc:Fallback/></mc:AlternateContent></sst>"
  let sheet_ws = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" xmlns:u=\"http://example.com/unsupported\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"A2\" t=\"s\"><v>1</v></c><mc:AlternateContent><mc:Choice Requires=\"u\"><extLst><ext uri=\"{ROW-CHOICE-EXT}\"><x/></ext></extLst></mc:Choice><mc:Fallback/></mc:AlternateContent></row></sheetData></worksheet>"
  let zip = make_r4_xlsx_bytes(sheet_ws, sst_xml=Some(sst_ws))
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let (loaded, newly_sst) = c.load_sheet(c.initial_state().sheet_at(0))
  let s1 = loaded
    .with_cell(
      @store.CellRecord::new(
        coord=@store.CellCoord::parse_a1("B1"),
        value=@store.CellValue::Text("  hi  "),
        dirty=true,
      ),
      dirty=true,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=@store.CellCoord::parse_a1("B2"),
        value=@store.CellValue::Text("  default  "),
        dirty=true,
      ),
      dirty=true,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=@store.CellCoord::parse_a1("C1"),
        value=@store.CellValue::Number(7.0),
        dirty=true,
      ),
      dirty=true,
    )
  let wb = c
    .initial_state()
    .with_loaded_shared_strings(newly_sst.unwrap())
    .with_sheet_at(0, s1)
  let (saved, _) = c.save(wb)
  let pkg = @opc.OpcPackage::open_bytes(saved)
  let out_sheet = @xml.XmlDocument::parse_bytes(
    pkg.read_part("xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(
    out_sheet.contains(
      "<c r=\"B1\" t=\"s\"><v>2</v></c><c r=\"C1\"><v>7</v></c><mc:AlternateContent>",
    ),
  )
  let out_sst = @xml.XmlDocument::parse_bytes(
    pkg.read_part("xl/sharedStrings.xml"),
  ).source()
  assert_true(out_sst.contains("count=\"4\""))
  assert_true(out_sst.contains("uniqueCount=\"4\""))
  assert_true(
    out_sst.contains(
      "<si><t xml:space=\"preserve\">  hi  </t></si><si><t xml:space=\"preserve\">  default  </t></si><mc:AlternateContent>",
    ),
  )
  let re = @xlsx.XlsxContainer::open_bytes(saved)
  let (re_s1, _) = re.load_sheet(re.initial_state().sheet_at(0))
  assert_eq(
    re_s1.cell(@store.CellCoord::parse_a1("B1")).unwrap().shared_string_index,
    Some(2),
  )
  assert_eq(
    re_s1.cell(@store.CellCoord::parse_a1("B2")).unwrap().shared_string_index,
    Some(3),
  )
}

///|
test "R4 P0-02: row, sheetData, and sst insertions stay before extLst and AlternateContent extLst" {
  // 1) CT_Row with <c r="A1"/><c r="D1"/><extLst>...</extLst> + insert E1
  let s_row_ext = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" xmlns:u=\"http://example.com/unsupported\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"D1\"><v>40</v></c><extLst><ext uri=\"{ROW-EXT}\"><x/></ext></extLst></row><row r=\"2\"><extLst><ext uri=\"{EMPTY-ROW-EXT}\"><y/></ext></extLst></row><row r=\"3\"><c r=\"A3\"><v>30</v></c><mc:AlternateContent><mc:Choice Requires=\"u\"><c r=\"Z3\"/></mc:Choice><mc:Fallback><extLst><ext uri=\"{FB-EXT}\"/></extLst></mc:Fallback></mc:AlternateContent></row><extLst><ext uri=\"{SD-EXT}\"><w/></ext></extLst></sheetData></worksheet>"
  let sst_ext = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"1\" uniqueCount=\"1\"><si><t>Seed</t></si><extLst><ext uri=\"{SST-EXT}\"><s/></ext></extLst></sst>"
  let zip = make_r4_xlsx_bytes(s_row_ext, sst_xml=Some(sst_ext))
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let (loaded, newly_sst) = c.load_sheet(c.initial_state().sheet_at(0))
  assert_true(newly_sst is None)
  let mut s1 = loaded
  s1 = s1.with_cell(
    @store.CellRecord::new(
      coord=@store.CellCoord::parse_a1("E1"),
      value=@store.CellValue::Number(50.0),
      dirty=true,
    ),
    dirty=true,
  )
  s1 = s1.with_cell(
    @store.CellRecord::new(
      coord=@store.CellCoord::parse_a1("A2"),
      value=@store.CellValue::Number(20.0),
      dirty=true,
    ),
    dirty=true,
  )
  s1 = s1.with_cell(
    @store.CellRecord::new(
      coord=@store.CellCoord::parse_a1("B3"),
      value=@store.CellValue::Text("NewItem"),
      dirty=true,
    ),
    dirty=true,
  )
  s1 = s1.with_cell(
    @store.CellRecord::new(
      coord=@store.CellCoord::parse_a1("A4"),
      value=@store.CellValue::Number(99.0),
      dirty=true,
    ),
    dirty=true,
  )
  let wb = c.initial_state().with_sheet_at(0, s1)
  let (saved, _) = c.save(wb)
  let pkg = @opc.OpcPackage::open_bytes(saved)
  let out_sheet = @xml.XmlDocument::parse_bytes(
    pkg.read_part("xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(
    out_sheet.contains(
      "<c r=\"A1\"><v>10</v></c><c r=\"D1\"><v>40</v></c><c r=\"E1\"><v>50</v></c><extLst><ext uri=\"{ROW-EXT}\"><x/></ext></extLst>",
    ),
  )
  assert_true(
    out_sheet.contains(
      "<row r=\"2\"><c r=\"A2\"><v>20</v></c><extLst><ext uri=\"{EMPTY-ROW-EXT}\"><y/></ext></extLst></row>",
    ),
  )
  assert_true(
    out_sheet.contains(
      "<c r=\"A3\"><v>30</v></c><c r=\"B3\" t=\"s\"><v>1</v></c><mc:AlternateContent>",
    ),
  )
  assert_true(
    out_sheet.contains(
      "<row r=\"4\"><c r=\"A4\"><v>99</v></c></row><extLst><ext uri=\"{SD-EXT}\"><w/></ext></extLst>",
    ),
  )
  let out_sst = @xml.XmlDocument::parse_bytes(
    pkg.read_part("xl/sharedStrings.xml"),
  ).source()
  assert_true(
    out_sst.contains(
      "<si><t>Seed</t></si><si><t>NewItem</t></si><extLst><ext uri=\"{SST-EXT}\"><s/></ext></extLst>",
    ),
  )
  assert_true(out_sst.contains("count=\"2\""))
  assert_true(out_sst.contains("uniqueCount=\"2\""))
}

///|
test "R4 O(Delta): deleting 40 consecutive omitted-r cells pins r=AO1 on the 41st cell" {
  let cells_xml = StringBuilder()
  for i in 1..<=42 {
    cells_xml.write_string("<c><v>\{i}</v></c>")
  }
  let sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\">\{cells_xml.to_string()}</row></sheetData></worksheet>"
  let zip = make_r4_xlsx_bytes(sheet)
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let (loaded, _) = c.load_sheet(c.initial_state().sheet_at(0))
  let mut s1 = loaded
  for col in 1..<=40 {
    s1 = s1.with_cell(
      @store.CellRecord::new(
        coord=@store.CellCoord::new(row=1, col~),
        value=@store.CellValue::Empty,
        dirty=true,
      ),
      dirty=true,
    )
  }
  let wb = c.initial_state().with_sheet_at(0, s1)
  let (saved, _) = c.save(wb)
  let out_sheet = @xml.XmlDocument::parse_bytes(
    @opc.OpcPackage::open_bytes(saved).read_part("xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(out_sheet.contains("<c r=\"AO1\"><v>41</v></c>"))
  let re = @xlsx.XlsxContainer::open_bytes(saved)
  let (re_s1, _) = re.load_sheet(re.initial_state().sheet_at(0))
  assert_eq(
    re_s1.cell_value(@store.CellCoord::parse_a1("A1")),
    @store.CellValue::Empty,
  )
  assert_eq(
    re_s1.cell_value(@store.CellCoord::parse_a1("AN1")),
    @store.CellValue::Empty,
  )
  assert_eq(
    re_s1.cell_value(@store.CellCoord::parse_a1("AO1")),
    @store.CellValue::Number(41.0),
  )
  assert_eq(
    re_s1.cell_value(@store.CellCoord::parse_a1("AP1")),
    @store.CellValue::Number(42.0),
  )
}

///|
/// Black-box tests for `wasmoffice/spreadsheet/xlsx`.

///|
fn build_zip_bytes(
  entries : Array[(String, Bytes)],
) -> Bytes raise @base.CoreError {
  @archive.create_zip(entries)
}

///|
fn utf8(s : String) -> Bytes {
  @utf8.encode(s)
}

///|
fn utf16le_bom(s : String) -> Bytes {
  let encoded = @utf16.encode(s, endianness=@utf16.Little)
  let out : Array[Byte] = [0xff, 0xfe]
  for b in encoded {
    out.push(b)
  }
  Bytes::from_array(out)
}

///|
fn utf16be_bom(s : String) -> Bytes {
  let encoded = @utf16.encode(s, endianness=@utf16.Big)
  let out : Array[Byte] = [0xfe, 0xff]
  for b in encoded {
    out.push(b)
  }
  Bytes::from_array(out)
}

///|
fn latin1_bytes(s : String) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<s.length() {
    out.push(s[i].to_int().to_byte())
  }
  Bytes::from_array(out)
}

///|
fn make_multi_sheet_xlsx_entries() -> Array[(String, Bytes)] {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Sheet2\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/><Relationship Id=\"rId4\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
  let sst = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"2\" uniqueCount=\"1\"><si><t>SharedLabel</t></si></sst>"
  let styles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts count=\"1\"><font><sz val=\"11\"/></font></fonts><cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\"/><xf numFmtId=\"0\" fontId=\"0\"><protection locked=\"0\"/></xf></cellXfs></styleSheet>"
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:C3\"/><sheetData><row r=\"1\"><c r=\"A1\" s=\"1\" t=\"s\"><v>0</v></c><c r=\"C1\"><v>10</v></c></row><row r=\"2\"><c r=\"C2\"><v>20</v></c></row><row r=\"3\"><c r=\"C3\"><f>C1+C2</f><v>30</v></c></row></sheetData><extLst><ext uri=\"{DEMO-EXT}\"><custom/></ext></extLst></worksheet>"
  let sheet2 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A1\"/><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row></sheetData></worksheet>"
  [
    ("[Content_Types].xml", utf8(ct)),
    ("_rels/.rels", utf8(root_rels)),
    ("xl/workbook.xml", utf8(wb)),
    ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
    ("xl/sharedStrings.xml", utf8(sst)),
    ("xl/styles.xml", utf8(styles)),
    ("xl/worksheets/sheet1.xml", utf8(sheet1)),
    ("xl/worksheets/sheet2.xml", utf8(sheet2)),
  ]
}

///|
test "lazy open parses only workbook index and surgical save keeps untouched parts byte-equal" {
  let entries = make_multi_sheet_xlsx_entries()
  let raw_sheet2 = entries[7].1
  let raw_styles = entries[5].1
  let raw_sst = entries[4].1
  let zip = build_zip_bytes(entries)
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let parsed_at_open = c.parsed_xml_parts()
  assert_false(parsed_at_open.contains("xl/worksheets/sheet1.xml"))
  assert_false(parsed_at_open.contains("xl/worksheets/sheet2.xml"))
  assert_false(parsed_at_open.contains("xl/sharedStrings.xml"))
  assert_false(parsed_at_open.contains("xl/styles.xml"))
  let s0 = c.initial_state()
  let (loaded1, newly_sst) = c.load_sheet(s0.sheet_at(0))
  assert_true(newly_sst is Some(_))
  assert_false(c.parsed_xml_parts().contains("xl/worksheets/sheet2.xml"))
  assert_false(c.parsed_xml_parts().contains("xl/styles.xml"))
  let mut wb = s0.with_loaded_shared_strings(newly_sst.unwrap())
  wb = wb.with_sheet_at(0, loaded1)
  // Number-only edit must NOT rewrite sharedStrings.xml or sheet2.xml or styles.xml.
  let b2 = @store.CellCoord::parse_a1("B2")
  let wb_num = wb.with_sheet_at(
    0,
    loaded1.with_cell(
      @store.CellRecord::new(
        coord=b2,
        value=@store.CellValue::Number(12.5),
        dirty=true,
      ),
      dirty=true,
    ),
  )
  let (saved_num, m_num) = c.save(wb_num)
  assert_eq(m_num.serialized_xml_parts, 1)
  let reopened_num = @opc.OpcPackage::open_bytes(saved_num)
  assert_eq(reopened_num.read_part("xl/sharedStrings.xml"), raw_sst)
  assert_eq(reopened_num.read_part("xl/worksheets/sheet2.xml"), raw_sheet2)
  assert_eq(reopened_num.read_part("xl/styles.xml"), raw_styles)
  // String edit plans a fresh <si> at save time without mutating <si>[0], preserves style s="1", formula, and extLst.
  let a1 = @store.CellCoord::parse_a1("A1")
  let wb_str = wb.with_sheet_at(
    0,
    loaded1.with_cell(
      @store.CellRecord::new(
        coord=a1,
        value=@store.CellValue::Text("  Updated & <Label>  "),
        style_index=Some(1),
        dirty=true,
      ),
      dirty=true,
    ),
  )
  let (saved_str, m_str) = c.save(wb_str)
  assert_eq(m_str.serialized_xml_parts, 2)
  let reopened_str = @opc.OpcPackage::open_bytes(saved_str)
  assert_eq(reopened_str.read_part("xl/worksheets/sheet2.xml"), raw_sheet2)
  assert_eq(reopened_str.read_part("xl/styles.xml"), raw_styles)
  let s1_xml = @xml.XmlDocument::parse_bytes(
    reopened_str.read_part("xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(s1_xml.contains("<c r=\"A1\" s=\"1\" t=\"s\"><v>1</v></c>"))
  assert_true(s1_xml.contains("<f>C1+C2</f><v>30</v>"))
  assert_true(
    s1_xml.contains("<extLst><ext uri=\"{DEMO-EXT}\"><custom/></ext></extLst>"),
  )
  let sst_xml = @xml.XmlDocument::parse_bytes(
    reopened_str.read_part("xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_xml.contains("<si><t>SharedLabel</t></si>"))
  assert_true(
    sst_xml.contains(
      "<t xml:space=\"preserve\">  Updated &amp; &lt;Label&gt;  </t>",
    ),
  )
  assert_true(sst_xml.contains("uniqueCount=\"2\""))
  assert_true(sst_xml.contains("count=\"2\""))
  // Clean save (no dirty sheets, no appended shared strings) serializes 0 XML parts.
  let (_, m_clean) = c.save(wb)
  assert_eq(m_clean.serialized_xml_parts, 0)
}

///|
test "Strict OOXML, MCE AlternateContent, inlineStr, and MustUnderstand rejection" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://purl.oclc.org/ooxml/spreadsheetml/main\" xmlns:r=\"http://purl.oclc.org/ooxml/officeDocument/relationships\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" xmlns:x15=\"http://example.com/future\" mc:Ignorable=\"x15\"><sheets><mc:AlternateContent><mc:Choice Requires=\"x15\"><sheet name=\"Ignored\" sheetId=\"9\" r:id=\"rId1\"/></mc:Choice><mc:Fallback><sheet name=\"StrictSheet\" sheetId=\"1\" r:id=\"rId1\"/></mc:Fallback></mc:AlternateContent></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://purl.oclc.org/ooxml/officeDocument/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>"
  let s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><x:worksheet xmlns:x=\"http://purl.oclc.org/ooxml/spreadsheetml/main\"><x:dimension ref=\"A1:A1\"/><x:sheetData><x:row r=\"1\"><x:c r=\"A1\" t=\"inlineStr\"><x:is><x:t>Hello</x:t></x:is></x:c></x:row></x:sheetData></x:worksheet>"
  let zip = build_zip_bytes([
    ("[Content_Types].xml", utf8(ct)),
    ("_rels/.rels", utf8(root_rels)),
    ("xl/workbook.xml", utf8(wb)),
    ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
    ("xl/worksheets/sheet1.xml", utf8(s1)),
  ])
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  assert_false(c.has_shared_strings_part())
  assert_eq(c.initial_state().sheet_names(), ["StrictSheet"])
  let (loaded, _) = c.load_sheet(c.initial_state().sheet_at(0))
  assert_eq(
    loaded.cell_value(@store.CellCoord::parse_a1("A1")),
    @store.CellValue::Text("Hello"),
  )
  let b2 = @store.CellCoord::parse_a1("B2")
  let wb2 = c
    .initial_state()
    .with_sheet_at(
      0,
      loaded.with_cell(
        @store.CellRecord::new(
          coord=b2,
          value=@store.CellValue::Text("Inline"),
          dirty=true,
        ),
        dirty=true,
      ),
    )
  let (saved, _) = c.save(wb2)
  let re = @xlsx.XlsxContainer::open_bytes(saved)
  let (re_s1, _) = re.load_sheet(re.initial_state().sheet_at(0))
  assert_eq(re_s1.cell_value(b2), @store.CellValue::Text("Inline"))
  // Unsupported mc:MustUnderstand must reject.
  let bad_s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" xmlns:u=\"http://example.com/unsupported\" mc:MustUnderstand=\"u\"><sheetData/></worksheet>"
  let bad_zip = build_zip_bytes([
    ("[Content_Types].xml", utf8(ct)),
    ("_rels/.rels", utf8(root_rels)),
    ("xl/workbook.xml", utf8(wb)),
    ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
    ("xl/worksheets/sheet1.xml", utf8(bad_s1)),
  ])
  let bad_c = @xlsx.XlsxContainer::open_bytes(bad_zip)
  match
    (Ok(bad_c.load_sheet(bad_c.initial_state().sheet_at(0))) catch {
      e => Err(e)
    }) {
    Err(@base.UnsupportedConstruct(..)) => ()
    _ => fail("expected UnsupportedConstruct for unsupported mc:MustUnderstand")
  }
}

///|
test "XML encodings (UTF-16LE, UTF-16BE, ISO-8859-1), long ZIP comment, ZIP64, and dir entry" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet3.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"S1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"S2\" sheetId=\"2\" r:id=\"rId2\"/><sheet name=\"S3\" sheetId=\"3\" r:id=\"rId3\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet3.xml\"/></Relationships>"
  let s1_u16le = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>Café</t></is></c></row></sheetData></worksheet>"
  let s2_u16be = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>日本語</t></is></c></row></sheetData></worksheet>"
  let s3_latin1 = "<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>naïve</t></is></c></row></sheetData></worksheet>"
  let long_comment = String::make(5000, 'c')
  let zip = @archive.create_zip(
    [
      ("xl/", b""),
      ("[Content_Types].xml", utf8(ct)),
      ("_rels/.rels", utf8(root_rels)),
      ("xl/workbook.xml", utf8(wb)),
      ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
      ("xl/worksheets/sheet1.xml", utf16le_bom(s1_u16le)),
      ("xl/worksheets/sheet2.xml", utf16be_bom(s2_u16be)),
      ("xl/worksheets/sheet3.xml", latin1_bytes(s3_latin1)),
    ],
    comment=long_comment,
    force_zip64=true,
  )
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let a1 = @store.CellCoord::parse_a1("A1")
  let (ls1, _) = c.load_sheet(c.initial_state().sheet_at(0))
  let (ls2, _) = c.load_sheet(c.initial_state().sheet_at(1))
  let (ls3, _) = c.load_sheet(c.initial_state().sheet_at(2))
  assert_eq(ls1.cell_value(a1), @store.CellValue::Text("Café"))
  assert_eq(ls2.cell_value(a1), @store.CellValue::Text("日本語"))
  assert_eq(ls3.cell_value(a1), @store.CellValue::Text("naïve"))
  // Overlapping ZIP local header offset must be rejected.
  let overlap_bytes = {
    let raw = build_zip_bytes([
      ("[Content_Types].xml", utf8("<a></a>")),
      ("b.xml", utf8("<b></b>")),
    ])
    let arr = raw.to_array()
    // Patch second central directory header's local header offset (bytes 42..46) to 0.
    let len = arr.length()
    for i = 0; i + 46 <= len; i = i + 1 {
      if arr[i] == 0x50 &&
        arr[i + 1] == 0x4b &&
        arr[i + 2] == 0x01 &&
        arr[i + 3] == 0x02 {
        // Skip first CD entry; patch the second one.
        let mut second = -1
        for j = i + 46; j + 46 <= len; j = j + 1 {
          if arr[j] == 0x50 &&
            arr[j + 1] == 0x4b &&
            arr[j + 2] == 0x01 &&
            arr[j + 3] == 0x02 {
            second = j
            break
          }
        }
        if second >= 0 {
          arr[second + 42] = 0x00
          arr[second + 43] = 0x00
          arr[second + 44] = 0x00
          arr[second + 45] = 0x00
        }
        break
      }
    }
    Bytes::from_array(arr)
  }
  assert_true(
    (Some(@xlsx.XlsxContainer::open_bytes(overlap_bytes)) catch { _ => None })
    is None,
  )
  // Editing UTF-16LE sheet rewrites declaration encoding to UTF-8 and reopens cleanly.
  let wb_edit = c
    .initial_state()
    .with_sheet_at(
      0,
      ls1.with_cell(
        @store.CellRecord::new(
          coord=a1,
          value=@store.CellValue::Text("Updated Café"),
          dirty=true,
        ),
        dirty=true,
      ),
    )
  let (saved, _) = c.save(wb_edit)
  let re = @xlsx.XlsxContainer::open_bytes(saved)
  let (re_s1, _) = re.load_sheet(re.initial_state().sheet_at(0))
  assert_eq(re_s1.cell_value(a1), @store.CellValue::Text("Updated Café"))
}

///|
test "chartsheet skipped and preserved, t=\"d\" date read, extra <c> attrs preserved, and -0.0 normalized" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/chartsheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.chartsheet+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Chart1\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chartsheet\" Target=\"chartsheets/sheet1.xml\"/></Relationships>"
  let chartsheet = utf8(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><chartsheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"/>",
  )
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:xr=\"http://schemas.microsoft.com/office/spreadsheetml/2014/revision\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"d\"><v>2026-01-01</v></c><c r=\"B1\" s=\"1\" cm=\"2\" xr:uid=\"{U1}\"><v>5</v></c></row></sheetData></worksheet>"
  let zip = build_zip_bytes([
    ("[Content_Types].xml", utf8(ct)),
    ("_rels/.rels", utf8(root_rels)),
    ("xl/workbook.xml", utf8(wb)),
    ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
    ("xl/worksheets/sheet1.xml", utf8(sheet1)),
    ("xl/chartsheets/sheet1.xml", chartsheet),
  ])
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  assert_eq(c.initial_state().sheet_names(), ["Data"])
  let (ls1, _) = c.load_sheet(c.initial_state().sheet_at(0))
  let a1 = @store.CellCoord::parse_a1("A1")
  let b1 = @store.CellCoord::parse_a1("B1")
  assert_eq(ls1.cell_value(a1), @store.CellValue::Text("2026-01-01"))
  let wb2 = c
    .initial_state()
    .with_sheet_at(
      0,
      ls1.with_cell(
        @store.CellRecord::new(
          coord=b1,
          value=@store.CellValue::Number(-0.0),
          style_index=Some(1),
          dirty=true,
        ),
        dirty=true,
      ),
    )
  let (saved, _) = c.save(wb2)
  let re_opc = @opc.OpcPackage::open_bytes(saved)
  assert_eq(re_opc.read_part("xl/chartsheets/sheet1.xml"), chartsheet)
  let s1_xml = @xml.XmlDocument::parse_bytes(
    re_opc.read_part("xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(
    s1_xml.contains("<c r=\"B1\" s=\"1\" cm=\"2\" xr:uid=\"{U1}\"><v>0</v></c>"),
  )
}

///|
test "P0-05: <c> extLst & unknown children preserved across same-type, type-change, inlineStr, and clear edits" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>"
  let sst = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"0\" uniqueCount=\"0\"/>"
  let ext_xml = "<extLst><ext uri=\"{00000000-0000-0000-0000-000000000001}\"><vendor:meta>KEEP_ME</vendor:meta></ext></extLst>"
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:vendor=\"https://example.com/vendor\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v>\{ext_xml}</c><c r=\"B1\"><v/></c></row></sheetData></worksheet>"
  let zip = build_zip_bytes([
    ("[Content_Types].xml", utf8(ct)),
    ("_rels/.rels", utf8(root_rels)),
    ("xl/workbook.xml", utf8(wb)),
    ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
    ("xl/sharedStrings.xml", utf8(sst)),
    ("xl/worksheets/sheet1.xml", utf8(sheet1)),
  ])
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let a1 = @store.CellCoord::parse_a1("A1")
  let b1 = @store.CellCoord::parse_a1("B1")
  let (ls1, _) = c.load_sheet(c.initial_state().sheet_at(0))
  // 1) Same-type number -> number (fast in-place <v> patch) + empty <v/> expansion on B1.
  let wb_num = c
    .initial_state()
    .with_sheet_at(
      0,
      ls1
      .with_cell(
        @store.CellRecord::new(
          coord=a1,
          value=@store.CellValue::Number(77.0),
          dirty=true,
        ),
        dirty=true,
      )
      .with_cell(
        @store.CellRecord::new(
          coord=b1,
          value=@store.CellValue::Number(42.0),
          dirty=true,
        ),
        dirty=true,
      ),
    )
  let (saved_num, _) = c.save(wb_num)
  let xml_num = @xml.XmlDocument::parse_bytes(
    @opc.OpcPackage::open_bytes(saved_num).read_part("xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml_num.contains("<c r=\"A1\"><v>77</v>\{ext_xml}</c>"))
  assert_true(xml_num.contains("<c r=\"B1\"><v>42</v></c>"))

  // 2) Type change number -> shared string (t="s").
  let wb_str = c
    .initial_state()
    .with_sheet_at(
      0,
      ls1.with_cell(
        @store.CellRecord::new(
          coord=a1,
          value=@store.CellValue::Text("hello"),
          dirty=true,
        ),
        dirty=true,
      ),
    )
  let (saved_str, _) = c.save(wb_str)
  let xml_str = @xml.XmlDocument::parse_bytes(
    @opc.OpcPackage::open_bytes(saved_str).read_part("xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml_str.contains("<c r=\"A1\" t=\"s\"><v>0</v>\{ext_xml}</c>"))

  // 3) Clear cell with <extLst> must NOT delete <c>.
  let wb_clear = c
    .initial_state()
    .with_sheet_at(
      0,
      ls1.with_cell(
        @store.CellRecord::new(
          coord=a1,
          value=@store.CellValue::Empty,
          dirty=true,
        ),
        dirty=true,
      ),
    )
  let (saved_clear, _) = c.save(wb_clear)
  let xml_clear = @xml.XmlDocument::parse_bytes(
    @opc.OpcPackage::open_bytes(saved_clear).read_part(
      "xl/worksheets/sheet1.xml",
    ),
  ).source()
  assert_true(xml_clear.contains("<c r=\"A1\">\{ext_xml}</c>"))
}

///|
test "P0-06 & P0-04 & P1-01: mergeCells normalization, Strict chart/pivotCache scan, and UTF-16LE unloaded formula scan" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet3.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/><Override PartName=\"/xl/pivotCache/pivotCacheDefinition1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.pivotCacheDefinition+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Plain\" sheetId=\"2\" r:id=\"rId2\"/><sheet name=\"Calc\" sheetId=\"3\" r:id=\"rId3\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet3.xml\"/></Relationships>"
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData><mergeCells count=\"2\"><mergeCell ref=\"B1:A1\"/><mergeCell ref=\"D4\"/></mergeCells></worksheet>"
  let sheet2 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>99</v></c></row></sheetData></worksheet>"
  let sheet3 = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>Data!E5</f><v>0</v></c></row></sheetData></worksheet>"
  // Strict DrawingML Chart namespace.
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><c:chartSpace xmlns:c=\"http://purl.oclc.org/ooxml/drawingml/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$A$1:$A$2</c:f></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let pivot1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><pivotCacheDefinition xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><cacheSource type=\"worksheet\"><worksheetSource sheet=\"Data\" ref=\"C1:C3\"/></cacheSource></pivotCacheDefinition>"
  let zip = build_zip_bytes([
    ("[Content_Types].xml", utf8(ct)),
    ("_rels/.rels", utf8(root_rels)),
    ("xl/workbook.xml", utf8(wb)),
    ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
    ("xl/worksheets/sheet1.xml", utf8(sheet1)),
    ("xl/worksheets/sheet2.xml", utf8(sheet2)),
    ("xl/worksheets/sheet3.xml", utf16le_bom(sheet3)),
    ("xl/charts/chart1.xml", utf8(chart1)),
    ("xl/pivotCache/pivotCacheDefinition1.xml", utf8(pivot1)),
  ])
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let s0 = c.initial_state()
  let (ls1, _) = c.load_sheet(s0.sheet_at(0))
  assert_eq(ls1.merge_ranges().length(), 1)
  assert_eq(ls1.merge_ranges()[0].to_ref(), "A1:B1")
  let deps = c.ensure_derived_deps(s0.sheets_array())
  assert_false(c.parsed_xml_parts().contains("xl/worksheets/sheet2.xml"))
  assert_false(c.parsed_xml_parts().contains("xl/worksheets/sheet3.xml"))
  assert_true(
    deps.find_blocker(
      target_sheet="Data",
      target_coord=@store.CellCoord::parse_a1("A1"),
    )
    is Some(@store.DerivedDepKind::Chart(..)),
  )
  assert_true(
    deps.find_blocker(
      target_sheet="Data",
      target_coord=@store.CellCoord::parse_a1("C2"),
    )
    is Some(@store.DerivedDepKind::ExternalOrOpaqueDerived(..)),
  )
  assert_true(
    deps.find_blocker(
      target_sheet="Data",
      target_coord=@store.CellCoord::parse_a1("E5"),
    )
    is Some(@store.DerivedDepKind::Formula(..)),
  )
  assert_eq(
    deps.find_blocker(
      target_sheet="Data",
      target_coord=@store.CellCoord::parse_a1("Z9"),
    ),
    None,
  )
}

///|
test "P0-02: ST_Xstring _xHHHH_ single-pass escape/unescape and XML wire round-trip" {
  // Exact single-pass non-recursive unescape traces.
  assert_eq(@xlsx.unescape_xstring("A_x005F_x005F_B"), "A_x005F_B")
  assert_eq(@xlsx.unescape_xstring("_x005F_x0041_"), "_x0041_")
  assert_eq(@xlsx.unescape_xstring("A_x000D_B"), "A\rB")
  assert_eq(@xlsx.unescape_xstring("A_x005F_B"), "A_B")
  assert_eq(@xlsx.unescape_xstring("_x000d_"), "\r")
  assert_eq(@xlsx.unescape_xstring("_X000D_"), "_X000D_")
  assert_eq(@xlsx.unescape_xstring("_xD83D__xDE00_"), "😀")
  assert_eq(@xlsx.unescape_xstring("_xD83D_"), "_xD83D_")
  assert_eq(@xlsx.unescape_xstring("_xD83D_abc"), "_xD83D_abc")
  assert_eq(@xlsx.unescape_xstring("_xDE00_"), "_xDE00_")

  // Exact escape wire encodings and bijective round-trips.
  let pairs : Array[(String, String)] = [
    ("A_x005F_B", "A_x005F_x005F_B"),
    ("_x000D_", "_x005F_x000D_"),
    ("_x0041_", "_x005F_x0041_"),
    ("A\rB", "A_x000D_B"),
    ("A_x005F_x005F_B", "A_x005F_x005F_x005F_x005F_B"),
    ("😀", "😀"),
    ("A\u0001B", "A_x0001_B"),
    ("A" + String::from_array([Int32::unsafe_to_char(0xfffe)]), "A_xFFFE_"),
  ]
  for pair in pairs {
    let (plain, expected_wire) = pair
    let encoded = @xlsx.escape_xstring(plain)
    assert_eq(encoded, expected_wire)
    assert_eq(@xlsx.unescape_xstring(encoded), plain)
  }
  let ffff = String::from_array([Int32::unsafe_to_char(0xffff)])
  assert_eq(@xlsx.escape_xstring(ffff), "_xFFFF_")
  assert_eq(@xlsx.unescape_xstring("_xFFFF_"), ffff)

  // XML wire round-trip across rich-text <si><r><t>, inlineStr, sharedStrings, and t="str".
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"S1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"S2\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>"
  let sst = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"1\" uniqueCount=\"2\"><si><r><t>_x005F_</t></r><r><t>x0041_</t></r></si><si><t>_xD83D__xDE00_</t></si></sst>"
  let s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"B1\" t=\"s\"><v>1</v></c><c r=\"C1\" t=\"inlineStr\"><is><t>A_x000d_B</t></is></c><c r=\"D1\" t=\"str\"><f>\"x\"</f><v>A_x005F_x005F_B</v></c></row></sheetData></worksheet>"
  let s2 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData/></worksheet>"
  let zip = build_zip_bytes([
    ("[Content_Types].xml", utf8(ct)),
    ("_rels/.rels", utf8(root_rels)),
    ("xl/workbook.xml", utf8(wb)),
    ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
    ("xl/sharedStrings.xml", utf8(sst)),
    ("xl/worksheets/sheet1.xml", utf8(s1)),
    ("xl/worksheets/sheet2.xml", utf8(s2)),
  ])
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let (ls1, sst_opt) = c.load_sheet(c.initial_state().sheet_at(0))
  assert_eq(
    ls1.cell_value(@store.CellCoord::parse_a1("A1")),
    @store.CellValue::Text("_x0041_"),
  )
  assert_eq(
    ls1.cell_value(@store.CellCoord::parse_a1("B1")),
    @store.CellValue::Text("😀"),
  )
  assert_eq(
    ls1.cell_value(@store.CellCoord::parse_a1("C1")),
    @store.CellValue::Text("A\rB"),
  )
  assert_eq(
    ls1.cell_value(@store.CellCoord::parse_a1("D1")),
    @store.CellValue::Text("A_x005F_B"),
  )
  // Write both shared-string and inlineStr values and inspect exact XML wire bytes.
  let e1 = @store.CellCoord::parse_a1("E1")
  let f1 = @store.CellCoord::parse_a1("F1")
  let g1 = @store.CellCoord::parse_a1("G1")
  let wb0 = c.initial_state().with_loaded_shared_strings(sst_opt.unwrap())
  let edited = ls1
    .with_cell(
      @store.CellRecord::new(
        coord=e1,
        value=@store.CellValue::Text("A_x005F_x005F_B"),
        dirty=true,
      ),
      dirty=true,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=f1,
        value=@store.CellValue::Text("A\rB"),
        dirty=true,
      ),
      dirty=true,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=g1,
        value=@store.CellValue::Text("_x000D_"),
        dirty=true,
      ),
      dirty=true,
    )
  let (saved, _) = c.save(wb0.with_sheet_at(0, edited))
  let re_opc = @opc.OpcPackage::open_bytes(saved)
  let sst_wire = @xml.XmlDocument::parse_bytes(
    re_opc.read_part("xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_wire.contains("<si><t>A_x005F_x005F_x005F_x005F_B</t></si>"))
  assert_true(sst_wire.contains("<si><t>A_x000D_B</t></si>"))
  assert_true(sst_wire.contains("<si><t>_x005F_x000D_</t></si>"))
  let re = @xlsx.XlsxContainer::open_bytes(saved)
  let (re_s1, _) = re.load_sheet(re.initial_state().sheet_at(0))
  assert_eq(re_s1.cell_value(e1), @store.CellValue::Text("A_x005F_x005F_B"))
  assert_eq(re_s1.cell_value(f1), @store.CellValue::Text("A\rB"))
  assert_eq(re_s1.cell_value(g1), @store.CellValue::Text("_x000D_"))
}

///|
test "Catch #1: <c> local xmlns declarations and prefixed attrs survive type-change and clear edits" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>"
  let sst = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"0\" uniqueCount=\"0\"/>"
  let ext_xml = "<extLst><ext uri=\"{11111111-1111-1111-1111-111111111111}\"><v:meta>KEEP_ME</v:meta></ext></extLst>"
  // Note: xmlns:v is declared ONLY on <c>, never on <worksheet> or <row>.
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" xmlns:v=\"urn:example\" v:uid=\"KEEP_ME\"><v>10</v>\{ext_xml}</c></row></sheetData></worksheet>"
  let zip = build_zip_bytes([
    ("[Content_Types].xml", utf8(ct)),
    ("_rels/.rels", utf8(root_rels)),
    ("xl/workbook.xml", utf8(wb)),
    ("xl/_rels/workbook.xml.rels", utf8(wb_rels)),
    ("xl/sharedStrings.xml", utf8(sst)),
    ("xl/worksheets/sheet1.xml", utf8(sheet1)),
  ])
  let c = @xlsx.XlsxContainer::open_bytes(zip)
  let a1 = @store.CellCoord::parse_a1("A1")
  let (ls1, _) = c.load_sheet(c.initial_state().sheet_at(0))

  // 1) Type change number -> shared string (t="s").
  let wb_str = c
    .initial_state()
    .with_sheet_at(
      0,
      ls1.with_cell(
        @store.CellRecord::new(
          coord=a1,
          value=@store.CellValue::Text("TextVal"),
          dirty=true,
        ),
        dirty=true,
      ),
    )
  let (saved_str, _) = c.save(wb_str)
  let xml_str = @xml.XmlDocument::parse_bytes(
    @opc.OpcPackage::open_bytes(saved_str).read_part("xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(
    xml_str.contains(
      "<c r=\"A1\" t=\"s\" xmlns:v=\"urn:example\" v:uid=\"KEEP_ME\"><v>0</v>\{ext_xml}</c>",
    ),
  )
  let re_str = @xlsx.XlsxContainer::open_bytes(saved_str)
  let (re_s1, _) = re_str.load_sheet(re_str.initial_state().sheet_at(0))
  assert_eq(re_s1.cell_value(a1), @store.CellValue::Text("TextVal"))

  // 2) Clear to Empty preserves xmlns:v, v:uid, and <v:meta>KEEP_ME</v:meta>.
  let wb_clear = c
    .initial_state()
    .with_sheet_at(
      0,
      ls1.with_cell(
        @store.CellRecord::new(
          coord=a1,
          value=@store.CellValue::Empty,
          dirty=true,
        ),
        dirty=true,
      ),
    )
  let (saved_clear, _) = c.save(wb_clear)
  let xml_clear = @xml.XmlDocument::parse_bytes(
    @opc.OpcPackage::open_bytes(saved_clear).read_part(
      "xl/worksheets/sheet1.xml",
    ),
  ).source()
  assert_true(
    xml_clear.contains(
      "<c r=\"A1\" xmlns:v=\"urn:example\" v:uid=\"KEEP_ME\">\{ext_xml}</c>",
    ),
  )
  let re_clear = @xlsx.XlsxContainer::open_bytes(saved_clear)
  let (re_c1, _) = re_clear.load_sheet(re_clear.initial_state().sheet_at(0))
  assert_eq(re_c1.cell_value(a1), @store.CellValue::Empty)
}

///|
test "R3 P0-04: deterministic 1000+ case ST_Xstring output-boundary bijection property test" {
  // Exact Round 3 counterexample traces.
  assert_eq(@xlsx.escape_xstring("_x0041\rB"), "_x005F_x0041_x000D_B")
  assert_eq(@xlsx.unescape_xstring("_x005F_x0041_x000D_B"), "_x0041\rB")
  assert_eq(
    @xlsx.escape_xstring("hello_x001A\rWorld"),
    "hello_x005F_x001A_x000D_World",
  )
  assert_eq(
    @xlsx.unescape_xstring("hello_x005F_x001A_x000D_World"),
    "hello_x001A\rWorld",
  )

  let fffe = String::from_array([Int32::unsafe_to_char(0xfffe)])
  let nul = String::from_array([Int32::unsafe_to_char(0x0000)])
  let vt = String::from_array([Int32::unsafe_to_char(0x000b)])
  let us = String::from_array([Int32::unsafe_to_char(0x001f)])
  let prefixes : Array[String] = [
    "", "_", "_x", "_x0", "_x00", "_x004", "_x0041", "_x005F", "_xabcd", "_x12AF",
    "_xD83D", "a_x001A", "_x005F_x0041", "🎉_x000D",
  ]
  let middles : Array[String] = [
    "", "_", "\r", "\n", "\t", nul, vt, us, fffe, "x", "0", "F", "🎉", "<>&\"'",
  ]
  let suffixes : Array[String] = [
    "", "B", "_", "\r", "_x0041_", "_x0041\r", "_x005F_x005F_",
  ]
  let mut checked = 0
  for p in prefixes {
    for m in middles {
      for s in suffixes {
        let input = p + m + s
        let encoded = @xlsx.escape_xstring(input)
        let decoded = @xlsx.unescape_xstring(encoded)
        assert_eq(decoded, input)
        checked += 1
      }
    }
  }
  assert_true(checked >= 1000)

  // Additional overlapping and repeated boundary sequences across start/middle/end.
  let tokens : Array[String] = [
    "_x0041", "_x0041_", "_x005F", "_x005F_", "_x000D", "_x000d", "\r", "\u000b",
    "\u001a", fffe, "x", "_", "0", "aB", "<&>", "🎉",
  ]
  let mut extra = 0
  for a in tokens {
    for b in tokens {
      let s1 = a + b
      assert_eq(@xlsx.unescape_xstring(@xlsx.escape_xstring(s1)), s1)
      let s2 = a + b + a
      assert_eq(@xlsx.unescape_xstring(@xlsx.escape_xstring(s2)), s2)
      extra += 2
    }
  }
  assert_true(checked + extra >= 1800)
}

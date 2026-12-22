///|
fn wb_p25_put16(out : FixedArray[Byte], at : Int32, value : Int32) -> Unit {
  out[at] = (value & 0xff).to_byte()
  out[at + 1] = ((value >> 8) & 0xff).to_byte()
}

///|
fn wb_p25_put32(out : FixedArray[Byte], at : Int32, value : UInt32) -> Unit {
  out[at] = (value & 0xffU).to_byte()
  out[at + 1] = ((value >> 8) & 0xffU).to_byte()
  out[at + 2] = ((value >> 16) & 0xffU).to_byte()
  out[at + 3] = ((value >> 24) & 0xffU).to_byte()
}

///|
fn wb_p25_join(parts : Array[Bytes]) -> Bytes {
  let mut total = 0
  for part in parts {
    total += part.length()
  }
  let out = FixedArray::make(total, b'\x00')
  let mut at = 0
  for part in parts {
    out.blit_from_bytesview(at, part[:])
    at += part.length()
  }
  Bytes::from_array(out)
}

///|
fn wb_p25_zip(entries : Array[(String, Bytes, Bool)]) -> Bytes {
  let local_parts : Array[Bytes] = []
  let central_parts : Array[Bytes] = []
  let mut offset = 0
  for entry in entries {
    let (name, raw, deflate) = entry
    let encoded = @utf8.encode(name)
    let payload = if deflate {
      @flate.deflate_all_split(raw, level=6)
    } else {
      raw
    }
    let crc = @checksum.crc32(raw)
    let lh = FixedArray::make(30 + encoded.length(), b'\x00')
    wb_p25_put32(lh, 0, 0x04034b50U)
    wb_p25_put16(lh, 4, 20)
    wb_p25_put16(lh, 6, 0x800)
    wb_p25_put16(lh, 8, if deflate { 8 } else { 0 })
    wb_p25_put32(lh, 14, crc)
    wb_p25_put32(lh, 18, payload.length().reinterpret_as_uint())
    wb_p25_put32(lh, 22, raw.length().reinterpret_as_uint())
    wb_p25_put16(lh, 26, encoded.length())
    lh.blit_from_bytesview(30, encoded)
    local_parts.push(Bytes::from_array(lh))
    local_parts.push(payload)
    let cd = FixedArray::make(46 + encoded.length(), b'\x00')
    wb_p25_put32(cd, 0, 0x02014b50U)
    wb_p25_put16(cd, 4, 20)
    wb_p25_put16(cd, 6, 20)
    wb_p25_put16(cd, 8, 0x800)
    wb_p25_put16(cd, 10, if deflate { 8 } else { 0 })
    wb_p25_put32(cd, 16, crc)
    wb_p25_put32(cd, 20, payload.length().reinterpret_as_uint())
    wb_p25_put32(cd, 24, raw.length().reinterpret_as_uint())
    wb_p25_put16(cd, 28, encoded.length())
    wb_p25_put32(cd, 42, offset.reinterpret_as_uint())
    cd.blit_from_bytesview(46, encoded)
    central_parts.push(Bytes::from_array(cd))
    offset += 30 + encoded.length() + payload.length()
  }
  let central = wb_p25_join(central_parts)
  let end = FixedArray::make(22, b'\x00')
  wb_p25_put32(end, 0, 0x06054b50U)
  wb_p25_put16(end, 8, entries.length())
  wb_p25_put16(end, 10, entries.length())
  wb_p25_put32(end, 12, central.length().reinterpret_as_uint())
  wb_p25_put32(end, 16, offset.reinterpret_as_uint())
  wb_p25_join([..local_parts, central, Bytes::from_array(end)])
}

///|
fn wb_p25_drain_merger(
  merger : SheetMergeStream,
) -> Bytes raise @failure.Failure {
  let parts : Array[Bytes] = []
  for ;; {
    let (chunk, done) = merger.next_chunk()
    if chunk.length() > 0 {
      parts.push(chunk)
    }
    if done {
      break
    }
  }
  wb_p25_join(parts)
}

///|
fn wb_p25_corrupt_entry_crc(zip_bytes : Bytes, target : String) -> Bytes {
  let out = FixedArray::make(zip_bytes.length(), b'\x00')
  out.blit_from_bytesview(0, zip_bytes[:])
  let target_bytes = @utf8.encode(target)
  for i in 0..<(zip_bytes.length() - 30 - target_bytes.length()) {
    if out[i] == b'\x50' &&
      out[i + 1] == b'\x4b' &&
      out[i + 2] == b'\x03' &&
      out[i + 3] == b'\x04' {
      let nlen = out[i + 26].to_int() | (out[i + 27].to_int() << 8)
      if nlen == target_bytes.length() {
        let mut matched = true
        for j in 0..<nlen {
          if out[i + 30 + j] != target_bytes[j] {
            matched = false
            break
          }
        }
        if matched {
          out[i + 14] = out[i + 14] ^ b'\xff'
        }
      }
    } else if out[i] == b'\x50' &&
      out[i + 1] == b'\x4b' &&
      out[i + 2] == b'\x01' &&
      out[i + 3] == b'\x02' {
      let nlen = out[i + 28].to_int() | (out[i + 29].to_int() << 8)
      if nlen == target_bytes.length() {
        let mut matched = true
        for j in 0..<nlen {
          if out[i + 46 + j] != target_bytes[j] {
            matched = false
            break
          }
        }
        if matched {
          out[i + 16] = out[i + 16] ^ b'\xff'
        }
      }
    }
  }
  Bytes::from_array(out)
}

///|
fn wb_p25_minimal_opc(sheet_xml : Bytes, deflate : Bool) -> Bytes {
  wb_p25_zip([
    (
      "[Content_Types].xml", b"<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>",
      false,
    ),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"/>",
      false,
    ),
    ("xl/worksheets/sheet1.xml", sheet_xml, deflate),
  ])
}

///|
test "SheetMergeStream merges values, escaping, inserts, clears, formula caches, and unknown markup" {
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:custom=\"urn:test\"><dimension ref=\"A2:B5\"/><sheetData><row r=\"2\" custom:tag=\"keep\"><c r=\"A2\" s=\"1\" custom:attr=\"1\"><v>2</v></c><c r=\"B2\"><f>A2*3</f><v>6</v></c></row><row r=\"4\"/><row r=\"5\"><c r=\"A5\" t=\"s\"><v>0</v></c></row></sheetData><extLst><ext uri=\"{TEST}\"><custom:keep/></ext></extLst></worksheet>"
  let budget = @archive.Budget::default()
  let zip = wb_p25_minimal_opc(@utf8.encode(xml), true)
  let opc = @opc.Package::open(zip, budget)
  defer opc.close()
  let merger = SheetMergeStream::new(
    opc,
    "xl/worksheets/sheet1.xml",
    [
      {
        row: 1,
        column: 1,
        address: "A1",
        kind: ReplaceValue(Text("<a&\"b>"), None),
      },
      {
        row: 2,
        column: 1,
        address: "A2",
        kind: ReplaceValue(Number(7.0), Some(1)),
      },
      {
        row: 2,
        column: 2,
        address: "B2",
        kind: UpdateFormulaCache(Number(21.0)),
      },
      { row: 3, column: 2, address: "B3", kind: ReplaceValue(Blank, Some(1)), },
      {
        row: 4,
        column: 1,
        address: "A4",
        kind: ReplaceValue(Boolean(true), None),
      },
      { row: 5, column: 1, address: "A5", kind: ReplaceValue(Blank, None), },
      {
        row: 8,
        column: 3,
        address: "C8",
        kind: ReplaceValue(Number(99.0), None),
      },
    ],
    dimension_bounds=Some({ top: 1, left: 1, bottom: 8, right: 3, }),
  )
  let output_bytes = wb_p25_drain_merger(merger)
  ignore(
    @xml.Document::parse(
      output_bytes,
      "xl/worksheets/sheet1.xml",
      budget.xml_depth,
      budget.entry_bytes,
    ),
  )
  let output = @utf8.decode_lossy(output_bytes[:])
  assert_true(output.contains("<dimension ref=\"A1:C8\"/>"))
  assert_true(
    output.contains(
      "<row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t xml:space=\"preserve\">&lt;a&amp;&quot;b&gt;</t></is></c></row>",
    ),
  )
  assert_true(output.contains("custom:tag=\"keep\""))
  assert_true(
    output.contains("<c r=\"A2\" s=\"1\" custom:attr=\"1\"><v>7</v></c>"),
  )
  assert_true(output.contains("<c r=\"B2\"><f>A2*3</f><v>21</v></c>"))
  assert_true(output.contains("<row r=\"3\"><c r=\"B3\" s=\"1\"></c></row>"))
  assert_true(
    output.contains("<row r=\"4\"><c r=\"A4\" t=\"b\"><v>1</v></c></row>"),
  )
  assert_true(output.contains("<c r=\"A5\"></c>"))
  assert_true(!output.contains("t=\"s\""))
  assert_true(!output.contains("<v>0</v>"))
  assert_true(output.contains("<row r=\"8\"><c r=\"C8\"><v>99</v></c></row>"))
  assert_true(
    output.contains("<extLst><ext uri=\"{TEST}\"><custom:keep/></ext></extLst>"),
  )
}

///|
test "SheetMergeStream handles x: prefix, self-closing sheetData, long untouched row, cancel, and corrupt CRC" {
  let budget = @archive.Budget::default()
  // x: prefix + self-closing sheetData
  let prefixed = "<x:worksheet xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:dimension ref=\"A1:A1\"/><x:sheetData/></x:worksheet>"
  let opc_pref = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(prefixed), false),
    budget,
  )
  defer opc_pref.close()
  let merged_pref_bytes = wb_p25_drain_merger(
    SheetMergeStream::new(
      opc_pref,
      "xl/worksheets/sheet1.xml",
      [
        {
          row: 2,
          column: 1,
          address: "A2",
          kind: ReplaceValue(Number(5.0), None),
        },
      ],
      dimension_bounds=Some({ top: 1, left: 1, bottom: 2, right: 1, }),
    ),
  )
  ignore(
    @xml.Document::parse(
      merged_pref_bytes,
      "xl/worksheets/sheet1.xml",
      budget.xml_depth,
      budget.entry_bytes,
    ),
  )
  let merged_pref = @utf8.decode_lossy(merged_pref_bytes[:])
  assert_true(merged_pref.contains("<x:dimension ref=\"A1:A2\"/>"))
  assert_true(
    merged_pref.contains(
      "<x:row r=\"2\"><x:c r=\"A2\"><x:v>5</x:v></x:c></x:row>",
    ),
  )
  assert_true(merged_pref.contains("</x:sheetData>"))
  // Long untouched row (>300 KiB) streams across chunks without corruption.
  let long_text = "x".repeat(320_000)
  let long_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A2\"/><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>" +
    long_text +
    "</t></is></c></row><row r=\"2\"><c r=\"A2\"><v>1</v></c></row></sheetData></worksheet>"
  let opc_long = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(long_xml), true),
    budget,
  )
  defer opc_long.close()
  let merger_long = SheetMergeStream::new(
    opc_long,
    "xl/worksheets/sheet1.xml",
    [
      {
        row: 2,
        column: 1,
        address: "A2",
        kind: ReplaceValue(Number(8.0), None),
      },
    ],
  )
  let merged_long_bytes = wb_p25_drain_merger(merger_long)
  ignore(
    @xml.Document::parse(
      merged_long_bytes,
      "xl/worksheets/sheet1.xml",
      budget.xml_depth,
      budget.entry_bytes,
    ),
  )
  let merged_long = @utf8.decode_lossy(merged_long_bytes[:])
  assert_true(merged_long.contains(long_text))
  assert_true(merged_long.contains("<c r=\"A2\"><v>8</v></c>"))
  // Cancel stops emission immediately.
  let cancel_merger = SheetMergeStream::new(
    opc_long,
    "xl/worksheets/sheet1.xml",
    [
      {
        row: 2,
        column: 1,
        address: "A2",
        kind: ReplaceValue(Number(9.0), None),
      },
    ],
  )
  cancel_merger.cancel()
  let cancel_rejected = try {
    ignore(cancel_merger.next_chunk())
    false
  } catch {
    @failure.Failure(code="invalid-operation", ..) => true
    err => raise err
  }
  assert_true(cancel_rejected)
  // Corrupt CRC is rejected when draining to EOF.
  let bad_zip = wb_p25_corrupt_entry_crc(
    wb_p25_minimal_opc(@utf8.encode(long_xml), true),
    "xl/worksheets/sheet1.xml",
  )
  let opc_bad = @opc.Package::open(bad_zip, budget)
  defer opc_bad.close()
  let crc_failed = try {
    ignore(
      wb_p25_drain_merger(
        SheetMergeStream::new(opc_bad, "xl/worksheets/sheet1.xml", [
          {
            row: 2,
            column: 1,
            address: "A2",
            kind: ReplaceValue(Number(1.0), None),
          },
        ]),
      ),
    )
    false
  } catch {
    @failure.Failure(code="malformed-package", ..) => true
    err => raise err
  }
  assert_true(crc_failed)
}

///|
test "output_plan_stream decrements sharedStrings count when overwriting a shared string cell" {
  let budget = @archive.Budget::default()
  let sheet_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A2\"/><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row><row r=\"2\"><c r=\"A2\" t=\"s\"><v>0</v></c></row></sheetData></worksheet>"
  let sst_xml = "<sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"2\" uniqueCount=\"1\"><si><t>hello</t></si></sst>"
  let zip = wb_p25_zip([
    (
      "[Content_Types].xml", b"<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/></Types>",
      false,
    ),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
      false,
    ),
    (
      "xl/workbook.xml", b"<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"sheet1\"/></sheets></workbook>",
      false,
    ),
    (
      "xl/_rels/workbook.xml.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"sheet1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/><Relationship Id=\"sst\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>",
      false,
    ),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet_xml), true),
    ("xl/sharedStrings.xml", @utf8.encode(sst_xml), false),
    ("xl/styles.xml", empty_cell_styles(), false),
  ])
  let opc = @opc.Package::open(zip, budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  session.pump_rows(Some(2))
  ignore(
    session.replace(
      session.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A1",
      [["world"]],
    ),
  )
  let saved = session.save()
  let reopened = @opc.Package::open(saved, budget)
  defer reopened.close()
  let saved_sst = @utf8.decode_lossy(reopened.read("xl/sharedStrings.xml")[:])
  assert_true(saved_sst.contains("count=\"1\""))
  assert_true(saved_sst.contains("uniqueCount=\"1\""))
}

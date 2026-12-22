///|
fn wb_reg_zip_opc(
  sheet1_xml : String,
  extra_parts~ : Array[(String, Bytes, Bool)] = [],
  sheet2_xml~ : String? = None,
  sst_xml~ : String? = None,
  styles_xml~ : Bytes = empty_cell_styles(),
) -> Bytes {
  let has_s2 = sheet2_xml is Some(_)
  let has_sst = sst_xml is Some(_)
  let types = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" +
    (if has_s2 {
      "<Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
    } else {
      ""
    }) +
    (if has_sst {
      "<Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/>"
    } else {
      ""
    }) +
    "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>"
  let wb = "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/>" +
    (if has_s2 {
      "<sheet name=\"Sheet2\" sheetId=\"2\" r:id=\"rId2\"/>"
    } else {
      ""
    }) +
    "</sheets></workbook>"
  let wb_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/>" +
    (if has_s2 {
      "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/>"
    } else {
      ""
    }) +
    (if has_sst {
      "<Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/>"
    } else {
      ""
    }) +
    "<Relationship Id=\"rId4\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
  let entries : Array[(String, Bytes, Bool)] = [
    ("[Content_Types].xml", @utf8.encode(types), false),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
      false,
    ),
    ("xl/workbook.xml", @utf8.encode(wb), false),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels), false),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1_xml), true),
    ("xl/styles.xml", styles_xml, false),
  ]
  if sheet2_xml is Some(s2) {
    entries.push(("xl/worksheets/sheet2.xml", @utf8.encode(s2), true))
  }
  if sst_xml is Some(sst) {
    entries.push(("xl/sharedStrings.xml", @utf8.encode(sst), false))
  }
  for extra in extra_parts {
    entries.push(extra)
  }
  wb_p25_zip(entries)
}

///|
test "SheetMergeStream handles mixed prefixes, split tags, bounded pending rows, and truncated EOF" {
  let budget = @archive.Budget::default()
  // Mixed namespace prefixes: <x:sheetData> containing <y:row>.
  let mixed = "<x:worksheet xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:y=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:sheetData><y:row r=\"1\"><y:c r=\"A1\"><y:v>1</y:v></y:c></y:row><y:row r=\"2\"><y:c r=\"A2\"><y:v>2</y:v></y:c></y:row></x:sheetData></x:worksheet>"
  let opc_mixed = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(mixed), true),
    budget,
  )
  defer opc_mixed.close()
  let merged_mixed = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc_mixed, "xl/worksheets/sheet1.xml", [
        {
          row: 2,
          column: 1,
          address: "A2",
          kind: ReplaceValue(Number(9.0), None),
        },
      ]),
    )[:],
  )
  assert_true(merged_mixed.contains("<y:c r=\"A2\"><y:v>9</y:v></y:c>"))
  // Truncated EOF with unconsumed edit must fail instead of silently completing.
  let truncated = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>"
  let opc_trunc = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(truncated), false),
    budget,
  )
  defer opc_trunc.close()
  let trunc_failed = try {
    ignore(
      wb_p25_drain_merger(
        SheetMergeStream::new(opc_trunc, "xl/worksheets/sheet1.xml", [
          {
            row: 5,
            column: 1,
            address: "A5",
            kind: ReplaceValue(Number(7.0), None),
          },
        ]),
      ),
    )
    false
  } catch {
    @failure.Failure(code="malformed-xlsx", ..) => true
    err => raise err
  }
  assert_true(trunc_failed)
  // Chunk-split <row tag right across 262144-byte EntryChunkBytes boundary.
  let pad_len = 262_144 -
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>".length() -
    "</t></is></c></row>".length() -
    2
  let split_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>" +
    "p".repeat(pad_len) +
    "</t></is></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row></sheetData></worksheet>"
  let opc_split = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(split_xml), true),
    budget,
  )
  defer opc_split.close()
  let split_out = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc_split, "xl/worksheets/sheet1.xml", [
        {
          row: 2,
          column: 1,
          address: "A2",
          kind: ReplaceValue(Number(77.0), None),
        },
      ]),
    )[:],
  )
  assert_true(split_out.contains("<c r=\"A2\"><v>77</v></c>"))
  assert_eq(split_out.split("<row r=\"2\">").collect().length(), 2)
  // Resumable pending row emission stays bounded even when inserting many large cells.
  let big_text = "Q".repeat(25_000)
  let pending_edits : Array[MergedWriteCell] = []
  for col in 1..<=16 {
    pending_edits.push({
      row: 10,
      column: col,
      address: Address::{ row: 10, column: col, }.name(),
      kind: ReplaceValue(Text(big_text), None),
    })
  }
  let empty_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData/></worksheet>"
  let opc_pend = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(empty_xml), false),
    budget,
  )
  defer opc_pend.close()
  @archive.start_reader_metrics()
  let pend_out = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc_pend, "xl/worksheets/sheet1.xml", pending_edits),
    )[:],
  )
  let peak_out = @archive.reader_metrics().peak_output_buffer_bytes
  assert_true(peak_out > 0 && peak_out <= 327_680)
  assert_true(pend_out.contains("<c r=\"P10\""))
}

///|
test "sparse materialization preserves dirty flag on ordinary undo and syncs XML cache on sparse undo" {
  let budget = @archive.Budget::default()
  let sheet_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:B3\"/><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row><row r=\"3\"><c r=\"B3\"><f>A2*3</f><v>6</v></c></row></sheetData></worksheet>"
  let zip = wb_reg_zip_opc(sheet_xml)
  let opc = @opc.Package::open(zip, budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  session.pump_rows(Some(3))
  // Sparse edit A2: 2 -> 7 (B3 cache becomes 21).
  ignore(
    session.replace(
      session.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A2",
      [["7"]],
    ),
  )
  // Ordinary edit requiring materialization (formula edit on C1).
  ignore(
    session.replace(
      session.current_revision(),
      "xl/worksheets/sheet1.xml",
      "C1",
      [["=1+1"]],
    ),
  )
  // Undo only the ordinary edit; A2=7 must still be saved!
  ignore(session.undo(session.current_revision()))
  let saved1 = session.save()
  let p1 = @opc.Package::open(saved1, budget)
  defer p1.close()
  let xml1 = @utf8.decode_lossy(p1.read("xl/worksheets/sheet1.xml")[:])
  assert_true(xml1.contains("<c r=\"A2\"><v>7</v></c>"))
  assert_true(xml1.contains("<c r=\"B3\"><f>A2*3</f><v>21</v></c>"))
  // Now undo the sparse edit after materialization; B3 XML cache must revert to 6!
  ignore(session.undo(session.current_revision()))
  let saved2 = session.save()
  let p2 = @opc.Package::open(saved2, budget)
  defer p2.close()
  let xml2 = @utf8.decode_lossy(p2.read("xl/worksheets/sheet1.xml")[:])
  assert_true(xml2.contains("<c r=\"A2\"><v>2</v></c>"))
  assert_true(xml2.contains("<c r=\"B3\"><f>A2*3</f><v>6</v></c>"))
}

///|
test "sparse edits handle formula replacement, multi-area clear, validation, cf, sst, and row dims" {
  try {
    let budget = @archive.Budget::default()
    // Replacing formula =A2*3 (cached 6) with plain 6 must NOT be a no-op.
    let f_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A2:B2\"/><sheetData><row r=\"2\" ht=\"28\" customHeight=\"1\" hidden=\"1\"><c r=\"A2\"><v>2</v></c><c r=\"B2\"><f>A2*3</f><v>6</v></c></row></sheetData></worksheet>"
    let opc_f = @opc.Package::open(wb_reg_zip_opc(f_xml), budget)
    let s_f = Session::open_indexed(opc_f, budget)
    defer s_f.close()
    s_f.pump_rows(Some(2))
    // Hidden row & custom height preserved after sparse audit.
    ignore(
      s_f.replace(s_f.current_revision(), "xl/worksheets/sheet1.xml", "A2", [
        ["3"],
      ]),
    )
    assert_true(
      s_f.sheets[0].dimensions.rows.spans
      .iter()
      .any(sp => sp.first == 2 && sp.last == 2 && sp.size == 0.0),
    )
    // Now replace B2 formula (=A2*3, now cached 9) with literal 9.
    ignore(
      s_f.replace(s_f.current_revision(), "xl/worksheets/sheet1.xml", "B2", [
        ["9"],
      ]),
    )
    let saved_f = @opc.Package::open(s_f.save(), budget)
    defer saved_f.close()
    let xml_f = @utf8.decode_lossy(saved_f.read("xl/worksheets/sheet1.xml")[:])
    assert_true(!xml_f.contains("<f>A2*3</f>"))
    assert_true(xml_f.contains("<c r=\"B2\"><v>9</v></c>"))
    // Custom validation A2<5 rejects 7 on sparse sheet.
    let dv_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A2:A2\"/><sheetData><row r=\"2\"><c r=\"A2\"><v>2</v></c></row></sheetData><dataValidations count=\"1\"><dataValidation type=\"custom\" errorStyle=\"stop\" allowBlank=\"1\" showErrorMessage=\"1\" sqref=\"A2\"><formula1>A2&lt;5</formula1></dataValidation></dataValidations></worksheet>"
    let opc_dv = @opc.Package::open(wb_reg_zip_opc(dv_xml), budget)
    let s_dv = Session::open_indexed(opc_dv, budget)
    defer s_dv.close()
    s_dv.pump_rows(Some(2))
    let dv_rejected = try {
      ignore(
        s_dv.replace(
          s_dv.current_revision(),
          "xl/worksheets/sheet1.xml",
          "A2",
          [["7"]],
        ),
      )
      false
    } catch {
      @failure.Failure(code="validation-stop", ..) => true
      err => raise err
    }
    assert_true(dv_rejected)
    // Multiple <conditionalFormatting> elements fall back cleanly instead of malformed-xlsx.
    let cf_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A2\"/><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row></sheetData><conditionalFormatting sqref=\"A1\"><cfRule type=\"cellIs\" operator=\"greaterThan\" priority=\"1\"><formula>0</formula></cfRule></conditionalFormatting><conditionalFormatting sqref=\"A2\"><cfRule type=\"cellIs\" operator=\"greaterThan\" priority=\"2\"><formula>1</formula></cfRule></conditionalFormatting></worksheet>"
    let opc_cf = @opc.Package::open(wb_reg_zip_opc(cf_xml), budget)
    let s_cf = Session::open_indexed(opc_cf, budget)
    defer s_cf.close()
    s_cf.pump_rows(Some(2))
    ignore(
      s_cf.replace(s_cf.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
        ["5"],
      ]),
    )
    assert_eq(wb_p25_num_value(s_cf, 0, { row: 1, column: 1, }), 5.0)
    // Omitted sst `count` stays omitted after sparse edit.
    let sst_no_count = "<sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" uniqueCount=\"1\"><si><t>hi</t></si></sst>"
    let s_no_cnt_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A2\"/><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row></sheetData></worksheet>"
    let opc_sst = @opc.Package::open(
      wb_reg_zip_opc(s_no_cnt_xml, sst_xml=Some(sst_no_count)),
      budget,
    )
    let s_sst = Session::open_indexed(opc_sst, budget)
    defer s_sst.close()
    s_sst.pump_rows(Some(2))
    ignore(
      s_sst.replace(
        s_sst.current_revision(),
        "xl/worksheets/sheet1.xml",
        "A2",
        [["9"]],
      ),
    )
    let saved_sst_pkg = @opc.Package::open(s_sst.save(), budget)
    defer saved_sst_pkg.close()
    let saved_sst = @utf8.decode_lossy(
      saved_sst_pkg.read("xl/sharedStrings.xml")[:],
    )
    assert_true(!saved_sst.contains("count=\""))
    assert_true(saved_sst.contains("uniqueCount=\"1\""))
    // Unlocked cell on protected sheet stays editable after clearing.
    let prot_styles = @utf8.encode(
      "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts count=\"1\"><font><sz val=\"11\"/><color rgb=\"FF000000\"/><name val=\"Calibri\"/><family val=\"2\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyProtection=\"1\"><protection locked=\"1\"/></xf><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyProtection=\"1\"><protection locked=\"0\"/></xf></cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>",
    )
    let prot_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"2\"><c r=\"A2\" s=\"1\"><v>5</v></c></row></sheetData><sheetProtection sheet=\"1\"/></worksheet>"
    let opc_prot = @opc.Package::open(
      wb_reg_zip_opc(prot_xml, styles_xml=prot_styles),
      budget,
    )
    let s_prot = Session::open_indexed(opc_prot, budget)
    defer s_prot.close()
    s_prot.pump_rows(Some(2))
    ignore(
      s_prot.replace(
        s_prot.current_revision(),
        "xl/worksheets/sheet1.xml",
        "A2",
        [[""]],
      ),
    )
    ignore(
      s_prot.replace(
        s_prot.current_revision(),
        "xl/worksheets/sheet1.xml",
        "A2",
        [["8"]],
      ),
    )
    assert_eq(wb_p25_num_value(s_prot, 0, { row: 2, column: 1, }), 8.0)
  } catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("unexpected failure [\{code}] (\{part}): \{message}")
    err => raise err
  }
}

///|
test "sparse calc matches engine semantics for prerequisites, aggregates, overflow, and comparison" {
  let budget = @archive.Budget::default()
  let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A2:E2\"/><sheetData><row r=\"2\"><c r=\"A2\"><v>2</v></c><c r=\"B2\"><f>5*2</f></c><c r=\"C2\"><f>A2+B2</f><v>12</v></c><c r=\"D2\"><f>A2*A2</f><v>4</v></c><c r=\"E2\"><f>A2=\"7\"</f><v>0</v></c></row></sheetData></worksheet>"
  let s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A3\"/><sheetData><row r=\"1\"><c r=\"A1\"><f>SUM(A2:A3)+Sheet1!A2</f><v>12</v></c></row><row r=\"2\"><c r=\"A2\"><f>Sheet1!A2*3</f><v>6</v></c></row><row r=\"3\"><c r=\"A3\"><v>4</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(s1, sheet2_xml=Some(s2)), budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  session.pump_rows(Some(2))
  // Changing A2 to 7 updates prerequisite C2=17, Sheet2!A2=21, Sheet2!A1=21+4+7=32, E2=false.
  ignore(
    session.replace(
      session.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A2",
      [["7"]],
    ),
  )
  assert_eq(wb_p25_num_value(session, 0, { row: 2, column: 3, }), 17.0)
  assert_eq(wb_p25_num_value(session, 1, { row: 2, column: 1, }), 21.0)
  assert_eq(wb_p25_num_value(session, 1, { row: 1, column: 1, }), 32.0)
  assert_true(
    session.sheets[0]
    .effective_cell({ row: 2, column: 5, })
    .map(c => c.value)
    .unwrap_or(Blank) ==
    Boolean(false),
  )
  // Overflowing multiplication returns #NUM! instead of infinity.
  ignore(
    session.replace(
      session.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A2",
      [["1e200"]],
    ),
  )
  assert_true(
    session.sheets[0]
    .effective_cell({ row: 2, column: 4, })
    .map(c => c.value)
    .unwrap_or(Blank) ==
    Error("#NUM!"),
  )
}

///|
test "sparse sheet enforces single-row budget, cross-block copy, and multi-area clear" {
  let budget = @archive.Budget::range_file()
  // Single row > 1 MiB must be rejected with limit-exceeded.
  let huge_row = StringBuilder()
  huge_row.write_string("<row r=\"1\">")
  for col in 1..<=40 {
    huge_row.write_string("<c r=\"")
    huge_row.write_string(Address::{ row: 1, column: col, }.name())
    huge_row.write_string("\" t=\"inlineStr\"><is><t>")
    huge_row.write_string("Z".repeat(28_000))
    huge_row.write_string("</t></is></c>")
  }
  huge_row.write_string("</row>")
  let huge_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    huge_row.to_string() +
    "</sheetData></worksheet>"
  let opc_huge = @opc.Package::open(wb_reg_zip_opc(huge_xml), budget)
  let s_huge = Session::open_indexed(opc_huge, budget)
  defer s_huge.close()
  let huge_rejected = try {
    s_huge.pump_rows(Some(1))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(huge_rejected)
  // Cross-block copy on a sheet exceeding 1 MiB cache returns evicted rows accurately.
  let copy_rows = StringBuilder()
  for r in 1..<=60 {
    copy_rows.write_string("<row r=\"")
    copy_rows.write_string(r.to_string())
    copy_rows.write_string("\"><c r=\"A")
    copy_rows.write_string(r.to_string())
    copy_rows.write_string("\"><v>")
    copy_rows.write_string(r.to_string())
    copy_rows.write_string("</v></c><c r=\"B")
    copy_rows.write_string(r.to_string())
    copy_rows.write_string("\" t=\"inlineStr\"><is><t>")
    copy_rows.write_string("M".repeat(22_000))
    copy_rows.write_string("</t></is></c></row>")
  }
  let copy_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    copy_rows.to_string() +
    "</sheetData></worksheet>"
  let opc_copy = @opc.Package::open(wb_reg_zip_opc(copy_xml), budget)
  let s_copy = Session::open_indexed(opc_copy, budget)
  defer s_copy.close()
  ignore(
    s_copy.select(
      s_copy.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A1:A60",
    ),
  )
  let copied = s_copy.copy(s_copy.current_revision())
  let lines = copied.split("\n").map(v => v.to_owned()).collect()
  assert_eq(lines.length(), 60)
  assert_eq(lines[0], "1")
  assert_eq(lines[59], "60")
  // Multi-area clear across far-apart sparse cells materializes cleanly and clears both.
  ignore(
    s_copy.select(s_copy.current_revision(), "xl/worksheets/sheet1.xml", "A1"),
  )
  ignore(
    s_copy.select(
      s_copy.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A60",
      append_selection=true,
    ),
  )
  ignore(s_copy.clear_contents(s_copy.current_revision()))
  assert_true(
    s_copy.sheets[0].cells.get("A1").map(c => c.value).unwrap_or(Blank) == Blank,
  )
  assert_true(
    s_copy.sheets[0].cells.get("A60").map(c => c.value).unwrap_or(Blank) ==
    Blank,
  )
}

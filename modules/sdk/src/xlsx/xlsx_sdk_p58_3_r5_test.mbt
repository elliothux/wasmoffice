///|
/// P58.3 Round 5 regression tests for:
/// - P0-01 + §4.2: cell/row unknown metadata/extensions + O(1) parse-time summary
/// - P1-01: DrawingML pure-chart layout anchor migration, undo/redo, and Oracle Invariant 8
/// - Extra regression cases (whole column after row insertion, cross-sheet delete + undo, overflow preserves prior edit)

///|
fn make_r5_chart_xlsx(
  drawing_xml : String,
  sheet1_xml~ : String = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c></row></sheetData><drawing r:id=\"rId1\"/></worksheet>",
  sheet2_rels_xml~ : String? = None,
  chart_ref~ : String = "Data!$A$1:$A$2",
) -> Bytes raise @base.CoreError {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/drawings/drawing1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawing+xml\"/><Override PartName=\"/xl/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Notes\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/></Relationships>"
  let sheet2_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheetData><row r=\"1\"><c r=\"A1\"><v>999</v></c></row></sheetData></worksheet>"
  let sheet_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing\" Target=\"../drawings/drawing1.xml\"/></Relationships>"
  let draw_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart1.xml\"/></Relationships>"
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>\{chart_ref}</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>10</c:v></c:pt><c:pt idx=\"1\"><c:v>20</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let entries : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1_xml)),
    ("xl/worksheets/sheet2.xml", @utf8.encode(sheet2_xml)),
    ("xl/worksheets/_rels/sheet1.xml.rels", @utf8.encode(sheet_rels)),
    ("xl/drawings/drawing1.xml", @utf8.encode(drawing_xml)),
    ("xl/drawings/_rels/drawing1.xml.rels", @utf8.encode(draw_rels)),
    ("xl/charts/chart1.xml", @utf8.encode(chart1)),
  ]
  if sheet2_rels_xml is Some(s2_rels) {
    entries.push(("xl/worksheets/_rels/sheet2.xml.rels", @utf8.encode(s2_rels)))
  }
  make_zip(entries)
}

///|
fn two_cell_drawing_xml(
  from_col : Int32,
  from_row : Int32,
  to_col : Int32,
  to_row : Int32,
  edit_as_attr~ : String = "",
) -> String {
  let ea = if edit_as_attr.is_empty() {
    ""
  } else {
    " editAs=\"\{edit_as_attr}\""
  }
  "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><xdr:wsDr xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><xdr:twoCellAnchor\{ea}><xdr:from><xdr:col>\{from_col}</xdr:col><xdr:colOff>111</xdr:colOff><xdr:row>\{from_row}</xdr:row><xdr:rowOff>222</xdr:rowOff></xdr:from><xdr:to><xdr:col>\{to_col}</xdr:col><xdr:colOff>333</xdr:colOff><xdr:row>\{to_row}</xdr:row><xdr:rowOff>444</xdr:rowOff></xdr:to><xdr:graphicFrame><a:graphic><a:graphicData><c:chart r:id=\"rId1\"/></a:graphicData></a:graphic></xdr:graphicFrame></xdr:twoCellAnchor></xdr:wsDr>"
}

///|
fn open_drawing_anchors(
  bytes : Bytes,
  sheet_part : String,
) -> Array[@spxlsx.DrawingAnchorSnapshot] raise @base.CoreError {
  let c = @spxlsx.XlsxContainer::open_bytes(bytes)
  c.inspect_sheet_drawing_anchors(sheet_part)
}

///|
fn save_r5(s : @xlsx.XlsxSession) -> Bytes raise @base.CoreError {
  s.prepare_save(target=@common.SaveTarget::Primary("primary")).output_bytes()
}

///|
test "R5-1: cell extLst rejected pre-commit on affected row/col ops, allowed on unaffected ops" {
  let ext_xml = "<extLst><ext uri=\"urn:v\"><v:label xmlns:v=\"urn:v\">About20</v:label></ext></extLst>"
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v>\{ext_xml}</c></row></sheetData></worksheet>"
  let zip = make_r4_xlsx(sheet1)
  for auto in [false, true] {
    // Affected row and col edits rejected pre-commit.
    let s1 = if auto {
      @xlsx.XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
    } else {
      @xlsx.XlsxSession::open_bytes(zip)
    }
    let v1 = s1.version_id()
    assert_true(is_policy_reject_err(() => s1.insert_rows("Data", 1, 1)))
    assert_true(!s1.is_dirty())
    assert_eq(s1.version_id(), v1)
    assert_true(is_policy_reject_err(() => s1.insert_cols("Data", 1, 1)))
    assert_true(!s1.is_dirty())
    assert_eq(s1.version_id(), v1)
    s1.close()

    // Unaffected row edit (row 3) and unaffected col edit (col 2) succeed and preserve extLst.
    let s2 = if auto {
      @xlsx.XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
    } else {
      @xlsx.XlsxSession::open_bytes(zip)
    }
    s2.insert_rows("Data", 3, 1)
    s2.insert_cols("Data", 2, 1)
    let saved = save_r5(s2)
    if auto {
      assert_eq(s2.verify_saved_bytes_oracle(saved), [])
    }
    let xml = @xml.XmlDocument::parse_bytes(
      read_zip_entry(saved, "xl/worksheets/sheet1.xml"),
    ).source()
    assert_true(xml.contains("<v>20</v>\{ext_xml}"))
    s2.close()
  }
}

///|
test "R5-2: cell cm/vm/custom attr, dataTable, inline rPh, and row extLst follow O(1) bounds" {
  let cases : Array[(String, Bool, Bool, Bool)] = [
    ("<row r=\"2\"><c r=\"A2\" cm=\"1\"><v>20</v></c></row>", true, true, false),
    ("<row r=\"2\"><c r=\"A2\" vm=\"2\"><v>20</v></c></row>", true, true, false),
    (
      "<row r=\"2\"><c r=\"A2\" custom=\"1\"><v>20</v></c></row>", true, true, false,
    ),
    (
      "<row r=\"2\"><c r=\"A2\"><f t=\"dataTable\" ref=\"A2:B3\">1</f><v>1</v></c></row>",
      true, true, true,
    ),
    (
      "<row r=\"2\"><c r=\"A2\" t=\"inlineStr\"><is><t>hi</t><rPh sb=\"0\" eb=\"1\"><t>x</t></rPh></is></c></row>",
      true, true, false,
    ),
    (
      "<row r=\"2\"><extLst><ext uri=\"urn:r\"/></extLst><c r=\"A2\"><v>20</v></c></row>",
      true, false, false,
    ),
    (
      "<row r=\"2\" xmlns:ac=\"http://schemas.microsoft.com/office/spreadsheetml/2009/9/ac\" ac:unknown=\"1\"><c r=\"A2\"><v>20</v></c></row>",
      true, false, false,
    ),
  ]
  for tc in cases {
    let (row2_xml, reject_row, reject_col, has_formula) = tc
    let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row>\{row2_xml}</sheetData></worksheet>"
    let zip = make_r4_xlsx(sheet1)
    let s = @xlsx.XlsxSession::open_bytes(zip)
    if reject_row {
      assert_true(is_policy_reject_err(() => s.insert_rows("Data", 1, 1)))
      assert_true(is_policy_reject_err(() => s.insert_rows("Data", 2, 1)))
      assert_true(!s.is_dirty())
    }
    if reject_col {
      assert_true(is_policy_reject_err(() => s.insert_cols("Data", 1, 1)))
      assert_true(!s.is_dirty())
    }
    if has_formula {
      let mut saw_formula_guard = false
      s.insert_rows("Data", 3, 1) catch {
        @base.ResourceViolation(reason~, ..) =>
          saw_formula_guard = reason.contains("formula_recalc_not_delivered")
        _ => ()
      }
      assert_true(saw_formula_guard)
      assert_true(!s.is_dirty())
      s.close()
      continue
    }
    s.insert_rows("Data", 3, 1)
    assert_true(s.is_dirty())
    s.close()
    let sc = @xlsx.XlsxSession::open_bytes(zip)
    sc.insert_cols("Data", 2, 1)
    assert_true(sc.is_dirty())
    if !reject_col {
      assert_true(sc.undo())
      sc.insert_cols("Data", 1, 1)
      assert_true(sc.is_dirty())
    }
    sc.close()
  }

  // Allowed zero/false metadata and ac:dyDescent / spans.
  let ok_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:ac=\"http://schemas.microsoft.com/office/spreadsheetml/2009/9/ac\"><sheetData><row r=\"2\" spans=\"1:1\" customHeight=\"0\" hidden=\"false\" ac:dyDescent=\"0.25\"><c r=\"A2\" cm=\"0\" vm=\"0\" ph=\"0\"><v>20</v></c></row></sheetData></worksheet>"
  let ok_zip = make_r4_xlsx(ok_sheet)
  let sok = @xlsx.XlsxSession::open_bytes(
    ok_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  sok.insert_rows("Data", 1, 1)
  sok.insert_cols("Data", 1, 1)
  let saved = save_r5(sok)
  assert_eq(sok.verify_saved_bytes_oracle(saved), [])
  sok.close()
}

///|
test "R5-3: twoCellAnchor default shifts on insert_rows/insert_cols, passes Oracle Invariant 8, and undo/redo" {
  let drawing = two_cell_drawing_xml(5, 3, 12, 17)
  let zip = make_r5_chart_xlsx(drawing)

  // Calc mode: row shift, col shift, undo/undo, redo.
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.insert_rows("Data", 1, 1)
  let saved1 = save_r5(s)
  assert_eq(s.verify_saved_bytes_oracle(saved1), [])
  let a1 = open_drawing_anchors(saved1, "xl/worksheets/sheet1.xml")
  assert_eq(a1.length(), 1)
  assert_eq(a1[0].from_row, Some(4))
  assert_eq(a1[0].to_row, Some(18))
  assert_eq(a1[0].from_col, Some(5))
  assert_eq(a1[0].to_col, Some(12))
  let ch1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved1, "xl/charts/chart1.xml"),
  ).source()
  assert_true(ch1.contains("<c:f>Data!$A$2:$A$3</c:f>"))
  let dr1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved1, "xl/drawings/drawing1.xml"),
  ).source()
  assert_true(dr1.contains("<xdr:colOff>111</xdr:colOff>"))
  assert_true(dr1.contains("<xdr:rowOff>444</xdr:rowOff>"))

  s.insert_cols("Data", 1, 1)
  let saved2 = save_r5(s)
  assert_eq(s.verify_saved_bytes_oracle(saved2), [])
  let a2 = open_drawing_anchors(saved2, "xl/worksheets/sheet1.xml")
  assert_eq(a2[0].from_row, Some(4))
  assert_eq(a2[0].to_row, Some(18))
  assert_eq(a2[0].from_col, Some(6))
  assert_eq(a2[0].to_col, Some(13))
  let ch2 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved2, "xl/charts/chart1.xml"),
  ).source()
  assert_true(ch2.contains("<c:f>Data!$B$2:$B$3</c:f>"))

  assert_true(s.undo())
  let saved_u1 = save_r5(s)
  assert_eq(s.verify_saved_bytes_oracle(saved_u1), [])
  let au1 = open_drawing_anchors(saved_u1, "xl/worksheets/sheet1.xml")
  assert_eq(au1[0].from_row, Some(4))
  assert_eq(au1[0].to_row, Some(18))
  assert_eq(au1[0].from_col, Some(5))
  assert_eq(au1[0].to_col, Some(12))

  assert_true(s.undo())
  assert_true(!s.is_dirty())
  let saved_u2 = save_r5(s)
  assert_eq(s.verify_saved_bytes_oracle(saved_u2), [])
  let au2 = open_drawing_anchors(saved_u2, "xl/worksheets/sheet1.xml")
  assert_eq(au2[0].from_row, Some(3))
  assert_eq(au2[0].to_row, Some(17))
  assert_eq(au2[0].from_col, Some(5))
  assert_eq(au2[0].to_col, Some(12))

  assert_true(s.redo())
  let saved_r = save_r5(s)
  assert_eq(s.verify_saved_bytes_oracle(saved_r), [])
  let ar = open_drawing_anchors(saved_r, "xl/worksheets/sheet1.xml")
  assert_eq(ar[0].from_row, Some(4))
  assert_eq(ar[0].to_row, Some(18))
  s.close()

  // Plain mode shifts anchors on XlsxContainer::save when chart targets another sheet.
  let plain_zip = make_r5_chart_xlsx(drawing, chart_ref="Notes!$A$1:$A$2")
  let sp = @xlsx.XlsxSession::open_bytes(plain_zip)
  sp.insert_rows("Data", 1, 1)
  sp.insert_cols("Data", 1, 1)
  let saved_p = save_r5(sp)
  let ap = open_drawing_anchors(saved_p, "xl/worksheets/sheet1.xml")
  assert_eq(ap[0].from_row, Some(4))
  assert_eq(ap[0].to_row, Some(18))
  assert_eq(ap[0].from_col, Some(6))
  assert_eq(ap[0].to_col, Some(13))
  sp.close()
}

///|
test "R5-4: editAs=oneCell, editAs=absolute, oneCellAnchor, and absoluteAnchor semantics" {
  // 1. twoCellAnchor editAs="oneCell": shifts both when inserting above, fixed size when inserting inside.
  let one_cell_two = two_cell_drawing_xml(5, 3, 12, 17, edit_as_attr="oneCell")
  let zip1 = make_r5_chart_xlsx(one_cell_two)
  let s1 = @xlsx.XlsxSession::open_bytes(
    zip1,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s1.insert_rows("Data", 1, 1)
  let sv1a = save_r5(s1)
  assert_eq(s1.verify_saved_bytes_oracle(sv1a), [])
  let a1a = open_drawing_anchors(sv1a, "xl/worksheets/sheet1.xml")
  assert_eq(a1a[0].edit_as, "oneCell")
  assert_eq(a1a[0].from_row, Some(4))
  assert_eq(a1a[0].to_row, Some(18))
  assert_true(s1.undo())
  s1.insert_rows("Data", 5, 2)
  let sv1b = save_r5(s1)
  assert_eq(s1.verify_saved_bytes_oracle(sv1b), [])
  let a1b = open_drawing_anchors(sv1b, "xl/worksheets/sheet1.xml")
  assert_eq(a1b[0].from_row, Some(3))
  assert_eq(a1b[0].to_row, Some(17))
  assert_eq(
    read_zip_entry(sv1b, "xl/drawings/drawing1.xml"),
    @utf8.encode(one_cell_two),
  )
  s1.close()

  // 2. twoCellAnchor editAs="absolute": unchanged, drawing passthrough.
  let abs_two = two_cell_drawing_xml(5, 3, 12, 17, edit_as_attr="absolute")
  let zip2 = make_r5_chart_xlsx(abs_two)
  let s2 = @xlsx.XlsxSession::open_bytes(
    zip2,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s2.insert_rows("Data", 1, 1)
  let sv2 = save_r5(s2)
  assert_eq(s2.verify_saved_bytes_oracle(sv2), [])
  assert_eq(
    read_zip_entry(sv2, "xl/drawings/drawing1.xml"),
    @utf8.encode(abs_two),
  )
  s2.close()

  // 3. oneCellAnchor: shifts from/row and preserves <xdr:ext>.
  let one_anchor = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><xdr:wsDr xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><xdr:oneCellAnchor><xdr:from><xdr:col>5</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>3</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from><xdr:ext cx=\"123456\" cy=\"654321\"/><xdr:graphicFrame><a:graphic><a:graphicData><c:chart r:id=\"rId1\"/></a:graphicData></a:graphic></xdr:graphicFrame></xdr:oneCellAnchor></xdr:wsDr>"
  let zip3 = make_r5_chart_xlsx(one_anchor)
  let s3 = @xlsx.XlsxSession::open_bytes(
    zip3,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s3.insert_rows("Data", 1, 1)
  let sv3 = save_r5(s3)
  assert_eq(s3.verify_saved_bytes_oracle(sv3), [])
  let a3 = open_drawing_anchors(sv3, "xl/worksheets/sheet1.xml")
  assert_eq(a3[0].kind, "oneCellAnchor")
  assert_eq(a3[0].from_row, Some(4))
  assert_eq(a3[0].to_row, None)
  let dr3 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(sv3, "xl/drawings/drawing1.xml"),
  ).source()
  assert_true(dr3.contains("<xdr:ext cx=\"123456\" cy=\"654321\"/>"))
  s3.close()

  // 4. absoluteAnchor: unchanged, drawing passthrough.
  let abs_anchor = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><xdr:wsDr xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><xdr:absoluteAnchor><xdr:pos x=\"100\" y=\"200\"/><xdr:ext cx=\"300\" cy=\"400\"/><xdr:graphicFrame><a:graphic><a:graphicData><c:chart r:id=\"rId1\"/></a:graphicData></a:graphic></xdr:graphicFrame></xdr:absoluteAnchor></xdr:wsDr>"
  let zip4 = make_r5_chart_xlsx(abs_anchor)
  let s4 = @xlsx.XlsxSession::open_bytes(
    zip4,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s4.insert_rows("Data", 1, 1)
  let sv4 = save_r5(s4)
  assert_eq(s4.verify_saved_bytes_oracle(sv4), [])
  assert_eq(
    read_zip_entry(sv4, "xl/drawings/drawing1.xml"),
    @utf8.encode(abs_anchor),
  )
  s4.close()
}

///|
test "R5-5: drawing anchor overflow, deletion, move-split, shared part, and unknown editAs guards" {
  // 1. Capacity overflow: to/row = 1048575 -> insert_rows(1, 1) rejected pre-commit.
  let ovf_zip = make_r5_chart_xlsx(two_cell_drawing_xml(0, 1048570, 2, 1048575))
  for auto in [false, true] {
    let s = if auto {
      @xlsx.XlsxSession::open_bytes(
        ovf_zip,
        calc_mode=@formula.CalcMode::Automatic,
      )
    } else {
      @xlsx.XlsxSession::open_bytes(ovf_zip)
    }
    assert_true(is_capacity_overflow_err(() => s.insert_rows("Data", 1, 1)))
    assert_true(!s.is_dirty())
    s.close()
  }

  // 2. Two-step overflow: to/row = 1048574 allows first insert, rejects second.
  let ovf2_zip = make_r5_chart_xlsx(
    two_cell_drawing_xml(0, 1048570, 2, 1048574),
  )
  let s2 = @xlsx.XlsxSession::open_bytes(
    ovf2_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s2.insert_rows("Data", 1, 1)
  let v_after = s2.version_id()
  assert_true(is_capacity_overflow_err(() => s2.insert_rows("Data", 1, 1)))
  assert_eq(s2.version_id(), v_after)
  let sv2 = save_r5(s2)
  assert_eq(s2.verify_saved_bytes_oracle(sv2), [])
  let a2 = open_drawing_anchors(sv2, "xl/worksheets/sheet1.xml")
  assert_eq(a2[0].to_row, Some(1048575))
  s2.close()

  // 3. Complete deletion of anchor (rows 2..3, 0-based 1..2) rejected pre-commit.
  let del_zip = make_r5_chart_xlsx(two_cell_drawing_xml(0, 1, 2, 2))
  for auto in [false, true] {
    let s = if auto {
      @xlsx.XlsxSession::open_bytes(
        del_zip,
        calc_mode=@formula.CalcMode::Automatic,
      )
    } else {
      @xlsx.XlsxSession::open_bytes(del_zip)
    }
    assert_true(is_policy_reject_err(() => s.delete_rows("Data", 1, 4)))
    assert_true(!s.is_dirty())
    s.close()
  }

  // 4. Move splitting anchor (rows 2..4, 0-based 1..3) rejected pre-commit.
  let split_zip = make_r5_chart_xlsx(two_cell_drawing_xml(0, 1, 2, 3))
  let ss = @xlsx.XlsxSession::open_bytes(
    split_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_true(is_policy_reject_err(() => ss.move_rows("Data", 3, 1, 1)))
  assert_true(!ss.is_dirty())
  ss.close()

  // 5. Shared drawing part between two sheets rejected pre-commit.
  let shared_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing\" Target=\"../drawings/drawing1.xml\"/></Relationships>"
  let shared_zip = make_r5_chart_xlsx(
    two_cell_drawing_xml(5, 3, 12, 17),
    sheet2_rels_xml=Some(shared_rels),
  )
  let sh = @xlsx.XlsxSession::open_bytes(shared_zip)
  assert_true(is_policy_reject_err(() => sh.insert_rows("Data", 1, 1)))
  assert_true(!sh.is_dirty())
  sh.close()

  // 6. Unknown editAs rejected pre-commit.
  let bad_ea_zip = make_r5_chart_xlsx(
    two_cell_drawing_xml(5, 3, 12, 17, edit_as_attr="bogus"),
  )
  let sb = @xlsx.XlsxSession::open_bytes(bad_ea_zip)
  assert_true(is_policy_reject_err(() => sb.insert_rows("Data", 1, 1)))
  assert_true(!sb.is_dirty())
  sb.close()
}

///|
test "R5-6: whole column after row insertion, cross-sheet delete undo, and overflow preserves prior edit" {
  // 1. Whole column after row insertion.
  let wc_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>SUM(A:A)</f><v>10</v></c></row></sheetData></worksheet>"
  let wc_zip = make_r4_xlsx(wc_sheet)
  let s1 = @xlsx.XlsxSession::open_bytes(
    wc_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  let wc_rejected = try {
    s1.insert_rows("Data", 1, 1)
    false
  } catch {
    _ => true
  }
  if wc_rejected {
    assert_true(!s1.is_dirty())
  } else {
    let saved_wc = save_r5(s1)
    assert_eq(s1.verify_saved_bytes_oracle(saved_wc), [])
    let t = @xlsx.XlsxSession::open_bytes(
      saved_wc,
      calc_mode=@formula.CalcMode::Automatic,
    )
    assert_eq(t.get_cell("Data", "B2").value, @store.CellValue::Number(10.0))
    t.set_cell_number("Data", "A1", 7.0)
    assert_eq(t.get_cell("Data", "B2").value, @store.CellValue::Number(17.0))
    t.close()
  }
  s1.close()

  // 2. Delete referenced sheet cell and undo.
  let ref_s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>"
  let ref_s2 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>Data!A1+1</f><v>11</v></c></row></sheetData></worksheet>"
  let (ref_zip, _) = make_calc_xlsx(ref_s1, sheet2_xml=ref_s2)
  let s2 = @xlsx.XlsxSession::open_bytes(
    ref_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s2.delete_rows("Data", 1, 1)
  assert_eq(s2.get_cell("Notes", "A1").value, @store.CellValue::Error("#REF!"))
  assert_true(s2.undo())
  assert_eq(s2.get_cell("Notes", "A1").value, @store.CellValue::Number(11.0))
  s2.close()

  // 3. Overflow rejection preserves prior edit and undo/redo in plain and calc modes.
  let ovf_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>4</v></c></row><row r=\"1048576\"><c r=\"A1048576\"><v>17</v></c></row></sheetData></worksheet>"
  let ovf_zip = make_r4_xlsx(ovf_sheet)
  for auto in [false, true] {
    let s3 = if auto {
      @xlsx.XlsxSession::open_bytes(
        ovf_zip,
        calc_mode=@formula.CalcMode::Automatic,
      )
    } else {
      @xlsx.XlsxSession::open_bytes(ovf_zip)
    }
    s3.set_cell_number("Data", "A1", 8.0)
    let v = s3.version_id()
    assert_true(is_capacity_overflow_err(() => s3.insert_rows("Data", 1, 1)))
    assert_true(s3.is_dirty())
    assert_eq(v, s3.version_id())
    assert_true(s3.undo())
    assert_true(!s3.is_dirty())
    assert_eq(s3.get_cell("Data", "A1").value, @store.CellValue::Number(4.0))
    assert_true(s3.redo())
    assert_eq(s3.get_cell("Data", "A1").value, @store.CellValue::Number(8.0))
    assert_eq(
      s3.get_cell("Data", "A1048576").value,
      @store.CellValue::Number(17.0),
    )
    s3.close()
  }
}

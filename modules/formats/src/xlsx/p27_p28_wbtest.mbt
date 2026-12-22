///|
fn wb_p27_p28_build_zip(
  sheets : Array[(String, String, String, String)],
  styles_xml~ : Bytes = empty_cell_styles(),
  workbook_protection~ : String = "",
  defined_names~ : String = "",
  deflate_first~ : Bool = false,
) -> Bytes {
  let overrides = StringBuilder()
  let sheet_decls = StringBuilder()
  let sheet_rels = StringBuilder()
  let entries : Array[(String, Bytes, Bool)] = []
  for idx, entry in sheets {
    let (id, name, state, xml) = entry
    let rel_id = "rId\{idx + 1}"
    let target = id.strip_prefix("xl/").unwrap_or(id).to_owned()
    overrides.write_string(
      "<Override PartName=\"/\{id}\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>",
    )
    let state_attr = if state == "visible" { "" } else { " state=\"\{state}\"" }
    sheet_decls.write_string(
      "<sheet name=\"\{name}\" sheetId=\"\{idx + 1}\"\{state_attr} r:id=\"\{rel_id}\"/>",
    )
    sheet_rels.write_string(
      "<Relationship Id=\"\{rel_id}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"\{target}\"/>",
    )
    entries.push((id, @utf8.encode(xml), deflate_first && idx == 0))
  }
  entries.push(
    (
      "[Content_Types].xml",
      @utf8.encode(
        "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" +
        overrides.to_string() +
        "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>",
      ),
      false,
    ),
  )
  entries.push(
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
      false,
    ),
  )
  entries.push(
    (
      "xl/workbook.xml",
      @utf8.encode(
        "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">" +
        workbook_protection +
        "<sheets>" +
        sheet_decls.to_string() +
        "</sheets>" +
        defined_names +
        "</workbook>",
      ),
      false,
    ),
  )
  entries.push(
    (
      "xl/_rels/workbook.xml.rels",
      @utf8.encode(
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
        sheet_rels.to_string() +
        "<Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>",
      ),
      false,
    ),
  )
  entries.push(("xl/styles.xml", styles_xml, false))
  wb_p25_zip(entries)
}

///|
fn wb_p27_p28_styled_xml() -> Bytes {
  @utf8.encode(
    "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"3\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFFFCC00\"/></patternFill></fill></fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/><xf numFmtId=\"0\" fontId=\"0\" fillId=\"2\" borderId=\"0\" xfId=\"0\" applyFill=\"1\"/></cellXfs></styleSheet>",
  )
}

///|
fn wb_p27_p28_json_field(json : Json, key : String) -> Json? {
  match json {
    Object(fields) => fields.get(key)
    _ => None
  }
}

///|
fn wb_p27_p28_int_field(json : Json, key : String) -> Int32? {
  match wb_p27_p28_json_field(json, key) {
    Some(Number(n, ..)) => Some(n.to_int())
    _ => None
  }
}

///|
fn wb_p27_p28_str_field(json : Json, key : String) -> String? {
  match wb_p27_p28_json_field(json, key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

///|
fn wb_p27_p28_bool_field(json : Json, key : String) -> Bool? {
  match wb_p27_p28_json_field(json, key) {
    Some(True) => Some(true)
    Some(False) => Some(false)
    _ => None
  }
}

///|
fn wb_p27_p28_assert_flat_scene(scene : Bytes) -> Unit raise {
  assert_true(scene.length() >= 28)
  // FlatSceneBuffer magic 0x3243444f in little-endian: 'O','D','C','2'
  assert_eq(scene[0], b'O')
  assert_eq(scene[1], b'D')
  assert_eq(scene[2], b'C')
  assert_eq(scene[3], b'2')
}

///|
test "inspect_full reports sheets visibility, protection, sparse state, 6 capabilities without materializing or mutating" {
  let budget = @archive.Budget::range_file()
  let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A10\"/><sheetData><row r=\"1\"><c r=\"A1\"><v>42</v></c></row></sheetData><sheetProtection sheet=\"1\"/></worksheet>"
  let s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>HiddenNote</t></is></c></row></sheetData></worksheet>"
  let s3 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>9</v></c></row></sheetData></worksheet>"
  let zip = wb_p27_p28_build_zip(
    [
      ("xl/worksheets/sheet1.xml", "Data", "visible", s1),
      ("xl/worksheets/sheet2.xml", "Secret", "hidden", s2),
      ("xl/worksheets/sheet3.xml", "Internal", "veryHidden", s3),
    ],
    workbook_protection="<workbookProtection lockStructure=\"1\"/>",
    deflate_first=true,
  )
  @archive.start_reader_metrics()
  let opc = @opc.Package::open(zip, budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  let rev_before = session.current_revision()
  let report = session.inspect_full()
  assert_true(!@archive.reader_metrics().materialized_sheet)
  assert_eq(session.current_revision(), rev_before)
  assert_eq(wb_p27_p28_str_field(report, "format"), Some("xlsx"))
  assert_eq(wb_p27_p28_int_field(report, "revision"), Some(rev_before))
  // Check actual sheets list & visibility
  guard wb_p27_p28_json_field(report, "sheets") is Some(Array(sheets)) else {
    fail("expected sheets array")
  }
  assert_eq(sheets.length(), 3)
  assert_eq(wb_p27_p28_str_field(sheets[0], "name"), Some("Data"))
  assert_eq(wb_p27_p28_str_field(sheets[0], "visibility"), Some("visible"))
  assert_eq(wb_p27_p28_str_field(sheets[1], "visibility"), Some("hidden"))
  assert_eq(wb_p27_p28_str_field(sheets[2], "visibility"), Some("veryHidden"))
  assert_eq(wb_p27_p28_bool_field(sheets[1], "deferred"), Some(true))
  assert_eq(wb_p27_p28_bool_field(sheets[0], "sparse"), Some(true))
  // Check workbookProtection
  guard wb_p27_p28_json_field(report, "workbookProtection") is Some(wp) else {
    fail("expected workbookProtection")
  }
  assert_eq(wb_p27_p28_bool_field(wp, "protected"), Some(true))
  // Check sparseState
  guard wb_p27_p28_json_field(report, "sparseState") is Some(ss) else {
    fail("expected sparseState")
  }
  assert_eq(
    wb_p27_p28_str_field(ss, "activeSparseSheet"),
    Some("xl/worksheets/sheet1.xml"),
  )
  // Check 6 capabilities (view/edit/save/extract/render/export)
  guard wb_p27_p28_json_field(report, "capabilities") is Some(Array(caps)) else {
    fail("expected capabilities array")
  }
  assert_eq(caps.length(), 6)
  let actions : Array[String] = []
  for cap in caps {
    assert_true(wb_p27_p28_str_field(cap, "status") is Some(_))
    assert_true(wb_p27_p28_json_field(cap, "reason") is Some(_))
    assert_true(wb_p27_p28_str_field(cap, "scope") is Some(_))
    assert_true(
      wb_p27_p28_json_field(cap, "requiredResources") is Some(Array(_)),
    )
    if wb_p27_p28_str_field(cap, "action") is Some(a) {
      actions.push(a)
    }
  }
  assert_eq(actions, ["view", "edit", "save", "extract", "render", "export"])
  assert_true(wb_p27_p28_json_field(report, "fidelityRisks") is Some(Array(_)))
  assert_true(wb_p27_p28_json_field(report, "diagnostics") is Some(Array(_)))
}

///|
test "extract_rows_batch streams sparse far-rows at batchSize 1 and 256 without materializing, and reflects overlay edits" {
  let budget = @archive.Budget::range_file()
  // Far-row sparse variant: only row 1 and row 100000 exist.
  let far_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:B100000\"/><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row><row r=\"100000\"><c r=\"B100000\"><f>A1*5</f><v>50</v></c></row></sheetData></worksheet>"
  let far_zip = wb_p27_p28_build_zip(
    [("xl/worksheets/sheet1.xml", "Far", "visible", far_xml)],
    deflate_first=true,
  )
  @archive.start_reader_metrics()
  let opc_far = @opc.Package::open(far_zip, budget)
  let far_session = Session::open_indexed(opc_far, budget)
  defer far_session.close()
  let rev0 = far_session.current_revision()
  // Batch size 1: row 1 then row 100000
  let b1 = far_session.extract_rows_batch(
    "xl/worksheets/sheet1.xml",
    sparse=true,
    batch_size=1,
  )
  assert_true(!@archive.reader_metrics().materialized_sheet)
  assert_eq(wb_p27_p28_bool_field(b1, "done"), Some(false))
  assert_eq(wb_p27_p28_int_field(b1, "nextRow"), Some(100000))
  guard wb_p27_p28_json_field(b1, "rows") is Some(Array(r1)) else {
    fail("expected rows")
  }
  assert_eq(r1.length(), 1)
  assert_eq(wb_p27_p28_int_field(r1[0], "row"), Some(1))
  let b2 = far_session.extract_rows_batch(
    "xl/worksheets/sheet1.xml",
    sparse=true,
    batch_size=1,
    start_row=wb_p27_p28_int_field(b1, "nextRow").unwrap(),
    start_col=wb_p27_p28_int_field(b1, "nextCol").unwrap(),
  )
  assert_eq(wb_p27_p28_bool_field(b2, "done"), Some(true))
  guard wb_p27_p28_json_field(b2, "rows") is Some(Array(r2)) else {
    fail("expected rows")
  }
  assert_eq(r2.length(), 1)
  assert_eq(wb_p27_p28_int_field(r2[0], "row"), Some(100000))
  // Overlay edit on A1 -> 20 triggers sparse_cache_edits on B100000 -> 100
  wb_p25_pump_to(far_session, 1)
  ignore(far_session.replace(rev0, "xl/worksheets/sheet1.xml", "A1", [["20"]]))
  let after_edit = far_session.extract_rows_batch(
    "xl/worksheets/sheet1.xml",
    sparse=true,
    batch_size=256,
  )
  assert_true(!@archive.reader_metrics().materialized_sheet)
  assert_eq(wb_p27_p28_bool_field(after_edit, "done"), Some(true))
  let text_all = after_edit.stringify()
  assert_true(
    text_all.contains(
      "\"a1\":\"A1\",\"row\":1,\"col\":1,\"valueKind\":\"number\",\"value\":20",
    ),
  )
  assert_true(text_all.contains("\"a1\":\"B100000\""))
  assert_true(text_all.contains("\"value\":100"))
  assert_true(text_all.contains("\"cacheStatus\":\"calculated\""))

  // Multi-row workbook (300 rows) iterated with batch_size=256 and batch_size=1
  let multi_bytes = wb_p25_large_workbook(300, deflate=true, with_formula=false)
  let opc_m = @opc.Package::open(multi_bytes, budget)
  let ms = Session::open_indexed(opc_m, budget)
  defer ms.close()
  let mut cur_r = 1
  let mut cur_c = 1
  let seen_rows : Array[Int32] = []
  for _ in 0..<10 {
    let batch = ms.extract_rows_batch(
      "xl/worksheets/sheet1.xml",
      sparse=true,
      batch_size=256,
      start_row=cur_r,
      start_col=cur_c,
    )
    guard wb_p27_p28_json_field(batch, "rows") is Some(Array(rows)) else {
      fail("expected rows")
    }
    for row_obj in rows {
      seen_rows.push(wb_p27_p28_int_field(row_obj, "row").unwrap())
    }
    if wb_p27_p28_bool_field(batch, "done") == Some(true) {
      break
    }
    cur_r = wb_p27_p28_int_field(batch, "nextRow").unwrap()
    cur_c = wb_p27_p28_int_field(batch, "nextCol").unwrap()
  }
  assert_eq(seen_rows.length(), 300)
  assert_eq(seen_rows[0], 1)
  assert_eq(seen_rows[299], 300)
  assert_true(!@archive.reader_metrics().materialized_sheet)
}

///|
test "extract_rows_batch distinguishes missing, empty string, 0, false, style-only, and handles wide-row continuation" {
  let budget = @archive.Budget::range_file()
  let sheet_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    "<row r=\"1\">" +
    "<c r=\"A1\" t=\"inlineStr\"><is><t></t></is></c>" +
    "<c r=\"B1\"><v>0</v></c>" +
    "<c r=\"C1\" t=\"b\"><v>0</v></c>" +
    "<c r=\"D1\" s=\"1\"/>" +
    "</row>" +
    "</sheetData></worksheet>"
  let zip = wb_p27_p28_build_zip(
    [("xl/worksheets/sheet1.xml", "Types", "visible", sheet_xml)],
    styles_xml=wb_p27_p28_styled_xml(),
  )
  let session = Session::open(zip, budget)
  defer session.close()
  // Dense requires bounded range
  let dense_missing_range = try {
    ignore(session.extract_rows_batch("xl/worksheets/sheet1.xml", sparse=false))
    false
  } catch {
    @failure.Failure(code="invalid-operation", ..) => true
    err => raise err
  }
  assert_true(dense_missing_range)
  // Dense over A1:E1 includes missing E1 alongside "", 0, false, style-only D1
  let dense = session.extract_rows_batch(
    "xl/worksheets/sheet1.xml",
    range="A1:E1",
    sparse=false,
  )
  guard wb_p27_p28_json_field(dense, "rows") is Some(Array(drows)) else {
    fail("expected rows")
  }
  assert_eq(drows.length(), 1)
  guard wb_p27_p28_json_field(drows[0], "cells") is Some(Array(cells)) else {
    fail("expected cells")
  }
  assert_eq(cells.length(), 5)
  // A1: ""
  assert_eq(wb_p27_p28_str_field(cells[0], "valueKind"), Some("string"))
  assert_eq(wb_p27_p28_str_field(cells[0], "value"), Some(""))
  assert_eq(wb_p27_p28_bool_field(cells[0], "styleOnly"), Some(false))
  // B1: 0
  assert_eq(wb_p27_p28_str_field(cells[1], "valueKind"), Some("number"))
  assert_eq(wb_p27_p28_int_field(cells[1], "value"), Some(0))
  assert_eq(wb_p27_p28_bool_field(cells[1], "styleOnly"), Some(false))
  // C1: false
  assert_eq(wb_p27_p28_str_field(cells[2], "valueKind"), Some("boolean"))
  assert_eq(wb_p27_p28_bool_field(cells[2], "value"), Some(false))
  assert_eq(wb_p27_p28_bool_field(cells[2], "styleOnly"), Some(false))
  // D1: style-only
  assert_eq(wb_p27_p28_str_field(cells[3], "valueKind"), Some("blank"))
  assert_true(wb_p27_p28_json_field(cells[3], "value") == Some(Json::null()))
  assert_eq(wb_p27_p28_bool_field(cells[3], "styleOnly"), Some(true))
  // E1: missing
  assert_eq(wb_p27_p28_str_field(cells[4], "valueKind"), Some("missing"))
  assert_true(wb_p27_p28_json_field(cells[4], "value") == Some(Json::null()))
  assert_eq(wb_p27_p28_bool_field(cells[4], "styleOnly"), Some(false))

  // Wide-row continuation when a single row exceeds max_bytes
  let wide_row = StringBuilder()
  wide_row.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\">",
  )
  for c in 1..<=20 {
    let addr = Address::{ row: 1, column: c, }.name()
    wide_row.write_string(
      "<c r=\"\{addr}\" t=\"inlineStr\"><is><t>WIDE_CELL_VALUE_\{c}</t></is></c>",
    )
  }
  wide_row.write_string("</row></sheetData></worksheet>")
  let wide_zip = wb_p27_p28_build_zip([
    ("xl/worksheets/sheet1.xml", "Wide", "visible", wide_row.to_string()),
  ])
  let wide_session = Session::open(wide_zip, budget)
  defer wide_session.close()
  let mut next_r = 1
  let mut next_c = 1
  let mut seg_count = 0
  let collected_cols : Array[Int32] = []
  for _ in 0..<20 {
    let seg_batch = wide_session.extract_rows_batch(
      "xl/worksheets/sheet1.xml",
      sparse=true,
      batch_size=10,
      start_row=next_r,
      start_col=next_c,
      max_bytes=900,
    )
    guard wb_p27_p28_json_field(seg_batch, "rows") is Some(Array(srows)) else {
      fail("expected wide rows")
    }
    assert_eq(srows.length(), 1)
    let seg_obj = srows[0]
    assert_eq(wb_p27_p28_int_field(seg_obj, "row"), Some(1))
    seg_count += 1
    guard wb_p27_p28_json_field(seg_obj, "cells") is Some(Array(scells)) else {
      fail("expected segment cells")
    }
    for sc in scells {
      collected_cols.push(wb_p27_p28_int_field(sc, "col").unwrap())
    }
    if wb_p27_p28_bool_field(seg_batch, "done") == Some(true) {
      assert_eq(wb_p27_p28_bool_field(seg_obj, "hasMore"), Some(false))
      break
    }
    assert_eq(wb_p27_p28_bool_field(seg_obj, "hasMore"), Some(true))
    next_r = wb_p27_p28_int_field(seg_batch, "nextRow").unwrap()
    next_c = wb_p27_p28_int_field(seg_batch, "nextCol").unwrap()
    assert_eq(next_r, 1)
  }
  assert_true(seg_count >= 2)
  assert_eq(collected_cols.length(), 20)
  for i in 0..<20 {
    assert_eq(collected_cols[i], i + 1)
  }
}

///|
test "hidden sheet permission, render_sheet_target (A1 + print page rejection/success), and search_structured" {
  let budget = @archive.Budget::range_file()
  let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>Alpha</t></is></c><c r=\"B1\" t=\"inlineStr\"><is><t>Beta</t></is></c></row><row r=\"2\"><c r=\"A2\" t=\"inlineStr\"><is><t>Contract</t></is></c><c r=\"B2\"><v>123</v></c></row></sheetData></worksheet>"
  let s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>HiddenContract</t></is></c></row></sheetData></worksheet>"
  let s3 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>PagedCell</t></is></c></row></sheetData><pageMargins left=\"0.5\" right=\"0.5\" top=\"0.5\" bottom=\"0.5\" header=\"0.3\" footer=\"0.3\"/><pageSetup paperSize=\"9\" orientation=\"portrait\"/></worksheet>"
  let zip = wb_p27_p28_build_zip([
    ("xl/worksheets/sheet1.xml", "Main", "visible", s1),
    ("xl/worksheets/sheet2.xml", "Hidden", "hidden", s2),
    ("xl/worksheets/sheet3.xml", "Printed", "visible", s3),
  ])
  let session = Session::open(zip, budget)
  defer session.close()
  let probe = wb_reg12_font_probe()
  let profile : Map[String, String] = { "*": "latin", "Calibri": "latin" }
  session.font_context = Some((probe, profile))
  let rev0 = session.current_revision()
  let sel_before = session.selection

  assert_eq(session.first_visible_sheet_id(), Some("xl/worksheets/sheet1.xml"))

  // Hidden sheet rejected unless allow_hidden=true
  let hidden_extract_err = try {
    ignore(session.extract_rows_batch("xl/worksheets/sheet2.xml"))
    false
  } catch {
    @failure.Failure(code="hidden-target", ..) => true
    err => raise err
  }
  assert_true(hidden_extract_err)
  let hidden_render_err = try {
    ignore(session.render_sheet_target("xl/worksheets/sheet2.xml"))
    false
  } catch {
    @failure.Failure(code="hidden-target", ..) => true
    err => raise err
  }
  assert_true(hidden_render_err)
  let hidden_allowed = session.extract_rows_batch(
    "xl/worksheets/sheet2.xml",
    allow_hidden=true,
  )
  assert_true(hidden_allowed.stringify().contains("HiddenContract"))

  // render_sheet_target A1 range mode
  let (meta_range, scene_range) = session.render_sheet_target(
    "xl/worksheets/sheet1.xml",
    range="A1:B2",
    transparent=true,
  )
  wb_p27_p28_assert_flat_scene(scene_range)
  assert_eq(wb_p27_p28_int_field(meta_range, "revision"), Some(rev0))
  assert_eq(wb_p27_p28_bool_field(meta_range, "transparent"), Some(true))
  assert_true(wb_p27_p28_json_field(meta_range, "transform") is Some(Object(_)))

  // render_sheet_target page_1based rejects missing-print-setup when sheet1 has no print setup
  let missing_setup = try {
    ignore(
      session.render_sheet_target("xl/worksheets/sheet1.xml", page_1based=1),
    )
    false
  } catch {
    @failure.Failure(code="missing-print-setup", ..) => true
    err => raise err
  }
  assert_true(missing_setup)

  // render_sheet_target page_1based succeeds on sheet3 which has explicit pageSetup
  let (meta_page, scene_page) = session.render_sheet_target(
    "xl/worksheets/sheet3.xml",
    page_1based=1,
  )
  wb_p27_p28_assert_flat_scene(scene_page)
  guard wb_p27_p28_json_field(meta_page, "target") is Some(pt) else {
    fail("expected target")
  }
  assert_eq(wb_p27_p28_str_field(pt, "kind"), Some("sheetPage"))
  assert_eq(wb_p27_p28_int_field(pt, "page"), Some(1))
  assert_eq(wb_p27_p28_int_field(pt, "pageCount"), Some(1))

  // search_structured: excludes hidden by default, includes when allow_hidden=true, no cross-cell hits ("AlphaBeta")
  let search_vis = session.search_structured("Contract")
  guard wb_p27_p28_json_field(search_vis, "hits") is Some(Array(vhits)) else {
    fail("expected hits")
  }
  assert_eq(vhits.length(), 1)
  assert_eq(wb_p27_p28_str_field(vhits[0], "a1"), Some("A2"))
  let search_all = session.search_structured("Contract", allow_hidden=true)
  guard wb_p27_p28_json_field(search_all, "hits") is Some(Array(ahits)) else {
    fail("expected hits")
  }
  assert_eq(ahits.length(), 2)
  let cross_cell = session.search_structured("AlphaBeta")
  guard wb_p27_p28_json_field(cross_cell, "hits") is Some(Array(chits)) else {
    fail("expected hits")
  }
  assert_eq(chits.length(), 0)

  // extract_blocks skips hidden by default and preserves active sheet/selection/revision
  let blocks = session.extract_blocks()
  assert_eq(wb_p27_p28_bool_field(blocks, "done"), Some(true))
  assert_true(!blocks.stringify().contains("HiddenContract"))
  assert_eq(session.current_revision(), rev0)
  assert_true(session.selection == sel_before)
}

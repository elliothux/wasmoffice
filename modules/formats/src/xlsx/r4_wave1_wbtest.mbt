///|
test "R4 A-28/B-25 wide-row sparse and dense reads span multiple 256 KiB chunks with zero skipped rows" {
  let budget = @archive.Budget::range_file()
  let row_count = 360
  let pad = "P".repeat(950)
  for deflate in [false, true] {
    let b = StringBuilder()
    b.write_string(
      "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A\{row_count}\"/><sheetData>",
    )
    for row in 1..<=row_count {
      b.write_string(
        "<row r=\"\{row}\"><c r=\"A\{row}\" t=\"inlineStr\"><is><t>ROW_\{row}_\{pad}</t></is></c></row>",
      )
    }
    b.write_string("</sheetData></worksheet>")
    let zip = wb_p27_p28_build_zip(
      [("xl/worksheets/sheet1.xml", "Wide", "visible", b.to_string())],
      deflate_first=deflate,
    )
    let check_all_rows = fn(
      label : String,
      sparse : Bool,
      batch_size : Int32,
      range : String?,
    ) -> Unit raise {
      let opc = @opc.Package::open(zip, budget)
      let session = Session::open_indexed(opc, budget)
      defer session.close()
      let mut cur_r = 1
      let mut cur_c = 1
      let seen : Array[Int32] = []
      for _ in 0..<(row_count + 10) {
        let batch = session.extract_rows_batch(
          "xl/worksheets/sheet1.xml",
          range?,
          sparse~,
          batch_size~,
          start_row=cur_r,
          start_col=cur_c,
        )
        guard wb_p27_p28_json_field(batch, "rows") is Some(Array(rows)) else {
          fail("\{label}: expected rows array")
        }
        for row_obj in rows {
          seen.push(wb_p27_p28_int_field(row_obj, "row").unwrap())
        }
        if wb_p27_p28_bool_field(batch, "done") == Some(true) {
          break
        }
        cur_r = wb_p27_p28_int_field(batch, "nextRow").unwrap()
        cur_c = wb_p27_p28_int_field(batch, "nextCol").unwrap()
      }
      if seen.length() != row_count {
        fail(
          "\{label} (deflate=\{deflate}): expected \{row_count} rows, got \{seen.length()}",
        )
      }
      for i in 0..<row_count {
        assert_eq(seen[i], i + 1)
      }
    }
    check_all_rows("sparse batch=1", true, 1, None)
    check_all_rows("sparse batch=256", true, 256, None)
    check_all_rows("dense batch=256", false, 256, Some("A1:A360"))

    // Also verify search_structured sees all 360 rows without skipping across chunks.
    let opc_s = @opc.Package::open(zip, budget)
    let ss = Session::open_indexed(opc_s, budget)
    defer ss.close()
    let search = ss.search_structured("ROW_", limit=500)
    guard wb_p27_p28_json_field(search, "hits") is Some(Array(hits)) else {
      fail("expected search hits")
    }
    assert_eq(hits.length(), row_count)
    for i in 0..<row_count {
      assert_eq(wb_p27_p28_int_field(hits[i], "row"), Some(i + 1))
    }
  }
}

///|
test "R4 A-05/B-24 mergesComplete stays false when a batch crosses EOF mid-batch" {
  let budget = @archive.Budget::range_file()
  let pad = "M".repeat(280_000)
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:B2\"/><sheetData>" +
    "<row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>Head</t></is></c><c r=\"B1\" t=\"inlineStr\"><is><t></t></is></c></row>" +
    "<!-- " +
    pad +
    " -->" +
    "<row r=\"2\"><c r=\"A2\" t=\"inlineStr\"><is><t>Tail</t></is></c></row>" +
    "</sheetData><mergeCells count=\"1\"><mergeCell ref=\"A1:B1\"/></mergeCells></worksheet>"
  let zip = wb_p27_p28_build_zip(
    [("xl/worksheets/sheet1.xml", "Merged", "visible", xml)],
    deflate_first=true,
  )
  let opc = @opc.Package::open(zip, budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  let first = session.extract_rows_batch(
    "xl/worksheets/sheet1.xml",
    sparse=true,
    batch_size=256,
  )
  assert_eq(wb_p27_p28_bool_field(first, "mergesComplete"), Some(false))
  guard wb_p27_p28_json_field(first, "rows") is Some(Array(rows1)) &&
    rows1.length() == 2 else {
    fail("expected 2 rows in first batch")
  }
  guard wb_p27_p28_json_field(rows1[0], "cells") is Some(Array(cells1)) &&
    cells1.length() >= 1 else {
    fail("expected cells on row 1")
  }
  assert_eq(wb_p27_p28_json_field(cells1[0], "mergeMaster"), Some(Json::null()))

  let second = session.extract_rows_batch(
    "xl/worksheets/sheet1.xml",
    sparse=true,
    batch_size=256,
  )
  assert_eq(wb_p27_p28_bool_field(second, "mergesComplete"), Some(true))
  guard wb_p27_p28_json_field(second, "rows") is Some(Array(rows2)) &&
    rows2.length() == 2 else {
    fail("expected 2 rows in second batch")
  }
  guard wb_p27_p28_json_field(rows2[0], "cells") is Some(Array(cells2)) &&
    cells2.length() >= 1 else {
    fail("expected cells on row 1 in second batch")
  }
  assert_eq(wb_p27_p28_str_field(cells2[0], "mergeMaster"), Some("A1"))
}

///|
test "R4 A-30 indexed print pagination preserves hidden rows and custom row heights on resident fast path" {
  let budget = @archive.Budget::range_file()
  let rows_buf = StringBuilder()
  rows_buf.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  rows_buf.write_string(
    "<row r=\"1\" ht=\"15\" customHeight=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>Top</t></is></c></row>",
  )
  rows_buf.write_string(
    "<row r=\"2\" hidden=\"1\" ht=\"500\" customHeight=\"1\"><c r=\"A2\" t=\"inlineStr\"><is><t>HiddenTall</t></is></c></row>",
  )
  rows_buf.write_string(
    "<row r=\"3\" ht=\"60\" customHeight=\"1\"><c r=\"A3\" t=\"inlineStr\"><is><t>Custom60</t></is></c></row>",
  )
  // Enough 60pt rows to force >1 page when custom heights are honored, while staying 1 page if ignored (15pt).
  for r in 4..<=16 {
    rows_buf.write_string(
      "<row r=\"\{r}\" ht=\"60\" customHeight=\"1\"><c r=\"A\{r}\" t=\"inlineStr\"><is><t>R\{r}</t></is></c></row>",
    )
  }
  rows_buf.write_string(
    "</sheetData><pageMargins left=\"0.5\" right=\"0.5\" top=\"0.5\" bottom=\"0.5\" header=\"0.3\" footer=\"0.3\"/><pageSetup paperSize=\"9\" orientation=\"portrait\"/></worksheet>",
  )
  let zip = wb_p27_p28_build_zip([
    ("xl/worksheets/sheet1.xml", "Print", "visible", rows_buf.to_string()),
  ])
  let opc = @opc.Package::open(zip, budget)
  let indexed = Session::open_indexed(opc, budget)
  defer indexed.close()
  let probe = wb_reg12_font_probe()
  indexed.font_context = Some(
    (probe, Map([("*", "latin"), ("Calibri", "latin")])),
  )
  wb_p25_pump_to(indexed, 16)
  let (_, _, hidden, heights) = indexed.read_sparse_areas_full(
    0,
    [{ top: 1, left: 1, bottom: 16, right: 1, }],
    collect_row_meta=true,
    collect_row_heights=true,
    cache_tag=9,
  )
  assert_true(hidden.contains(2))
  assert_eq(heights.get(2), Some(0.0))
  assert_eq(heights.get(3), Some(60.0))

  // Compare rendered print page target directly against non-sparse open.
  let (meta_idx, scene_idx) = indexed.render_sheet_target(
    "xl/worksheets/sheet1.xml",
    page_1based=1,
  )
  let full = Session::open(zip, budget)
  defer full.close()
  full.font_context = Some((probe, Map([("*", "latin"), ("Calibri", "latin")])))
  let (meta_full, scene_full) = full.render_sheet_target(
    "xl/worksheets/sheet1.xml",
    page_1based=1,
  )
  assert_eq(meta_idx, meta_full)
  assert_eq(scene_idx, scene_full)
  guard wb_p27_p28_json_field(meta_idx, "target") is Some(target) else {
    fail("expected target")
  }
  assert_eq(wb_p27_p28_int_field(target, "pageCount"), Some(2))
}

///|
test "R4 B-19 inspect_full quick_only enforces metadata inflate budget without inflating oversized docProps" {
  let budget = @archive.Budget::range_file()
  let big_desc = "D".repeat(270_000)
  let core_xml = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>ShouldSkip</dc:title><dc:description>\{big_desc}</dc:description></cp:coreProperties>"
  let app_xml = "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\"><Application>Calc</Application></Properties>"
  let app_bytes = @utf8.encode(app_xml)
  let sheet_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let zip = wb_p25_zip([
    (
      "[Content_Types].xml",
      @utf8.encode(
        "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/><Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/><Override PartName=\"/docProps/app.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.extended-properties+xml\"/></Types>",
      ),
      false,
    ),
    (
      "_rels/.rels",
      @utf8.encode(
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/><Relationship Id=\"core\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/><Relationship Id=\"app\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties\" Target=\"docProps/app.xml\"/></Relationships>",
      ),
      false,
    ),
    (
      "xl/workbook.xml",
      @utf8.encode(
        "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"S1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>",
      ),
      false,
    ),
    (
      "xl/_rels/workbook.xml.rels",
      @utf8.encode(
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>",
      ),
      false,
    ),
    ("xl/styles.xml", empty_cell_styles(), false),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet_xml), false),
    ("docProps/core.xml", @utf8.encode(core_xml), true),
    ("docProps/app.xml", app_bytes, false),
  ])
  let opc = @opc.Package::open(zip, budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  let report = session.inspect_full(quick_only=true)
  assert_eq(wb_p27_p28_str_field(report, "status"), Some("incomplete"))
  guard wb_p27_p28_json_field(report, "missing") is Some(Array(missing)) else {
    fail("expected missing array")
  }
  assert_true(missing.contains(Json("docProps/core.xml")))
  assert_false(missing.contains(Json("docProps/app.xml")))
  assert_eq(
    wb_p27_p28_int_field(report, "metadataInflatedBytes"),
    Some(app_bytes.length()),
  )
  guard wb_p27_p28_json_field(report, "metadata") is Some(meta) else {
    fail("expected metadata")
  }
  assert_eq(wb_p27_p28_json_field(meta, "title"), Some(Json::null()))
  assert_eq(wb_p27_p28_str_field(meta, "application"), Some("Calc"))
  assert_false(
    session.opc.archive.verified_entries.contains("docProps/core.xml"),
  )
  assert_false(session.opc.archive.cache.contains("docProps/core.xml"))
}

///|
test "R5 C-02 selection summary exposes exact focus for merged reverse selection rollback" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    "<row r=\"4\"><c r=\"D4\" t=\"inlineStr\"><is><t>M</t></is></c></row>" +
    "<row r=\"5\"><c r=\"E5\" t=\"inlineStr\"><is><t>A</t></is></c></row>" +
    "</sheetData><mergeCells count=\"1\"><mergeCell ref=\"D4:F4\"/></mergeCells></worksheet>"
  let zip = wb_p27_p28_build_zip([
    ("xl/worksheets/sheet1.xml", "Sheet1", "visible", xml),
  ])
  let session = Session::open(zip, budget)
  defer session.close()
  let sheet = "xl/worksheets/sheet1.xml"
  ignore(session.select(session.revision, sheet, "E5"))
  let q1 = session.select(session.revision, sheet, "D4", extend_selection=true)
  guard wb_p27_p28_json_field(q1, "selection") is Some(sel1) else {
    fail("expected selection in query")
  }
  assert_eq(wb_p27_p28_str_field(sel1, "anchor"), Some("E5"))
  assert_eq(wb_p27_p28_str_field(sel1, "focus"), Some("D4"))
  assert_eq(wb_p27_p28_str_field(sel1, "address"), Some("D4:F5"))

  // Move selection elsewhere, then restore using anchor + focus with extend=true.
  ignore(session.select(session.revision, sheet, "A1"))
  let anchor = wb_p27_p28_str_field(sel1, "anchor").unwrap()
  let focus = wb_p27_p28_str_field(sel1, "focus").unwrap()
  ignore(session.select(session.revision, sheet, anchor))
  let restored = session.select(
    session.revision,
    sheet,
    focus,
    extend_selection=true,
  )
  guard wb_p27_p28_json_field(restored, "selection") is Some(sel_restored) else {
    fail("expected restored selection")
  }
  assert_eq(wb_p27_p28_str_field(sel_restored, "anchor"), Some("E5"))
  assert_eq(wb_p27_p28_str_field(sel_restored, "focus"), Some("D4"))
  assert_eq(wb_p27_p28_str_field(sel_restored, "address"), Some("D4:F5"))

  // Subsequent Shift-extend to C3 must keep anchor E5 and cover C3:F5.
  let extended = session.select(
    session.revision,
    sheet,
    "C3",
    extend_selection=true,
  )
  guard wb_p27_p28_json_field(extended, "selection") is Some(sel_ext) else {
    fail("expected extended selection")
  }
  assert_eq(wb_p27_p28_str_field(sel_ext, "anchor"), Some("E5"))
  assert_eq(wb_p27_p28_str_field(sel_ext, "focus"), Some("C3"))
  assert_eq(wb_p27_p28_str_field(sel_ext, "address"), Some("C3:F5"))
}

///|
test "R6 C-02 select exactAreas restores Name-Box and reverse merged selections without merge expansion" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    "<row r=\"1\"><c r=\"D1\" t=\"inlineStr\"><is><t>KEEP_D1</t></is></c></row>" +
    "<row r=\"4\"><c r=\"D4\" t=\"inlineStr\"><is><t>M</t></is></c></row>" +
    "<row r=\"5\"><c r=\"E5\" t=\"inlineStr\"><is><t>A</t></is></c></row>" +
    "</sheetData><mergeCells count=\"1\"><mergeCell ref=\"D4:F4\"/></mergeCells></worksheet>"
  let zip = wb_p27_p28_build_zip([
    ("xl/worksheets/sheet1.xml", "Sheet1", "visible", xml),
  ])
  let session = Session::open(zip, budget)
  defer session.close()
  let sheet = "xl/worksheets/sheet1.xml"

  // Name-Box selection E1:E10 intersects merged D4:F4; exact restore must NOT expand to D1:F10.
  ignore(session.select(session.revision, sheet, "A1"))
  let q_col = session.select(
    session.revision,
    sheet,
    "E1:E10",
    exact_areas=["E1:E10"],
    exact_anchor="E1",
    exact_focus="E10",
  )
  guard wb_p27_p28_json_field(q_col, "selection") is Some(sel_col) else {
    fail("expected selection")
  }
  assert_eq(wb_p27_p28_str_field(sel_col, "address"), Some("E1:E10"))
  assert_eq(wb_p27_p28_str_field(sel_col, "anchor"), Some("E1"))
  assert_eq(wb_p27_p28_str_field(sel_col, "focus"), Some("E10"))

  // Paste into restored E1:E10 writes to E1 and leaves D1 untouched.
  ignore(session.paste(session.revision, "PASTED"))
  let q_d1 = session.query(sheet=Some(sheet), range=Some("D1"))
  let q_e1 = session.query(sheet=Some(sheet), range=Some("E1"))
  assert_true(q_d1.stringify().contains("KEEP_D1"))
  assert_true(q_e1.stringify().contains("PASTED"))

  // Reverse merged selection D4:F5 (anchor E5, focus D4) restores exact endpoints for Shift-extend.
  ignore(session.select(session.revision, sheet, "A1"))
  let q_rev = session.select(
    session.revision,
    sheet,
    "D4:F5",
    exact_areas=["D4:F5"],
    exact_anchor="E5",
    exact_focus="D4",
  )
  guard wb_p27_p28_json_field(q_rev, "selection") is Some(sel_rev) else {
    fail("expected reverse selection")
  }
  assert_eq(wb_p27_p28_str_field(sel_rev, "address"), Some("D4:F5"))
  assert_eq(wb_p27_p28_str_field(sel_rev, "anchor"), Some("E5"))
  assert_eq(wb_p27_p28_str_field(sel_rev, "focus"), Some("D4"))
  let q_ext = session.select(
    session.revision,
    sheet,
    "C3",
    extend_selection=true,
  )
  guard wb_p27_p28_json_field(q_ext, "selection") is Some(sel_ext) else {
    fail("expected extended selection")
  }
  assert_eq(wb_p27_p28_str_field(sel_ext, "address"), Some("C3:F5"))
  assert_eq(wb_p27_p28_str_field(sel_ext, "anchor"), Some("E5"))
  assert_eq(wb_p27_p28_str_field(sel_ext, "focus"), Some("C3"))

  // Reject invalid exact selection inputs cleanly.
  let expect_err = fn(
    label : String,
    expected : String,
    run : () -> Unit raise,
  ) -> Unit raise {
    try run() catch {
      @failure.Failure(code~, ..) => assert_eq(code, expected)
      err => raise err
    } noraise {
      _ => fail("\{label}: expected \{expected}")
    }
  }
  expect_err("empty exactAreas", "invalid-address", () => {
    ignore(
      session.select(
        session.revision,
        sheet,
        "A1",
        exact_areas=[],
        exact_anchor="A1",
        exact_focus="A1",
      ),
    )
  })
  expect_err("anchor outside active area", "invalid-address", () => {
    ignore(
      session.select(
        session.revision,
        sheet,
        "E1:E10",
        exact_areas=["E1:E10"],
        exact_anchor="D1",
        exact_focus="E10",
      ),
    )
  })
  expect_err("exactAreas with extend", "invalid-operation", () => {
    ignore(
      session.select(
        session.revision,
        sheet,
        "E1:E10",
        extend_selection=true,
        exact_areas=["E1:E10"],
        exact_anchor="E1",
        exact_focus="E10",
      ),
    )
  })
}

///|
test "R7 A-35 selection preserves per-area reverse endpoints across select_exact restore" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let zip = wb_p27_p28_build_zip([
    ("xl/worksheets/sheet1.xml", "Sheet1", "visible", xml),
  ])
  let session = Session::open(zip, budget)
  defer session.close()
  let sheet = "xl/worksheets/sheet1.xml"

  ignore(session.select(session.revision, sheet, "C3"))
  ignore(session.select(session.revision, sheet, "A1", extend_selection=true))
  let q_multi = session.select(
    session.revision,
    sheet,
    "F6",
    append_selection=true,
  )
  guard wb_p27_p28_json_field(q_multi, "selection") is Some(sel_multi) else {
    fail("expected selection in multi-area query")
  }
  assert_eq(
    wb_p27_p28_json_field(sel_multi, "areaEndpoints"),
    Some(
      Json::array([
        { "anchor": "C3", "focus": "A1" },
        { "anchor": "F6", "focus": "F6" },
      ]),
    ),
  )

  ignore(session.select(session.revision, sheet, "B2"))
  let q_restored = session.select(
    session.revision,
    sheet,
    "F6",
    exact_areas=["A1:C3", "F6"],
    exact_anchor="F6",
    exact_focus="F6",
    exact_endpoints=[("C3", "A1"), ("F6", "F6")],
  )
  guard wb_p27_p28_json_field(q_restored, "selection") is Some(sel_restored) else {
    fail("expected restored selection")
  }
  assert_eq(
    wb_p27_p28_json_field(sel_restored, "areaEndpoints"),
    Some(
      Json::array([
        { "anchor": "C3", "focus": "A1" },
        { "anchor": "F6", "focus": "F6" },
      ]),
    ),
  )

  ignore(session.select(session.revision, sheet, "F6", append_selection=true))
  let q_ext = session.select(
    session.revision,
    sheet,
    "D4",
    extend_selection=true,
  )
  guard wb_p27_p28_json_field(q_ext, "selection") is Some(sel_ext) else {
    fail("expected extended selection")
  }
  assert_eq(wb_p27_p28_str_field(sel_ext, "anchor"), Some("C3"))
  assert_eq(wb_p27_p28_str_field(sel_ext, "focus"), Some("D4"))
  assert_eq(wb_p27_p28_str_field(sel_ext, "address"), Some("C3:D4"))

  let expect_err = fn(
    label : String,
    expected : String,
    run : () -> Unit raise,
  ) -> Unit raise {
    try run() catch {
      @failure.Failure(code~, ..) => assert_eq(code, expected)
      err => raise err
    } noraise {
      _ => fail("\{label}: expected \{expected}")
    }
  }
  expect_err("exactEndpoints length mismatch", "invalid-address", () => {
    ignore(
      session.select(
        session.revision,
        sheet,
        "F6",
        exact_areas=["A1:C3", "F6"],
        exact_anchor="F6",
        exact_focus="F6",
        exact_endpoints=[("F6", "F6")],
      ),
    )
  })
  expect_err("exactEndpoints outside area", "invalid-address", () => {
    ignore(
      session.select(
        session.revision,
        sheet,
        "F6",
        exact_areas=["A1:C3", "F6"],
        exact_anchor="F6",
        exact_focus="F6",
        exact_endpoints=[("D4", "A1"), ("F6", "F6")],
      ),
    )
  })
  expect_err("exactEndpoints last mismatch", "invalid-address", () => {
    ignore(
      session.select(
        session.revision,
        sheet,
        "F6",
        exact_areas=["A1:C3", "E5:F6"],
        exact_anchor="F6",
        exact_focus="F6",
        exact_endpoints=[("C3", "A1"), ("E5", "F6")],
      ),
    )
  })
  expect_err("exactEndpoints without exactAreas", "invalid-operation", () => {
    ignore(
      session.select(session.revision, sheet, "A1", exact_endpoints=[
        ("A1", "A1"),
      ]),
    )
  })
}

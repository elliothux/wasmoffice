///|
fn wb_p33_p34_build_zip(
  sheets : Array[(String, String, String)],
  styles_xml~ : Bytes = empty_cell_styles(),
  workbook_pr~ : String = "",
) -> Bytes {
  let overrides = StringBuilder()
  let sheet_decls = StringBuilder()
  let sheet_rels = StringBuilder()
  let entries : Array[(String, Bytes, Bool)] = []
  for idx, entry in sheets {
    let (id, name, xml) = entry
    let rel_id = "rId\{idx + 1}"
    let target = id.strip_prefix("xl/").unwrap_or(id).to_owned()
    overrides.write_string(
      "<Override PartName=\"/\{id}\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>",
    )
    sheet_decls.write_string(
      "<sheet name=\"\{name}\" sheetId=\"\{idx + 1}\" r:id=\"\{rel_id}\"/>",
    )
    sheet_rels.write_string(
      "<Relationship Id=\"\{rel_id}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"\{target}\"/>",
    )
    entries.push((id, @utf8.encode(xml), false))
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
        workbook_pr +
        "<sheets>" +
        sheet_decls.to_string() +
        "</sheets></workbook>",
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
fn wb_p33_str_cell(
  addr : String,
  text : String,
  style~ : String = "",
) -> String {
  let s_attr = if style.is_empty() { "" } else { " s=\"\{style}\"" }
  "<c r=\"\{addr}\"\{s_attr} t=\"inlineStr\"><is><t>\{text}</t></is></c>"
}

///|
fn wb_p33_num_cell(addr : String, value : String) -> String {
  "<c r=\"\{addr}\"><v>\{value}</v></c>"
}

///|
fn wb_p33_formula_cell(
  addr : String,
  formula : String,
  cached~ : String = "",
) -> String {
  let v_tag = if cached.is_empty() { "" } else { "<v>\{cached}</v>" }
  "<c r=\"\{addr}\"><f>\{formula}</f>\{v_tag}</c>"
}

///|
fn wb_p33_sheet_xml(rows : String, extra~ : String = "") -> String {
  "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
  rows +
  "</sheetData>" +
  extra +
  "</worksheet>"
}

///|
fn wb_p33_expect_anchor_err(
  action : () -> Unit raise @failure.Failure,
  expected_code : String,
  expected_a1 : String,
) -> Unit raise {
  let result : Result[Unit, @failure.Failure] = try {
    action()
    Ok(())
  } catch {
    err => Err(err)
  }
  match result {
    Ok(_) => fail("Expected failure '\{expected_code}' at \{expected_a1}")
    Err(@failure.Failure(code~, message~, part~, ..)) => {
      assert_eq(code, expected_code)
      assert_true(
        message.contains("anchor=") &&
        message.contains("\"sheetId\"") &&
        message.contains("\"row\"") &&
        message.contains("\"col\"") &&
        message.contains("\"a1\":\"\{expected_a1}\"") &&
        part.contains(expected_a1),
      )
    }
  }
}

///|
fn wb_p33_expect_err_code(
  action : () -> Unit raise @failure.Failure,
  expected_code : String,
) -> Unit raise {
  let result : Result[Unit, @failure.Failure] = try {
    action()
    Ok(())
  } catch {
    err => Err(err)
  }
  match result {
    Ok(_) => fail("Expected failure '\{expected_code}'")
    Err(@failure.Failure(code~, ..)) => assert_eq(code, expected_code)
  }
}

///|
test "p33 xlsx template whole-cell native types, formula injection guard, braces, and date1904" {
  let rows = "<row r=\"1\">" +
    wb_p33_str_cell("A1", "{{count}}") +
    wb_p33_str_cell("B1", "{{active}}") +
    wb_p33_str_cell("C1", "{{flag}}") +
    wb_p33_str_cell("D1", "{{name}}") +
    wb_p33_str_cell("E1", "{{danger}}") +
    wb_p33_str_cell("F1", "Hi {{name}} {ok}") +
    wb_p33_str_cell("G1", "{{when | date}}") +
    "</row>"
  let data : Json = {
    "count": 42.5,
    "active": true,
    "flag": false,
    "name": "Alice",
    "danger": "=1+1",
    "when": "2024-01-15",
  }
  let bytes1900 = wb_p33_p34_build_zip([
    ("xl/worksheets/sheet1.xml", "Sheet1", wb_p33_sheet_xml(rows)),
  ])
  let tmpl = Session::open(bytes1900, @archive.Budget::default())
  defer tmpl.close()
  let rev_before = tmpl.current_revision()
  let plan = tmpl.compile_template()
  let (out_bytes, diags) = plan.generate(data)
  assert_true(diags.is_empty())
  // Template session remains strictly read-only.
  assert_eq(tmpl.current_revision(), rev_before)
  assert_true(tmpl.sheets[0].cells["A1"].value == Text("{{count}}"))
  let out = Session::open(out_bytes, @archive.Budget::default())
  defer out.close()
  let s = out.sheets[0]
  assert_true(s.cells["A1"].value == Number(42.5))
  assert_true(s.cells["B1"].value == Boolean(true))
  assert_true(s.cells["C1"].value == Boolean(false))
  assert_true(s.cells["D1"].value == Text("Alice"))
  assert_true(s.cells["E1"].value == Text("=1+1"))
  assert_eq(s.cells["E1"].formula, None)
  assert_true(s.cells["F1"].value == Text("Hi Alice {ok}"))
  assert_true(s.cells["G1"].value == Number(45306.0))
  // Verify date1904 workbook serial difference (1462 days).
  let bytes1904 = wb_p33_p34_build_zip(
    [("xl/worksheets/sheet1.xml", "Sheet1", wb_p33_sheet_xml(rows))],
    workbook_pr="<workbookPr date1904=\"1\"/>",
  )
  let tmpl1904 = Session::open(bytes1904, @archive.Budget::default())
  defer tmpl1904.close()
  let (out1904_bytes, _) = tmpl1904.compile_template().generate(data)
  let out1904 = Session::open(out1904_bytes, @archive.Budget::default())
  defer out1904.close()
  assert_true(out1904.sheets[0].cells["G1"].value == Number(43844.0))
}

///|
test "p33 xlsx template row loop 0/1/3 items, formula shift, SUM expansion, $A$1, style, height, merge" {
  // Tax rate 0.25 ensures exact binary floating-point products for all test rows.
  let rows = "<row r=\"1\">" +
    wb_p33_num_cell("A1", "0.25") +
    wb_p33_str_cell("B1", "Qty") +
    wb_p33_str_cell("C1", "Price") +
    wb_p33_str_cell("D1", "LineTotal") +
    wb_p33_str_cell("E1", "Tax") +
    "</row>" +
    "<row r=\"2\">" +
    wb_p33_str_cell("A2", "{{#each lines}}") +
    "</row>" +
    "<row r=\"3\" ht=\"24\" customHeight=\"1\">" +
    wb_p33_str_cell("A3", "{{name}}") +
    wb_p33_str_cell("B3", "{{qty}}", style="1") +
    wb_p33_str_cell("C3", "{{price}}") +
    wb_p33_formula_cell("D3", "B3*C3") +
    wb_p33_formula_cell("E3", "D3*$A$1") +
    wb_p33_str_cell("F3", "{{note}}") +
    "</row>" +
    "<row r=\"4\">" +
    wb_p33_str_cell("A4", "{{/each}}") +
    "</row>" +
    "<row r=\"5\">" +
    wb_p33_str_cell("A5", "Subtotal") +
    wb_p33_formula_cell("D5", "SUM(D3:D3)") +
    wb_p33_formula_cell("E5", "SUM(E3:E3)") +
    "</row>" +
    "<row r=\"6\">" +
    wb_p33_str_cell("A6", "Grand") +
    wb_p33_formula_cell("D6", "D5+E5") +
    "</row>"
  let merges = "<mergeCells count=\"1\"><mergeCell ref=\"F3:G3\"/></mergeCells>"
  let bytes = wb_p33_p34_build_zip(
    [
      (
        "xl/worksheets/sheet1.xml",
        "Sheet1",
        wb_p33_sheet_xml(rows, extra=merges),
      ),
    ],
    styles_xml=wb_p27_p28_styled_xml(),
  )
  let tmpl = Session::open(bytes, @archive.Budget::default())
  defer tmpl.close()
  let plan = tmpl.compile_template()
  // 3 items
  let (out3_bytes, _) = plan.generate({
    "lines": [
      { "name": "A", "qty": 2, "price": 10, "note": "n1" },
      { "name": "B", "qty": 3, "price": 20, "note": "n2" },
      { "name": "C", "qty": 1, "price": 5, "note": "n3" },
    ],
  })
  let out3 = Session::open(out3_bytes, @archive.Budget::default())
  defer out3.close()
  let s3 = out3.sheets[0]
  assert_eq(s3.cells["D2"].formula, Some("B2*C2"))
  assert_eq(s3.cells["D3"].formula, Some("B3*C3"))
  assert_eq(s3.cells["D4"].formula, Some("B4*C4"))
  assert_eq(s3.cells["E2"].formula, Some("D2*$A$1"))
  assert_eq(s3.cells["E4"].formula, Some("D4*$A$1"))
  assert_eq(s3.cells["D5"].formula, Some("SUM(D2:D4)"))
  assert_eq(s3.cells["E5"].formula, Some("SUM(E2:E4)"))
  assert_eq(s3.cells["D6"].formula, Some("D5+E5"))
  assert_true(s3.cells["D2"].value == Number(20.0))
  assert_true(s3.cells["D3"].value == Number(60.0))
  assert_true(s3.cells["D4"].value == Number(5.0))
  assert_true(s3.cells["D5"].value == Number(85.0))
  assert_true(s3.cells["E5"].value == Number(21.25))
  assert_true(s3.cells["D6"].value == Number(106.25))
  assert_eq(s3.cells["B2"].style, 1)
  assert_eq(s3.cells["B4"].style, 1)
  assert_eq(s3.dimensions.rows.size(2), 24.0)
  assert_eq(s3.dimensions.rows.size(4), 24.0)
  assert_eq(s3.merges.length(), 3)
  assert_eq(s3.merges[0].name(), "F2:G2")
  assert_eq(s3.merges[2].name(), "F4:G4")
  // 1 item
  let (out1_bytes, _) = plan.generate({
    "lines": [{ "name": "Only", "qty": 4, "price": 7, "note": "solo" }],
  })
  let out1 = Session::open(out1_bytes, @archive.Budget::default())
  defer out1.close()
  let s1 = out1.sheets[0]
  assert_eq(s1.cells["D2"].formula, Some("B2*C2"))
  assert_true(s1.cells["D2"].value == Number(28.0))
  assert_eq(s1.cells["D3"].formula, Some("SUM(D2:D2)"))
  assert_true(s1.cells["D3"].value == Number(28.0))
  assert_eq(s1.cells["D4"].formula, Some("D3+E3"))
  assert_true(s1.cells["D4"].value == Number(35.0))
  // 0 items
  let (out0_bytes, _) = plan.generate({ "lines": [] })
  let out0 = Session::open(out0_bytes, @archive.Budget::default())
  defer out0.close()
  let s0 = out0.sheets[0]
  assert_true(s0.cells["A2"].value == Text("Subtotal"))
  assert_eq(s0.cells["D2"].formula, Some("SUM(0)"))
  assert_true(s0.cells["D2"].value == Number(0.0))
  assert_eq(s0.cells["D3"].formula, Some("D2+E2"))
  assert_true(s0.cells["D3"].value == Number(0.0))
  assert_true(s0.merges.is_empty())
}

///|
test "p33 xlsx template compile rejects cross-sheet, boundary merge, protected sheet, array zone, external ref, forbidden expr" {
  let cross_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" + wb_p33_str_cell("A1", "{{#each lines}}") + "</row>",
      ),
    ),
    (
      "xl/worksheets/sheet2.xml",
      "Sheet2",
      wb_p33_sheet_xml(
        "<row r=\"1\">" + wb_p33_str_cell("A1", "{{/each}}") + "</row>",
      ),
    ),
  ])
  let cross = Session::open(cross_bytes, @archive.Budget::default())
  defer cross.close()
  wb_p33_expect_anchor_err(
    () => ignore(cross.compile_template()),
    "cross-sheet-control",
    "A1",
  )
  let merge_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_str_cell("A1", "{{#each lines}}") +
        "</row>" +
        "<row r=\"2\">" +
        wb_p33_str_cell("A2", "{{name}}") +
        "</row>" +
        "<row r=\"3\">" +
        wb_p33_str_cell("A3", "{{/each}}") +
        "</row>",
        extra="<mergeCells count=\"1\"><mergeCell ref=\"A2:B3\"/></mergeCells>",
      ),
    ),
  ])
  let m_sess = Session::open(merge_bytes, @archive.Budget::default())
  defer m_sess.close()
  wb_p33_expect_anchor_err(
    () => ignore(m_sess.compile_template()),
    "invalid-template",
    "A2",
  )
  let prot_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_str_cell("A1", "{{#each lines}}") +
        "</row>" +
        "<row r=\"2\">" +
        wb_p33_str_cell("A2", "{{name}}") +
        "</row>" +
        "<row r=\"3\">" +
        wb_p33_str_cell("A3", "{{/each}}") +
        "</row>",
        extra="<sheetProtection sheet=\"1\"/>",
      ),
    ),
  ])
  let p_sess = Session::open(prot_bytes, @archive.Budget::default())
  defer p_sess.close()
  wb_p33_expect_anchor_err(
    () => ignore(p_sess.compile_template()),
    "protected-content",
    "A1",
  )
  let arr_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_str_cell("A1", "{{#each lines}}") +
        "</row>" +
        "<row r=\"2\">" +
        wb_p33_str_cell("A2", "{{name}}") +
        "</row>" +
        "<row r=\"3\">" +
        wb_p33_str_cell("A3", "{{/each}}") +
        "</row>" +
        "<row r=\"4\"><c r=\"A4\"><f t=\"array\" ref=\"A4:B5\">1+1</f><v>2</v></c></row>",
      ),
    ),
  ])
  let a_sess = Session::open(arr_bytes, @archive.Budget::default())
  defer a_sess.close()
  wb_p33_expect_anchor_err(
    () => ignore(a_sess.compile_template()),
    "protected-content",
    "A4",
  )
  let ext_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_str_cell("A1", "{{#each lines}}") +
        "</row>" +
        "<row r=\"2\">" +
        wb_p33_str_cell("A2", "{{name}}") +
        "</row>" +
        "<row r=\"3\">" +
        wb_p33_str_cell("A3", "{{/each}}") +
        "</row>" +
        "<row r=\"4\">" +
        wb_p33_formula_cell("A4", "[Book.xlsx]Sheet1!A1") +
        "</row>",
      ),
    ),
  ])
  let e_sess = Session::open(ext_bytes, @archive.Budget::default())
  defer e_sess.close()
  wb_p33_expect_anchor_err(
    () => ignore(e_sess.compile_template()),
    "unsupported-formula",
    "A4",
  )
  for
    bad in [
      "{{__proto__.polluted}}", "{{a.constructor}}", "{{a[0]}}", "{{fn()}}",
    ] {
    let f_bytes = wb_p33_p34_build_zip([
      (
        "xl/worksheets/sheet1.xml",
        "Sheet1",
        wb_p33_sheet_xml(
          "<row r=\"1\">" + wb_p33_str_cell("B1", bad) + "</row>",
        ),
      ),
    ])
    let f_sess = Session::open(f_bytes, @archive.Budget::default())
    defer f_sess.close()
    let expected = if bad.contains("[") || bad.contains("(") {
      "forbidden-expression"
    } else {
      "forbidden-path"
    }
    wb_p33_expect_anchor_err(
      () => ignore(f_sess.compile_template()),
      expected,
      "B1",
    )
  }
}

///|
test "p33 xlsx template maxExpandedUnits, maxDepth, image/output limits, missing policy diagnostics" {
  let loop_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_str_cell("A1", "{{#each items}}") +
        "</row>" +
        "<row r=\"2\">" +
        wb_p33_str_cell("A2", "{{v}}") +
        wb_p33_str_cell("B2", "{{opt}}") +
        "</row>" +
        "<row r=\"3\">" +
        wb_p33_str_cell("A3", "{{/each}}") +
        "</row>",
      ),
    ),
  ])
  let sess = Session::open(loop_bytes, @archive.Budget::default())
  defer sess.close()
  let limits3 : @template.TemplateLimits = {
    ..@template.TemplateLimits::default(),
    maxExpandedUnits: 3,
  }
  let plan3 = sess.compile_template(missing=Empty, limits=limits3)
  let (_, diags) = plan3.generate({
    "items": [{ "v": 1 }, { "v": 2 }, { "v": 3 }],
  })
  assert_eq(diags.length(), 3)
  wb_p33_expect_err_code(
    () => {
      ignore(
        plan3.generate({
          "items": [{ "v": 1 }, { "v": 2 }, { "v": 3 }, { "v": 4 }],
        }),
      )
    },
    "limit-exceeded",
  )
  // Image byte limit boundary + 1
  let img_lim : @template.TemplateLimits = {
    ..@template.TemplateLimits::default(),
    maxDecodedImageBytes: 4,
  }
  let img_plan = sess.compile_template(missing=Empty, limits=img_lim)
  ignore(img_plan.generate({ "items": [] }, images=Map([("ok", b"1234")])))
  wb_p33_expect_err_code(
    () => {
      ignore(
        img_plan.generate({ "items": [] }, images=Map([("big", b"12345")])),
      )
    },
    "limit-exceeded",
  )
  // Output byte limit
  let out_lim : @template.TemplateLimits = {
    ..@template.TemplateLimits::default(),
    maxOutputBytes: 64,
  }
  let out_plan = sess.compile_template(missing=Empty, limits=out_lim)
  wb_p33_expect_err_code(
    () => ignore(out_plan.generate({ "items": [] })),
    "limit-exceeded",
  )
  // Nested depth boundary (2 passes, 3 fails at maxDepth=2)
  let nested2 = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_str_cell("A1", "{{#each a}}") +
        "</row>" +
        "<row r=\"2\">" +
        wb_p33_str_cell("A2", "{{#each b}}") +
        "</row>" +
        "<row r=\"3\">" +
        wb_p33_str_cell("A3", "{{x}}") +
        "</row>" +
        "<row r=\"4\">" +
        wb_p33_str_cell("A4", "{{/each}}") +
        "</row>" +
        "<row r=\"5\">" +
        wb_p33_str_cell("A5", "{{/each}}") +
        "</row>",
      ),
    ),
  ])
  let n2_sess = Session::open(nested2, @archive.Budget::default())
  defer n2_sess.close()
  let d2 : @template.TemplateLimits = {
    ..@template.TemplateLimits::default(),
    maxDepth: 2,
  }
  ignore(n2_sess.compile_template(limits=d2))
  let d1 : @template.TemplateLimits = {
    ..@template.TemplateLimits::default(),
    maxDepth: 1,
  }
  wb_p33_expect_anchor_err(
    () => ignore(n2_sess.compile_template(limits=d1)),
    "limit-exceeded",
    "A2",
  )
}

///|
test "p34 xlsx execute_batch compound undo/redo, selection restore, failure rollback, disallowed ops, no-op, dry_run" {
  let bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"2\">" +
        wb_p33_num_cell("A2", "1") +
        wb_p33_num_cell("B2", "2") +
        wb_p33_formula_cell("C2", "A2+B2", cached="3") +
        "</row>",
      ),
    ),
  ])
  let session = Session::open(bytes, @archive.Budget::default())
  defer session.close()
  let sid = "xl/worksheets/sheet1.xml"
  ignore(session.select(0, sid, "D5"))
  assert_eq(session.selection.1.name(), "D5")
  // clone_candidate preserves state without sharing mutability
  let cloned = session.clone_candidate()
  defer cloned.close()
  assert_eq(cloned.revision, 0)
  assert_eq(cloned.selection.1.name(), "D5")
  ignore(cloned.replace(0, sid, "A2", [["99"]]))
  assert_true(session.sheets[0].cells["A2"].value == Number(1.0))
  // Precondition checks raise
  wb_p33_expect_err_code(
    () => {
      ignore(
        session.execute_batch(9, "stale", [
          { "operation": "setXlsxCell", "address": "A2", "value": 1 },
        ]),
      )
    },
    "revision-conflict",
  )
  wb_p33_expect_err_code(
    () => ignore(session.execute_batch(0, "empty", [])),
    "invalid-operation",
  )
  wb_p33_expect_err_code(
    () => {
      ignore(
        session.execute_batch(0, "a".repeat(257), [
          { "operation": "setXlsxCell", "address": "A2", "value": 1 },
        ]),
      )
    },
    "invalid-operation",
  )
  let too_many : Array[Json] = Array::make(65, {
    "operation": "setXlsxCell",
    "address": "A2",
    "value": 1,
  })
  wb_p33_expect_err_code(
    () => ignore(session.execute_batch(0, "too many", too_many)),
    "invalid-operation",
  )
  // dry_run returns candidateBytes without touching live session
  let dry = session.execute_batch(
    0,
    "preview update",
    [
      { "operation": "setXlsxCell", "sheet": sid, "address": "A2", "value": 10 },
      { "operation": "setXlsxCell", "sheet": sid, "address": "B2", "value": 20 },
    ],
    dry_run=true,
  )
  assert_false(dry.committed)
  assert_true(dry.dryRun)
  assert_true(dry.changed)
  assert_eq(dry.revision, 0)
  assert_true(session.sheets[0].cells["A2"].value == Number(1.0))
  assert_eq(session.history.length(), 0)
  let preview = Session::open(
    dry.candidateBytes.unwrap(),
    @archive.Budget::default(),
  )
  defer preview.close()
  assert_true(preview.sheets[0].cells["A2"].value == Number(10.0))
  assert_true(preview.sheets[0].cells["B2"].value == Number(20.0))
  assert_true(preview.sheets[0].cells["C2"].value == Number(30.0))
  // Commit compound batch: single revision bump, 1 history entry, final recalc C2=30
  let res = session.execute_batch(0, "update inputs", [
    { "operation": "setXlsxCell", "sheet": sid, "address": "A2", "value": 10 },
    { "operation": "setXlsxCell", "sheet": sid, "address": "B2", "value": 20 },
  ])
  assert_true(res.committed)
  assert_true(res.changed)
  assert_true(res.error is None)
  assert_eq(res.revision, 1)
  assert_eq(res.contentRevision, 1)
  assert_eq(session.revision, 1)
  assert_eq(session.content_revision, 1)
  assert_eq(session.history.length(), 1)
  assert_true(session.sheets[0].cells["A2"].value == Number(10.0))
  assert_true(session.sheets[0].cells["B2"].value == Number(20.0))
  assert_true(session.sheets[0].cells["C2"].value == Number(30.0))
  assert_eq(session.selection.1.name(), "B2")
  // 1 undo restores BOTH cells, formula cached value, and selection D5
  ignore(session.undo(1))
  assert_eq(session.revision, 2)
  assert_eq(session.content_revision, 0)
  assert_true(session.sheets[0].cells["A2"].value == Number(1.0))
  assert_true(session.sheets[0].cells["B2"].value == Number(2.0))
  assert_true(session.sheets[0].cells["C2"].value == Number(3.0))
  assert_eq(session.sheets[0].cells["C2"].formula, Some("A2+B2"))
  assert_eq(session.selection.1.name(), "D5")
  // 1 redo reapplies BOTH cells, formula cached value, and selection B2
  ignore(session.undo(2, redo=true))
  assert_eq(session.revision, 3)
  assert_eq(session.content_revision, 1)
  assert_true(session.sheets[0].cells["A2"].value == Number(10.0))
  assert_true(session.sheets[0].cells["B2"].value == Number(20.0))
  assert_true(session.sheets[0].cells["C2"].value == Number(30.0))
  assert_eq(session.selection.1.name(), "B2")
  // Step-2 failure leaves live session identical
  let fail_oob = session.execute_batch(3, "bad step 2", [
    { "operation": "setXlsxCell", "sheet": sid, "address": "A2", "value": 999 },
    { "operation": "setXlsxCell", "sheet": sid, "address": "XFE1", "value": 1 },
  ])
  assert_false(fail_oob.committed)
  assert_eq(fail_oob.error.unwrap().stepIndex, 1)
  assert_eq(fail_oob.error.unwrap().code, "invalid-address")
  assert_eq(session.revision, 3)
  assert_true(session.sheets[0].cells["A2"].value == Number(10.0))
  // Nested batch & disallowed ops rejected
  for
    bad_op in [
      "executeBatchXlsx", "saveXlsx", "exportXlsxCsv", "undoXlsx", "redoXlsx", "openXlsx",
      "createXlsx",
    ] {
    let rej = session.execute_batch(3, "bad op", [{ "operation": bad_op }])
    assert_false(rej.committed)
    assert_eq(rej.error.unwrap().code, "disallowed-operation")
    assert_eq(session.revision, 3)
  }
  // No-op batch pushes 0 history and does not bump revision
  let h_before = session.history.length()
  let noop = session.execute_batch(3, "roundtrip noop", [
    { "operation": "setXlsxCell", "sheet": sid, "address": "A2", "value": 55 },
    { "operation": "setXlsxCell", "sheet": sid, "address": "A2", "value": 10 },
  ])
  assert_false(noop.changed)
  assert_eq(session.revision, 3)
  assert_eq(session.history.length(), h_before)
  // Protected cell failure in step 2 (unlocked A1 in step 1, locked B1 in step 2) leaves live session identical
  let prot_styles = @utf8.encode(
    "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyProtection=\"1\"><protection locked=\"0\"/></xf></cellXfs></styleSheet>",
  )
  let p_bytes = wb_p33_p34_build_zip(
    [
      (
        "xl/worksheets/sheet1.xml",
        "Sheet1",
        wb_p33_sheet_xml(
          "<row r=\"1\"><c r=\"A1\" s=\"1\"><v>5</v></c>" +
          wb_p33_num_cell("B1", "6") +
          "</row>",
          extra="<sheetProtection sheet=\"1\"/>",
        ),
      ),
    ],
    styles_xml=prot_styles,
  )
  let p_sess = Session::open(p_bytes, @archive.Budget::default())
  defer p_sess.close()
  let p_fail = p_sess.execute_batch(0, "hit protected step 2", [
    { "operation": "setXlsxCell", "sheet": sid, "address": "A1", "value": 99 },
    { "operation": "setXlsxCell", "sheet": sid, "address": "B1", "value": 100 },
  ])
  assert_false(p_fail.committed)
  assert_eq(p_fail.error.unwrap().stepIndex, 1)
  assert_eq(p_fail.error.unwrap().code, "protected-content")
  assert_eq(p_sess.revision, 0)
  assert_eq(p_sess.history.length(), 0)
  assert_true(p_sess.sheets[0].cells["A1"].value == Number(5.0))
}

///|
test "p34 xlsx execute_batch retains full undo when session already has 100 history entries" {
  let bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_num_cell("A1", "0") +
        wb_p33_num_cell("B1", "10") +
        wb_p33_num_cell("C1", "20") +
        "</row>",
      ),
    ),
  ])
  let session = Session::open(bytes, @archive.Budget::default())
  defer session.close()
  let sid = "xl/worksheets/sheet1.xml"
  for i = 1; i <= 100; i = i + 1 {
    ignore(session.replace(session.revision, sid, "A1", [[i.to_string()]]))
  }
  assert_eq(session.history.length(), 100)
  let res = session.execute_batch(session.revision, "full-ring-batch", [
    { "operation": "setXlsxCell", "sheet": sid, "address": "B1", "value": 111 },
    { "operation": "setXlsxCell", "sheet": sid, "address": "C1", "value": 222 },
  ])
  assert_true(res.committed && res.changed && res.error is None)
  assert_eq(session.history.length(), 100)
  assert_true(session.sheets[0].cells["B1"].value == Number(111.0))
  assert_true(session.sheets[0].cells["C1"].value == Number(222.0))
  ignore(session.undo(session.revision))
  assert_true(session.sheets[0].cells["B1"].value == Number(10.0))
  assert_true(session.sheets[0].cells["C1"].value == Number(20.0))
}

///|
test "p33 xlsx template loop preserves sparse empty rows, cross-gap formulas, merges, and empty arrays" {
  let bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_str_cell("A1", "Header") +
        wb_p33_formula_cell("B1", "A2") +
        "</row>" +
        // Row 2 is intentionally implicit/unstored blank.
        "<row r=\"3\">" +
        wb_p33_str_cell("A3", "AfterGap") +
        wb_p33_formula_cell("B3", "A2") +
        "</row>" +
        "<row r=\"4\">" +
        wb_p33_str_cell("A4", "{{#each items}}") +
        "</row>" +
        "<row r=\"5\">" +
        wb_p33_str_cell("A5", "{{name}}") +
        wb_p33_num_cell("B5", "1") +
        "</row>" +
        "<row r=\"6\">" +
        wb_p33_str_cell("A6", "{{/each}}") +
        "</row>" +
        // Row 7 is intentionally implicit/unstored blank.
        "<row r=\"8\">" +
        wb_p33_str_cell("A8", "Total") +
        wb_p33_formula_cell("B8", "SUM(B5:B5)") +
        wb_p33_formula_cell("C8", "A2") +
        "</row>",
        extra="<mergeCells count=\"1\"><mergeCell ref=\"A8:A9\"/></mergeCells>",
      ),
    ),
  ])
  let tmpl = Session::open(bytes, @archive.Budget::default())
  defer tmpl.close()
  let plan = tmpl.compile_template()
  let (non_empty_bytes, _) = plan.generate({
    "items": [{ "name": "Alpha" }, { "name": "Beta" }],
  })
  let out = Session::open(non_empty_bytes, @archive.Budget::default())
  defer out.close()
  let s = out.sheets[0]
  assert_true(s.cells["A3"].value == Text("AfterGap"))
  assert_eq(s.cells["B1"].formula, Some("A2"))
  assert_eq(s.cells["B3"].formula, Some("A2"))
  // Loop rows 4,5,6 expand to 4,5 (2 items), row 7 blank stays row 6, row 8 shifts to row 7.
  assert_true(s.cells["A4"].value == Text("Alpha"))
  assert_true(s.cells["A5"].value == Text("Beta"))
  assert_true(s.cells["A7"].value == Text("Total"))
  assert_eq(s.cells["B7"].formula, Some("SUM(B4:B5)"))
  assert_eq(s.cells["C7"].formula, Some("A2"))
  assert_true(s.merges.iter().any(m => m.name() == "A7:A8"))

  // Empty array loop deletes control rows & body, preserves row 2 gap, and shifts row 8 to row 5.
  let (empty_bytes, _) = plan.generate({ "items": [] })
  let empty_out = Session::open(empty_bytes, @archive.Budget::default())
  defer empty_out.close()
  let es = empty_out.sheets[0]
  assert_true(es.cells["A3"].value == Text("AfterGap"))
  assert_eq(es.cells["B1"].formula, Some("A2"))
  assert_eq(es.cells["B3"].formula, Some("A2"))
  assert_true(es.cells["A5"].value == Text("Total"))
  assert_eq(es.cells["B5"].formula, Some("SUM(0)"))
  assert_eq(es.cells["C5"].formula, Some("A2"))
  assert_true(es.merges.iter().any(m => m.name() == "A5:A6"))
}

///|
test "p34 xlsx execute_batch rejects over-budget merged history during dry_run preview" {
  let bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" + wb_p33_str_cell("A1", "init") + "</row>",
      ),
    ),
  ])
  let session = Session::open(bytes, @archive.Budget::default())
  defer session.close()
  let sid = "xl/worksheets/sheet1.xml"
  let big_a = "A".repeat(32000)
  let big_b = "B".repeat(32000)
  let cmds : Array[Json] = []
  for i = 0; i < 40; i = i + 1 {
    let val = if i % 2 == 0 { big_a } else { big_b }
    cmds.push({
      "operation": "setXlsxCell",
      "sheet": sid,
      "address": "A1",
      "value": val,
    })
  }
  let dry = session.execute_batch(0, "over-budget-dry", cmds, dry_run=true)
  assert_false(dry.committed)
  assert_true(dry.dryRun)
  assert_false(dry.changed)
  assert_true(dry.candidateBytes is None)
  let dry_err = dry.error.unwrap()
  assert_eq(dry_err.code, "limit-exceeded")
  let committed = session.execute_batch(
    0,
    "over-budget-commit",
    cmds,
    dry_run=false,
  )
  assert_false(committed.committed)
  assert_false(committed.dryRun)
  let commit_err = committed.error.unwrap()
  assert_eq(commit_err.code, dry_err.code)
  assert_eq(commit_err.message, dry_err.message)
  assert_eq(commit_err.stepIndex, dry_err.stepIndex)
  assert_eq(session.revision, 0)
  assert_eq(session.history.length(), 0)
  assert_true(session.sheets[0].cells["A1"].value == Text("init"))
}

///|
test "p34 xlsx execute_batch summary emits beforeFormula and afterFormula on formula changes" {
  let bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
        "<row r=\"2\"><c r=\"A2\"><v>1</v></c><c r=\"B2\"><f>A2*2</f><v>2</v></c><c r=\"C2\"><f>1+1</f><v>2</v></c></row>",
      ),
    ),
  ])
  let session = Session::open(bytes, @archive.Budget::default())
  defer session.close()
  let sid = "xl/worksheets/sheet1.xml"
  let cmds : Array[Json] = [
    { "operation": "setXlsxCell", "sheet": sid, "address": "B2", "value": 2 },
    {
      "operation": "setXlsxCell",
      "sheet": sid,
      "address": "C2",
      "value": "=4/2",
    },
  ]
  let dry = session.execute_batch(0, "formula-summary", cmds, dry_run=true)
  assert_true(dry.changed)
  guard dry.summary is Object(sum) else { fail("expected object summary") }
  guard sum.get("cells") is Some(Array(cells)) else {
    fail("expected cells array")
  }
  assert_eq(cells.length(), 2)
  guard cells[0] is Object(b2) else { fail("expected B2 object") }
  assert_eq(b2.get("address"), Some(Json("B2")))
  assert_eq(b2.get("beforeFormula"), Some(Json("=A2*2")))
  assert_eq(b2.get("afterFormula"), Some(Json::null()))
  guard cells[1] is Object(c2) else { fail("expected C2 object") }
  assert_eq(c2.get("address"), Some(Json("C2")))
  assert_eq(c2.get("beforeFormula"), Some(Json("=1+1")))
  assert_eq(c2.get("afterFormula"), Some(Json("=4/2")))
}

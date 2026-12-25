///|
test "p35 xlsx diff detects different formula with same displayed value" {
  let left_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_num_cell("A1", "4") +
        wb_p33_formula_cell("B1", "SUM(A1:A2)", cached="10") +
        wb_p33_num_cell("C1", "10") +
        "</row><row r=\"2\">" +
        wb_p33_num_cell("A2", "6") +
        "</row>",
      ),
    ),
  ])
  let right_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_num_cell("A1", "4") +
        wb_p33_formula_cell("B1", "A1+A2", cached="10") +
        wb_p33_formula_cell("C1", "5+5", cached="10") +
        "</row><row r=\"2\">" +
        wb_p33_num_cell("A2", "6") +
        "</row>",
      ),
    ),
  ])
  let left = Session::open(left_bytes, @archive.Budget::default())
  defer left.close()
  let diff = left.compare_xlsx(right_bytes, @archive.Budget::default())
  defer diff.close()
  assert_false(diff.is_truncated())
  assert_eq(diff.total(), 2)
  let items = diff.items_slice(0, 10)
  assert_eq(items[0].kind, "formula")
  assert_false(items[0].recalcImpact)
  assert_eq(
    items[0].leftAnchor,
    Some({ "sheet": "Sheet1", "row": 1, "col": 2, "ref": "B1" }),
  )
  assert_eq(
    items[0].rightAnchor,
    Some({ "sheet": "Sheet1", "row": 1, "col": 2, "ref": "B1" }),
  )
  assert_eq(items[1].kind, "formula")
  assert_false(items[1].recalcImpact)
  assert_eq(
    items[1].rightAnchor,
    Some({ "sheet": "Sheet1", "row": 1, "col": 3, "ref": "C1" }),
  )
  assert_eq(
    items[1].details.bind(d => {
      match d {
        Object(m) => m.get("valueChanged")
        _ => None
      }
    }),
    Some(Json(false)),
  )
}

///|
test "p35 xlsx diff flags direct value edit separately from dependent formula recalcImpact" {
  let base_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_num_cell("A1", "2") +
        wb_p33_num_cell("B1", "3") +
        wb_p33_formula_cell("C1", "A1+B1", cached="5") +
        "</row>",
      ),
    ),
  ])
  let right_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_num_cell("A1", "10") +
        wb_p33_num_cell("B1", "3") +
        wb_p33_formula_cell("C1", "A1+B1", cached="13") +
        "</row>",
      ),
    ),
  ])
  let left = Session::open(base_bytes, @archive.Budget::default())
  defer left.close()
  let rev_before = left.current_revision()
  let hist_before = left.history.length()
  let diff = left.compare_xlsx(right_bytes, @archive.Budget::default())
  defer diff.close()
  assert_eq(diff.total(), 2)
  let items = diff.items_slice(0, 10)
  assert_eq(items[0].kind, "value")
  assert_false(items[0].recalcImpact)
  assert_eq(
    items[0].leftAnchor,
    Some({ "sheet": "Sheet1", "row": 1, "col": 1, "ref": "A1" }),
  )
  assert_eq(items[1].kind, "value")
  assert_true(items[1].recalcImpact)
  assert_eq(
    items[1].leftAnchor,
    Some({ "sheet": "Sheet1", "row": 1, "col": 3, "ref": "C1" }),
  )
  // Zero-write check on left session.
  assert_eq(left.current_revision(), rev_before)
  assert_eq(left.history.length(), hist_before)
  assert_true(left.sheets[0].cells["A1"].value == Number(2.0))
}

///|
test "p35 xlsx diff detects style and number format only changes" {
  let numfmt_styles = @utf8.encode(
    "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"0.00\"/></numFmts><fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/><xf numFmtId=\"164\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/></cellXfs></styleSheet>",
  )
  let left_bytes = wb_p33_p34_build_zip(
    [
      (
        "xl/worksheets/sheet1.xml",
        "Sheet1",
        wb_p33_sheet_xml(
          "<row r=\"1\">" + wb_p33_num_cell("A1", "10") + "</row>",
        ),
      ),
    ],
    styles_xml=numfmt_styles,
  )
  let right_bytes = wb_p33_p34_build_zip(
    [
      (
        "xl/worksheets/sheet1.xml",
        "Sheet1",
        wb_p33_sheet_xml("<row r=\"1\"><c r=\"A1\" s=\"1\"><v>10</v></c></row>"),
      ),
    ],
    styles_xml=numfmt_styles,
  )
  let left = Session::open(left_bytes, @archive.Budget::default())
  defer left.close()
  let right = Session::open(right_bytes, @archive.Budget::default())
  defer right.close()
  let diff = compare_xlsx_session(left, right)
  defer diff.close()
  assert_eq(diff.total(), 1)
  let item = diff.items_slice(0, 5)[0]
  assert_eq(item.kind, "format")
  assert_false(item.recalcImpact)
  assert_eq(
    item.leftAnchor,
    Some({ "sheet": "Sheet1", "row": 1, "col": 1, "ref": "A1" }),
  )
  // Zero-write check on both sessions.
  assert_eq(left.current_revision(), 0)
  assert_eq(right.current_revision(), 0)
  assert_eq(left.history.length(), 0)
  assert_eq(right.history.length(), 0)
}

///|
test "p35 xlsx diff reports added and removed sheets by name" {
  let left_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Shared",
      wb_p33_sheet_xml("<row r=\"1\">" + wb_p33_num_cell("A1", "1") + "</row>"),
    ),
    (
      "xl/worksheets/sheet2.xml",
      "OldSheet",
      wb_p33_sheet_xml("<row r=\"1\">" + wb_p33_num_cell("A1", "2") + "</row>"),
    ),
  ])
  let right_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Shared",
      wb_p33_sheet_xml("<row r=\"1\">" + wb_p33_num_cell("A1", "1") + "</row>"),
    ),
    (
      "xl/worksheets/sheet2.xml",
      "NewSheet",
      wb_p33_sheet_xml("<row r=\"1\">" + wb_p33_num_cell("A1", "3") + "</row>"),
    ),
  ])
  let left = Session::open(left_bytes, @archive.Budget::default())
  defer left.close()
  let diff = left.compare_xlsx(right_bytes, @archive.Budget::default())
  defer diff.close()
  assert_eq(diff.total(), 2)
  let items = diff.items_slice(0, 10)
  assert_eq(items[0].kind, "sheet-delete")
  assert_eq(
    items[0].leftAnchor,
    Some({ "sheet": "OldSheet", "row": 1, "col": 1, "ref": "A1" }),
  )
  assert_eq(items[0].rightAnchor, None)
  assert_eq(items[1].kind, "sheet-insert")
  assert_eq(items[1].leftAnchor, None)
  assert_eq(
    items[1].rightAnchor,
    Some({ "sheet": "NewSheet", "row": 1, "col": 1, "ref": "A1" }),
  )
}

///|
test "p35 xlsx diff enforces budget truncation, unrefinedRanges, and bounded pagination" {
  let left_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_num_cell("A1", "1") +
        wb_p33_num_cell("B1", "2") +
        wb_p33_num_cell("C1", "3") +
        wb_p33_num_cell("D1", "4") +
        "</row>",
      ),
    ),
  ])
  let right_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" +
        wb_p33_num_cell("A1", "11") +
        wb_p33_num_cell("B1", "22") +
        wb_p33_num_cell("C1", "33") +
        wb_p33_num_cell("D1", "44") +
        "</row>",
      ),
    ),
  ])
  let left = Session::open(left_bytes, @archive.Budget::default())
  defer left.close()
  // Truncate via max_diffs = 2
  let diff_capped = left.compare_xlsx(
    right_bytes,
    @archive.Budget::default(),
    diff_budget=XlsxDiffBudget::new(max_cells=50, max_diffs=2),
  )
  defer diff_capped.close()
  assert_true(diff_capped.is_truncated())
  assert_eq(diff_capped.total(), 2)
  assert_false(diff_capped.unrefined_ranges().is_empty())
  // Truncate via max_cells = 2
  let cell_capped = left.compare_xlsx(
    right_bytes,
    @archive.Budget::default(),
    diff_budget=XlsxDiffBudget::new(max_cells=2, max_diffs=50),
  )
  defer cell_capped.close()
  assert_true(cell_capped.is_truncated())
  assert_eq(cell_capped.total(), 2)
  assert_false(cell_capped.unrefined_ranges().is_empty())
  // Full diff + pagination
  let full = left.compare_xlsx(right_bytes, @archive.Budget::default())
  defer full.close()
  assert_false(full.is_truncated())
  assert_eq(full.total(), 4)
  assert_eq(full.items_slice(0, 2).length(), 2)
  assert_eq(full.items_slice(2, 2).length(), 2)
  assert_eq(full.items_slice(4, 2).length(), 0)
  let page_json = full.page(1, 2, diff_id="diff-test")
  guard page_json is Object(fields) else { fail("Expected object page JSON") }
  assert_eq(fields.get("diffId"), Some(Json("diff-test")))
  assert_eq(fields.get("total"), Some(Json(4)))
  assert_eq(fields.get("offset"), Some(Json(1)))
  assert_eq(fields.get("limit"), Some(Json(2)))
  assert_eq(fields.get("truncated"), Some(Json(false)))
  // Zero-write check against invalid budget / bad bytes
  wb_p33_expect_err_code(
    () => ignore(XlsxDiffBudget::new(max_cells=0, max_diffs=10)),
    "invalid-operation",
  )
  wb_p33_expect_err_code(
    () => ignore(left.compare_xlsx(b"not-a-zip", @archive.Budget::default())),
    "malformed-package",
  )
}

///|
test "p35 xlsx diff reports column width and row height changes" {
  let left_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      wb_p33_sheet_xml(
        "<row r=\"1\">" + wb_p33_num_cell("A1", "100") + "</row>",
      ),
    ),
  ])
  let right_bytes = wb_p33_p34_build_zip([
    (
      "xl/worksheets/sheet1.xml",
      "Sheet1",
      "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
      "<cols><col min=\"1\" max=\"1\" width=\"24\" customWidth=\"1\"/></cols>" +
      "<sheetData><row r=\"1\" ht=\"30\" customHeight=\"1\">" +
      wb_p33_num_cell("A1", "100") +
      "</row></sheetData></worksheet>",
    ),
  ])
  let left = Session::open(left_bytes, @archive.Budget::default())
  defer left.close()
  let diff = left.compare_xlsx(right_bytes, @archive.Budget::default())
  defer diff.close()
  let has_col = diff.items
    .iter()
    .any(item => {
      item.kind == "format" &&
      item.details is Some(Object(m)) &&
      m.get("changedFields") is Some(Array([String("columnWidth")]))
    })
  let has_row = diff.items
    .iter()
    .any(item => {
      item.kind == "format" &&
      item.details is Some(Object(m)) &&
      m.get("changedFields") is Some(Array([String("rowHeight")]))
    })
  assert_true(has_col)
  assert_true(has_row)
}

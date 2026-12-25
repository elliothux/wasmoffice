///|
fn diff_test_items(
  diff : DocxDiffSession,
) -> Array[DocxDiffItem] raise @failure.Failure {
  ignore(diff.page(0, 500))
  diff.items
}

///|
fn diff_test_doc(
  body_xml : String,
  pg_sz~ : String = "<w:pgSz w:w=\"12240\" w:h=\"15840\"/>",
  pg_mar~ : String = "<w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/>",
) -> Session raise @failure.Failure {
  let ct = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>" +
    "</Types>"
  let root_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
    "</Relationships>"
  let doc_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>" +
    "</Relationships>"
  let doc = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>" +
    body_xml +
    "<w:sectPr>" +
    pg_sz +
    pg_mar +
    "</w:sectPr></w:body></w:document>"
  let parts : Map[String, Bytes] = Map::from_array([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("word/_rels/document.xml.rels", @utf8.encode(doc_rels)),
    ("word/document.xml", @utf8.encode(doc)),
    ("word/styles.xml", @utf8.encode(default_docx_styles())),
  ])
  Session::open_package(@opc.Package::create(parts, @archive.Budget::default()))
}

///|
fn diff_test_para(text : String) -> String {
  "<w:p><w:r><w:t>" + text + "</w:t></w:r></w:p>"
}

///|
fn diff_test_table(rows : Array[String]) -> String {
  "<w:tbl><w:tblGrid><w:gridCol w:w=\"3000\"/><w:gridCol w:w=\"3000\"/></w:tblGrid>" +
  rows.join("") +
  "</w:tbl>"
}

///|
fn diff_test_cell(text : String, props~ : String = "") -> String {
  let tc_pr = if props.is_empty() {
    ""
  } else {
    "<w:tcPr>" + props + "</w:tcPr>"
  }
  "<w:tc>" + tc_pr + diff_test_para(text) + "</w:tc>"
}

///|
test "p35 diff detects paragraph insert and delete with adjacent anchors" {
  let left = p33_build_docx(
    diff_test_para("Alpha") + diff_test_para("Beta") + diff_test_para("Gamma"),
  )
  defer left.close()
  let right = p33_build_docx(
    diff_test_para("Alpha") +
    diff_test_para("Inserted") +
    diff_test_para("Gamma") +
    diff_test_para("Tail"),
  )
  defer right.close()
  let diff = left.compare_docx_session(right)
  defer diff.close()
  assert_false(diff.truncated)
  assert_true(diff.unrefined_ranges.is_empty())
  let items = diff_test_items(diff)
  assert_true(
    items.any(it => it.kind == "replace" && it.summary.contains("Beta")),
  )
  assert_true(
    items.any(it => {
      it.kind == "insert" &&
      it.summary.contains("Tail") &&
      it.leftAnchor is Some(_) &&
      it.rightAnchor is Some(_) &&
      it.locatable
    }),
  )
  // Pure delete test.
  let right_del = p33_build_docx(
    diff_test_para("Alpha") + diff_test_para("Gamma"),
  )
  defer right_del.close()
  let diff_del = left.compare_docx_session(right_del)
  defer diff_del.close()
  let del_items = diff_test_items(diff_del)
  assert_eq(del_items.length(), 1)
  assert_eq(del_items[0].kind, "delete")
  assert_true(del_items[0].leftAnchor is Some(_))
  assert_true(del_items[0].rightAnchor is Some(_))
  assert_true(del_items[0].locatable)
}

///|
test "p35 diff aligns duplicate paragraphs deterministically" {
  let left = p33_build_docx(
    diff_test_para("Header") +
    diff_test_para("Repeat") +
    diff_test_para("Repeat") +
    diff_test_para("Footer"),
  )
  defer left.close()
  let right = p33_build_docx(
    diff_test_para("Header") +
    diff_test_para("Repeat") +
    diff_test_para("Middle") +
    diff_test_para("Repeat") +
    diff_test_para("Footer"),
  )
  defer right.close()
  let diff = left.compare_docx_session(right)
  defer diff.close()
  let items = diff_test_items(diff)
  assert_eq(items.length(), 1)
  assert_eq(items[0].kind, "insert")
  assert_true(items[0].summary.contains("Middle"))
}

///|
test "p35 diff distinguishes table row insert, delete, merge change, and cell edit" {
  let r1 = "<w:tr>" + diff_test_cell("A1") + diff_test_cell("B1") + "</w:tr>"
  let r2 = "<w:tr>" + diff_test_cell("A2") + diff_test_cell("B2") + "</w:tr>"
  let r3 = "<w:tr>" + diff_test_cell("A3") + diff_test_cell("B3") + "</w:tr>"
  let left = p33_build_docx(diff_test_table([r1, r2]))
  defer left.close()
  let right_ins = p33_build_docx(diff_test_table([r1, r3, r2]))
  defer right_ins.close()
  let diff_ins = left.compare_docx_session(right_ins)
  defer diff_ins.close()
  assert_eq(diff_ins.total, 1)
  assert_eq(diff_ins.items[0].kind, "table-row-insert")

  let diff_del = right_ins.compare_docx_session(left)
  defer diff_del.close()
  assert_eq(diff_del.total, 1)
  assert_eq(diff_del.items[0].kind, "table-row-delete")

  let r1_merged = "<w:tr>" +
    diff_test_cell("A1", props="<w:gridSpan w:val=\"2\"/>") +
    "</w:tr>"
  let right_merge = p33_build_docx(diff_test_table([r1_merged, r2]))
  defer right_merge.close()
  let diff_merge = left.compare_docx_session(right_merge)
  defer diff_merge.close()
  assert_true(diff_merge.items.any(it => it.kind == "table-merge"))
  assert_false(diff_merge.items.any(it => it.kind == "table-cell"))

  let r1_edit = "<w:tr>" +
    diff_test_cell("A1") +
    diff_test_cell("B1-edited") +
    "</w:tr>"
  let right_cell = p33_build_docx(diff_test_table([r1_edit, r2]))
  defer right_cell.close()
  let diff_cell = left.compare_docx_session(right_cell)
  defer diff_cell.close()
  assert_eq(diff_cell.total, 1)
  assert_eq(diff_cell.items[0].kind, "table-cell")
}

///|
test "p35 diff separates effective formatting from content and resolves style inheritance" {
  let plain = p33_build_docx("<w:p><w:r><w:t>Hello world</w:t></w:r></w:p>")
  defer plain.close()
  let bold = p33_build_docx(
    "<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Hello</w:t></w:r><w:r><w:t xml:space=\"preserve\"> world</w:t></w:r></w:p>",
  )
  defer bold.close()
  let styled_bold = p33_build_docx(
    "<w:p><w:r><w:rPr><w:rStyle w:val=\"Strong\"/></w:rPr><w:t>Hello</w:t></w:r><w:r><w:t xml:space=\"preserve\"> world</w:t></w:r></w:p>",
  )
  defer styled_bold.close()

  let diff_bold = plain.compare_docx_session(bold)
  defer diff_bold.close()
  assert_eq(diff_bold.total, 1)
  assert_eq(diff_bold.items[0].kind, "format")
  guard diff_bold.items[0].leftAnchor is Some(Object(la)) else {
    fail("missing leftAnchor")
  }
  assert_eq(la["startUtf16"], Json(0))
  assert_eq(la["endUtf16"], Json(5))

  // Character style Strong resolves to bold=true, matching direct <w:b/>.
  let diff_equiv = bold.compare_docx_session(styled_bold)
  defer diff_equiv.close()
  assert_eq(diff_equiv.total, 0)
}

///|
test "p35 diff keeps grapheme-cluster UTF-16 boundaries for combining marks, emoji, and bidi" {
  let left = p33_build_docx(diff_test_para("caf\u0065\u0301 😀 مرحبا"))
  defer left.close()
  let right = p33_build_docx(diff_test_para("caf\u0065\u0301 🎉 مرحبا"))
  defer right.close()
  let diff = left.compare_docx_session(right)
  defer diff.close()
  assert_eq(diff.total, 1)
  assert_eq(diff.items[0].kind, "replace")
  // "cafe\u0301 " = 6 UTF-16 units; "😀" = 2 UTF-16 units (surrogate pair).
  guard diff.items[0].leftAnchor is Some(Object(la)) else {
    fail("missing leftAnchor")
  }
  guard diff.items[0].rightAnchor is Some(Object(ra)) else {
    fail("missing rightAnchor")
  }
  assert_eq(la["startUtf16"], Json(6))
  assert_eq(la["endUtf16"], Json(8))
  assert_eq(ra["startUtf16"], Json(6))
  assert_eq(ra["endUtf16"], Json(8))
  // Changing base+combining cluster reports the full 2-unit grapheme span.
  let right_comb = p33_build_docx(diff_test_para("cafa\u0301 😀 مرحبا"))
  defer right_comb.close()
  let diff_comb = left.compare_docx_session(right_comb)
  defer diff_comb.close()
  assert_eq(diff_comb.total, 1)
  guard diff_comb.items[0].leftAnchor is Some(Object(la2)) else {
    fail("missing leftAnchor")
  }
  assert_eq(la2["startUtf16"], Json(3))
  assert_eq(la2["endUtf16"], Json(5))
}

///|
test "p35 diff ignores pure run splits and pagination changes" {
  let left = diff_test_doc(
    "<w:p><w:r><w:t>Hello</w:t></w:r><w:r><w:t xml:space=\"preserve\"> world</w:t></w:r><w:r><w:t>!</w:t></w:r></w:p>",
  )
  defer left.close()
  let right = diff_test_doc(
    "<w:p><w:r><w:lastRenderedPageBreak/><w:t>Hello world!</w:t></w:r></w:p>",
    pg_sz="<w:pgSz w:w=\"11906\" w:h=\"16838\"/>",
    pg_mar="<w:pgMar w:top=\"720\" w:right=\"720\" w:bottom=\"720\" w:left=\"720\" w:header=\"360\" w:footer=\"360\" w:gutter=\"0\"/>",
  )
  defer right.close()
  let diff = left.compare_docx_session(right)
  defer diff.close()
  assert_eq(diff.total, 0)
  assert_false(diff.truncated)
  assert_true(diff.unrefined_ranges.is_empty())
}

///|
test "p35 diff enforces max_blocks, max_gap_lcs, and max_diffs budgets without empty truncation" {
  let left_xml = Array::makei(8, i => diff_test_para("L\{i}")).join("")
  let right_xml = Array::makei(8, i => diff_test_para("R\{i}")).join("")
  let left = p33_build_docx(left_xml)
  defer left.close()
  let right = p33_build_docx(right_xml)
  defer right.close()

  let d_blocks = left.compare_docx_session(right, diff_budget={
    max_blocks: 3,
    max_gap_lcs: 400,
    max_diffs: 50,
  })
  defer d_blocks.close()
  assert_true(d_blocks.truncated)
  assert_true(d_blocks.total > 0)
  assert_false(d_blocks.unrefined_ranges.is_empty())

  let d_lcs = left.compare_docx_session(right, diff_budget={
    max_blocks: 100,
    max_gap_lcs: 2,
    max_diffs: 50,
  })
  defer d_lcs.close()
  assert_true(d_lcs.truncated)
  assert_true(d_lcs.total > 0)
  assert_false(d_lcs.unrefined_ranges.is_empty())

  let d_diffs = left.compare_docx_session(right, diff_budget={
    max_blocks: 100,
    max_gap_lcs: 400,
    max_diffs: 2,
  })
  defer d_diffs.close()
  assert_true(d_diffs.truncated)
  assert_eq(d_diffs.total, 2)
  assert_false(d_diffs.unrefined_ranges.is_empty())
}

///|
test "p35 diff preserves zero-write invariant and resolves diff_geometry" {
  let left = p33_build_docx(
    diff_test_para("First line") + diff_test_para("Original text"),
  )
  defer left.close()
  let right = p33_build_docx(
    diff_test_para("First line") + diff_test_para("Updated text"),
  )
  defer right.close()
  let right_bytes = right.save()
  let rev_before = left.revision
  let hist_before = left.history.length()
  let sel_before = left.selection
  let saved_before = left.save()

  let diff = left.compare_docx(right_bytes, @archive.Budget::default())
  defer diff.close()
  assert_eq(diff.total, 1)
  let paged = diff.page(0, 10)
  assert_true(
    paged is { "total": Number(1.0, ..), "items": Array(arr), .. } &&
    arr.length() == 1,
  )

  let probe = p27_load_probe()
  defer probe.close()
  let profile : Map[String, String] = Map([("*", "preview-sans")])
  let flow = left.flow(retain_text=true)
  let layout = @layout.paginate(
    probe,
    flow,
    profile,
    @layout.Images::new(),
    source_versions=true,
    share_geometry=true,
  )
  let geom = diff.diff_geometry(diff.items[0].id, left, layout, probe, profile)
  guard geom
    is {
      "locatable": True,
      "leftPage": Number(0.0, ..),
      "rightPage": Number(0.0, ..),
      "leftRects": Array(lr),
      "rightRects": Array(rr),
      ..
    } else {
    fail("Expected locatable left and right geometry: " + geom.stringify())
  }
  assert_false(lr.is_empty())
  assert_false(rr.is_empty())

  assert_eq(left.revision, rev_before)
  assert_eq(left.history.length(), hist_before)
  assert_true(left.selection == sel_before)
  assert_eq(left.save(), saved_before)

  // Editing left invalidates the diff session for geometry queries.
  ignore(left.select_all(left.revision))
  ignore(left.replace_range(left.revision, left.selection.unwrap(), "Edited"))
  let mut stale_code = ""
  ignore(diff.diff_geometry(diff.items[0].id, left, layout, probe, profile)) catch {
    @failure.Failure(code~, ..) => stale_code = code
  }
  assert_eq(stale_code, "stale-diff")
}

///|
test "p35 diff detects replaced same-size same-alt image and flags unreadable media" {
  let drawing_xml = "<w:p><w:r><w:drawing><wp:inline><wp:extent cx=\"914400\" cy=\"914400\"/><wp:docPr id=\"1\" name=\"Pic1\" descr=\"Logo\"/><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic><pic:blipFill><a:blip r:embed=\"img1\"/></pic:blipFill></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>"
  let img_rel = "<Relationship Id=\"img1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/img1.png\"/>"
  let ct_png = "<Override PartName=\"/word/media/img1.png\" ContentType=\"image/png\"/>"
  let left = p33_build_docx(
    drawing_xml,
    extra_parts=[("word/media/img1.png", b"AAAA")],
    doc_rels_extra=img_rel,
    ct_extra=ct_png,
  )
  defer left.close()
  let right = p33_build_docx(
    drawing_xml,
    extra_parts=[("word/media/img1.png", b"BBBB")],
    doc_rels_extra=img_rel,
    ct_extra=ct_png,
  )
  defer right.close()
  let diff = left.compare_docx(right.save(), @archive.Budget::default())
  defer diff.close()
  assert_true(diff.total >= 1)

  let missing_rel = "<Relationship Id=\"img1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"https://example.com/logo.png\" TargetMode=\"External\"/>"
  let missing_left = p33_build_docx(drawing_xml, doc_rels_extra=missing_rel)
  defer missing_left.close()
  let missing_diff = missing_left.compare_docx(
    missing_left.save(),
    @archive.Budget::default(),
  )
  defer missing_diff.close()
  assert_true(missing_diff.truncated)
  assert_false(missing_diff.unrefined_ranges.is_empty())
}

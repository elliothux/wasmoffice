///|
fn p58_8a_make_table_docx(rows_xml : String, grid_xml : String) -> Bytes {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    "</Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
    "</Relationships>"
  let doc_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:body>" +
    "<w:p><w:r><w:t>Lead Paragraph</w:t></w:r></w:p>" +
    "<w:tbl><w:tblGrid>\{grid_xml}</w:tblGrid>\{rows_xml}</w:tbl>" +
    "<w:p><w:r><w:t>Trail Paragraph</w:t></w:r></w:p>" +
    "<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"5040\"/><w:pgMar w:top=\"720\" w:right=\"720\" w:bottom=\"720\" w:left=\"720\"/></w:sectPr>" +
    "</w:body></w:document>"
  build_store_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("word/document.xml", @utf8.encode(doc_xml)),
  ])
}

///|
test "P58.8A cross-page merged table with repeating headers: edit, save, reopen, inc vs cold parity" {
  let env = base_env()
  let default_style = body_style("Primary", 10.0)
  let rows_buf = StringBuilder()
  // Repeating header row with a horizontal merge across cols 0..1
  rows_buf.write_string(
    "<w:tr><w:trPr><w:tblHeader/></w:trPr>" +
    "<w:tc><w:tcPr><w:gridSpan w:val=\"2\"/></w:tcPr><w:p><w:r><w:t>HeaderSpan</w:t></w:r></w:p></w:tc>" +
    "<w:tc><w:p><w:r><w:t>HeaderCol3</w:t></w:r></w:p></w:tc>" +
    "</w:tr>",
  )
  // 16 data rows including vertical merge groups spanning pairs of rows
  for i in 0..<16 {
    let vm_xml = if i % 2 == 0 {
      "<w:tcPr><w:vMerge w:val=\"restart\"/></w:tcPr>"
    } else {
      "<w:tcPr><w:vMerge/></w:tcPr>"
    }
    let col0_txt = if i % 2 == 0 { "Grp\{i / 2}" } else { "" }
    rows_buf.write_string(
      "<w:tr>" +
      "<w:tc>\{vm_xml}<w:p><w:r><w:t>\{col0_txt}</w:t></w:r></w:p></w:tc>" +
      "<w:tc><w:p><w:r><w:t>Cell \{i} B</w:t></w:r></w:p></w:tc>" +
      "<w:tc><w:p><w:r><w:t>Cell \{i} C</w:t></w:r></w:p></w:tc>" +
      "</w:tr>",
    )
  }
  let grid = "<w:gridCol w:w=\"2400\"/><w:gridCol w:w=\"3000\"/><w:gridCol w:w=\"3000\"/>"
  let bytes0 = p58_8a_make_table_docx(rows_buf.to_string(), grid)
  let (c1, s1) = @doc_docx.open_docx_bytes(bytes0)
  let tid = s1.state().tables()[0].id
  // Perform structural table mutations: insert col inside HeaderSpan, insert row, delete top row of first vMerge
  ignore(@doc_edit.insert_table_col(s1, tid, 1, width_twips=1440))
  ignore(@doc_edit.insert_table_row(s1, tid, 4))
  ignore(@doc_edit.delete_table_row(s1, tid, 1))
  let live_snap = s1.state().layout_snapshot().unwrap()
  let live_doc = @docx.DocxLayoutDoc::from_layout_snapshot(
    s1.state(),
    live_snap,
    default_style~,
  )
  let live_pag = @docx.DocxPaginator::new()
  let live_out = live_pag.paginate_cold(live_doc, env)
  assert_true(live_out.page_count() >= 2)
  // Every continuation page carrying table rows must repeat TableHeader!
  let header_pages = count_pages_with_kind(
    live_out.pages_array(),
    @docx.TableHeader,
  )
  assert_true(header_pages >= 2)
  // Save & reopen independently
  let (saved_bytes, _) = @doc_docx.save_docx(c1, s1.state())
  let (c2, s2) = @doc_docx.open_docx_bytes(saved_bytes)
  let reopened_tbl = s2.state().tables()[0]
  assert_eq(reopened_tbl.grid_cols_twips, [2400, 1440, 3000, 3000])
  assert_eq(reopened_tbl.rows[0].cells[0].grid_span, 3)
  assert_eq(reopened_tbl.rows[1].cells[0].v_merge, @model.MergeRestart)
  let snap2 = c2.extract_full_layout_snapshot(s2.state())
  let doc2 = @docx.DocxLayoutDoc::from_layout_snapshot(
    s2.state(),
    snap2,
    default_style~,
  )
  let cold = @docx.DocxPaginator::new()
  let inc = @docx.DocxPaginator::new()
  let cold_out = cold.paginate_cold(doc2, env)
  // Live vs reopened pages match identically in page count, geometry, kind, and shaped lines
  // (reopened body paragraph NodeIds are freshly assigned in document order).
  assert_eq(live_out.page_count(), cold_out.page_count())
  for pi in 0..<live_out.page_count() {
    let lp = live_out.page_at(pi)
    let cp = cold_out.page_at(pi)
    assert_eq(lp.body_lines.length(), cp.body_lines.length())
    for li in 0..<lp.body_lines.length() {
      let a = lp.body_lines[li]
      let b = cp.body_lines[li]
      assert_eq(a.x, b.x)
      assert_eq(a.y, b.y)
      assert_eq(a.width, b.width)
      assert_eq(a.height, b.height)
      assert_eq(a.kind, b.kind)
      assert_eq(a.line, b.line)
    }
  }
  // Incremental update on the table block matches cold pagination exactly!
  ignore(inc.paginate_cold(doc2, env))
  let mut tbl_block_idx = -1
  for i in 0..<doc2.block_count() {
    if doc2.block_at(i).unwrap().id() == tid {
      tbl_block_idx = i
      break
    }
  }
  assert_true(tbl_block_idx >= 0)
  let orig_tbl_block = doc2.block_at(tbl_block_idx).unwrap()
  guard orig_tbl_block
    is @docx.Table(
      id~,
      header_rows~,
      body_rows~,
      col_widths=_,
      row_padding~,
      revision~,
    ) else {
    fail("expected Table block")
  }
  let updated_widths : ReadOnlyArray[Double] = [100.0, 90.0, 150.0, 150.0]
  let updated_tbl_block = @docx.Table(
    id~,
    header_rows~,
    body_rows~,
    col_widths=updated_widths,
    row_padding~,
    revision=revision + 1UL,
  )
  let doc3 = doc2.with_updated_block(
    tbl_block_idx,
    updated_tbl_block,
    revision + 1UL,
  )
  let inc_out = inc.paginate_incremental(doc3, env, {
    dirty_block_ids: [tid],
    env_changed: false,
    structural_change_from: None,
  })
  let cold_out3 = cold.paginate_cold(doc3, env)
  assert_pages_exact_eq(inc_out, cold_out3, "p58-8a-inc-vs-cold")
  // Verify HeaderCol3 x-offset respects summed gridSpan width (col0+col1+col2)
  let p0_lines = cold_out.page_at(0).body_lines
  let mut hdr_span_x = -1.0
  let mut hdr_col3_x = -1.0
  for ln in p0_lines {
    if ln.kind == @docx.TableHeader {
      if hdr_span_x < 0.0 {
        hdr_span_x = ln.x
      } else {
        hdr_col3_x = ln.x
      }
    }
  }
  assert_true(hdr_col3_x - hdr_span_x > 300.0)
}

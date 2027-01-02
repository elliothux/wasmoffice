///|
test "extract_full_layout_snapshot preserves lazy open telemetry and parses rich OOXML" {
  let hdr_rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/header"
  let ftr_rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer"
  let fn_rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes"
  let header_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:hdr xmlns:w=\"\{W_NS_TRANS}\"><w:p><w:r><w:t xml:space=\"preserve\">Hdr </w:t></w:r><w:r><w:fldChar w:fldCharType=\"begin\"/></w:r><w:r><w:instrText> PAGE </w:instrText></w:r><w:r><w:fldChar w:fldCharType=\"separate\"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType=\"end\"/></w:r><w:r><w:t>/</w:t></w:r><w:r><w:fldChar w:fldCharType=\"begin\"/></w:r><w:r><w:instrText> NUMPAGES </w:instrText></w:r><w:r><w:fldChar w:fldCharType=\"separate\"/></w:r><w:r><w:t>2</w:t></w:r><w:r><w:fldChar w:fldCharType=\"end\"/></w:r></w:p></w:hdr>"
  let footer_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:ftr xmlns:w=\"\{W_NS_TRANS}\"><w:p><w:r><w:t xml:space=\"preserve\">Page </w:t></w:r><w:fldSimple w:instr=\"PAGE\"><w:r><w:t>1</w:t></w:r></w:fldSimple><w:r><w:t xml:space=\"preserve\"> of </w:t></w:r><w:fldSimple w:instr=\"NUMPAGES\"><w:r><w:t>2</w:t></w:r></w:fldSimple></w:p></w:ftr>"
  let footnotes_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:footnotes xmlns:w=\"\{W_NS_TRANS}\"><w:footnote w:type=\"separator\" w:id=\"-1\"><w:p/></w:footnote><w:footnote w:id=\"1\"><w:p><w:r><w:t>Note one body.</w:t></w:r></w:p></w:footnote></w:footnotes>"
  let styles_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:styles xmlns:w=\"\{W_NS_TRANS}\"><w:style w:type=\"paragraph\" w:styleId=\"BodyStyle\"><w:rPr><w:rFonts w:ascii=\"Georgia\"/><w:sz w:val=\"24\"/></w:rPr></w:style></w:styles>"
  let body = "<w:p><w:pPr><w:pStyle w:val=\"BodyStyle\"/><w:keepNext/><w:keepLines/><w:spacing w:before=\"120\" w:after=\"160\"/><w:ind w:firstLine=\"360\"/></w:pPr><w:r><w:t>Intro</w:t></w:r><w:r><w:footnoteReference w:id=\"1\"/></w:r><w:r><w:drawing><wp:anchor xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\"><wp:positionH><wp:align>right</wp:align></wp:positionH><wp:extent cx=\"1270000\" cy=\"635000\"/></wp:anchor></w:drawing></w:r></w:p>" +
    "<w:tbl><w:tblGrid><w:gridCol w:w=\"2400\"/><w:gridCol w:w=\"3600\"/></w:tblGrid><w:tr><w:trPr><w:tblHeader/></w:trPr><w:tc><w:p><w:r><w:t>Col1</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Col2</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:p><w:r><w:t>A</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>B</w:t></w:r></w:p></w:tc></w:tr></w:tbl>" +
    "<w:p><w:r><w:t>After table</w:t></w:r></w:p>"
  let doc_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<w:document xmlns:w=\"\{W_NS_TRANS}\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">" +
    "<w:body>\{body}<w:sectPr><w:headerReference w:type=\"default\" r:id=\"rId10\"/><w:footerReference w:type=\"default\" r:id=\"rId11\"/><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"720\" w:bottom=\"720\" w:left=\"1080\" w:right=\"1080\"/><w:cols w:num=\"2\" w:space=\"360\"/></w:sectPr></w:body></w:document>"
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"
  let doc_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/><Relationship Id=\"rId10\" Type=\"\{hdr_rel}\" Target=\"header1.xml\"/><Relationship Id=\"rId11\" Type=\"\{ftr_rel}\" Target=\"footer1.xml\"/><Relationship Id=\"rId12\" Type=\"\{fn_rel}\" Target=\"footnotes.xml\"/></Relationships>"
  let bytes = @archive.create_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("word/_rels/document.xml.rels", @utf8.encode(doc_rels)),
    ("word/document.xml", @utf8.encode(doc_xml)),
    ("word/styles.xml", @utf8.encode(styles_xml)),
    ("word/header1.xml", @utf8.encode(header_xml)),
    ("word/footer1.xml", @utf8.encode(footer_xml)),
    ("word/footnotes.xml", @utf8.encode(footnotes_xml)),
  ])
  let (container, session) = @docx.open_docx_bytes(bytes)
  // Lazy open must NOT eagerly read styles/headers/footers/footnotes!
  let open_parts = container.open_metrics().parsed_xml_parts
  assert_false(open_parts.contains("word/styles.xml"))
  assert_false(open_parts.contains("word/footnotes.xml"))
  assert_false(open_parts.contains("word/header1.xml"))
  assert_false(open_parts.contains("word/footer1.xml"))
  // Initial doc-only snapshot is already attached to DocumentState.
  assert_true(session.state().layout_snapshot() is Some(_))
  // Full layout snapshot loads footnotes, header/footer templates, and styles on demand.
  let snap = container.extract_full_layout_snapshot(session.state())
  assert_eq(snap.initial_section.columns, 2)
  assert_eq(snap.initial_section.column_gap_pt, 18.0)
  assert_eq(snap.initial_section.page_width_pt, 612.0)
  assert_eq(snap.initial_section.page_height_pt, 792.0)
  assert_eq(snap.initial_section.header_template, "Hdr {PAGE}/{NUMPAGES}")
  assert_eq(snap.initial_section.footer_template, "Page {PAGE} of {NUMPAGES}")
  assert_eq(snap.footnotes.get("1").unwrap().text, "Note one body.")
  assert_false(snap.footnotes.contains("-1"))
  assert_eq(snap.body_blocks.length(), 3)
  guard snap.body_blocks[0] is @model.ParagraphRef(p0_id) else {
    fail("expected ParagraphRef")
  }
  let p0_meta = snap.paragraph_meta.get(p0_id).unwrap()
  assert_eq(p0_meta.font_family, Some("Georgia"))
  assert_eq(p0_meta.font_size_pt, Some(12.0))
  assert_eq(p0_meta.space_before_pt, 6.0)
  assert_eq(p0_meta.space_after_pt, 8.0)
  assert_eq(p0_meta.first_line_indent_pt, 18.0)
  assert_true(p0_meta.keep_next)
  assert_true(p0_meta.keep_lines)
  assert_eq(p0_meta.footnote_ids, ["1"])
  assert_eq(p0_meta.floats.length(), 1)
  assert_eq(p0_meta.floats[0].width_pt, 100.0)
  assert_eq(p0_meta.floats[0].height_pt, 50.0)
  assert_true(p0_meta.floats[0].align_right)
  guard snap.body_blocks[1] is @model.TableBlock(tbl) else {
    fail("expected TableBlock")
  }
  assert_eq(tbl.col_widths_pt, [120.0, 180.0])
  assert_eq(tbl.rows.length(), 2)
  assert_true(tbl.rows[0].is_header)
  assert_false(tbl.rows[1].is_header)
  assert_eq(tbl.rows[0].cells[0].text, "Col1")
  assert_eq(tbl.rows[1].cells[1].text, "B")
  // Subsequent paragraph after table must still map to the exact DocumentState NodeId!
  guard snap.body_blocks[2] is @model.ParagraphRef(p_after_id) else {
    fail("expected ParagraphRef after table")
  }
  assert_eq(
    session.state().paragraph_by_id(p_after_id).unwrap().text,
    "After table",
  )

  // P1-04: non-structural table-cell replace_paragraph_text must overlay live cell text
  // in extract_full_layout_snapshot (and revert cleanly on undo) while preserving rich OOXML metadata.
  let cell_pid = session.state().tables()[0].rows[0].cells[0].paragraph_ids[0]
  ignore(@edit.replace_paragraph_text(session, cell_pid, "Updated Header 1"))
  assert_false(session.state().has_structural_edits())
  let edited_snap = container.extract_full_layout_snapshot(session.state())
  assert_eq(
    edited_snap.initial_section.header_template,
    "Hdr {PAGE}/{NUMPAGES}",
  )
  assert_eq(
    edited_snap.initial_section.footer_template,
    "Page {PAGE} of {NUMPAGES}",
  )
  assert_eq(edited_snap.footnotes.get("1").unwrap().text, "Note one body.")
  assert_eq(
    edited_snap.paragraph_meta.get(p0_id).unwrap().font_family,
    Some("Georgia"),
  )
  guard edited_snap.body_blocks[1] is @model.TableBlock(edited_tbl) else {
    fail("expected edited TableBlock")
  }
  assert_eq(edited_tbl.col_widths_pt, [120.0, 180.0])
  assert_eq(edited_tbl.rows[0].cells[0].text, "Updated Header 1")
  assert_eq(edited_tbl.rows[1].cells[1].text, "B")
  assert_true(edited_tbl.revision > tbl.revision)

  ignore(@edit.undo(session))
  assert_false(session.state().has_structural_edits())
  let undone_snap = container.extract_full_layout_snapshot(session.state())
  guard undone_snap.body_blocks[1] is @model.TableBlock(undone_tbl) else {
    fail("expected undone TableBlock")
  }
  assert_eq(undone_tbl.rows[0].cells[0].text, "Col1")
  assert_eq(undone_tbl.revision, 1UL)
}

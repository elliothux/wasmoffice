///|
/// Whitebox WasmGC tests for `view-docx` P1-04 incremental layout after structural
/// edits, Carbon P0-B undo geometry preservation, and per-`project` work telemetry.

///|
fn wb_ascii_bytes(s : String) -> Bytes {
  let out : Array[Byte] = Array(capacity=s.length())
  for i in 0..<s.length() {
    let cp = s[i].to_int()
    if cp < 0x80 {
      out.push(cp.to_byte())
    } else {
      panic()
    }
  }
  Bytes::from_array(out)
}

///|
fn wb_crc32(data : Bytes) -> UInt32 {
  let mut crc = 0xFFFFFFFFU
  for i in 0..<data.length() {
    crc = crc ^ data[i].to_int().reinterpret_as_uint()
    for _ in 0..<8 {
      if (crc & 1U) != 0U {
        crc = (crc >> 1) ^ 0xEDB88320U
      } else {
        crc = crc >> 1
      }
    }
  }
  crc ^ 0xFFFFFFFFU
}

///|
fn wb_push_u16_le(out : Array[Byte], v : Int32) -> Unit {
  out.push((v & 0xFF).to_byte())
  out.push(((v >> 8) & 0xFF).to_byte())
}

///|
fn wb_push_u32_le(out : Array[Byte], v : UInt32) -> Unit {
  out.push((v & 0xFFU).to_byte())
  out.push(((v >> 8) & 0xFFU).to_byte())
  out.push(((v >> 16) & 0xFFU).to_byte())
  out.push(((v >> 24) & 0xFFU).to_byte())
}

///|
fn wb_push_bytes(out : Array[Byte], data : Bytes) -> Unit {
  for i in 0..<data.length() {
    out.push(data[i])
  }
}

///|
fn wb_make_stored_zip(entries : Array[(String, Bytes)]) -> Bytes {
  let body : Array[Byte] = []
  let cd : Array[Byte] = []
  for entry in entries {
    let (name, data) = entry
    let name_bytes = wb_ascii_bytes(name)
    let offset = body.length().reinterpret_as_uint()
    let crc = wb_crc32(data)
    let size = data.length().reinterpret_as_uint()
    // Local file header
    wb_push_u32_le(body, 0x04034B50U)
    wb_push_u16_le(body, 20)
    wb_push_u16_le(body, 0)
    wb_push_u16_le(body, 0)
    wb_push_u16_le(body, 0)
    wb_push_u16_le(body, 0)
    wb_push_u32_le(body, crc)
    wb_push_u32_le(body, size)
    wb_push_u32_le(body, size)
    wb_push_u16_le(body, name_bytes.length())
    wb_push_u16_le(body, 0)
    wb_push_bytes(body, name_bytes)
    wb_push_bytes(body, data)
    // Central directory header
    wb_push_u32_le(cd, 0x02014B50U)
    wb_push_u16_le(cd, 20)
    wb_push_u16_le(cd, 20)
    wb_push_u16_le(cd, 0)
    wb_push_u16_le(cd, 0)
    wb_push_u16_le(cd, 0)
    wb_push_u16_le(cd, 0)
    wb_push_u32_le(cd, crc)
    wb_push_u32_le(cd, size)
    wb_push_u32_le(cd, size)
    wb_push_u16_le(cd, name_bytes.length())
    wb_push_u16_le(cd, 0)
    wb_push_u16_le(cd, 0)
    wb_push_u16_le(cd, 0)
    wb_push_u16_le(cd, 0)
    wb_push_u32_le(cd, 0U)
    wb_push_u32_le(cd, offset)
    wb_push_bytes(cd, name_bytes)
  }
  let cd_offset = body.length().reinterpret_as_uint()
  let cd_size = cd.length().reinterpret_as_uint()
  let out : Array[Byte] = body
  for b in cd {
    out.push(b)
  }
  // End of central directory
  wb_push_u32_le(out, 0x06054B50U)
  wb_push_u16_le(out, 0)
  wb_push_u16_le(out, 0)
  wb_push_u16_le(out, entries.length())
  wb_push_u16_le(out, entries.length())
  wb_push_u32_le(out, cd_size)
  wb_push_u32_le(out, cd_offset)
  wb_push_u16_le(out, 0)
  Bytes::from_array(out)
}

///|
fn wb_make_docx(paragraphs : Array[String]) -> Bytes {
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
  let body = StringBuilder()
  for p in paragraphs {
    body.write_string("<w:p><w:r><w:t>\{p}</w:t></w:r></w:p>")
  }
  let doc_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:body>\{body.to_string()}<w:sectPr/></w:body></w:document>"
  wb_make_stored_zip([
    ("[Content_Types].xml", wb_ascii_bytes(ct)),
    ("_rels/.rels", wb_ascii_bytes(root_rels)),
    ("word/document.xml", wb_ascii_bytes(doc_xml)),
  ])
}

///|
fn wb_call_ok(
  handle : Int32,
  req : String,
  inputs~ : @wire_common.InputList = @wire_common.InputList::new(),
) -> String {
  let raw = view_docx_call(handle, req, inputs)
  if !@wire_common.response_is_ok(raw) {
    panic()
  }
  raw
}

///|
test "P1-04 view-docx: plain-text edit after structural merge uses incremental layout and undo restores exact geometry" {
  let texts : Array[String] = []
  for i in 0..<24 {
    texts.push("Paragraph \{i} sample content for incremental pagination")
  }
  let docx_bytes = wb_make_docx(texts)
  let h = view_docx_new()
  let open_inputs = @wire_common.InputList::new()
  open_inputs.push(docx_bytes)
  let opened = wb_call_ok(
    h,
    "{\"command\":\"open\",\"bytesSlot\":0}",
    inputs=open_inputs,
  )
  assert_true(opened.contains("\"paragraphCount\":24"))
  let slot = sessions.get(h).unwrap()
  let pids = slot.wire.session().unwrap().paragraph_ids()
  assert_eq(pids.length(), 24)
  let pid0 = pids[0].value().to_string()
  let pid1 = pids[1].value().to_string()
  let pid10 = pids[10].value().to_string()
  let proj_req = "{\"command\":\"project\",\"viewport\":{\"scrollX\":0,\"scrollY\":0,\"width\":800,\"height\":900,\"zoom\":1}}"
  // Initial project performs cold paginate.
  let p0 = wb_call_ok(h, proj_req)
  assert_true(p0.contains("\"didFullRebuild\":false"))
  assert_true(p0.contains("\"didColdPaginate\":true"))
  assert_true(p0.contains("\"fullRebuildCount\":1"))
  assert_true(p0.contains("\"coldPaginateCount\":1"))
  assert_true(p0.contains("\"reshapedParagraphs\":24"))
  // Capture pre-merge selection_geometry of pid1.
  let pre_geo1 = wb_call_ok(
    h,
    "{\"command\":\"selection_geometry\",\"paragraphId\":\"\{pid1}\",\"startUtf16\":0,\"endUtf16\":9}",
  )
  // Structural cross-paragraph merge triggers ONE full rebuild + cold paginate.
  ignore(
    wb_call_ok(
      h,
      "{\"command\":\"replace_cross_paragraph_text\",\"startParagraphId\":\"\{pid0}\",\"startOffset\":5,\"endParagraphId\":\"\{pid1}\",\"endOffset\":5,\"replacement\":\" + \"}",
    ),
  )
  let p_merged = wb_call_ok(h, proj_req)
  assert_true(p_merged.contains("\"didFullRebuild\":true"))
  assert_true(p_merged.contains("\"didColdPaginate\":true"))
  assert_true(p_merged.contains("\"fullRebuildCount\":2"))
  assert_true(p_merged.contains("\"coldPaginateCount\":2"))
  assert_true(p_merged.contains("\"reshapedParagraphs\":23"))
  // Subsequent plain-text edit MUST stay incremental (NO rebuild, NO cold paginate, ONLY 1 reshaped paragraph!).
  ignore(
    wb_call_ok(
      h,
      "{\"command\":\"replace_paragraph_text\",\"paragraphId\":\"\{pid10}\",\"text\":\"Paragraph 10 updated incrementally\"}",
    ),
  )
  let p_inc = wb_call_ok(h, proj_req)
  assert_true(p_inc.contains("\"didFullRebuild\":false"))
  assert_true(p_inc.contains("\"didColdPaginate\":false"))
  assert_true(p_inc.contains("\"reshapedParagraphs\":1"))
  assert_true(p_inc.contains("\"relaidOutPages\":1"))
  assert_true(p_inc.contains("\"fullRebuildCount\":2"))
  assert_true(p_inc.contains("\"coldPaginateCount\":2"))
  // Unchanged overlay-only project does 0 layout work.
  let p_noop = wb_call_ok(h, proj_req)
  assert_true(p_noop.contains("\"didFullRebuild\":false"))
  assert_true(p_noop.contains("\"didColdPaginate\":false"))
  assert_true(p_noop.contains("\"reshapedParagraphs\":0"))
  assert_true(p_noop.contains("\"relaidOutPages\":0"))
  // Undo plain-text edit stays incremental too!
  ignore(wb_call_ok(h, "{\"command\":\"undo\"}"))
  let p_undo_plain = wb_call_ok(h, proj_req)
  assert_true(p_undo_plain.contains("\"didFullRebuild\":false"))
  assert_true(p_undo_plain.contains("\"didColdPaginate\":false"))
  assert_true(p_undo_plain.contains("\"reshapedParagraphs\":1"))
  assert_true(p_undo_plain.contains("\"fullRebuildCount\":2"))
  assert_true(p_undo_plain.contains("\"coldPaginateCount\":2"))
  // Undo structural merge triggers full rebuild and restores exact pre-merge geometry of pid1!
  ignore(wb_call_ok(h, "{\"command\":\"undo\"}"))
  let post_geo1 = wb_call_ok(
    h,
    "{\"command\":\"selection_geometry\",\"paragraphId\":\"\{pid1}\",\"startUtf16\":0,\"endUtf16\":9}",
  )
  assert_eq(post_geo1, pre_geo1)
  // Redo merge -> full rebuild; redo plain edit -> incremental!
  ignore(wb_call_ok(h, "{\"command\":\"redo\"}"))
  let p_redo_merge = wb_call_ok(h, proj_req)
  assert_true(p_redo_merge.contains("\"didFullRebuild\":true"))
  assert_true(p_redo_merge.contains("\"didColdPaginate\":true"))
  ignore(wb_call_ok(h, "{\"command\":\"redo\"}"))
  let p_redo_plain = wb_call_ok(h, proj_req)
  assert_true(p_redo_plain.contains("\"didFullRebuild\":false"))
  assert_true(p_redo_plain.contains("\"didColdPaginate\":false"))
  assert_true(p_redo_plain.contains("\"reshapedParagraphs\":1"))
  view_docx_close(h)
}

///|
fn wb_make_table_docx() -> Bytes {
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
    "<w:tbl><w:tblGrid><w:gridCol w:w=\"2400\"/><w:gridCol w:w=\"2400\"/></w:tblGrid>" +
    "<w:tr><w:tc><w:p><w:r><w:t>CellAlpha</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>CellBeta</w:t></w:r></w:p></w:tc></w:tr>" +
    "</w:tbl>" +
    "<w:sectPr/></w:body></w:document>"
  wb_make_stored_zip([
    ("[Content_Types].xml", wb_ascii_bytes(ct)),
    ("_rels/.rels", wb_ascii_bytes(root_rels)),
    ("word/document.xml", wb_ascii_bytes(doc_xml)),
  ])
}

///|
fn wb_first_table_cell_text(doc : @vdocx.DocxLayoutDoc) -> String? {
  for i in 0..<doc.block_count() {
    match doc.block_at(i) {
      Some(@vdocx.Table(body_rows~, ..)) if !body_rows.is_empty() &&
        !body_rows[0].cells.is_empty() =>
        return Some(body_rows[0].cells[0].text)
      _ => ()
    }
  }
  None
}

///|
fn wb_first_table_cell_glyph_count(out : @vdocx.PaginationOutput) -> Int32 {
  for pi in 0..<out.page_count() {
    let page = out.page_at(pi) catch { _ => continue }
    for pl in page.body_lines {
      if pl.kind == @vdocx.TableCell {
        return pl.line.glyphs.length()
      }
    }
  }
  -1
}

///|
test "P1-04 view-docx: non-structural table-cell replace_paragraph_text updates rendered WOSC and reverts on undo" {
  let h = view_docx_new()
  let open_inputs = @wire_common.InputList::new()
  open_inputs.push(wb_make_table_docx())
  ignore(
    wb_call_ok(h, "{\"command\":\"open\",\"bytesSlot\":0}", inputs=open_inputs),
  )
  let slot = sessions.get(h).unwrap()
  let sess = slot.wire.session().unwrap()
  let cell_pid = sess.tables()[0].rows[0].cells[0].paragraph_ids[0]
    .value()
    .to_string()
  let proj_req = "{\"command\":\"project\",\"viewport\":{\"scrollX\":0,\"scrollY\":0,\"width\":800,\"height\":900,\"zoom\":1}}"

  let p0 = wb_call_ok(h, proj_req)
  assert_true(p0.contains("\"didColdPaginate\":true"))
  let w0 = abi_take_output(h, 0)
  assert_true(w0.length() > 0)
  assert_eq(
    wb_first_table_cell_text(slot.layout_doc.unwrap()),
    Some("CellAlpha"),
  )
  assert_eq(wb_first_table_cell_glyph_count(slot.cached_output.unwrap()), 9)

  // Non-structural edit on a table cell paragraph (has_structural_edits stays false).
  ignore(
    wb_call_ok(
      h,
      "{\"command\":\"replace_paragraph_text\",\"paragraphId\":\"\{cell_pid}\",\"text\":\"ZZZZ_UPDATED\"}",
    ),
  )
  assert_false(sess.document_state().has_structural_edits())
  let p1 = wb_call_ok(h, proj_req)
  assert_true(p1.contains("\"didFullRebuild\":true"))
  assert_true(p1.contains("\"overlayOnly\":false"))
  assert_true(p1.contains("\"isDelta\":true"))
  let w1 = abi_take_output(h, 0)
  assert_true(w1.length() > 0)
  assert_eq(
    wb_first_table_cell_text(slot.layout_doc.unwrap()),
    Some("ZZZZ_UPDATED"),
  )
  assert_eq(wb_first_table_cell_glyph_count(slot.cached_output.unwrap()), 12)

  // No-op project emits minimal overlay-only frame smaller than content delta w1.
  let p_noop = wb_call_ok(h, proj_req)
  assert_true(p_noop.contains("\"overlayOnly\":true"))
  let w_noop = abi_take_output(h, 0)
  assert_true(w1.length() > w_noop.length())

  // Undo restores original cell text in both layout output and rendered WOSC delta.
  ignore(wb_call_ok(h, "{\"command\":\"undo\"}"))
  let p2 = wb_call_ok(h, proj_req)
  assert_true(p2.contains("\"didFullRebuild\":true"))
  assert_true(p2.contains("\"overlayOnly\":false"))
  assert_true(p2.contains("\"isDelta\":true"))
  let w2 = abi_take_output(h, 0)
  assert_true(w2.length() > w_noop.length())
  assert_eq(
    wb_first_table_cell_text(slot.layout_doc.unwrap()),
    Some("CellAlpha"),
  )
  assert_eq(wb_first_table_cell_glyph_count(slot.cached_output.unwrap()), 9)
  view_docx_close(h)
}

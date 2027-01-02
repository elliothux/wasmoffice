///|
fn make_p58_8a_docx(
  body_inner : String,
  extra_parts~ : Array[(String, Bytes)] = [],
  extra_ct~ : String = "",
  extra_rels~ : String = "",
) -> Bytes raise @base.CoreError {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"png\" ContentType=\"image/png\"/>" +
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>" +
    extra_ct +
    "</Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
    "</Relationships>"
  let doc_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>" +
    "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/image1.png\"/>" +
    extra_rels +
    "</Relationships>"
  let doc_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:body>\{body_inner}<w:sectPr/></w:body></w:document>"
  let styles_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:styles xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:style w:type=\"paragraph\" w:styleId=\"Heading1\"/></w:styles>"
  let img = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
  let entries : Array[(String, Bytes)] = [
    ("[Content_Types].xml", utf8_bytes(ct)),
    ("_rels/.rels", utf8_bytes(root_rels)),
    ("word/document.xml", utf8_bytes(doc_xml)),
    ("word/_rels/document.xml.rels", utf8_bytes(doc_rels)),
    ("word/styles.xml", utf8_bytes(styles_xml)),
    ("word/media/image1.png", img),
  ]
  for ep in extra_parts {
    entries.push(ep)
  }
  @archive.create_zip(entries)
}

///|
fn read_part_utf8(
  bytes : Bytes,
  part_name : String,
) -> String raise @base.CoreError {
  let zip = @archive.ZipArchive::open(@archive.ByteSource::from_bytes(bytes))
  let raw = zip.read_entry(part_name)
  let buf = StringBuilder()
  for i in 0..<raw.length() {
    buf.write_char(raw[i].to_int().unsafe_to_char())
  }
  buf.to_string()
}

///|
test "OP-DOCX-002 cross-paragraph replace, style, list, run format, undo/redo, reopen" {
  let body = "<w:p><w:pPr><w:pStyle w:val=\"Normal\"/></w:pPr>" +
    "<w:bookmarkStart w:id=\"1\" w:name=\"bmLead\"/>" +
    "<w:r><w:t>Hello</w:t></w:r>" +
    "<w:bookmarkEnd w:id=\"1\"/>" +
    "<w:r><w:t xml:space=\"preserve\"> drop1</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>Middle line</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t xml:space=\"preserve\">drop2 </w:t></w:r>" +
    "<w:commentRangeStart w:id=\"2\"/>" +
    "<w:r><w:t>Tail</w:t></w:r>" +
    "<w:commentRangeEnd w:id=\"2\"/>" +
    "<w:r><w:commentReference w:id=\"2\"/></w:r></w:p>" +
    "<w:p><w:r><w:t>After</w:t></w:r></w:p>"
  let comments_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<w:comments xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:comment w:id=\"2\" w:author=\"Alice\" w:date=\"2026-01-01T00:00:00Z\"><w:p><w:r><w:t>Keep me</w:t></w:r></w:p></w:comment>" +
    "</w:comments>"
  let docx_bytes = make_p58_8a_docx(
    body,
    extra_parts=[("word/comments.xml", utf8_bytes(comments_xml))],
    extra_ct="<Override PartName=\"/word/comments.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.comments+xml\"/>",
    extra_rels="<Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments\" Target=\"comments.xml\"/>",
  )
  let session = @docx.DocxSession::open_bytes(docx_bytes, source_id="op002")
  let primary = @common.SaveTarget::Primary("primary:op002")
  let pids = session.paragraph_ids()
  assert_eq(pids.length(), 4)
  // Cross-paragraph replace merges p0[6..], p1, p2[..6] -> "Hello NEW Tail"
  ignore(session.replace_cross_paragraph_text(pids[0], 6, pids[2], 6, "NEW "))
  assert_eq(session.paragraph_count(), 2)
  assert_eq(session.paragraph_text(pids[0]), "Hello NEW Tail")
  assert_eq(session.paragraph_ids()[1], pids[3])
  assert_eq(session.paragraph_text(pids[3]), "After")
  // Verify undo & redo restore paragraph count and text atomically
  assert_eq(session.undo(), true)
  assert_eq(session.paragraph_count(), 4)
  assert_eq(session.paragraph_text(pids[0]), "Hello drop1")
  assert_eq(session.redo(), true)
  assert_eq(session.paragraph_count(), 2)
  assert_eq(session.paragraph_text(pids[0]), "Hello NEW Tail")
  // Paragraph style, list numbering, and run formatting
  ignore(session.set_paragraph_style(pids[0], Some("Heading1")))
  ignore(session.set_paragraph_list(pids[0], Some(7), Some(2)))
  ignore(
    session.set_run_format(
      pids[0],
      6,
      9,
      bold=Some(true),
      italic=Some(true),
      color_hex=Some("#ff00aa"),
    ),
  )
  ignore(session.set_paragraph_style(pids[3], Some("Quote")))
  ignore(session.set_paragraph_list(pids[3], Some(5), Some(0)))
  ignore(session.set_paragraph_list(pids[3], None, None))
  // Save & reopen independently
  let req = session.prepare_save(target=primary)
  let out_bytes = req.output_bytes()
  let reopened = @docx.DocxSession::open_bytes(out_bytes)
  let rpids = reopened.paragraph_ids()
  assert_eq(rpids.length(), 2)
  assert_eq(reopened.paragraph_text(rpids[0]), "Hello NEW Tail")
  let p0_info = reopened.paragraph_info(rpids[0])
  assert_eq(p0_info.style_id, Some("Heading1"))
  assert_eq(p0_info.num_id, Some(7))
  assert_eq(p0_info.ilvl, Some(2))
  // Verify bookmark and comment range survived & relocated accurately
  let mut saw_bm = false
  let mut saw_cm = false
  for a in p0_info.anchors {
    if a.id == "bookmark:1" {
      saw_bm = true
      assert_eq(a.start, 0)
      assert_eq(a.end, 5)
      assert_eq(a.name, Some("bmLead"))
    }
    if a.id == "comment:2" {
      saw_cm = true
      assert_eq(a.start, 10)
      assert_eq(a.end, 14)
    }
  }
  assert_true(saw_bm)
  assert_true(saw_cm)
  // Verify run formatting round-tripped strictly on "NEW" [6, 9)
  let mut saw_fmt_new = false
  for r in p0_info.runs {
    if r.text == "NEW" {
      saw_fmt_new = true
      assert_eq(r.format.bold, Some(true))
      assert_eq(r.format.italic, Some(true))
      assert_eq(r.format.color_hex, Some("FF00AA"))
    }
  }
  assert_true(saw_fmt_new)
  // Verify list removal on p1 and untouched binary media pass-through
  let p1_info = reopened.paragraph_info(rpids[1])
  assert_eq(p1_info.style_id, Some("Quote"))
  assert_eq(p1_info.num_id, None)
  assert_eq(p1_info.ilvl, None)
  let orig_zip = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(docx_bytes),
  )
  let out_zip = @archive.ZipArchive::open(
    @archive.ByteSource::from_bytes(out_bytes),
  )
  assert_eq(
    out_zip.read_entry("word/media/image1.png"),
    orig_zip.read_entry("word/media/image1.png"),
  )
  assert_eq(
    out_zip.read_entry("word/styles.xml"),
    orig_zip.read_entry("word/styles.xml"),
  )
}

///|
test "OP-DOCX-003 table row/col insert/delete with gridSpan, vMerge restart repair, tblHeader" {
  let body = "<w:p><w:r><w:t>Before</w:t></w:r></w:p>" +
    "<w:tbl>" +
    "<w:tblGrid><w:gridCol w:w=\"2000\"/><w:gridCol w:w=\"2000\"/><w:gridCol w:w=\"2000\"/></w:tblGrid>" +
    "<w:tr><w:trPr><w:tblHeader/></w:trPr>" +
    "<w:tc><w:tcPr><w:gridSpan w:val=\"2\"/></w:tcPr><w:p><w:r><w:t>HdrSpan</w:t></w:r></w:p></w:tc>" +
    "<w:tc><w:p><w:r><w:t>HdrEnd</w:t></w:r></w:p></w:tc>" +
    "</w:tr>" +
    "<w:tr>" +
    "<w:tc><w:tcPr><w:vMerge w:val=\"restart\"/></w:tcPr><w:p><w:r><w:t>VMTop</w:t></w:r></w:p></w:tc>" +
    "<w:tc><w:p><w:r><w:t>R1C1</w:t></w:r></w:p></w:tc>" +
    "<w:tc><w:p><w:r><w:t>R1C2</w:t></w:r></w:p></w:tc>" +
    "</w:tr>" +
    "<w:tr>" +
    "<w:tc><w:tcPr><w:vMerge/></w:tcPr><w:p><w:r><w:t>VMCont</w:t></w:r></w:p></w:tc>" +
    "<w:tc><w:p><w:r><w:t>R2C1</w:t></w:r></w:p></w:tc>" +
    "<w:tc><w:p><w:r><w:t>R2C2</w:t></w:r></w:p></w:tc>" +
    "</w:tr>" +
    "</w:tbl>" +
    "<w:p><w:r><w:t>After</w:t></w:r></w:p>"
  let docx_bytes = make_p58_8a_docx(body)
  let session = @docx.DocxSession::open_bytes(docx_bytes, source_id="op003")
  let primary = @common.SaveTarget::Primary("primary:op003")
  let tables = session.tables()
  assert_eq(tables.length(), 1)
  let tid = tables[0].id
  assert_eq(tables[0].col_count(), 3)
  assert_eq(tables[0].row_count(), 3)
  assert_true(tables[0].rows[0].is_header)
  assert_eq(tables[0].rows[0].cells[0].grid_span, 2)
  assert_eq(tables[0].rows[1].cells[0].v_merge, @model.MergeRestart)
  assert_eq(tables[0].rows[2].cells[0].v_merge, @model.MergeContinue)
  // 1. Insert col inside HdrSpan (col_index=1) -> HdrSpan grows to gridSpan=3, widths gain 1000
  ignore(session.insert_table_col(tid, 1, width_twips=1000))
  let t_after_ins_col = session.table_info(tid)
  assert_eq(t_after_ins_col.grid_cols_twips, [2000, 1000, 2000, 2000])
  assert_eq(t_after_ins_col.rows[0].cells[0].grid_span, 3)
  // 2. Insert row inside vMerge group (row_index=2) -> new row inherits vMerge=Continue at col 0
  ignore(session.insert_table_row(tid, 2))
  let t_after_ins_row = session.table_info(tid)
  assert_eq(t_after_ins_row.row_count(), 4)
  assert_eq(t_after_ins_row.rows[2].cells[0].v_merge, @model.MergeContinue)
  assert_false(t_after_ins_row.rows[2].is_header)
  // 3. Delete top row of vMerge (row_index=1) -> next row col 0 promoted to MergeRestart!
  ignore(session.delete_table_row(tid, 1))
  let t_after_del_row = session.table_info(tid)
  assert_eq(t_after_del_row.row_count(), 3)
  assert_eq(t_after_del_row.rows[1].cells[0].v_merge, @model.MergeRestart)
  // 4. Delete col 1 -> HdrSpan shrinks back to gridSpan=2, widths return to [2000, 2000, 2000]
  ignore(session.delete_table_col(tid, 1))
  let t_final = session.table_info(tid)
  assert_eq(t_final.grid_cols_twips, [2000, 2000, 2000])
  assert_eq(t_final.rows[0].cells[0].grid_span, 2)
  assert_true(t_final.rows[0].is_header)
  // Save & reopen independently
  let req = session.prepare_save(target=primary)
  let reopened = @docx.DocxSession::open_bytes(req.output_bytes())
  let r_tbl = reopened.tables()[0]
  assert_eq(r_tbl.grid_cols_twips, [2000, 2000, 2000])
  assert_eq(r_tbl.row_count(), 3)
  assert_true(r_tbl.rows[0].is_header)
  assert_eq(r_tbl.rows[0].cells[0].grid_span, 2)
  assert_eq(r_tbl.rows[1].cells[0].v_merge, @model.MergeRestart)
  assert_eq(r_tbl.rows[2].cells[0].v_merge, @model.MergeContinue)
  // Adjacent body paragraphs preserved intact
  let rpids = reopened.paragraph_ids()
  assert_eq(reopened.paragraph_text(rpids[0]), "Before")
  assert_eq(reopened.paragraph_text(rpids[rpids.length() - 1]), "After")
}

///|
test "OP-DOCX-004 comments create/delete, bookmarks survive edits, revisions accept/reject" {
  let body = "<w:p><w:r><w:t>Alpha beta </w:t></w:r>" +
    "<w:ins w:id=\"10\" w:author=\"Bob\" w:date=\"2026-02-01T00:00:00Z\"><w:r><w:t>ADDED </w:t></w:r></w:ins>" +
    "<w:del w:id=\"11\" w:author=\"Bob\" w:date=\"2026-02-01T00:00:00Z\"><w:r><w:delText>GONE </w:delText></w:r></w:del>" +
    "<w:r><w:t>gamma</w:t></w:r></w:p>" +
    "<w:p><w:ins w:id=\"12\" w:author=\"Eve\"><w:r><w:t>RejectMe</w:t></w:r></w:ins>" +
    "<w:del w:id=\"13\" w:author=\"Eve\"><w:r><w:delText>RestoreMe</w:delText></w:r></w:del></w:p>"
  let docx_bytes = make_p58_8a_docx(body)
  let session = @docx.DocxSession::open_bytes(docx_bytes, source_id="op004")
  let primary = @common.SaveTarget::Primary("primary:op004")
  let pids = session.paragraph_ids()
  assert_eq(session.revisions().length(), 4)
  // Accept ins(10) and del(11) on p0; reject ins(12) and del(13) on p1
  ignore(session.accept_revision("10"))
  ignore(session.accept_revision("11"))
  ignore(session.reject_revision("12"))
  ignore(session.reject_revision("13"))
  assert_eq(session.revisions().length(), 0)
  assert_eq(session.paragraph_text(pids[0]), "Alpha beta ADDED gamma")
  assert_eq(session.paragraph_text(pids[1]), "RestoreMe")
  // Add bookmark and two comments (word/comments.xml does not exist initially!)
  let (bm_id, _) = session.add_bookmark(pids[0], 6, 10, "markBeta")
  let (c1, _) = session.add_comment(pids[0], 0, 5, "Alice", "First note")
  let (c2, _) = session.add_comment(pids[0], 11, 16, "Carol", "Keep note")
  assert_true(bm_id != "")
  assert_true(c1 != c2)
  assert_eq(session.comments().length(), 2)
  // Edit text before bookmark -> bookmark relocates cleanly!
  ignore(session.replace_text(pids[0], 0, 0, ">>"))
  ignore(session.delete_comment(c1))
  assert_eq(session.comments().length(), 1)
  assert_eq(session.comments()[0].id, c2)
  // Save & verify word/comments.xml, [Content_Types].xml override, and rels created cleanly
  let req = session.prepare_save(target=primary)
  let out_bytes = req.output_bytes()
  let ct_xml = read_part_utf8(out_bytes, "[Content_Types].xml")
  let rels_xml = read_part_utf8(out_bytes, "word/_rels/document.xml.rels")
  assert_true(ct_xml.contains("/word/comments.xml"))
  assert_true(
    ct_xml.contains(
      "application/vnd.openxmlformats-officedocument.wordprocessingml.comments+xml",
    ),
  )
  assert_true(rels_xml.contains("relationships/comments"))
  assert_true(rels_xml.contains("comments.xml"))
  let doc_xml = read_part_utf8(out_bytes, "word/document.xml")
  assert_false(doc_xml.contains("<w:ins"))
  assert_false(doc_xml.contains("<w:del"))
  assert_false(doc_xml.contains("w:delText"))
  // Reopen independently
  let reopened = @docx.DocxSession::open_bytes(out_bytes)
  let rpids = reopened.paragraph_ids()
  assert_eq(reopened.paragraph_text(rpids[0]), ">>Alpha beta ADDED gamma")
  assert_eq(reopened.paragraph_text(rpids[1]), "RestoreMe")
  assert_eq(reopened.revisions().length(), 0)
  assert_eq(reopened.comments().length(), 1)
  assert_eq(reopened.comments()[0].author, "Carol")
  assert_eq(reopened.comments()[0].text, "Keep note")
  let mut saw_bm = false
  let mut saw_c2 = false
  for a in reopened.anchors(rpids[0]) {
    if a.name == Some("markBeta") {
      saw_bm = true
      assert_eq(a.start, 8)
      assert_eq(a.end, 12)
    }
    if a.id == "comment:\{c2}" {
      saw_c2 = true
    }
    assert_false(a.id == "comment:\{c1}")
  }
  assert_true(saw_bm)
  assert_true(saw_c2)
}

///|
test "P58.8A failure protection: w:permStart, PermissionDenied, mid-batch CancelToken" {
  let body = "<w:p><w:r><w:t>Free </w:t></w:r>" +
    "<w:permStart w:id=\"1\" w:ed=\"owner\"/>" +
    "<w:r><w:t>Locked</w:t></w:r>" +
    "<w:permEnd w:id=\"1\"/>" +
    "</w:p>" +
    "<w:p><w:r><w:t>Second</w:t></w:r></w:p>"
  let docx_bytes = make_p58_8a_docx(body)
  let session = @docx.DocxSession::open_bytes(docx_bytes, source_id="prot")
  let pids = session.paragraph_ids()
  let v0 = session.version_id()
  let p0_before = session.paragraph_info(pids[0])
  // 1. Editing inside w:permStart fails with UnsupportedConstruct, leaving state untouched
  let perm_err : Result[@base.VersionId, _] = Ok(
    session.replace_text(pids[0], 5, 11, "HACK"),
  ) catch {
    e => Err(e)
  }
  assert_true(perm_err is Err(@base.UnsupportedConstruct(..)))
  assert_eq(session.version_id(), v0)
  assert_eq(session.is_dirty(), false)
  assert_eq(session.paragraph_text(pids[0]), "Free Locked")
  // 2. Formatting inside w:permStart fails cleanly
  let fmt_err : Result[@base.VersionId, _] = Ok(
    session.set_run_format(pids[0], 6, 9, bold=Some(true)),
  ) catch {
    e => Err(e)
  }
  assert_true(fmt_err is Err(@base.UnsupportedConstruct(..)))
  assert_eq(session.version_id(), v0)
  // 3. Missing EditContent permission fails with PermissionDenied
  let deny_err : Result[@base.VersionId, _] = Ok(
    session.set_paragraph_style(
      pids[1],
      Some("Heading1"),
      permissions=@base.PermissionSet::none(),
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(deny_err is Err(@base.PermissionDenied(..)))
  assert_eq(session.version_id(), v0)
  assert_eq(session.is_dirty(), false)
  // 4. Atomic batch failing on w:permStart rolls back earlier valid ops completely!
  let batch_err : Result[@base.VersionId, _] = Ok(
    session.apply_atomic_batch(
      ReadOnlyArray::from_array([
        @edit.DocxBatchOp::SetParagraphStyle(
          paragraph_id=pids[1],
          style_id=Some("Heading1"),
        ),
        @edit.DocxBatchOp::AddComment(
          paragraph_id=pids[1],
          start_offset=0,
          end_offset=3,
          author="Alice",
          text="Should rollback",
          date="2027-01-01T00:00:00Z",
          id_floor=1UL,
        ),
        @edit.DocxBatchOp::ReplaceText(
          paragraph_id=pids[0],
          start_utf16=5,
          end_utf16=8,
          new_text="BAD",
        ),
      ]),
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(batch_err is Err(@base.UnsupportedConstruct(..)))
  assert_eq(session.version_id(), v0)
  assert_eq(session.is_dirty(), false)
  assert_eq(session.can_undo(), false)
  assert_eq(session.comments().length(), 0)
  assert_eq(session.paragraph_info(pids[1]).style_id, None)
  assert_eq(session.paragraph_info(pids[0]), p0_before)
  // 5. Cancelled batch token leaves text, anchors, history, and OPC parts untouched
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="mid-batch abort")
  let cancel_err : Result[@base.VersionId, _] = Ok(
    session.apply_atomic_batch(
      ReadOnlyArray::from_array([
        @edit.DocxBatchOp::SetParagraphStyle(
          paragraph_id=pids[1],
          style_id=Some("Heading1"),
        ),
        @edit.DocxBatchOp::AddBookmark(
          paragraph_id=pids[1],
          start_offset=0,
          end_offset=3,
          name="shouldNotExist",
          id_floor=1UL,
        ),
      ]),
      cancel~,
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(cancel_err is Err(@base.Cancelled(..)))
  assert_eq(session.version_id(), v0)
  assert_eq(session.is_dirty(), false)
  assert_eq(session.can_undo(), false)
  assert_eq(session.anchors(pids[1]).length(), 0)
  // Saving untouched session produces clean pass-through with 0 serialized XML parts
  let req = session.prepare_save(
    target=@common.SaveTarget::Primary("primary:prot"),
  )
  assert_eq(session.serialized_xml_parts().length(), 0)
  assert_eq(req.output_bytes().length() > 0, true)
}

///|
fn assert_balanced_marker_xml(raw_xml : String) -> Unit raise {
  let doc = @xml.XmlDocument::parse_string(raw_xml) catch { _ => panic() }
  let w_ns = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
  let bm_starts : Map[String, Int32] = Map([])
  let bm_ends : Map[String, Int32] = Map([])
  let cm_starts : Map[String, Int32] = Map([])
  let cm_ends : Map[String, Int32] = Map([])
  let cm_refs : Map[String, Int32] = Map([])
  let bump = (m : Map[String, Int32], id : String) => {
    m[id] = m.get(id).unwrap_or(0) + 1
  }
  for node in doc.nodes() {
    if node.canonical_namespace_uri() != w_ns {
      continue
    }
    let id = node
      .attribute("id", uri=w_ns)
      .unwrap_or(node.attribute("id").unwrap_or(""))
    if id.is_empty() {
      continue
    }
    if node.local_name == "bookmarkStart" {
      bump(bm_starts, id)
    } else if node.local_name == "bookmarkEnd" {
      bump(bm_ends, id)
    } else if node.local_name == "commentRangeStart" {
      bump(cm_starts, id)
    } else if node.local_name == "commentRangeEnd" {
      bump(cm_ends, id)
    } else if node.local_name == "commentReference" {
      bump(cm_refs, id)
    }
  }
  assert_eq(bm_starts.length(), bm_ends.length())
  for id, count in bm_starts {
    assert_eq(count, 1)
    assert_eq(bm_ends.get(id), Some(1))
  }
  assert_eq(cm_starts.length(), cm_ends.length())
  assert_eq(cm_starts.length(), cm_refs.length())
  for id, count in cm_starts {
    assert_eq(count, 1)
    assert_eq(cm_ends.get(id), Some(1))
    assert_eq(cm_refs.get(id), Some(1))
  }
}

///|
fn assert_text_inside_hyperlink(
  raw_xml : String,
  needle : String,
  require_bold : Bool,
) -> Unit raise {
  let doc = @xml.XmlDocument::parse_string(raw_xml) catch { _ => panic() }
  let w_ns = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
  let nodes = doc.nodes()
  let mut found = false
  for node in nodes {
    if node.local_name == "t" &&
      node.canonical_namespace_uri() == w_ns &&
      node.text.contains(needle) {
      let mut in_hyperlink = false
      let mut has_bold = false
      let mut cur = node.parent
      while cur >= 0 {
        let anc = nodes[cur]
        if anc.local_name == "hyperlink" &&
          anc.canonical_namespace_uri() == w_ns {
          in_hyperlink = true
        }
        if anc.local_name == "r" && anc.canonical_namespace_uri() == w_ns {
          for cid in anc.children {
            let ch = nodes[cid]
            if ch.local_name == "rPr" && ch.canonical_namespace_uri() == w_ns {
              for gcid in ch.children {
                let g = nodes[gcid]
                if g.local_name == "b" && g.canonical_namespace_uri() == w_ns {
                  has_bold = true
                }
              }
            }
          }
        }
        cur = anc.parent
      }
      assert_true(in_hyperlink)
      if require_bold {
        assert_true(has_bold)
      }
      found = true
    }
  }
  assert_true(found)
}

///|
test "P0-4 cross-paragraph merge keeps paired commentReference and prunes deleted comments" {
  // Case 1: addComment(p1, 0, 9) -> replaceCrossParagraphText(p0, 6, p1, 5, "JOIN ")
  let body1 = "<w:p><w:r><w:t>Hello drop1</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>World end</w:t></w:r></w:p>"
  let s1 = @docx.DocxSession::open_bytes(
    make_p58_8a_docx(body1),
    source_id="p04_c1",
  )
  let p1_ids = s1.paragraph_ids()
  let (cm_keep, _) = s1.add_comment(p1_ids[1], 0, 9, "Alice", "Surviving note")
  let (cm_drop, _) = s1.add_comment(p1_ids[0], 6, 11, "Eve", "Deleted suffix")
  ignore(s1.replace_cross_paragraph_text(p1_ids[0], 6, p1_ids[1], 5, "JOIN "))
  assert_eq(s1.paragraph_text(p1_ids[0]), "Hello JOIN  end")
  assert_eq(s1.comments().length(), 1)
  assert_eq(s1.comments()[0].id, cm_keep)
  let out1 = s1
    .prepare_save(target=@common.SaveTarget::Primary("primary:p04_c1"))
    .output_bytes()
  let raw_doc1 = read_part_utf8(out1, "word/document.xml")
  let raw_cm1 = read_part_utf8(out1, "word/comments.xml")
  assert_balanced_marker_xml(raw_doc1)
  assert_true(raw_cm1.contains("w:id=\"\{cm_keep}\""))
  assert_false(raw_cm1.contains("w:id=\"\{cm_drop}\""))
  let re1 = @docx.DocxSession::open_bytes(out1)
  let rp1 = re1.paragraph_ids()[0]
  assert_eq(re1.paragraph_text(rp1), "Hello JOIN  end")
  assert_eq(re1.comments().length(), 1)
  assert_eq(re1.comments()[0].id, cm_keep)
  assert_eq(re1.anchors(rp1).length(), 1)
  assert_eq(re1.anchors(rp1)[0].id, "comment:\{cm_keep}")
  assert_eq(re1.anchors(rp1)[0].start, 11)
  assert_eq(re1.anchors(rp1)[0].end, 15)

  // Case 2: pre-existing and added comments on deleted middle paragraph are pruned (and restored on undo)
  let body2 = "<w:p><w:r><w:t>Start X</w:t></w:r></w:p>" +
    "<w:p><w:commentRangeStart w:id=\"9\"/>" +
    "<w:r><w:t>Middle</w:t></w:r>" +
    "<w:commentRangeEnd w:id=\"9\"/>" +
    "<w:r><w:commentReference w:id=\"9\"/></w:r></w:p>" +
    "<w:p><w:r><w:t>Y Finish</w:t></w:r></w:p>"
  let cm_xml2 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<w:comments xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:comment w:id=\"9\" w:author=\"Legacy\" w:date=\"2026-01-01T00:00:00Z\"><w:p><w:r><w:t>Drop me</w:t></w:r></w:p></w:comment>" +
    "</w:comments>"
  let s2 = @docx.DocxSession::open_bytes(
    make_p58_8a_docx(
      body2,
      extra_parts=[("word/comments.xml", utf8_bytes(cm_xml2))],
      extra_ct="<Override PartName=\"/word/comments.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.comments+xml\"/>",
      extra_rels="<Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments\" Target=\"comments.xml\"/>",
    ),
    source_id="p04_c2",
  )
  let p2_ids = s2.paragraph_ids()
  let (cm_mid, _) = s2.add_comment(p2_ids[1], 0, 6, "Bob", "Mid added")
  assert_eq(s2.comments().length(), 2)
  ignore(s2.replace_cross_paragraph_text(p2_ids[0], 6, p2_ids[2], 2, " "))
  assert_eq(s2.comments().length(), 0)
  let out2 = s2
    .prepare_save(target=@common.SaveTarget::Primary("primary:p04_c2"))
    .output_bytes()
  assert_balanced_marker_xml(read_part_utf8(out2, "word/document.xml"))
  let raw_cm2 = read_part_utf8(out2, "word/comments.xml")
  assert_false(raw_cm2.contains("w:id=\"9\""))
  assert_false(raw_cm2.contains("w:id=\"\{cm_mid}\""))
  let re2 = @docx.DocxSession::open_bytes(out2)
  assert_eq(re2.comments().length(), 0)
  // Undo restores both deleted comments cleanly.
  assert_eq(s2.undo(), true)
  assert_eq(s2.comments().length(), 2)
  let out2_undo = s2
    .prepare_save(target=@common.SaveTarget::Primary("primary:p04_c2"))
    .output_bytes()
  assert_balanced_marker_xml(read_part_utf8(out2_undo, "word/document.xml"))
  let re2_undo = @docx.DocxSession::open_bytes(out2_undo)
  assert_eq(re2_undo.comments().length(), 2)

  // Case 3: deleting the only in-session comment skips creating word/comments.xml
  let s3 = @docx.DocxSession::open_bytes(
    make_p58_8a_docx(body1),
    source_id="p04_c3",
  )
  let p3_ids = s3.paragraph_ids()
  ignore(s3.add_comment(p3_ids[1], 0, 5, "Solo", "Vanish"))
  ignore(s3.replace_cross_paragraph_text(p3_ids[0], 6, p3_ids[1], 5, ""))
  assert_eq(s3.comments().length(), 0)
  let out3 = s3
    .prepare_save(target=@common.SaveTarget::Primary("primary:p04_c3"))
    .output_bytes()
  let zip3 = @archive.ZipArchive::open(@archive.ByteSource::from_bytes(out3))
  assert_eq(zip3.has_entry("word/comments.xml"), false)
  assert_balanced_marker_xml(read_part_utf8(out3, "word/document.xml"))
}

///|
test "P0-4 hyperlink edit after structural ops stays inside w:hyperlink with aligned anchors" {
  let body = "<w:p><w:bookmarkStart w:id=\"1\" w:name=\"hlBm\"/>" +
    "<w:hyperlink xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" r:id=\"rId9\"><w:r><w:t>Click here</w:t></w:r></w:hyperlink>" +
    "<w:bookmarkEnd w:id=\"1\"/>" +
    "<w:r><w:t xml:space=\"preserve\"> tail</w:t></w:r></w:p>" +
    "<w:p><w:hyperlink xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" r:id=\"rId10\"><w:r><w:t>Go there</w:t></w:r></w:hyperlink></w:p>" +
    "<w:tbl><w:tblGrid><w:gridCol w:w=\"2000\"/></w:tblGrid>" +
    "<w:tr><w:tc><w:p><w:r><w:t>Cell0</w:t></w:r></w:p></w:tc></w:tr></w:tbl>"
  let session = @docx.DocxSession::open_bytes(
    make_p58_8a_docx(body),
    source_id="p04_hl",
  )
  let pid0 = session.paragraph_ids()[0]
  let pid1 = session.paragraph_ids()[1]
  let tid = session.tables()[0].id
  // Structural + style + comment + format edits before plain replace_text inside hyperlink
  ignore(session.insert_table_row(tid, 1))
  ignore(session.set_paragraph_style(pid0, Some("Heading1")))
  let (cm_id, _) = session.add_comment(pid0, 11, 15, "Alice", "Tail note")
  ignore(session.set_run_format(pid0, 0, 5, bold=Some(true)))
  ignore(session.replace_text(pid0, 1, 5, "ap"))
  ignore(session.replace_text(pid1, 0, 2, "Tap"))
  let out = session
    .prepare_save(target=@common.SaveTarget::Primary("primary:p04_hl"))
    .output_bytes()
  let raw_doc = read_part_utf8(out, "word/document.xml")
  assert_balanced_marker_xml(raw_doc)
  assert_text_inside_hyperlink(raw_doc, "Cap", true)
  assert_text_inside_hyperlink(raw_doc, "Tap", false)
  let reopened = @docx.DocxSession::open_bytes(out)
  let rp0 = reopened.paragraph_ids()[0]
  let rp1 = reopened.paragraph_ids()[1]
  let rp0_info = reopened.paragraph_info(rp0)
  assert_eq(rp0_info.text, "Cap here tail")
  assert_eq(reopened.paragraph_text(rp1), "Tap there")
  assert_eq(rp0_info.style_id, Some("Heading1"))
  assert_eq(reopened.tables()[0].row_count(), 2)
  let mut saw_bm = false
  let mut saw_cm = false
  for a in rp0_info.anchors {
    if a.name == Some("hlBm") {
      saw_bm = true
      assert_eq(a.start, 0)
      assert_eq(a.end, 8)
    }
    if a.id == "comment:\{cm_id}" {
      saw_cm = true
      assert_eq(a.start, 9)
      assert_eq(a.end, 13)
    }
  }
  assert_true(saw_bm)
  assert_true(saw_cm)
}

///|
test "P0-8 G01 branch-unique monotonic IDs across undo for comments, bookmarks, table rows/cols" {
  let body = "<w:p><w:r><w:t>Hello world</w:t></w:r></w:p>" +
    "<w:tbl><w:tblGrid><w:gridCol w:w=\"2000\"/><w:gridCol w:w=\"2000\"/></w:tblGrid>" +
    "<w:tr><w:tc><w:p><w:r><w:t>A</w:t></w:r></w:p></w:tc>" +
    "<w:tc><w:p><w:r><w:t>B</w:t></w:r></w:p></w:tc></w:tr></w:tbl>"
  let session = @docx.DocxSession::open_bytes(
    make_p58_8a_docx(body),
    source_id="g01_ids",
  )
  let p0 = session.paragraph_ids()[0]
  let tid = session.tables()[0].id
  // 1. addComment -> undo -> addComment
  let (c1, _) = session.add_comment(p0, 0, 5, "Alice", "First")
  assert_eq(session.undo(), true)
  let (c2, _) = session.add_comment(p0, 0, 5, "Alice", "Second")
  assert_not_eq(c1, c2)
  // 2. addBookmark -> undo -> addBookmark
  let (b1, _) = session.add_bookmark(p0, 0, 5, "bmOne")
  assert_eq(session.undo(), true)
  let (b2, _) = session.add_bookmark(p0, 0, 5, "bmTwo")
  assert_not_eq(b1, b2)
  // 3. insertTableRow -> undo -> insertTableRow
  ignore(session.insert_table_row(tid, 1))
  let r1_ids : Array[UInt64] = []
  for cell in session.table_info(tid).rows[1].cells {
    for pid in cell.paragraph_ids {
      r1_ids.push(pid.value())
    }
  }
  assert_eq(session.undo(), true)
  ignore(session.insert_table_row(tid, 1))
  for cell in session.table_info(tid).rows[1].cells {
    for pid in cell.paragraph_ids {
      assert_false(r1_ids.contains(pid.value()))
    }
  }
  // 4. insertTableCol -> undo -> insertTableCol
  ignore(session.insert_table_col(tid, 1, width_twips=1000))
  let c1_ids : Array[UInt64] = []
  for row in session.table_info(tid).rows {
    for pid in row.cells[1].paragraph_ids {
      c1_ids.push(pid.value())
    }
  }
  assert_eq(session.undo(), true)
  ignore(session.insert_table_col(tid, 1, width_twips=1000))
  for row in session.table_info(tid).rows {
    for pid in row.cells[1].paragraph_ids {
      assert_false(c1_ids.contains(pid.value()))
    }
  }
  // Verify save & reopen round-trips the final branch cleanly
  let out = session
    .prepare_save(target=@common.SaveTarget::Primary("primary:g01_ids"))
    .output_bytes()
  assert_balanced_marker_xml(read_part_utf8(out, "word/document.xml"))
  let reopened = @docx.DocxSession::open_bytes(out)
  assert_eq(reopened.comments().length(), 1)
  assert_eq(reopened.comments()[0].id, c2)
  assert_eq(reopened.tables()[0].row_count(), 2)
  assert_eq(reopened.tables()[0].col_count(), 3)
  let rp0 = reopened.paragraph_ids()[0]
  let mut saw_b2 = false
  for a in reopened.anchors(rp0) {
    if a.id == "bookmark:\{b2}" {
      saw_b2 = true
    }
    assert_false(a.id == "bookmark:\{b1}")
    assert_false(a.id == "comment:\{c1}")
  }
  assert_true(saw_b2)
}

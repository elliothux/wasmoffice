///|
fn crc32_bytes(data : Bytes) -> UInt32 {
  let mut crc = 0xFFFFFFFFU
  for i in 0..<data.length() {
    crc = crc ^ data[i].to_uint()
    for _ in 0..<8 {
      let mask = if (crc & 1U) != 0U { 0xEDB88320U } else { 0U }
      crc = (crc >> 1) ^ mask
    }
  }
  crc ^ 0xFFFFFFFFU
}

///|
fn push_u16_le(buf : Array[Byte], v : UInt32) -> Unit {
  buf.push((v & 0xFFU).to_byte())
  buf.push(((v >> 8) & 0xFFU).to_byte())
}

///|
fn push_u32_le(buf : Array[Byte], v : UInt32) -> Unit {
  buf.push((v & 0xFFU).to_byte())
  buf.push(((v >> 8) & 0xFFU).to_byte())
  buf.push(((v >> 16) & 0xFFU).to_byte())
  buf.push(((v >> 24) & 0xFFU).to_byte())
}

///|
fn build_store_zip(entries : Array[(String, Bytes)]) -> Bytes {
  let out : Array[Byte] = []
  let cd : Array[Byte] = []
  for entry in entries {
    let (name, data) = entry
    let name_bytes = @utf8.encode(name)
    let crc = crc32_bytes(data)
    let size = data.length().reinterpret_as_uint()
    let offset = out.length().reinterpret_as_uint()
    // Local file header
    push_u32_le(out, 0x04034B50U)
    push_u16_le(out, 20U)
    push_u16_le(out, 0x0800U)
    push_u16_le(out, 0U)
    push_u16_le(out, 0U)
    push_u16_le(out, 0U)
    push_u32_le(out, crc)
    push_u32_le(out, size)
    push_u32_le(out, size)
    push_u16_le(out, name_bytes.length().reinterpret_as_uint())
    push_u16_le(out, 0U)
    for i in 0..<name_bytes.length() {
      out.push(name_bytes[i])
    }
    for i in 0..<data.length() {
      out.push(data[i])
    }
    // Central directory header
    push_u32_le(cd, 0x02014B50U)
    push_u16_le(cd, 20U)
    push_u16_le(cd, 20U)
    push_u16_le(cd, 0x0800U)
    push_u16_le(cd, 0U)
    push_u16_le(cd, 0U)
    push_u16_le(cd, 0U)
    push_u32_le(cd, crc)
    push_u32_le(cd, size)
    push_u32_le(cd, size)
    push_u16_le(cd, name_bytes.length().reinterpret_as_uint())
    push_u16_le(cd, 0U)
    push_u16_le(cd, 0U)
    push_u16_le(cd, 0U)
    push_u16_le(cd, 0U)
    push_u32_le(cd, 0U)
    push_u32_le(cd, offset)
    for i in 0..<name_bytes.length() {
      cd.push(name_bytes[i])
    }
  }
  let cd_offset = out.length().reinterpret_as_uint()
  let cd_size = cd.length().reinterpret_as_uint()
  for b in cd {
    out.push(b)
  }
  // End of central directory
  push_u32_le(out, 0x06054B50U)
  push_u16_le(out, 0U)
  push_u16_le(out, 0U)
  let count = entries.length().reinterpret_as_uint()
  push_u16_le(out, count)
  push_u16_le(out, count)
  push_u32_le(out, cd_size)
  push_u32_le(out, cd_offset)
  push_u16_le(out, 0U)
  Bytes::from_array(out)
}

///|
fn assert_resume_mismatch(
  label : String,
  run : () -> @docx.PaginationOutput raise @base.CoreError,
) -> Unit raise {
  let result : Result[@docx.PaginationOutput, @base.CoreError] = Ok(run()) catch {
    e => Err(e)
  }
  match result {
    Ok(_) => fail("\{label}: expected pagination_resume_mismatch error")
    Err(@base.InvalidTarget(reason~)) =>
      assert_true(
        reason.contains("pagination_resume_mismatch"),
        msg="\{label}: unexpected reason: \{reason}",
      )
    Err(_) => fail("\{label}: unexpected non-InvalidTarget error")
  }
}

///|
test "r2_p0_05_resume_identity_guards_reject_stale_doc_and_env" {
  let env = base_env()
  let doc_v1 = make_n_page_doc(12, 0, "Version ONE on page zero.", 1UL)
  let doc_v2 = make_n_page_doc(12, 0, "Version TWO on page zero.", 2UL)
  let doc_v1_sneaky = make_n_page_doc(12, 0, "Sneaky edit same rev.", 1UL)
  let budget : @docx.PaginationBudget = { max_pages: 2, max_blocks: 0, }

  // 1. Exact Codex counterexample: pause V1 at page 2, resume with V2 -> MUST reject & clear state.
  let pag1 = @docx.DocxPaginator::new()
  let paused1 = pag1.paginate_cold(doc_v1, env, budget~)
  guard paused1.stats.status
    is @docx.Incomplete(
      task_identity=tid1,
      resume_page_index=pi1,
      resume_state=st1,
      ..
    ) else {
    fail("expected Incomplete at page 2")
  }
  assert_eq(pi1, 2)
  assert_eq(paused1.page_count(), 2)
  assert_true(pag1.active_task_identity() == Some(tid1))
  assert_resume_mismatch("codex-v1-to-v2", () => {
    pag1.resume_pagination(doc_v2, env, pi1, st1, budget~)
  })
  assert_true(pag1.active_task_identity() is None)
  // Retrying even with the original V1 doc must also fail because stale state was cleared.
  assert_resume_mismatch("cleared-after-mismatch", () => {
    pag1.resume_pagination(doc_v1, env, pi1, st1, budget~)
  })

  // 2. Sneaky mutation without bumping doc_revision -> MUST still reject!
  let pag2 = @docx.DocxPaginator::new()
  let paused2 = pag2.paginate_cold(doc_v1, env, budget~)
  guard paused2.stats.status
    is @docx.Incomplete(resume_page_index=pi2, resume_state=st2, ..) else {
    fail("expected Incomplete")
  }
  assert_resume_mismatch("same-rev-text-edit", () => {
    pag2.resume_pagination(doc_v1_sneaky, env, pi2, st2, budget~)
  })

  // 3. Changing primary face version (same width!) between pause and resume -> MUST reject!
  let pag3 = @docx.DocxPaginator::new()
  let paused3 = pag3.paginate_cold(doc_v1, env, budget~)
  guard paused3.stats.status
    is @docx.Incomplete(resume_page_index=pi3, resume_state=st3, ..) else {
    fail("expected Incomplete")
  }
  let swapped_env = env.with_face(
    make_face(1UL, 2UL, "Primary", 0x20U, 0x7EU, 500, glyph_id_salt=99U),
  )
  assert_resume_mismatch("env-face-version-swap", () => {
    pag3.resume_pagination(doc_v1, swapped_env, pi3, st3, budget~)
  })

  // 4. Adding a fallback font for a fallback family between pause and resume -> MUST reject!
  let pag4 = @docx.DocxPaginator::new()
  let paused4 = pag4.paginate_cold(doc_v1, env, budget~)
  guard paused4.stats.status
    is @docx.Incomplete(resume_page_index=pi4, resume_state=st4, ..) else {
    fail("expected Incomplete")
  }
  let cjk_env = env.with_face(
    make_face(10UL, 1UL, "CJK", 0x4E00U, 0x9FFFU, 900),
  )
  assert_resume_mismatch("env-fallback-added", () => {
    pag4.resume_pagination(doc_v1, cjk_env, pi4, st4, budget~)
  })

  // 5. Changing language between pause and resume -> MUST reject!
  let pag5 = @docx.DocxPaginator::new()
  let paused5 = pag5.paginate_cold(doc_v1, env, budget~)
  guard paused5.stats.status
    is @docx.Incomplete(resume_page_index=pi5, resume_state=st5, ..) else {
    fail("expected Incomplete")
  }
  assert_resume_mismatch("env-language-change", () => {
    pag5.resume_pagination(
      doc_v1,
      env.with_language("ja-JP"),
      pi5,
      st5,
      budget~,
    )
  })

  // 6. Starting a new task supersedes the previous task_id cleanly.
  let pag6 = @docx.DocxPaginator::new()
  let paused6a = pag6.paginate_cold(doc_v1, env, budget~)
  guard paused6a.stats.status
    is @docx.Incomplete(
      task_identity=tid6a,
      resume_page_index=pi6a,
      resume_state=st6a,
      ..
    ) else {
    fail("expected Incomplete 6a")
  }
  let paused6b = pag6.paginate_cold(doc_v1, env, budget~)
  guard paused6b.stats.status is @docx.Incomplete(task_identity=tid6b, ..) else {
    fail("expected Incomplete 6b")
  }
  assert_true(tid6a.task_id != tid6b.task_id)
  assert_resume_mismatch("superseded-task-id", () => {
    pag6.resume_pagination(
      doc_v1,
      env,
      pi6a,
      st6a,
      budget~,
      task_id=Some(tid6a.task_id),
    )
  })
}

///|
test "r2_a01_zero_copy_suffix_and_targeted_numpages_scaling" {
  let env = base_env()
  for page_count in [50, 200, 460] {
    let doc0 = make_n_page_doc(page_count, -1, "", 1UL)
    let inc = @docx.DocxPaginator::new()
    let cold = @docx.DocxPaginator::new()
    let init = inc.paginate_cold(doc0, env)
    assert_eq(init.page_count(), page_count)
    let target_block = (page_count - 5) * 2
    let doc1 = make_n_page_doc(page_count, target_block, "Targeted edit.", 2UL)
    let out1 = inc.paginate_incremental(doc1, env, {
      dirty_block_ids: [@base.NodeId::new((target_block + 1).to_uint64())],
      env_changed: false,
      structural_change_from: None,
    })
    let ref1 = cold.paginate_cold(doc1, env)
    assert_pages_exact_eq(out1, ref1, "a01-scaling-\{page_count}")
    assert_eq(out1.stats.copied_page_entries, 0)
    assert_eq(out1.stats.numpages_scanned_pages, 0)
    assert_eq(out1.stats.visited_blocks, 6)
    assert_eq(out1.stats.relayed_pages, 2)
    assert_eq(out1.stats.reused_pages, page_count - 2)
    assert_eq(out1.stats.full_summary_rebuilds, 0)
  }

  // Cascade that increases total page count MUST update NUMPAGES on every tracked page.
  let doc0 = make_n_page_doc(50, -1, "", 1UL)
  let inc = @docx.DocxPaginator::new()
  let cold = @docx.DocxPaginator::new()
  let _ = inc.paginate_cold(doc0, env)
  let long_buf = StringBuilder()
  for li in 0..<24 {
    if li > 0 {
      long_buf.write_char('\n')
    }
    long_buf.write_string("Added line \{li}")
  }
  let doc1 = make_n_page_doc(50, 0, long_buf.to_string(), 2UL)
  let casc = inc.paginate_incremental(doc1, env, {
    dirty_block_ids: [@base.NodeId::new(1UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let casc_ref = cold.paginate_cold(doc1, env)
  assert_pages_exact_eq(casc, casc_ref, "a01-numpages-cascade")
  assert_true(casc.page_count() > 50)
  assert_eq(casc.stats.copied_page_entries, 0)
  assert_eq(casc.stats.numpages_scanned_pages, casc.page_count())
  for pi in 0..<casc.page_count() {
    assert_eq(casc.page_at(pi).numpages_rendered, casc.page_count())
  }

  // Document without {NUMPAGES} does ZERO NUMPAGES scans even when total page count changes.
  let style = body_style("Primary", 12.0)
  let no_np_sec : @docx.SectionLayoutSpec = {
    ..@docx.SectionLayoutSpec::default(),
    page_width: 420.0,
    page_height: 100.0,
    margin_top: 30.0,
    margin_bottom: 30.0,
    margin_left_odd: 30.0,
    margin_right_odd: 30.0,
    margin_left_even: 30.0,
    margin_right_even: 30.0,
    header_template: "Page {PAGE}",
    footer_template: "",
    header_style: body_style("Primary", 9.0),
    footer_style: body_style("Primary", 9.0),
  }
  let np_blocks0 : Array[@docx.LayoutBlock] = []
  let np_blocks1 : Array[@docx.LayoutBlock] = []
  for i in 0..<12 {
    np_blocks0.push(para_block((i + 1).to_uint64(), "Item \{i}.", style, 1UL))
    let txt = if i == 0 { "L1\nL2\nL3\nL4\nL5" } else { "Item \{i}." }
    let rev = if i == 0 { 2UL } else { 1UL }
    np_blocks1.push(para_block((i + 1).to_uint64(), txt, style, rev))
  }
  let np_doc0 = @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array(np_blocks0),
    initial_section=no_np_sec,
    doc_revision=1UL,
  )
  let np_doc1 = @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array(np_blocks1),
    initial_section=no_np_sec,
    doc_revision=2UL,
  )
  let np_inc = @docx.DocxPaginator::new()
  let _ = np_inc.paginate_cold(np_doc0, env)
  let np_out = np_inc.paginate_incremental(np_doc1, env, {
    dirty_block_ids: [@base.NodeId::new(1UL)],
    env_changed: false,
    structural_change_from: None,
  })
  assert_true(np_out.page_count() > 6)
  assert_eq(np_out.stats.numpages_scanned_pages, 0)
}

///|
fn build_real_r2_docx() -> Bytes {
  let w_ns = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
  let hdr_rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/header"
  let ftr_rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer"
  let fn_rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes"
  let styles_rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles"
  let header_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:hdr xmlns:w=\"\{w_ns}\"><w:p><w:r><w:t xml:space=\"preserve\">Doc </w:t></w:r><w:r><w:fldChar w:fldCharType=\"begin\"/></w:r><w:r><w:instrText> PAGE </w:instrText></w:r><w:r><w:fldChar w:fldCharType=\"separate\"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType=\"end\"/></w:r><w:r><w:t>/</w:t></w:r><w:r><w:fldChar w:fldCharType=\"begin\"/></w:r><w:r><w:instrText> NUMPAGES </w:instrText></w:r><w:r><w:fldChar w:fldCharType=\"separate\"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType=\"end\"/></w:r></w:p></w:hdr>"
  let footer_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:ftr xmlns:w=\"\{w_ns}\"><w:p><w:r><w:t xml:space=\"preserve\">F </w:t></w:r><w:fldSimple w:instr=\"PAGE\"><w:r><w:t>1</w:t></w:r></w:fldSimple><w:r><w:t xml:space=\"preserve\"> of </w:t></w:r><w:fldSimple w:instr=\"NUMPAGES\"><w:r><w:t>1</w:t></w:r></w:fldSimple></w:p></w:ftr>"
  let footnotes_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:footnotes xmlns:w=\"\{w_ns}\"><w:footnote w:type=\"separator\" w:id=\"-1\"><w:p/></w:footnote><w:footnote w:id=\"1\"><w:p><w:r><w:t>Real footnote text.</w:t></w:r></w:p></w:footnote></w:footnotes>"
  let styles_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:styles xmlns:w=\"\{w_ns}\"><w:style w:type=\"paragraph\" w:styleId=\"Normal\"><w:rPr><w:rFonts w:ascii=\"Primary\"/><w:sz w:val=\"20\"/></w:rPr></w:style></w:styles>"
  let body_buf = StringBuilder()
  body_buf.write_string(
    "<w:p><w:pPr><w:pStyle w:val=\"Normal\"/><w:spacing w:after=\"80\"/></w:pPr><w:r><w:t>Intro A paragraph beside anchor float.</w:t></w:r><w:r><w:footnoteReference w:id=\"1\"/></w:r><w:r><w:drawing><wp:anchor xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\"><wp:positionH><wp:align>right</wp:align></wp:positionH><wp:extent cx=\"762000\" cy=\"508000\"/></wp:anchor></w:drawing></w:r></w:p>",
  )
  body_buf.write_string(
    "<w:tbl><w:tblGrid><w:gridCol w:w=\"1200\"/><w:gridCol w:w=\"1800\"/></w:tblGrid>",
  )
  body_buf.write_string(
    "<w:tr><w:trPr><w:tblHeader/></w:trPr><w:tc><w:p><w:r><w:t>Key</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Val</w:t></w:r></w:p></w:tc></w:tr>",
  )
  for r in 0..<24 {
    body_buf.write_string(
      "<w:tr><w:tc><w:p><w:r><w:t>K\{r}</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Row value \{r}</w:t></w:r></w:p></w:tc></w:tr>",
    )
  }
  body_buf.write_string("</w:tbl>")
  for i in 0..<12 {
    body_buf.write_string(
      "<w:p><w:pPr><w:pStyle w:val=\"Normal\"/><w:spacing w:after=\"60\"/></w:pPr><w:r><w:t>Body B item \{i} two column text flow.</w:t></w:r></w:p>",
    )
  }
  // Short page height (260pt) and 2 columns so table headers repeat and 2-col layout triggers!
  let doc_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<w:document xmlns:w=\"\{w_ns}\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">" +
    "<w:body>\{body_buf.to_string()}<w:sectPr><w:headerReference w:type=\"default\" r:id=\"rId10\"/><w:footerReference w:type=\"default\" r:id=\"rId11\"/><w:pgSz w:w=\"8400\" w:h=\"5200\"/><w:pgMar w:top=\"720\" w:bottom=\"720\" w:left=\"720\" w:right=\"720\"/><w:cols w:num=\"2\" w:space=\"240\"/></w:sectPr></w:body></w:document>"
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"
  let doc_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\{styles_rel}\" Target=\"styles.xml\"/><Relationship Id=\"rId10\" Type=\"\{hdr_rel}\" Target=\"header1.xml\"/><Relationship Id=\"rId11\" Type=\"\{ftr_rel}\" Target=\"footer1.xml\"/><Relationship Id=\"rId12\" Type=\"\{fn_rel}\" Target=\"footnotes.xml\"/></Relationships>"
  build_store_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("word/_rels/document.xml.rels", @utf8.encode(doc_rels)),
    ("word/document.xml", @utf8.encode(doc_xml)),
    ("word/styles.xml", @utf8.encode(styles_xml)),
    ("word/header1.xml", @utf8.encode(header_xml)),
    ("word/footer1.xml", @utf8.encode(footer_xml)),
    ("word/footnotes.xml", @utf8.encode(footnotes_xml)),
  ])
}

///|
fn has_any_two_column_x_positions(
  pages : ReadOnlyArray[@docx.PageLayout],
) -> Bool {
  for page in pages {
    if page.body_lines.length() >= 2 {
      let x0 = page.body_lines[0].x
      for line in page.body_lines {
        if (line.x - x0).abs() > 20.0 {
          return true
        }
      }
    }
  }
  false
}

///|
test "r2_a02_real_docx_roundtrip_incremental_bridge" {
  let env = base_env()
  let default_style = body_style("Primary", 10.0)
  let bytes0 = build_real_r2_docx()

  // Round 1: Open -> extract_full_layout_snapshot -> Paginate -> Edit A -> Incremental Paginate -> Save
  let (c1, s1) = @doc_docx.open_docx_bytes(bytes0)
  let open_parts = c1.open_metrics().parsed_xml_parts
  assert_false(open_parts.contains("word/styles.xml"))
  assert_false(open_parts.contains("word/footnotes.xml"))
  assert_false(open_parts.contains("word/header1.xml"))
  assert_false(open_parts.contains("word/footer1.xml"))
  let snap1 = c1.extract_full_layout_snapshot(s1.state())
  assert_eq(snap1.initial_section.columns, 2)
  assert_eq(snap1.initial_section.header_template, "Doc {PAGE}/{NUMPAGES}")
  assert_eq(snap1.initial_section.footer_template, "F {PAGE} of {NUMPAGES}")
  let doc1_0 = @docx.DocxLayoutDoc::from_layout_snapshot(
    s1.state(),
    snap1,
    default_style~,
  )
  let inc1 = @docx.DocxPaginator::new()
  let cold = @docx.DocxPaginator::new()
  let out1_0 = inc1.paginate_cold(doc1_0, env)
  let ref1_0 = cold.paginate_cold(doc1_0, env)
  assert_pages_exact_eq(out1_0, ref1_0, "r2-a02-open1")
  assert_true(
    count_pages_with_kind(out1_0.pages_array(), @docx.TableHeader) >= 2,
  )
  assert_eq(out1_0.page_at(0).floats.length(), 1)
  assert_true(out1_0.page_at(0).footnote_lines.length() >= 1)
  assert_true(has_any_two_column_x_positions(out1_0.pages_array()))
  assert_true(out1_0.page_at(0).uses_numpages)
  assert_eq(out1_0.page_at(0).numpages_rendered, out1_0.page_count())

  // Edit A: modify the very first top-level paragraph (same line count so suffix reuses cleanly).
  guard snap1.body_blocks[0] is @model.ParagraphRef(p_a_id) else {
    fail("expected ParagraphRef for A")
  }
  let state1_a = @doc_edit.replace_text(s1, p_a_id, 0, 7, "INTRO-A")
  let empty_idx : Map[@base.NodeId, Int32] = Map([])
  let doc1_a = doc1_0.apply_dirty_paragraphs(
    state1_a,
    state1_a.dirty_paragraph_ids(),
    empty_idx,
    state1_a.content_rev().value(),
  )
  let dirty1_ids : Array[@base.NodeId] = []
  for id in state1_a.dirty_paragraph_ids() {
    dirty1_ids.push(id)
  }
  let out1_a = inc1.paginate_incremental(doc1_a, env, {
    dirty_block_ids: dirty1_ids,
    env_changed: false,
    structural_change_from: None,
  })
  let ref1_a = cold.paginate_cold(doc1_a, env)
  assert_pages_exact_eq(out1_a, ref1_a, "r2-a02-edit-a")
  assert_eq(out1_a.stats.copied_page_entries, 0)
  assert_eq(out1_a.stats.numpages_scanned_pages, 0)
  assert_eq(out1_a.stats.full_summary_rebuilds, 0)
  assert_true(out1_a.stats.reused_pages > 0)

  let (saved1, _) = @doc_docx.save_docx(c1, s1.state())

  // Round 2: Reopen -> Paginate -> Edit B -> Incremental Paginate
  let (c2, s2) = @doc_docx.open_docx_bytes(saved1)
  let snap2 = c2.extract_full_layout_snapshot(s2.state())
  let doc2_0 = @docx.DocxLayoutDoc::from_layout_snapshot(
    s2.state(),
    snap2,
    default_style~,
  )
  let inc2 = @docx.DocxPaginator::new()
  let out2_0 = inc2.paginate_cold(doc2_0, env)
  assert_pages_exact_eq(out2_0, ref1_a, "r2-a02-reopen2")

  // Edit B: modify the last top-level paragraph.
  let last_idx = snap2.body_blocks.length() - 1
  guard snap2.body_blocks[last_idx] is @model.ParagraphRef(p_b_id) else {
    fail("expected ParagraphRef for B")
  }
  let state2_b = @doc_edit.replace_text(s2, p_b_id, 0, 6, "BODY-B")
  let doc2_b = doc2_0.apply_dirty_paragraphs(
    state2_b,
    state2_b.dirty_paragraph_ids(),
    empty_idx,
    state2_b.content_rev().value(),
  )
  let dirty2_ids : Array[@base.NodeId] = []
  for id in state2_b.dirty_paragraph_ids() {
    dirty2_ids.push(id)
  }
  let out2_b = inc2.paginate_incremental(doc2_b, env, {
    dirty_block_ids: dirty2_ids,
    env_changed: false,
    structural_change_from: None,
  })
  let ref2_b = cold.paginate_cold(doc2_b, env)
  assert_pages_exact_eq(out2_b, ref2_b, "r2-a02-edit-b")
  assert_eq(out2_b.stats.copied_page_entries, 0)
  assert_eq(out2_b.stats.numpages_scanned_pages, 0)
  assert_eq(out2_b.stats.full_summary_rebuilds, 0)
  assert_true(out2_b.stats.reused_pages > 0)
}

///|
test "r3_a02_o1_resume_identity_and_tail_numpages_prune" {
  let env = base_env()
  let doc = make_n_page_doc(200, -1, "", 1UL)
  let cold = @docx.DocxPaginator::new()
  let cold_out = cold.paginate_cold(doc, env)
  assert_eq(cold_out.page_count(), 200)
  assert_eq(cold_out.stats.identity_hashed_blocks, 0)

  // Pause every 10 pages across 20 chunks (1 initial + 19 resumes).
  let budget : @docx.PaginationBudget = { max_pages: 10, max_blocks: 0, }
  let pag = @docx.DocxPaginator::new()
  let mut cur = pag.paginate_cold(doc, env, budget~)
  let mut chunks = 1
  let mut total_identity_hashed = cur.stats.identity_hashed_blocks
  assert_eq(cur.stats.identity_hashed_blocks, 0)
  while cur.stats.status
        is @docx.Incomplete(
          task_identity=tid,
          resume_page_index=pi,
          resume_state=st,
          ..
        ) {
    assert_eq(pi, chunks * 10)
    cur = pag.resume_pagination(
      doc,
      env,
      pi,
      st,
      budget~,
      task_id=Some(tid.task_id),
    )
    chunks += 1
    total_identity_hashed += cur.stats.identity_hashed_blocks
    assert_eq(cur.stats.identity_hashed_blocks, 0)
  }
  assert_eq(chunks, 20)
  assert_eq(total_identity_hashed, 0)
  assert_pages_exact_eq(cur, cold_out, "r3-a02-200p-20chunks")
  for pi in 0..<cur.page_count() {
    assert_eq(cur.page_at(pi).numpages_rendered, 200)
  }

  // Mutating block 0 via with_updated_block with the same doc_revision MUST reject resume.
  let pag_upd = @docx.DocxPaginator::new()
  let paused_upd = pag_upd.paginate_cold(doc, env, budget~)
  guard paused_upd.stats.status
    is @docx.Incomplete(
      task_identity=tid_upd,
      resume_page_index=pi_upd,
      resume_state=st_upd,
      ..
    ) else {
    fail("expected Incomplete for with_updated_block guard")
  }
  let style = body_style("Primary", 12.0)
  let doc_upd_same_rev = doc.with_updated_block(
    0,
    para_block(1UL, "Mutated block 0 same rev.", style, 1UL),
    1UL,
  )
  assert_resume_mismatch("with-updated-block-same-rev", () => {
    pag_upd.resume_pagination(
      doc_upd_same_rev,
      env,
      pi_upd,
      st_upd,
      budget~,
      task_id=Some(tid_upd.task_id),
    )
  })

  // Mutating block 0 via from_blocks with the same doc_revision MUST reject resume.
  let pag_fb = @docx.DocxPaginator::new()
  let paused_fb = pag_fb.paginate_cold(doc, env, budget~)
  guard paused_fb.stats.status
    is @docx.Incomplete(
      task_identity=tid_fb,
      resume_page_index=pi_fb,
      resume_state=st_fb,
      ..
    ) else {
    fail("expected Incomplete for from_blocks guard")
  }
  let doc_fb_same_rev = make_n_page_doc(200, 0, "From-blocks same rev.", 1UL)
  assert_resume_mismatch("from-blocks-same-rev", () => {
    pag_fb.resume_pagination(
      doc_fb_same_rev,
      env,
      pi_fb,
      st_fb,
      budget~,
      task_id=Some(tid_fb.task_id),
    )
  })

  // Non-shrinking edit on page 50 does zero NUMPAGES scan/prune work.
  let target_block = 50 * 2
  let doc_edited = doc.with_updated_block(
    target_block,
    para_block(
      (target_block + 1).to_uint64(),
      "Non-shrinking edit.",
      style,
      2UL,
    ),
    2UL,
  )
  let inc_out = pag.paginate_incremental(doc_edited, env, {
    dirty_block_ids: [@base.NodeId::new((target_block + 1).to_uint64())],
    env_changed: false,
    structural_change_from: None,
  })
  let inc_ref = cold.paginate_cold(doc_edited, env)
  assert_pages_exact_eq(inc_out, inc_ref, "r3-a02-non-shrinking-edit")
  assert_eq(inc_out.stats.numpages_scanned_pages, 0)
  assert_eq(inc_out.stats.identity_hashed_blocks, 0)
  assert_eq(inc_out.stats.relayed_pages, 2)
  assert_eq(inc_out.stats.reused_pages, 198)

  // Shrinking total page count prunes only the dropped tail indices cleanly.
  let tall_doc = make_n_page_doc(200, 0, "L0\nL1\nL2\nL3\nL4\nL5", 3UL)
  let shrink_pag = @docx.DocxPaginator::new()
  let tall_out = shrink_pag.paginate_cold(tall_doc, env)
  let tall_pages = tall_out.page_count()
  assert_true(tall_pages > 200)
  let shrunk_doc = tall_doc.with_updated_block(
    0,
    para_block(1UL, "Back to one line.", style, 4UL),
    4UL,
  )
  let shrunk_out = shrink_pag.paginate_incremental(shrunk_doc, env, {
    dirty_block_ids: [@base.NodeId::new(1UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let shrunk_ref = cold.paginate_cold(shrunk_doc, env)
  assert_eq(shrunk_out.page_count(), 200)
  assert_pages_exact_eq(shrunk_out, shrunk_ref, "r3-a02-shrunk-200p")
  for pi in 0..<shrunk_out.page_count() {
    assert_eq(shrunk_out.page_at(pi).numpages_rendered, 200)
  }
  let post_shrink_doc = shrunk_doc.with_updated_block(
    target_block,
    para_block((target_block + 1).to_uint64(), "Post-shrink edit.", style, 5UL),
    5UL,
  )
  let post_shrink_out = shrink_pag.paginate_incremental(post_shrink_doc, env, {
    dirty_block_ids: [@base.NodeId::new((target_block + 1).to_uint64())],
    env_changed: false,
    structural_change_from: None,
  })
  let post_shrink_ref = cold.paginate_cold(post_shrink_doc, env)
  assert_pages_exact_eq(
    post_shrink_out, post_shrink_ref, "r3-a02-post-shrink-edit",
  )
  assert_eq(post_shrink_out.stats.numpages_scanned_pages, 0)
  assert_eq(post_shrink_out.stats.identity_hashed_blocks, 0)
}

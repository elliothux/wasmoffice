///|
fn utf8_bytes(s : String) -> Bytes {
  let out : Array[Byte] = []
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
fn make_ascii_docx(body_inner : String) -> Bytes raise @base.CoreError {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"png\" ContentType=\"image/png\"/>" +
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>" +
    "</Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
    "</Relationships>"
  let doc_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>" +
    "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/image1.png\"/>" +
    "</Relationships>"
  let doc_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:body>\{body_inner}<w:sectPr/></w:body></w:document>"
  let styles_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:styles xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>"
  let img = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
  @archive.create_zip([
    ("[Content_Types].xml", utf8_bytes(ct)),
    ("_rels/.rels", utf8_bytes(root_rels)),
    ("word/document.xml", utf8_bytes(doc_xml)),
    ("word/_rels/document.xml.rels", utf8_bytes(doc_rels)),
    ("word/styles.xml", utf8_bytes(styles_xml)),
    ("word/media/image1.png", img),
  ])
}

///|
test "P58.2C G02 save lifecycle: V1 in-flight, V2 edit, non-confirming receipts, V2 confirmed" {
  let bytes = make_ascii_docx(
    "<w:p><w:r><w:t>Initial</w:t></w:r></w:p><w:p><w:r><w:t>Second</w:t></w:r></w:p>",
  )
  let session = @docx.DocxSession::open_bytes(
    bytes,
    source_id="doc-1",
    source_version=10UL,
  )
  let primary = @common.SaveTarget::Primary("primary:doc-1")
  let copy_target = @common.SaveTarget::Copy("copy:doc-1")
  let wrong_primary = @common.SaveTarget::Primary("primary:other")
  assert_eq(session.is_dirty(), false)
  assert_eq(session.last_confirmed_version(), None)
  let pids = session.paragraph_ids()
  // Edit V1
  let v1 = session.replace_paragraph_text(pids[0], "Version 1")
  assert_eq(session.is_dirty(), true)
  // Prepare V1 save (does NOT clear dirty state)
  let req_v1 = session.prepare_save(target=primary)
  assert_eq(req_v1.version_id(), v1)
  assert_eq(session.is_dirty(), true)
  assert_eq(session.serialized_xml_parts(), ["word/document.xml"])
  // Edit V2 while V1 save is in-flight
  let v2 = session.replace_paragraph_text(pids[0], "Version 2")
  assert_true(v2 != v1)
  assert_eq(session.is_dirty(), true)
  // Late V1 Primary Confirmed receipt -> still dirty because V2 is unconfirmed
  let ack_v1 = session.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=req_v1.request_seq(),
      doc_id=req_v1.doc_id(),
      source_id=req_v1.source_id(),
      target=primary,
      version_id=v1,
      content_hash=req_v1.content_hash(),
      outcome=@common.Confirmed,
    ),
  )
  assert_true(ack_v1 is @common.StillDirty(..))
  assert_eq(session.is_dirty(), true)
  assert_eq(session.last_confirmed_version(), Some(v1))
  // Wrong target rejected at prepare_save
  let wrong_res : Result[@common.SaveRequest, _] = Ok(
    session.prepare_save(target=wrong_primary),
  ) catch {
    e => Err(e)
  }
  assert_true(wrong_res is Err(@base.InvalidTarget(..)))
  // Save-As Copy Confirmed does NOT clear dirty state
  let req_copy = session.prepare_save(target=copy_target)
  let ack_copy = session.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=req_copy.request_seq(),
      doc_id=req_copy.doc_id(),
      source_id=req_copy.source_id(),
      target=copy_target,
      version_id=v2,
      content_hash=req_copy.content_hash(),
      outcome=@common.Confirmed,
    ),
  )
  assert_true(ack_copy is @common.StillDirty(..))
  assert_eq(session.is_dirty(), true)
  assert_eq(session.last_confirmed_version(), Some(v1))
  // Failed, Cancelled, and StreamIncomplete keep V2 dirty
  let req_fail = session.prepare_save(target=primary)
  assert_true(
    session.acknowledge_save(
      @common.SaveReceipt::new(
        request_seq=req_fail.request_seq(),
        doc_id=req_fail.doc_id(),
        source_id=req_fail.source_id(),
        target=primary,
        version_id=v2,
        content_hash=req_fail.content_hash(),
        outcome=@common.Failed(reason="disk full"),
      ),
    )
    is @common.StillDirty(..),
  )
  let req_cancel = session.prepare_save(target=primary)
  assert_true(
    session.acknowledge_save(
      @common.SaveReceipt::new(
        request_seq=req_cancel.request_seq(),
        doc_id=req_cancel.doc_id(),
        source_id=req_cancel.source_id(),
        target=primary,
        version_id=v2,
        content_hash=req_cancel.content_hash(),
        outcome=@common.Cancelled(reason="user aborted"),
      ),
    )
    is @common.StillDirty(..),
  )
  let req_inc = session.prepare_save(target=primary)
  assert_true(
    session.acknowledge_save(
      @common.SaveReceipt::new(
        request_seq=req_inc.request_seq(),
        doc_id=req_inc.doc_id(),
        source_id=req_inc.source_id(),
        target=primary,
        version_id=v2,
        content_hash=req_inc.content_hash(),
        outcome=@common.StreamIncomplete(bytes_written=10, total_bytes=100),
      ),
    )
    is @common.StillDirty(..),
  )
  assert_eq(session.is_dirty(), true)
  // Primary V2 Confirmed finally clears dirty state
  let req_v2 = session.prepare_save(target=primary)
  let ack_v2 = session.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=req_v2.request_seq(),
      doc_id=req_v2.doc_id(),
      source_id=req_v2.source_id(),
      target=primary,
      version_id=v2,
      content_hash=req_v2.content_hash(),
      outcome=@common.Confirmed,
    ),
  )
  assert_eq(ack_v2, @common.DirtyCleared)
  assert_eq(session.is_dirty(), false)
  assert_eq(session.last_confirmed_version(), Some(v2))
  // Telemetry confirms zero storage/fs/recovery calls and only word/document.xml serialized.
  let tel = session.telemetry()
  assert_eq(tel.storage_api_calls(), 0)
  assert_eq(tel.fs_api_calls(), 0)
  assert_eq(tel.recovery_probe_calls(), 0)
  assert_true(tel.first_readable_bytes() > 0)
  assert_true(tel.editable_bytes() >= tel.first_readable_bytes())
  assert_eq(tel.serialized_xml_parts(), 1)
  assert_false(session.parsed_xml_parts().contains("word/styles.xml"))
  // Reopen produced V2 bytes independently.
  let reopened = @docx.DocxSession::open_bytes(req_v2.output_bytes())
  let r_pids = reopened.paragraph_ids()
  assert_eq(reopened.paragraph_text(r_pids[0]), "Version 2")
  assert_eq(reopened.paragraph_text(r_pids[1]), "Second")
  // cancel_save works cleanly and close is idempotent.
  let pending = session.prepare_save(target=primary)
  assert_eq(session.cancel_save(pending.request_seq()), true)
  assert_eq(session.cancel_save(pending.request_seq()), false)
  session.close()
  session.close()
  let closed_cnt : Result[Int32, _] = Ok(session.paragraph_count()) catch {
    e => Err(e)
  }
  assert_true(closed_cnt is Err(@base.ClosedSession(..)))
  let closed_save : Result[@common.SaveRequest, _] = Ok(
    session.prepare_save(target=primary),
  ) catch {
    e => Err(e)
  }
  assert_true(closed_save is Err(@base.ClosedSession(..)))
}

///|
test "source version drift, truncated archive, budget, cancel, and clean undo pass-through" {
  let base_bytes = make_ascii_docx("<w:p><w:r><w:t>Hello</w:t></w:r></w:p>")
  // Live ByteSource version callback drift
  let live_ver = Ref(1UL)
  let source = @archive.ByteSource::from_range(
    source_id="range-doc",
    total_size=base_bytes.length(),
    source_version=1UL,
    current_version=() => live_ver.val,
    read_at=(offset, length) => base_bytes[offset:offset + length].to_owned(),
  )
  let session = @docx.DocxSession::open_source(source)
  let primary = @common.SaveTarget::Primary("primary:range-doc")
  // Explicit source-version drift rejected
  let drift1 : Result[@common.SaveRequest, _] = Ok(
    session.prepare_save(target=primary, current_source_version=99UL),
  ) catch {
    e => Err(e)
  }
  assert_true(drift1 is Err(@base.VersionMismatch(..)))
  // Live callback drift rejected
  live_ver.val = 2UL
  let drift2 : Result[@common.SaveRequest, _] = Ok(
    session.prepare_save(target=primary),
  ) catch {
    e => Err(e)
  }
  assert_true(drift2 is Err(@base.VersionMismatch(..)))
  live_ver.val = 1UL
  // Edit then undo -> clean pass-through with 0 serialized XML parts
  let pid = session.paragraph_ids()[0]
  ignore(session.replace_paragraph_text(pid, "Changed"))
  assert_eq(session.undo(), true)
  assert_eq(session.is_dirty(), false)
  let clean_req = session.prepare_save(target=primary)
  assert_eq(session.serialized_xml_parts().length(), 0)
  assert_eq(session.last_save_metrics().unwrap().rewritten_parts, 0)
  assert_true(clean_req.byte_length() > 0)
  // Cancelled save rejected
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="stop")
  let cancel_res : Result[@common.SaveRequest, _] = Ok(
    session.prepare_save(target=primary, cancel~),
  ) catch {
    e => Err(e)
  }
  assert_true(cancel_res is Err(@base.Cancelled(..)))
  // Truncated DOCX rejected on open
  let truncated = base_bytes[0:base_bytes.length() / 2].to_owned()
  let trunc_res : Result[@docx.DocxSession, _] = Ok(
    @docx.DocxSession::open_bytes(truncated),
  ) catch {
    e => Err(e)
  }
  assert_true(trunc_res is Err(_))
  // Tight budget rejected on open
  let tiny_budget = @base.Budget::new(
    max_ops=1,
    max_nodes=2,
    max_bytes=64,
    max_resources=1,
  )
  let budget_res : Result[@docx.DocxSession, _] = Ok(
    @docx.DocxSession::open_bytes(base_bytes, budget=tiny_budget),
  ) catch {
    e => Err(e)
  }
  assert_true(budget_res is Err(@base.BudgetExceeded(..)))
  // Overlapping ZIP entry rejected on open
  let two = @archive.create_zip_with_compression([
    ("a.txt", b"11111111", @archive.Compression::Store),
    ("b.txt", b"22222222", @archive.Compression::Store),
  ])
  let b_cd_offset = two.length() - 22 - (46 + 5)
  let arr = two.to_array()
  arr[b_cd_offset + 42] = 0
  arr[b_cd_offset + 43] = 0
  arr[b_cd_offset + 44] = 0
  arr[b_cd_offset + 45] = 0
  let overlap_res : Result[@docx.DocxSession, _] = Ok(
    @docx.DocxSession::open_bytes(Bytes::from_array(arr)),
  ) catch {
    e => Err(e)
  }
  assert_true(overlap_res is Err(@base.CorruptFormat(..)))
}

///|
test "DocxSession attach_anchor keeps ContentRevision stable and coordinator synced" {
  let bytes = make_ascii_docx("<w:p><w:r><w:t>Anchorable</w:t></w:r></w:p>")
  let session = @docx.DocxSession::open_bytes(bytes, source_id="anchor-doc")
  let pid = session.paragraph_ids()[0]
  let rev0 = session.content_revision()
  let v0 = session.version_id()
  let anchor = @model.InlineAnchor::new(
    id="user-note:1",
    kind=@model.TextAnchor,
    start=0,
    end=6,
  )
  session.attach_anchor(pid, anchor)
  assert_eq(session.content_revision(), rev0)
  assert_true(session.version_id() != v0)
  assert_eq(session.anchors(pid).length(), 1)
  let primary = @common.SaveTarget::Primary("primary:anchor-doc")
  let req = session.prepare_save(target=primary)
  assert_eq(req.version_id(), session.version_id())
  assert_eq(req.content_revision(), rev0)
  assert_eq(session.serialized_xml_parts().length(), 0)
}

///|
test "P0-03 DocxSession StateIdentity distinguishes packages differing only in word/styles.xml" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    "<Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/>" +
    "</Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>" +
    "</Relationships>"
  let doc_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>" +
    "</Relationships>"
  let doc_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">" +
    "<w:body><w:p><w:r><w:t>Same</w:t></w:r></w:p><w:sectPr/></w:body></w:document>"
  let styles_a = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:styles xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:style w:styleId=\"S1\"/></w:styles>"
  let styles_b = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:styles xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:style w:styleId=\"S2\"/></w:styles>"
  let docx_a = @archive.create_zip([
    ("[Content_Types].xml", utf8_bytes(ct)),
    ("_rels/.rels", utf8_bytes(root_rels)),
    ("word/document.xml", utf8_bytes(doc_xml)),
    ("word/_rels/document.xml.rels", utf8_bytes(doc_rels)),
    ("word/styles.xml", utf8_bytes(styles_a)),
  ])
  let docx_b = @archive.create_zip([
    ("[Content_Types].xml", utf8_bytes(ct)),
    ("_rels/.rels", utf8_bytes(root_rels)),
    ("word/document.xml", utf8_bytes(doc_xml)),
    ("word/_rels/document.xml.rels", utf8_bytes(doc_rels)),
    ("word/styles.xml", utf8_bytes(styles_b)),
  ])
  let session_a = @docx.DocxSession::open_bytes(docx_a)
  let session_b = @docx.DocxSession::open_bytes(docx_b)
  assert_false(session_a.parsed_xml_parts().contains("word/styles.xml"))
  assert_false(session_b.parsed_xml_parts().contains("word/styles.xml"))
  let primary = @common.SaveTarget::Primary("primary:memory")
  let req_a = session_a.prepare_save(target=primary)
  let req_b = session_b.prepare_save(target=primary)
  assert_true(req_a.state_identity() != req_b.state_identity())
}

///|
test "P0-05 DocxSession bookmarked hyperlink boundary insert and pre-commit rejection" {
  let primary = @common.SaveTarget::Primary("primary:memory")
  let bytes = make_ascii_docx(
    "<w:p><w:bookmarkStart w:id=\"12\" w:name=\"B\"/>" +
    "<w:hyperlink w:anchor=\"Other\"><w:r><w:t>abc</w:t></w:r></w:hyperlink>" +
    "<w:bookmarkEnd w:id=\"12\"/><w:r><w:t>def</w:t></w:r></w:p>",
  )
  // 1. Insert at hyperlink/bookmark boundary saves and reopens cleanly.
  let session = @docx.DocxSession::open_bytes(bytes)
  let pid = session.paragraph_ids()[0]
  ignore(session.replace_text(pid, 3, 3, "XYZ"))
  let req = session.prepare_save(target=primary)
  let reopened = @docx.DocxSession::open_bytes(req.output_bytes())
  let rpid = reopened.paragraph_ids()[0]
  assert_eq(reopened.paragraph_text(rpid), "abcXYZdef")
  assert_eq(reopened.anchors(rpid)[0].start, 0)
  assert_eq(reopened.anchors(rpid)[0].end, 3)
  // 2. Bookmarked hyperlink without trailing run accepts inserts at (3, 3) and (0, 0).
  let no_tail = make_ascii_docx(
    "<w:p><w:bookmarkStart w:id=\"12\" w:name=\"B\"/>" +
    "<w:hyperlink w:anchor=\"Other\"><w:r><w:t>abc</w:t></w:r></w:hyperlink>" +
    "<w:bookmarkEnd w:id=\"12\"/></w:p>",
  )
  for tc in [(3, "abcXYZ", 0, 3), (0, "XYZabc", 3, 6)] {
    let (pos, expected_text, bm_start, bm_end) = tc
    let s2 = @docx.DocxSession::open_bytes(no_tail)
    let p2 = s2.paragraph_ids()[0]
    ignore(s2.replace_text(p2, pos, pos, "XYZ"))
    let r2 = s2.prepare_save(target=primary)
    let re2 = @docx.DocxSession::open_bytes(r2.output_bytes())
    let rp2 = re2.paragraph_ids()[0]
    assert_eq(re2.paragraph_text(rp2), expected_text)
    assert_eq(re2.anchors(rp2)[0].start, bm_start)
    assert_eq(re2.anchors(rp2)[0].end, bm_end)
  }
  // 3. Edit [1, 5) -> "XYZ" is rejected before commit with is_dirty() == false.
  let bad_session = @docx.DocxSession::open_bytes(bytes)
  let bad_pid = bad_session.paragraph_ids()[0]
  let bad_res : Result[@base.VersionId, _] = Ok(
    bad_session.replace_text(bad_pid, 1, 5, "XYZ"),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_res is Err(@base.UnsupportedConstruct(..)))
  assert_eq(bad_session.is_dirty(), false)
  assert_eq(bad_session.can_undo(), false)
  assert_eq(bad_session.paragraph_text(bad_pid), "abcdef")
}

///|
test "P0-03 DocxSession shadowed default namespace on empty and bookmarked paragraphs" {
  let primary = @common.SaveTarget::Primary("primary:memory")
  let w_ns = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
  let bytes = make_ascii_docx(
    "<x:p xmlns:x=\"\{w_ns}\" xmlns=\"urn:custom\"/>" +
    "<x:p xmlns:x=\"\{w_ns}\" xmlns=\"urn:custom\">" +
    "<x:bookmarkStart x:id=\"1\" x:name=\"B\"/><x:bookmarkEnd x:id=\"1\"/></x:p>",
  )
  let session = @docx.DocxSession::open_bytes(bytes)
  let pids = session.paragraph_ids()
  ignore(session.replace_paragraph_text(pids[0], "EmptyShadowed"))
  ignore(session.replace_text(pids[1], 0, 0, "BookmarkShadowed"))
  let req = session.prepare_save(target=primary)
  let reopened = @docx.DocxSession::open_bytes(req.output_bytes())
  let rpids = reopened.paragraph_ids()
  assert_eq(reopened.paragraph_text(rpids[0]), "EmptyShadowed")
  assert_eq(reopened.paragraph_text(rpids[1]), "BookmarkShadowed")
  assert_eq(reopened.anchors(rpids[1]).length(), 1)
}

///|
test "P1-04 DocxSession last_layout_change tracks per-transaction plain-text vs structural edits across undo/redo" {
  let bytes = make_ascii_docx(
    "<w:p><w:r><w:t>First</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>Second</w:t></w:r></w:p>" +
    "<w:p><w:r><w:t>Third</w:t></w:r></w:p>",
  )
  let session = @docx.DocxSession::open_bytes(bytes)
  let pids = session.paragraph_ids()
  assert_eq(session.last_layout_change(), @docx.None)
  ignore(session.replace_cross_paragraph_text(pids[0], 2, pids[1], 2, " "))
  assert_eq(session.last_layout_change(), @docx.FullResync)
  ignore(session.replace_paragraph_text(pids[2], "Plain after merge"))
  assert_eq(
    session.last_layout_change(),
    @docx.PlainParagraphText(ReadOnlyArray::from_array([pids[2]])),
  )
  assert_eq(session.undo(), true)
  assert_eq(
    session.last_layout_change(),
    @docx.PlainParagraphText(ReadOnlyArray::from_array([pids[2]])),
  )
  assert_eq(session.undo(), true)
  assert_eq(session.last_layout_change(), @docx.FullResync)
  assert_eq(session.redo(), true)
  assert_eq(session.last_layout_change(), @docx.FullResync)
  assert_eq(session.redo(), true)
  assert_eq(
    session.last_layout_change(),
    @docx.PlainParagraphText(ReadOnlyArray::from_array([pids[2]])),
  )
  session.close()
  assert_eq(session.last_layout_change(), @docx.None)
}

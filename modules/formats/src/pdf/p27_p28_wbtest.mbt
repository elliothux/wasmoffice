///|
fn p27_p28_build_sample_pdf() -> Bytes raise {
  let document = @pdflite.pdf_document_empty()
  document.set_version(1, 7)
  document.set_root(1)
  let font = dict([
    ("Type", tag("Font")),
    ("Subtype", tag("Type1")),
    ("BaseFont", tag("Helvetica")),
    ("Encoding", tag("WinAnsiEncoding")),
  ])
  let info = dict([("Title", @syntax.PdfString(b"Sample Contract"))])
  let page1_content = stream(
    b"BT /F 12 Tf 1 0 0 1 20 260 Tm (Alpha Beta) Tj 0 -16 Td (Gamma Delta) Tj 3 Tr 0 -16 Td (Hidden OCR) Tj 0 Tr ET\n",
    [],
  )
  let page2_content = stream(b"0 0 1 rg 10 10 50 50 re f\n", [])
  let page3_content = stream(
    b"BT /F 12 Tf 1 0 0 1 20 260 Tm (Left Column) Tj 1 0 0 1 240 260 Tm (Right Column Contract) Tj ET\n",
    [],
  )
  let resources = dict([("Font", dict([("F", @syntax.PdfIndirect(6))]))])
  let objects = [
    dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(3)),
      (
        "Kids",
        @syntax.PdfArray([
          @syntax.PdfIndirect(3),
          @syntax.PdfIndirect(4),
          @syntax.PdfIndirect(5),
        ]),
      ),
    ]),
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 300, 300)),
      ("Resources", resources),
      ("Contents", @syntax.PdfIndirect(7)),
    ]),
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 400, 300)),
      ("CropBox", pdf_rectangle(10, 20, 210, 220)),
      ("Rotate", @syntax.PdfInteger(90)),
      ("Resources", dict([])),
      ("Contents", @syntax.PdfIndirect(8)),
    ]),
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 400, 300)),
      ("Resources", resources),
      ("Contents", @syntax.PdfIndirect(9)),
    ]),
    font,
    page1_content,
    page2_content,
    page3_content,
    info,
  ]
  for index, obj in objects {
    document.add_object_given_number(index + 1, obj)
  }
  document.set_trailer_dict(
    dict([("Root", @syntax.PdfIndirect(1)), ("Info", @syntax.PdfIndirect(10))]),
  )
  @pdflite.pdf_write_document(document)
}

///|
test "P27/P28 permissions bitmask parsing, encrypted open, and signed/certified flags" {
  assert_eq(PdfPermissions::unencrypted(), {
    encrypted: false,
    can_copy: true,
    can_extract: true,
    can_edit: true,
    can_annotate: true,
    can_fill_forms: true,
    can_assemble: true,
    certified: false,
    signed: false,
  })
  let only_extract = PdfPermissions::from_p_mask(0x200)
  assert_true(only_extract.encrypted)
  assert_false(only_extract.can_copy)
  assert_true(only_extract.can_extract)
  assert_false(only_extract.can_edit)
  assert_false(only_extract.can_annotate)
  assert_false(only_extract.can_fill_forms)
  assert_false(only_extract.can_assemble)
  let all_bits = PdfPermissions::from_p_mask(
    0x08 | 0x10 | 0x20 | 0x100 | 0x200 | 0x400,
    certified=true,
    signed=true,
  )
  assert_true(all_bits.can_copy)
  assert_true(all_bits.can_extract)
  assert_true(all_bits.can_edit)
  assert_true(all_bits.can_annotate)
  assert_true(all_bits.can_fill_forms)
  assert_true(all_bits.can_assemble)
  assert_true(all_bits.certified)
  assert_true(all_bits.signed)
  let doc = @pdflite.pdf_document_empty()
  assert_eq(
    pdf_parse_permissions(doc, true),
    PdfPermissions::restricted(encrypted=true),
  )

  let original = recovery_test_pdf(annotation="/Resources <<>>")
  let session = PdfSession::open(original, PdfBudget::default())
  defer session.close()
  assert_eq(session.permissions, PdfPermissions::unencrypted())
  let entropy = Bytes::makei(PdfEncryptionEntropyBytes, i => {
    (i * 13 + 7).to_byte()
  })
  let encrypted = session.save_encrypted(
    0,
    "u-pass",
    "o-pass",
    [Edit, Annotate, FillForms, Assemble],
    entropy,
  )
  let reopened = PdfSession::open(
    encrypted,
    PdfBudget::default(),
    password=Some("u-pass"),
  )
  defer reopened.close()
  assert_true(reopened.permissions.encrypted)
  assert_true(reopened.permissions.can_copy)
  assert_true(reopened.permissions.can_extract)
  assert_false(reopened.permissions.can_edit)
  assert_false(reopened.permissions.can_annotate)
  assert_false(reopened.permissions.can_fill_forms)
  assert_false(reopened.permissions.can_assemble)
}

///|
test "P27/P28 inspect_full reports measured page count, real metadata, permissions, and 6 capabilities" {
  let bytes = p27_p28_build_sample_pdf()
  let session = PdfSession::open(bytes, PdfBudget::default())
  defer session.close()
  let query_before = session.query()
  assert_true(query_before is Object(q) && q.contains("pages"))
  let report = session.inspect_full()
  guard report
    is {
      "format": String("pdf"),
      "status": String("ok"),
      "pageCount": {
        "value": Number(3.0, ..),
        "source": String("measured"),
        ..
      },
      "metadata": Object(meta),
      "permissions": Object(perms),
      "capabilities": Array(caps),
      "fidelityRisks": Array(_),
      "diagnostics": Array(_),
      ..
    } else {
    fail("Unexpected inspect_full JSON shape")
  }
  assert_eq(meta.get("Title"), Some(Json::string("Sample Contract")))
  assert_false(meta.contains("Author"))
  assert_eq(perms.get("encrypted"), Some(Json::boolean(false)))
  assert_eq(caps.length(), 6)
  let actions : Array[String] = []
  for cap in caps {
    guard cap
      is {
        "action": String(action),
        "status": String(_),
        "reason": String(_),
        "scope": String(_),
        "requiredResources": Array(_),
        ..
      } else {
      fail("Invalid capability entry")
    }
    actions.push(action)
  }
  for required in ["view", "edit", "save", "extract", "render", "export"] {
    assert_true(actions.contains(required))
  }
  let denied_session = { ..session, permissions: PdfPermissions::restricted(), }
  let denied_report = denied_session.inspect_full()
  guard denied_report is { "capabilities": Array(denied_caps), .. } else {
    fail("Missing capabilities")
  }
  let extract_cap = denied_caps.filter(c => {
    c is { "action": String("extract"), .. }
  })
  assert_eq(extract_cap.length(), 1)
  guard extract_cap[0] is { "status": String("denied"), .. } else {
    fail("Expected extract capability to be denied")
  }
}

///|
test "P27 render_target renders full page and cropped rect without mutating active state" {
  let bytes = p27_p28_build_sample_pdf()
  let session = PdfSession::open(bytes, PdfBudget::default())
  defer session.close()
  let original_current = session.current
  let original_selection = session.selection
  let original_revision = session.revision
  let original_undo = session.undo.length()

  let (meta_full, scene_full) = session.render_target(2, transparent=true)
  assert_true(!scene_full.is_empty())
  guard meta_full
    is {
      "target": { "kind": String("page"), "page": Number(2.0, ..), .. },
      "revision": Number(0.0, ..),
      "width": Number(200.0, ..),
      "height": Number(200.0, ..),
      "rotation": Number(90.0, ..),
      "transparent": True,
      "cropBox": Array(crop_box),
      "fontSubstitutions": Array(_),
      "degradations": Array(_),
      "images": Array(_),
      ..
    } else {
    fail("Unexpected render_target full metadata")
  }
  assert_eq(crop_box.length(), 4)
  assert_eq(session.current, original_current)
  assert_eq(session.selection, original_selection)
  assert_eq(session.revision, original_revision)
  assert_eq(session.undo.length(), original_undo)

  let (meta_crop, scene_crop) = session.render_target(
    2,
    rect=(10.0, 20.0, 80.0, 50.0),
  )
  assert_true(!scene_crop.is_empty())
  guard meta_crop
    is {
      "width": Number(80.0, ..),
      "height": Number(50.0, ..),
      "transform": { "e": Number(-10.0, ..), "f": Number(-20.0, ..), .. },
      ..
    } else {
    fail("Unexpected render_target cropped metadata")
  }

  try session.render_target(1, strict_fonts=true) catch {
    @failure.Failure(code="missing-font", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Expected strict_fonts=true to reject missing Helvetica font")
  }

  for bad_page in [0, 4] {
    try session.render_target(bad_page) catch {
      @failure.Failure(code="invalid-page", ..) => ()
      error => raise error
    } noraise {
      _ => fail("Accepted out-of-range page index")
    }
  }

  try session.render_target(2, rect=(500.0, 500.0, 20.0, 20.0)) catch {
    @failure.Failure(code="empty-target", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Accepted empty-intersection target rect")
  }

  assert_eq(session.current, original_current)
  assert_eq(session.selection, original_selection)
  assert_eq(session.revision, original_revision)
}

///|
test "P28 extract_blocks_page and search_structured handle text, scanned pages, columns, and permissions" {
  let bytes = p27_p28_build_sample_pdf()
  let session = PdfSession::open(bytes, PdfBudget::default())
  defer session.close()

  let page1 = session.extract_blocks_page(1)
  guard page1
    is {
      "page": Number(1.0, ..),
      "rotation": Number(0.0, ..),
      "cropBox": Array(crop_box),
      "displayMatrix": Object(_),
      "blocks": Array(blocks1),
      "reason": Null,
      ..
    } else {
    fail("Unexpected extract_blocks_page(1) response")
  }
  assert_eq(crop_box.length(), 4)
  assert_true(!blocks1.is_empty())
  let joined1 = blocks1
    .map(b => {
      guard b is { "text": String(t), .. } else { "" }
      t
    })
    .join("\n")
  assert_true(joined1.contains("Alpha Beta"))
  assert_true(joined1.contains("Gamma Delta"))
  assert_false(joined1.contains("Hidden OCR"))

  let page1_hidden = session.extract_blocks_page(1, include_hidden=true)
  guard page1_hidden is { "blocks": Array(blocks1_hidden), .. } else {
    fail("Expected blocks with include_hidden=true")
  }
  let joined1_hidden = blocks1_hidden
    .map(b => {
      guard b is { "text": String(t), .. } else { "" }
      t
    })
    .join("\n")
  assert_true(joined1_hidden.contains("Hidden OCR"))

  let page2 = session.extract_blocks_page(2)
  guard page2
    is { "blocks": Array(blocks2), "reason": String("scanned-page"), .. } else {
    fail("Expected scanned-page reason on graphics-only page 2")
  }
  assert_true(blocks2.is_empty())

  let page3 = session.extract_blocks_page(3)
  guard page3 is { "uncertainColumns": True, .. } else {
    fail("Expected uncertainColumns diagnostic on multi-column page 3")
  }

  let search1 = session.search_structured("alpha beta gamma")
  guard search1
    is {
      "hits": Array(hits1),
      "truncated": False,
      "endReason": String("completed"),
      "revision": Number(0.0, ..),
      ..
    } else {
    fail("Unexpected search_structured result")
  }
  assert_eq(hits1.length(), 1)
  guard hits1[0]
    is {
      "anchor": Object(_),
      "excerpt": String(excerpt),
      "page": Number(1.0, ..),
      "pageId": String(_),
      "startUtf16": Number(s, ..),
      "endUtf16": Number(e, ..),
      "quads": Array(quads),
      ..
    } else {
    fail("Unexpected search hit shape")
  }
  assert_true(excerpt.contains("Alpha Beta"))
  assert_true(e > s)
  assert_true(!quads.is_empty())

  let exact_one = session.search_structured("contract", limit=1, start_page=1)
  guard exact_one
    is {
      "hits": Array(one_hits),
      "truncated": False,
      "endReason": String("completed"),
      ..
    } else {
    fail("Expected completed search result when total hits equals limit")
  }
  assert_eq(one_hits.length(), 1)

  let limited = session.search_structured("column", limit=1, start_page=1)
  guard limited
    is {
      "hits": Array(lim_hits),
      "truncated": True,
      "endReason": String("limit-reached"),
      ..
    } else {
    fail("Expected truncated search result when hits exceed limit")
  }
  assert_eq(lim_hits.length(), 1)

  let denied_session = { ..session, permissions: PdfPermissions::restricted(), }
  try denied_session.extract_blocks_page(1) catch {
    @failure.Failure(code="permission-denied", ..) => ()
    error => raise error
  } noraise {
    _ => fail("extract_blocks_page allowed when extraction forbidden")
  }
  try denied_session.search_structured("Alpha") catch {
    @failure.Failure(code="permission-denied", ..) => ()
    error => raise error
  } noraise {
    _ => fail("search_structured allowed when extraction forbidden")
  }
}

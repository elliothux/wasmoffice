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

  // B-08: end_page bounds search range (clamped to [start_page, page_count])
  let page1_only = session.search_structured(
    "column",
    limit=10,
    start_page=1,
    end_page=1,
  )
  guard page1_only
    is {
      "hits": Array(p1_hits),
      "truncated": False,
      "endReason": String("completed"),
      ..
    } else {
    fail("Expected completed empty search when end_page excludes hits")
  }
  assert_eq(p1_hits.length(), 0)
  let clamped_low = session.search_structured(
    "alpha beta gamma",
    limit=10,
    start_page=1,
    end_page=0,
  )
  guard clamped_low is { "hits": Array(cl_hits), .. } else {
    fail("Expected search result when end_page is clamped to start_page")
  }
  assert_eq(cl_hits.length(), 1)
  let clamped_high = session.search_structured(
    "column",
    limit=10,
    start_page=3,
    end_page=99,
  )
  guard clamped_high is { "hits": Array(ch_hits), .. } else {
    fail("Expected search result when end_page is clamped to page_count")
  }
  assert_eq(ch_hits.length(), 2)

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

///|
test "Wave 1 A-03 host fonts, A-04 rotated word grouping, A-07 block paging/budgets, A-21 ranged metadata" {
  // A-03: render_target honors host-supplied probe & profile in strict_fonts mode
  let bytes = p27_p28_build_sample_pdf()
  let session = PdfSession::open(bytes, PdfBudget::default())
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let font_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  )
  ignore(probe.add_font(font_bytes, "host-sans"))
  let profile = Map([("Helvetica", "host-sans"), ("*", "host-sans")])
  let images = @layout.Images::new()
  let (meta_no_font, scene_no_font) = session.render_target(1)
  guard meta_no_font is { "fontSubstitutions": [{ "kind": "missing", .. }], .. } else {
    fail("Expected missing font without host probe/profile")
  }
  let (meta_host_font, scene_host_font) = session.render_target(
    1,
    probe~,
    profile~,
    images~,
  )
  assert_true(scene_host_font.length() > scene_no_font.length())
  guard meta_host_font
    is {
      "fontSubstitutions": [{ "font": "Helvetica", "kind": "substituted", .. }],
      ..
    } else {
    fail("Expected explicit host font substitution when probe/profile supplied")
  }

  // A-04: pages rotated 0, 90, 180, 270 keep "Hello World" grouped on one line
  for rot in [0, 90, 180, 270] {
    let doc = @pdflite.pdf_document_empty()
    doc.set_version(1, 7)
    doc.set_root(1)
    let font = dict([
      ("Type", tag("Font")),
      ("Subtype", tag("Type1")),
      ("BaseFont", tag("Helvetica")),
      ("Encoding", tag("WinAnsiEncoding")),
    ])
    let content = stream(
      b"BT /F 12 Tf 1 0 0 1 40 200 Tm (Hello World) Tj 0 -18 Td (Second Line) Tj ET\n",
      [],
    )
    let resources = dict([("Font", dict([("F", @syntax.PdfIndirect(4))]))])
    let objects = [
      dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
      dict([
        ("Type", tag("Pages")),
        ("Count", @syntax.PdfInteger(1)),
        ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
      ]),
      dict([
        ("Type", tag("Page")),
        ("Parent", @syntax.PdfIndirect(2)),
        ("MediaBox", pdf_rectangle(0, 0, 300, 300)),
        ("Rotate", @syntax.PdfInteger(rot)),
        ("Resources", resources),
        ("Contents", @syntax.PdfIndirect(5)),
      ]),
      font,
      content,
    ]
    for i, obj in objects {
      doc.add_object_given_number(i + 1, obj)
    }
    doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
    let rot_bytes = @pdflite.pdf_write_document(doc)
    let rot_session = PdfSession::open(rot_bytes, PdfBudget::default())
    defer rot_session.close()
    let extracted = rot_session.extract_blocks_page(1)
    guard extracted
      is { "blocks": Array(rblocks), "uncertainColumns": False, .. } else {
      fail("Expected clean block grouping on rotate=\{rot}")
    }
    assert_eq(rblocks.length(), 1)
    guard rblocks[0] is { "text": String(text), .. } else {
      fail("Expected text field on rotate=\{rot}")
    }
    assert_true(text.contains("Hello World"))
    assert_true(text.contains("Second Line"))
  }

  // A-07: extract_blocks_page honors start_index, limit, and max_bytes
  let doc_multi = @pdflite.pdf_document_empty()
  doc_multi.set_version(1, 7)
  doc_multi.set_root(1)
  let font_m = dict([
    ("Type", tag("Font")),
    ("Subtype", tag("Type1")),
    ("BaseFont", tag("Helvetica")),
    ("Encoding", tag("WinAnsiEncoding")),
  ])
  let content_m = stream(
    b"BT /F 12 Tf 1 0 0 1 20 260 Tm (Block One) Tj 1 0 0 1 20 160 Tm (Block Two) Tj 1 0 0 1 20 60 Tm (Block Three) Tj ET\n",
    [],
  )
  let res_m = dict([("Font", dict([("F", @syntax.PdfIndirect(4))]))])
  let objs_m = [
    dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(1)),
      ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
    ]),
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 300, 300)),
      ("Resources", res_m),
      ("Contents", @syntax.PdfIndirect(5)),
    ]),
    font_m,
    content_m,
  ]
  for i, obj in objs_m {
    doc_multi.add_object_given_number(i + 1, obj)
  }
  doc_multi.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  let multi_session = PdfSession::open(
    @pdflite.pdf_write_document(doc_multi),
    PdfBudget::default(),
  )
  defer multi_session.close()
  let b1 = multi_session.extract_blocks_page(1, start_index=0, limit=1)
  guard b1
    is {
      "blocks": Array(arr1),
      "nextIndex": Number(1.0, ..),
      "hasMore": True,
      "truncated": True,
      "endReason": String("limit"),
      ..
    } &&
    arr1.length() == 1 else {
    fail("Expected paginated first block from extract_blocks_page")
  }
  let b2 = multi_session.extract_blocks_page(1, start_index=1, limit=2)
  guard b2
    is {
      "blocks": Array(arr2),
      "nextIndex": Null,
      "hasMore": False,
      "truncated": False,
      "endReason": String("complete"),
      ..
    } &&
    arr2.length() == 2 else {
    fail("Expected remaining 2 blocks from extract_blocks_page")
  }
  try multi_session.extract_blocks_page(1, max_bytes=100) catch {
    @failure.Failure(code="limit-exceeded", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Expected limit-exceeded for tiny max_bytes")
  }

  // A-21: ranged PDF inspect_full surfaces /Info Title metadata
  let range_reader = PdfRangeReader::new(
    bytes.length(),
    (offset, length) => bytes[offset:offset + length],
    PdfBudget::default(),
  )
  let ranged_session = range_reader.open_preview()
  defer ranged_session.close()
  let ranged_report = ranged_session.inspect_full()
  guard ranged_report
    is { "metadata": { "Title": String("Sample Contract"), .. }, .. } else {
    fail("Expected Title metadata on ranged PDF inspect_full")
  }

  // A-07: scanned/graphics-only page with tiny max_bytes=100 rejects with limit-exceeded
  let doc_scan = @pdflite.pdf_document_empty()
  doc_scan.set_version(1, 7)
  doc_scan.set_root(1)
  let scan_content = stream(b"q 0 0 0 rg 10 10 100 100 re f Q\n", [])
  let scan_objs = [
    dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(1)),
      ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
    ]),
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 200, 200)),
      ("Contents", @syntax.PdfIndirect(4)),
    ]),
    scan_content,
  ]
  for i, obj in scan_objs {
    doc_scan.add_object_given_number(i + 1, obj)
  }
  doc_scan.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  let scan_session = PdfSession::open(
    @pdflite.pdf_write_document(doc_scan),
    PdfBudget::default(),
  )
  defer scan_session.close()
  try scan_session.extract_blocks_page(1, max_bytes=100) catch {
    @failure.Failure(code="limit-exceeded", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Expected limit-exceeded for scanned page with max_bytes=100")
  }
}

///|
test "B-02 render_target enforces max_image_bytes before Flate RGBA decode and max_scene_bytes before huge scene" {
  // (1) Unscaled 16x16 Flate RGB image requires 1024 RGBA bytes -> reject at max_image_bytes=512.
  let encoded = encode_image_for_pdf(
    {
      identity: "flate-test",
      width: 16,
      height: 16,
      rgba: Bytes::makei(16 * 16 * 4, _ => b'\x7f'),
    },
    1024 * 1024,
  )
  let doc_img = @pdflite.pdf_document_empty()
  doc_img.set_version(1, 7)
  doc_img.set_root(1)
  let img_stream = stream(encoded.rgb_flate, [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(16)),
    ("Height", @syntax.PdfInteger(16)),
    ("BitsPerComponent", @syntax.PdfInteger(8)),
    ("ColorSpace", tag("DeviceRGB")),
    ("Filter", tag("FlateDecode")),
  ])
  let img_content = stream(b"q 16 0 0 16 0 0 cm /Im1 Do Q\n", [])
  let img_objs = [
    dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(1)),
      ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
    ]),
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 100, 100)),
      (
        "Resources",
        dict([("XObject", dict([("Im1", @syntax.PdfIndirect(4))]))]),
      ),
      ("Contents", @syntax.PdfIndirect(5)),
    ]),
    img_stream,
    img_content,
  ]
  for i, obj in img_objs {
    doc_img.add_object_given_number(i + 1, obj)
  }
  doc_img.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  let img_session = PdfSession::open(
    @pdflite.pdf_write_document(doc_img),
    PdfBudget::default(),
  )
  defer img_session.close()
  try img_session.render_target(1, max_image_bytes=512) catch {
    @failure.Failure(code="limit-exceeded", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Expected limit-exceeded for 16x16 Flate image under 512 bytes")
  }
  let (_, ok_scene) = img_session.render_target(1, max_image_bytes=1024 + 96)
  assert_true(ok_scene.length() >= 28)

  // (2) 4,000-rect page under 64 KiB max_scene_bytes rejects with limit-exceeded.
  let rects_buf = StringBuilder()
  rects_buf.write_string("q 0 0 0 rg ")
  for i in 0..<4000 {
    let x = i % 100
    let y = i / 100
    rects_buf.write_string("\{x} \{y} 1 1 re f ")
  }
  rects_buf.write_string("Q\n")
  let doc_scene = @pdflite.pdf_document_empty()
  doc_scene.set_version(1, 7)
  doc_scene.set_root(1)
  let scene_objs = [
    dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(1)),
      ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
    ]),
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 200, 200)),
      ("Contents", @syntax.PdfIndirect(4)),
    ]),
    stream(@utf8.encode(rects_buf.to_string()), []),
  ]
  for i, obj in scene_objs {
    doc_scene.add_object_given_number(i + 1, obj)
  }
  doc_scene.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  let scene_session = PdfSession::open(
    @pdflite.pdf_write_document(doc_scene),
    PdfBudget::default(),
  )
  defer scene_session.close()
  try scene_session.render_target(1, max_scene_bytes=65536) catch {
    @failure.Failure(code="limit-exceeded", ..) => ()
    error => raise error
  } noraise {
    _ =>
      fail(
        "Expected limit-exceeded for 4000-rect page under 64 KiB scene budget",
      )
  }
}

///|
test "R4 B-02/B-03 cumulative image budget, uncompressed RGB, recursive scene pre-check, and deferred Flate decode" {
  // (1) Two 96x96 Flate images (36864 bytes each = 73728 total) reject under 64 KiB cumulative budget.
  let enc96 = encode_image_for_pdf(
    {
      identity: "flate-96",
      width: 96,
      height: 96,
      rgba: Bytes::makei(96 * 96 * 4, _ => b'\x55'),
    },
    1024 * 1024,
  )
  let mk_img_stream = (data : Bytes, w : Int32, h : Int32, filtered : Bool) => {
    let entries : Array[(String, @syntax.PdfObject)] = [
      ("Type", tag("XObject")),
      ("Subtype", tag("Image")),
      ("Width", @syntax.PdfInteger(w)),
      ("Height", @syntax.PdfInteger(h)),
      ("BitsPerComponent", @syntax.PdfInteger(8)),
      ("ColorSpace", tag("DeviceRGB")),
    ]
    if filtered {
      entries.push(("Filter", tag("FlateDecode")))
    }
    stream(data, entries)
  }
  let mk_img_pdf = (xobjs : Array[(String, @syntax.PdfObject)], content : Bytes) => {
    let doc = @pdflite.pdf_document_empty()
    doc.set_version(1, 7)
    doc.set_root(1)
    let xobj_dict : Array[(String, @syntax.PdfObject)] = []
    let mut next_id = 4
    for pair in xobjs {
      xobj_dict.push((pair.0, @syntax.PdfIndirect(next_id)))
      doc.add_object_given_number(next_id, pair.1)
      next_id += 1
    }
    doc.add_object_given_number(
      1,
      dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
    )
    doc.add_object_given_number(
      2,
      dict([
        ("Type", tag("Pages")),
        ("Count", @syntax.PdfInteger(1)),
        ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
      ]),
    )
    doc.add_object_given_number(
      3,
      dict([
        ("Type", tag("Page")),
        ("Parent", @syntax.PdfIndirect(2)),
        ("MediaBox", pdf_rectangle(0, 0, 200, 200)),
        ("Resources", dict([("XObject", dict(xobj_dict))])),
        ("Contents", @syntax.PdfIndirect(next_id)),
      ]),
    )
    doc.add_object_given_number(next_id, stream(content, []))
    doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
    @pdflite.pdf_write_document(doc)
  }
  let pair_pdf = mk_img_pdf(
    [
      ("Im1", mk_img_stream(enc96.rgb_flate, 96, 96, true)),
      ("Im2", mk_img_stream(enc96.rgb_flate, 96, 96, true)),
    ],
    b"q 96 0 0 96 0 0 cm /Im1 Do Q q 96 0 0 96 100 0 cm /Im2 Do Q\n",
  )
  let pair_session = PdfSession::open(pair_pdf, PdfBudget::default())
  defer pair_session.close()
  try pair_session.render_target(1, max_image_bytes=65536) catch {
    @failure.Failure(code="limit-exceeded", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Expected cumulative limit-exceeded for two 96x96 Flate images")
  }
  let (_, pair_ok) = pair_session.render_target(1, max_image_bytes=73728 + 576)
  assert_true(pair_ok.length() >= 28)

  // (2) Uncompressed 16x16 8-bit DeviceRGB (1024 RGBA bytes) rejects at max_image_bytes=512.
  let raw_rgb = Bytes::makei(16 * 16 * 3, i => (i % 256).to_byte())
  let raw_pdf = mk_img_pdf(
    [("Im1", mk_img_stream(raw_rgb, 16, 16, false))],
    b"q 16 0 0 16 0 0 cm /Im1 Do Q\n",
  )
  let raw_session = PdfSession::open(raw_pdf, PdfBudget::default())
  defer raw_session.close()
  try raw_session.render_target(1, max_image_bytes=512) catch {
    @failure.Failure(code="limit-exceeded", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Expected limit-exceeded for uncompressed 16x16 DeviceRGB image")
  }
  let (_, raw_ok) = raw_session.render_target(1, max_image_bytes=1024 + 768)
  assert_true(raw_ok.length() >= 28)

  // (3) Recursive min_flat_scene_bytes catches 6,000-line Path and Layer-wrapped 4,000 rects.
  let line_segs : Array[@layout.PathSegment] = Array::makei(6001, i => {
    if i == 0 {
      @layout.Move(0.0, 0.0)
    } else {
      @layout.Line(i.to_double(), (i % 10).to_double())
    }
  })
  let path_region : @layout.DrawingRegion = {
    width: 100.0,
    height: 100.0,
    strokeRaster: CoverageStroke,
    glyphRaster: CoverageGlyphs,
    commands: [@layout.Path(line_segs, "", "000000", 1.0)],
    nodes: [],
  }
  let path_min = @layout.min_flat_scene_bytes([path_region], wide=true)
  assert_true(path_min > 65536L)
  assert_true(
    path_min <= @layout.flat_scene([path_region], wide=true).length().to_int64(),
  )

  let rect_cmds : Array[@layout.DrawCommand] = Array::makei(4000, i => {
    @layout.FillRect(
      {
        x: (i % 100).to_double(),
        y: (i / 100).to_double(),
        width: 1.0,
        height: 1.0,
        color: "000000",
      },
      screen_fractional=false,
    )
  })
  let layer_region : @layout.DrawingRegion = {
    width: 100.0,
    height: 100.0,
    strokeRaster: CoverageStroke,
    glyphRaster: CoverageGlyphs,
    commands: [@layout.Layer(1.0, rect_cmds)],
    nodes: [],
  }
  let layer_min = @layout.min_flat_scene_bytes([layer_region], wide=true)
  assert_true(layer_min > 65536L)
  assert_true(
    layer_min <=
    @layout.flat_scene([layer_region], wide=true).length().to_int64(),
  )

  // Also test 6,000-line PDF path rejected via render_target(max_scene_bytes=65536).
  let pbuf = StringBuilder()
  pbuf.write_string("q 0 0 m ")
  for i in 1..<=6000 {
    pbuf.write_string("\{i} \{i % 10} l ")
  }
  pbuf.write_string("S Q\n")
  let path_pdf = mk_img_pdf([], @utf8.encode(pbuf.to_string()))
  let path_session = PdfSession::open(path_pdf, PdfBudget::default())
  defer path_session.close()
  try path_session.render_target(1, max_scene_bytes=65536) catch {
    @failure.Failure(code="limit-exceeded", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Expected limit-exceeded for 6000-line path under 64 KiB budget")
  }

  // (4) Deferred Flate decode returns layoutId + header dimensions and decodes on demand via image().
  let enc16 = encode_image_for_pdf(
    {
      identity: "flate-16",
      width: 16,
      height: 16,
      rgba: Bytes::makei(16 * 16 * 4, _ => b'\x80'),
    },
    1024 * 1024,
  )
  let def_pdf = mk_img_pdf(
    [("Im1", mk_img_stream(enc16.rgb_flate, 16, 16, true))],
    b"q 16 0 0 16 0 0 cm /Im1 Do Q\n",
  )
  let def_session = PdfSession::open(def_pdf, PdfBudget::default())
  defer def_session.close()
  let cur_before = def_session.current
  let sel_before = def_session.selection
  let rev_before = def_session.revision
  let (def_meta, def_scene) = def_session.render_target(
    1,
    defer_flate_decode=true,
  )
  assert_true(def_scene.length() >= 28)
  assert_eq(def_session.current, cur_before)
  assert_eq(def_session.selection, sel_before)
  assert_eq(def_session.revision, rev_before)
  guard def_meta
    is {
      "layoutId": Number(lid_f, ..),
      "images": [
        {
          "key": String(img_key),
          "width": Number(16.0, ..),
          "height": Number(16.0, ..),
          "encoding": String("flate"),
          ..
        },
      ],
      ..
    } else {
    fail(
      "Expected layoutId and deferred flate image metadata: \{def_meta.stringify()}",
    )
  }
  let lid = lid_f.to_int()
  let store = @layout.Images::new()
  try def_session.image(lid, img_key, store, max_bytes=512) catch {
    @failure.Failure(code="limit-exceeded", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Expected image() to reject deferred Flate under 512 bytes")
  }
  let (kind, rgba, w, h, _) = def_session.image(
    lid,
    img_key,
    store,
    max_bytes=1024 + 96,
  )
  assert_eq(kind, "rgba")
  assert_eq(w, 16)
  assert_eq(h, 16)
  assert_eq(rgba.length(), 1024)
  def_session.release_view(lid)
  try def_session.image(lid, img_key, store) catch {
    @failure.Failure(code="stale-layout", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Expected stale-layout after release_view")
  }
}

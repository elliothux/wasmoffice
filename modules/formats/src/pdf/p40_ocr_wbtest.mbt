///|
fn p40_scanned_pdf(
  width~ : Double = 200.0,
  height~ : Double = 100.0,
  crop~ : (Double, Double, Double, Double)? = None,
  rotate~ : Int32 = 0,
  user_unit~ : Double? = None,
  xref_stream~ : Bool = false,
) -> Bytes raise {
  let doc = @pdflite.pdf_document_empty()
  doc.set_version(1, 5)
  doc.set_root(1)
  doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  let img_bytes = Bytes::makei(4 * 3, i => {
    if i % 3 == 0 {
      b'\xcc'
    } else {
      b'\xee'
    }
  })
  let page_entries : Array[(String, @syntax.PdfObject)] = [
    ("Type", tag("Page")),
    ("Parent", @syntax.PdfIndirect(2)),
    ("MediaBox", pdf_rectangle(0, 0, width, height)),
    ("Resources", dict([("XObject", dict([("Im0", @syntax.PdfIndirect(5))]))])),
    ("Contents", @syntax.PdfIndirect(4)),
  ]
  if crop is Some((cx, cy, cr, ct)) {
    page_entries.push(("CropBox", pdf_rectangle(cx, cy, cr, ct)))
  }
  if rotate != 0 {
    page_entries.push(("Rotate", @syntax.PdfInteger(rotate)))
  }
  if user_unit is Some(u) {
    page_entries.push(("UserUnit", @syntax.PdfReal(u)))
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
  doc.add_object_given_number(3, dict(page_entries))
  doc.add_object_given_number(
    4,
    stream(@utf8.encode("q \{width} 0 0 \{height} 0 0 cm /Im0 Do Q\n"), []),
  )
  doc.add_object_given_number(
    5,
    stream(img_bytes, [
      ("Type", tag("XObject")),
      ("Subtype", tag("Image")),
      ("Width", @syntax.PdfInteger(2)),
      ("Height", @syntax.PdfInteger(2)),
      ("ColorSpace", tag("DeviceRGB")),
      ("BitsPerComponent", @syntax.PdfInteger(8)),
    ]),
  )
  if xref_stream {
    @pdflite.pdf_write_document_with_xref_stream(doc)
  } else {
    @pdflite.pdf_write_document(doc)
  }
}

///|
fn p40_expect_failure(
  label : String,
  expected_code : String,
  action : () -> Unit raise,
) -> Unit raise {
  try action() catch {
    @failure.Failure(code~, message~, ..) =>
      assert_eq(code, expected_code, msg="\{label}: got \{code}: \{message}")
    err => fail("\{label}: unexpected error: \{err}")
  } noraise {
    _ => fail("\{label}: expected failure \{expected_code}")
  }
}

///|
fn p40_make_item(
  page_id : String,
  text : String,
  order : Int32,
  quad : Array[Double],
  coord_space~ : String? = None,
  image_width~ : Double? = None,
  image_height~ : Double? = None,
  confidence~ : Double = 0.95,
) -> PdfOcrInputItem {
  {
    pageId: page_id,
    text,
    readingOrder: order,
    confidence,
    quad,
    coordSpace: coord_space,
    imageWidth: image_width,
    imageHeight: image_height,
    language: Some("en"),
  }
}

///|
test "P40.2 OCR inverse transforms rotation, CropBox, UserUnit, and image coordSpace" {
  let probe = @layout.TextProbe::new()
  defer probe.close()
  for rot in [0, 90, 180, 270] {
    let bytes = p40_scanned_pdf(
      width=300,
      height=200,
      crop=Some((20, 30, 220, 180)),
      rotate=rot,
      user_unit=Some(1.5),
    )
    let session = PdfSession::open(bytes, PdfBudget::default())
    defer session.close()
    let page = session.pages[0]
    let d_left = 10.0
    let d_top = 20.0
    let d_right = 110.0
    let d_bottom = 50.0
    let res = session.apply_ocr_layer(
      0,
      page.id,
      [
        p40_make_item(page.id, "Rotated \{rot}", 0, [
          d_left, d_top, d_right, d_top, d_right, d_bottom, d_left, d_bottom,
        ]),
      ],
      probe,
      Map([]),
    )
    assert_eq(res.acceptedCount, 1)
    assert_eq(res.droppedDuplicates, 0)
    let layer = session.ocrLayers[page.id]
    let item = layer.items[0]
    // Forward transform userQuad back through page.matrix must recover displayQuad.
    for i in 0..<4 {
      let (rx, ry) = page.matrix.point(
        item.userQuad[i * 2],
        item.userQuad[i * 2 + 1],
      )
      assert_true((rx - item.displayQuad[i * 2]).abs() < 1.0e-6)
      assert_true((ry - item.displayQuad[i * 2 + 1]).abs() < 1.0e-6)
    }
    // Verify image coordSpace scaling.
    let img_w = 1000.0
    let img_h = 500.0
    let res_img = session.apply_ocr_layer(
      0,
      page.id,
      [
        p40_make_item(
          page.id,
          "Scaled",
          0,
          [100, 50, 500, 50, 500, 150, 100, 150],
          coord_space=Some("image"),
          image_width=Some(img_w),
          image_height=Some(img_h),
        ),
      ],
      probe,
      Map([]),
    )
    assert_eq(res_img.acceptedCount, 1)
    let scaled_item = session.ocrLayers[page.id].items[0]
    assert_true((scaled_item.displayQuad[0] - page.width * 0.1).abs() < 1.0e-6)
    assert_true((scaled_item.displayQuad[1] - page.height * 0.1).abs() < 1.0e-6)
    assert_true((scaled_item.displayQuad[4] - page.width * 0.5).abs() < 1.0e-6)
    assert_true((scaled_item.displayQuad[5] - page.height * 0.3).abs() < 1.0e-6)
  }
}

///|
test "P40.2 OCR search, selection, copy, structured blocks, HTML/MD export, and clear" {
  let bytes = p40_scanned_pdf(width=300, height=200)
  let session = PdfSession::open(bytes, PdfBudget::default())
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let page_id = session.pages[0].id
  // Deliberately supply readingOrder 1 before 0 to verify sorting.
  let res = session.apply_ocr_layer(
    0,
    page_id,
    [
      p40_make_item(page_id, "Second line", 1, [
        20, 60, 140, 60, 140, 80, 20, 80,
      ]),
      p40_make_item(page_id, "First line", 0, [20, 20, 140, 20, 140, 40, 20, 40]),
    ],
    probe,
    Map([]),
  )
  assert_eq(res.acceptedCount, 2)
  assert_eq(session.revision, 0)
  assert_eq(session.stateId, 0)
  // Search follows reading order.
  let hits = session.search(
    0,
    page_id,
    "line",
    probe,
    Map([]),
    match_case=false,
  )
  assert_eq(hits.hits.length(), 2)
  assert_true(hits.hits[0].start < hits.hits[1].start)
  // Selection & copy via render display.
  let images = @layout.Images::new()
  let (display, _) = session.retain_display(0, page_id, probe, Map([]), images)
  assert_eq(display.text, "First line\nSecond line")
  ignore(session.select_text(display.id, 0, 10))
  assert_eq(session.selected_text(display.id), "First line")
  let hit = session.hit(display.id, 50, 70)
  assert_true(hit.offset >= 11)
  // Structured P28 block extraction includes OCR spans with anchors and clears scanned-page reason.
  let blocks_json = session.extract_blocks_page(1)
  guard blocks_json is { "reason": Null, "blocks": Array(blocks), .. } else {
    fail("Expected non-scanned blocks JSON: \{blocks_json.stringify()}")
  }
  assert_true(!blocks.is_empty())
  let joined_blocks = blocks_json.stringify()
  assert_true(joined_blocks.contains("First line"))
  assert_true(joined_blocks.contains("Second line"))
  // HTML & Markdown export include OCR text.
  let (html_bytes, _) = session.export_text(
    0,
    [page_id],
    "html",
    probe,
    Map([]),
  )
  let html = @utf8.decode_lossy(html_bytes)
  assert_true(html.contains("First line"))
  assert_true(html.contains("Second line"))
  let (md_bytes, _) = session.export_text(
    0,
    [page_id],
    "markdown",
    probe,
    Map([]),
  )
  let md = @utf8.decode_lossy(md_bytes)
  assert_true(md.contains("First line"))
  assert_true(md.contains("Second line"))
  // Clear removes OCR layer and restores empty text.
  assert_eq(session.clear_ocr_layer(0, page_id=Some(page_id)), 1)
  assert_eq(session.ocr_item_count(page_id), 0)
  let after_clear = session.search(0, page_id, "First", probe, Map([]))
  assert_eq(after_clear.hits.length(), 0)
}

///|
test "P40.2 OCR deduplicates items overlapping existing native spans" {
  let bytes = p27_p28_build_sample_pdf()
  let session = PdfSession::open(bytes, PdfBudget::default())
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let page_id = session.pages[0].id
  let native_text = session.extract(0, page_id, probe, Map([]))
  assert_true(native_text.text.contains("Alpha Beta"))
  // Find bounding box of "Alpha Beta" from native spans.
  let mut min_x = 1.0e9
  let mut min_y = 1.0e9
  let mut max_x = -1.0e9
  let mut max_y = -1.0e9
  for span in native_text.spans {
    if span.end <= 10 && span.cropVisible {
      let (l, t, r, b) = ocr_quad_bounds(span.quad)
      min_x = min_x.min(l)
      min_y = min_y.min(t)
      max_x = max_x.max(r)
      max_y = max_y.max(b)
    }
  }
  let res = session.apply_ocr_layer(
    0,
    page_id,
    [
      // Duplicate of native "Alpha Beta" with slightly jittered box & different casing/spacing.
      p40_make_item(page_id, "alpha  beta", 0, [
        min_x - 1,
        min_y - 1,
        max_x + 1,
        min_y - 1,
        max_x + 1,
        max_y + 1,
        min_x - 1,
        max_y + 1,
      ]),
      // Distinct text in an empty region must be kept.
      p40_make_item(page_id, "Scanned stamp note", 1, [
        20, 220, 180, 220, 180, 240, 20, 240,
      ]),
    ],
    probe,
    Map([]),
  )
  assert_eq(res.droppedDuplicates, 1)
  assert_eq(res.acceptedCount, 1)
  let hits_alpha = session.search(
    0,
    page_id,
    "Alpha Beta",
    probe,
    Map([]),
    match_case=false,
  )
  assert_eq(hits_alpha.hits.length(), 1)
  let hits_note = session.search(
    0,
    page_id,
    "Scanned stamp note",
    probe,
    Map([]),
  )
  assert_eq(hits_note.hits.length(), 1)
}

///|
test "P40.2 OCR validates coordinates, confidence, budgets, revision, and signed rejection" {
  let bytes = p40_scanned_pdf(width=200, height=100)
  let session = PdfSession::open(bytes, PdfBudget::default())
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let page_id = session.pages[0].id
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  p40_expect_failure("NaN coord", "invalid-position", () => {
    ignore(
      session.apply_ocr_layer(
        0,
        page_id,
        [p40_make_item(page_id, "bad", 0, [nan, 0, 10, 0, 10, 10, 0, 10])],
        probe,
        Map([]),
      ),
    )
  })
  p40_expect_failure("Inf coord", "invalid-position", () => {
    ignore(
      session.apply_ocr_layer(
        0,
        page_id,
        [p40_make_item(page_id, "bad", 0, [0, 0, inf, 0, 10, 10, 0, 10])],
        probe,
        Map([]),
      ),
    )
  })
  p40_expect_failure("Degenerate quad", "invalid-position", () => {
    ignore(
      session.apply_ocr_layer(
        0,
        page_id,
        [p40_make_item(page_id, "bad", 0, [10, 10, 50, 10, 50, 10, 10, 10])],
        probe,
        Map([]),
      ),
    )
  })
  p40_expect_failure("Out of bounds display", "invalid-position", () => {
    ignore(
      session.apply_ocr_layer(
        0,
        page_id,
        [p40_make_item(page_id, "bad", 0, [190, 10, 250, 10, 250, 30, 190, 30])],
        probe,
        Map([]),
      ),
    )
  })
  p40_expect_failure("Out of bounds image", "invalid-position", () => {
    ignore(
      session.apply_ocr_layer(
        0,
        page_id,
        [
          p40_make_item(
            page_id,
            "bad",
            0,
            [0, 0, 120, 0, 120, 50, 0, 50],
            coord_space=Some("image"),
            image_width=Some(100),
            image_height=Some(100),
          ),
        ],
        probe,
        Map([]),
      ),
    )
  })
  p40_expect_failure("Oversized image pixels", "limit-exceeded", () => {
    ignore(
      session.apply_ocr_layer(
        0,
        page_id,
        [
          p40_make_item(
            page_id,
            "bad",
            0,
            [0, 0, 10, 0, 10, 10, 0, 10],
            coord_space=Some("image"),
            image_width=Some(10000),
            image_height=Some(10000),
          ),
        ],
        probe,
        Map([]),
      ),
    )
  })
  p40_expect_failure("Bad confidence", "invalid-operation", () => {
    ignore(
      session.apply_ocr_layer(
        0,
        page_id,
        [
          p40_make_item(
            page_id,
            "bad",
            0,
            [10, 10, 50, 10, 50, 30, 10, 30],
            confidence=1.5,
          ),
        ],
        probe,
        Map([]),
      ),
    )
  })
  p40_expect_failure("Stale revision", "stale-revision", () => {
    ignore(session.apply_ocr_layer(9, page_id, [], probe, Map([])))
  })
  p40_expect_failure("Wrong pageId", "invalid-page", () => {
    ignore(
      session.apply_ocr_layer(
        0,
        page_id,
        [p40_make_item("999:0", "bad", 0, [10, 10, 50, 10, 50, 30, 10, 30])],
        probe,
        Map([]),
      ),
    )
  })
  // Signed PDF rejects exportSearchablePdf with protected-content.
  let signed_bytes = p33_p34_form_pdf(signed=true)
  let signed_session = PdfSession::open(signed_bytes, PdfBudget::default())
  defer signed_session.close()
  p40_expect_failure("Signed exportSearchablePdf", "protected-content", () => {
    ignore(signed_session.export_searchable_pdf(0))
  })
}

///|
test "P40.2 exportSearchablePdf preserves classic and xref-stream structure, Unicode, and redaction strips 3 Tr" {
  let probe = @layout.TextProbe::new()
  defer probe.close()
  for is_stream in [false, true] {
    let source = p40_scanned_pdf(
      width=300,
      height=200,
      crop=Some((10, 10, 290, 190)),
      rotate=90,
      xref_stream=is_stream,
    )
    let session = PdfSession::open(source, PdfBudget::default())
    defer session.close()
    let page_id = session.pages[0].id
    ignore(
      session.apply_ocr_layer(
        0,
        page_id,
        [
          p40_make_item(page_id, "Invoice 42", 0, [
            20, 20, 120, 20, 120, 40, 20, 40,
          ]),
          p40_make_item(page_id, "中文测试", 1, [
            20, 60, 120, 60, 120, 80, 20, 80,
          ]),
        ],
        probe,
        Map([]),
      ),
    )
    let exported = session.export_searchable_pdf(0)
    assert_eq(exported.addedItems, 2)
    // Original session bytes and revision are unchanged.
    assert_eq(session.original, source)
    assert_eq(session.revision, 0)
    assert_eq(session.stateId, 0)
    // Prefix matches original source verbatim.
    assert_true(exported.bytes.length() > source.length())
    assert_true(exported.bytes[:source.length()] == source[:])
    // Xref style matches input.
    let info = inspect_pdf_tail_xref(exported.bytes, PdfBudget::default())
    assert_eq(info.isXrefStream, is_stream)
    // Reopen and verify geometry + Unicode OCR extraction.
    let reopened = PdfSession::open(exported.bytes, PdfBudget::default())
    defer reopened.close()
    assert_eq(reopened.pages[0].rotate, 90)
    let extracted = reopened.extract(0, reopened.pages[0].id, probe, Map([]))
    assert_true(extracted.text.contains("Invoice 42"))
    assert_true(extracted.text.contains("中文测试"))
  }
  // Verify redaction preview flags session OCR spans and export_redaction strips 3 Tr operators.
  let plain_scan = p40_scanned_pdf(width=200, height=100)
  let plain_session = PdfSession::open(plain_scan, PdfBudget::default())
  defer plain_session.close()
  let plain_page = plain_session.pages[0].id
  ignore(
    plain_session.apply_ocr_layer(
      0,
      plain_page,
      [
        p40_make_item(plain_page, "Secret OCR 99", 0, [
          15, 15, 120, 15, 120, 35, 15, 35,
        ]),
      ],
      probe,
      Map([]),
    ),
  )
  let preview = plain_session.preview_redaction(
    0,
    [{ page: plain_page, x: 10, y: 10, width: 120, height: 30, }],
    probe,
    Map([]),
  )
  assert_true(
    preview.affected.any(a => a.kind == "ocr-text"),
    msg="preview readOnlyReason=\{preview.readOnlyReason} affected=\{preview.affected.length()}",
  )
  let searchable = plain_session.export_searchable_pdf(0)
  let reopened_plain = PdfSession::open(searchable.bytes, PdfBudget::default())
  defer reopened_plain.close()
  assert_true(
    reopened_plain.extract(0, reopened_plain.pages[0].id, probe, Map([])).text.contains(
      "Secret OCR 99",
    ),
  )
  let (redacted_bytes, _) = reopened_plain.export_redaction(
    0,
    [
      {
        page: reopened_plain.pages[0].id,
        x: 10,
        y: 10,
        width: 120,
        height: 30,
      },
    ],
    probe,
    Map([]),
  )
  let clean = PdfSession::open(redacted_bytes, PdfBudget::default())
  defer clean.close()
  let clean_text = clean.extract(0, clean.pages[0].id, probe, Map([]))
  assert_true(!clean_text.text.contains("Secret OCR 99"))
  let clean_hits = clean.search(0, clean.pages[0].id, "Secret", probe, Map([]))
  assert_eq(clean_hits.hits.length(), 0)
}

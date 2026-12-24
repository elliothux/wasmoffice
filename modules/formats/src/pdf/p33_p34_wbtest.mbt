///|
fn p33_p34_form_pdf(signed~ : Bool = false) -> Bytes raise {
  let doc = @pdflite.pdf_document_empty()
  doc.set_version(1, 7)
  doc.set_root(1)
  let font = dict([
    ("Type", tag("Font")),
    ("Subtype", tag("Type1")),
    ("BaseFont", tag("Helvetica")),
    ("Encoding", tag("WinAnsiEncoding")),
  ])
  let resources = dict([("Font", dict([("Helv", font)]))])
  let fields : Array[@syntax.PdfObject] = [
    @syntax.PdfIndirect(8),
    @syntax.PdfIndirect(9),
    @syntax.PdfIndirect(10),
  ]
  let annots = fields.copy()
  if signed {
    fields.push(@syntax.PdfIndirect(11))
    annots.push(@syntax.PdfIndirect(11))
  }
  doc.add_object_given_number(
    1,
    dict([
      ("Type", tag("Catalog")),
      ("Pages", @syntax.PdfIndirect(2)),
      ("AcroForm", @syntax.PdfIndirect(5)),
    ]),
  )
  doc.add_object_given_number(
    2,
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(2)),
      (
        "Kids",
        @syntax.PdfArray([@syntax.PdfIndirect(3), @syntax.PdfIndirect(4)]),
      ),
    ]),
  )
  doc.add_object_given_number(
    3,
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 400, 300)),
      ("Resources", resources),
      ("Contents", @syntax.PdfIndirect(6)),
      ("Annots", @syntax.PdfArray(annots)),
    ]),
  )
  doc.add_object_given_number(
    4,
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 400, 300)),
      ("Resources", resources),
      ("Contents", @syntax.PdfIndirect(7)),
    ]),
  )
  doc.add_object_given_number(
    5,
    dict([
      ("Fields", @syntax.PdfArray(fields)),
      ("NeedAppearances", @syntax.PdfBoolean(true)),
      ("DR", resources),
    ]),
  )
  doc.add_object_given_number(
    6,
    stream(b"BT /Helv 12 Tf 1 0 0 1 20 260 Tm (Invoice Template) Tj ET\n", []),
  )
  doc.add_object_given_number(
    7,
    stream(b"BT /Helv 12 Tf 1 0 0 1 20 260 Tm (Terms Page) Tj ET\n", []),
  )
  doc.add_object_given_number(
    8,
    dict([
      ("Type", tag("Annot")),
      ("Subtype", tag("Widget")),
      ("FT", tag("Tx")),
      ("T", @syntax.PdfString(b"customerName")),
      ("Rect", pdf_rectangle(20, 200, 220, 224)),
      ("P", @syntax.PdfIndirect(3)),
      ("F", @syntax.PdfInteger(4)),
      ("DA", @syntax.PdfString(b"/Helv 12 Tf 0 g")),
      ("V", @syntax.PdfString(b"")),
    ]),
  )
  doc.add_object_given_number(
    9,
    dict([
      ("Type", tag("Annot")),
      ("Subtype", tag("Widget")),
      ("FT", tag("Btn")),
      ("T", @syntax.PdfString(b"approved")),
      ("Rect", pdf_rectangle(20, 160, 36, 176)),
      ("P", @syntax.PdfIndirect(3)),
      ("F", @syntax.PdfInteger(4)),
      ("V", tag("Off")),
      ("AS", tag("Off")),
    ]),
  )
  doc.add_object_given_number(
    10,
    dict([
      ("Type", tag("Annot")),
      ("Subtype", tag("Widget")),
      ("FT", tag("Tx")),
      ("Ff", @syntax.PdfInteger(1)),
      ("T", @syntax.PdfString(b"docId")),
      ("Rect", pdf_rectangle(20, 120, 180, 144)),
      ("P", @syntax.PdfIndirect(3)),
      ("F", @syntax.PdfInteger(4)),
      ("DA", @syntax.PdfString(b"/Helv 12 Tf 0 g")),
      ("V", @syntax.PdfString(b"STATIC-1")),
    ]),
  )
  if signed {
    doc.add_object_given_number(
      11,
      dict([
        ("Type", tag("Annot")),
        ("Subtype", tag("Widget")),
        ("FT", tag("Sig")),
        ("T", @syntax.PdfString(b"signature")),
        ("Rect", pdf_rectangle(20, 70, 160, 100)),
        ("P", @syntax.PdfIndirect(3)),
        ("F", @syntax.PdfInteger(4)),
        (
          "ByteRange",
          @syntax.PdfArray([
            @syntax.PdfInteger(0),
            @syntax.PdfInteger(1),
            @syntax.PdfInteger(2),
            @syntax.PdfInteger(3),
          ]),
        ),
      ]),
    )
  }
  doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  @pdflite.pdf_write_document(doc)
}

///|
fn p33_expect_failure(
  label : String,
  expected_code : String,
  action : () -> Unit raise,
) -> String raise {
  try action() catch {
    @failure.Failure(code~, message~, ..) => {
      assert_eq(
        code,
        expected_code,
        msg="\{label}: unexpected code \{code}: \{message}",
      )
      message
    }
    error => fail("\{label}: expected Failure(\{expected_code}), got \{error}")
  } noraise {
    _ => fail("\{label}: expected Failure(\{expected_code})")
  }
}

///|
fn p33_find_field(session : PdfSession, name : String) -> FormField raise {
  let matched = session.read_fields().filter(field => field.name == name)
  guard matched.length() == 1 else { fail("Expected unique field '\{name}'") }
  matched[0]
}

///|
test "P33.2 PDF template auto-matches fields, fills values and /AP, and leaves template untouched" {
  let original = p33_p34_form_pdf()
  let session = PdfSession::open(original, PdfBudget::default())
  defer session.close()
  let plan = session.compile_template()
  assert_eq(plan.bindings.length(), 2)
  assert_eq(plan.diagnostics.length(), 1)
  assert_eq(plan.diagnostics[0].code, "skipped-readonly-field")
  assert_eq(plan.diagnostics[0].field, "docId")
  assert_true(ToJson::to_json(plan) is Object(_))
  assert_true(!Debug::to_repr(plan).to_string().is_empty())

  let data : Json = { "customerName": "Alice Smith", "approved": true }
  let (filled, diagnostics) = plan.generate(data)
  assert_true(diagnostics.is_empty())
  let reopened = PdfSession::open(filled, PdfBudget::default())
  defer reopened.close()
  let customer = p33_find_field(reopened, "customerName")
  assert_eq(customer.value, Json("Alice Smith"))
  let customer_widget = reopened.document.lookup_object_or_null(
    customer.widgets[0].0,
  )
  assert_true(
    widget_normal(reopened.document, customer_widget) is PdfStreamObject(_),
  )

  let approved = p33_find_field(reopened, "approved")
  assert_eq(approved.value, Json(true))
  let approved_widget = reopened.document.lookup_object_or_null(
    approved.widgets[0].0,
  )
  assert_true(
    widget_normal(reopened.document, approved_widget) is PdfDictionary(_),
  )
  assert_eq(raw(approved_widget, "AS"), tag("Yes"))
  assert_eq(p33_find_field(reopened, "docId").value, Json("STATIC-1"))

  assert_eq(session.revision, 0)
  assert_eq(session.undo.length(), 0)
  assert_eq(session.save(0), original)
  assert_eq(p33_find_field(session, "customerName").value, Json(""))
  assert_eq(p33_find_field(session, "approved").value, Json(false))
}

///|
test "P33.2 PDF template explicit bindings, missing policy, limits, and strict rejections" {
  let original = p33_p34_form_pdf()
  let session = PdfSession::open(original, PdfBudget::default())
  defer session.close()

  let bindings : Json = {
    "fields": [
      { "field": "customerName", "path": "customer.name", "kind": "text" },
      { "field": "approved", "path": "meta.approved", "kind": "checkbox" },
    ],
  }
  let plan = session.compile_template(bindings~)
  let (empty_bytes, empty_diags) = plan.generate(
    {},
    missing=@template.MissingPolicy::Empty,
  )
  assert_eq(empty_diags.length(), 2)
  assert_eq(empty_diags[0].code, "missing-field")
  let reopened_empty = PdfSession::open(empty_bytes, PdfBudget::default())
  defer reopened_empty.close()
  assert_eq(p33_find_field(reopened_empty, "customerName").value, Json(""))
  assert_eq(p33_find_field(reopened_empty, "approved").value, Json(false))

  let err_msg = p33_expect_failure("missing error", "missing-field", () => {
    ignore(plan.generate({}, missing=@template.MissingPolicy::Error))
  })
  assert_true(err_msg.contains("[anchor="))

  let ro_bindings : Json = {
    "fields": [{ "field": "docId", "path": "docId", "kind": "text" }],
  }
  let ro_msg = p33_expect_failure("read-only", "protected-content", () => {
    ignore(session.compile_template(bindings=ro_bindings))
  })
  assert_true(ro_msg.contains("docId"))

  let loop_bindings : Json = { "pageLoop": "items", "fields": [] }
  ignore(
    p33_expect_failure("page loop", "unsupported-template", () => {
      ignore(session.compile_template(bindings=loop_bindings))
    }),
  )

  let text_bindings : Json = { "text": { "Invoice": "Receipt" }, "fields": [] }
  ignore(
    p33_expect_failure("arbitrary text", "unsupported-template", () => {
      ignore(session.compile_template(bindings=text_bindings))
    }),
  )

  let bad_kind : Json = {
    "fields": [
      { "field": "customerName", "path": "customerName", "kind": "image" },
    ],
  }
  ignore(
    p33_expect_failure("unsupported kind", "unsupported-template", () => {
      ignore(session.compile_template(bindings=bad_kind))
    }),
  )

  for
    (label, bad_path, expected_code) in [
      ("proto", "__proto__.x", "forbidden-path"),
      ("constructor", "a.constructor", "forbidden-path"),
      ("prototype", "prototype", "forbidden-path"),
      ("indexing", "a[0]", "forbidden-expression"),
      ("call", "fn()", "forbidden-expression"),
    ] {
    let bad_bindings : Json = {
      "fields": [{ "field": "customerName", "path": bad_path, "kind": "text" }],
    }
    ignore(
      p33_expect_failure(label, expected_code, () => {
        ignore(session.compile_template(bindings=bad_bindings))
      }),
    )
  }

  let tiny_depth : @template.TemplateLimits = {
    ..@template.TemplateLimits::default(),
    maxDepth: 1,
  }
  ignore(
    p33_expect_failure("maxDepth", "limit-exceeded", () => {
      ignore(session.compile_template(limits=tiny_depth, bindings~))
    }),
  )

  let tiny_units : @template.TemplateLimits = {
    ..@template.TemplateLimits::default(),
    maxExpandedUnits: 1,
  }
  ignore(
    p33_expect_failure("maxExpandedUnits", "limit-exceeded", () => {
      ignore(session.compile_template(limits=tiny_units, bindings~))
    }),
  )

  let tiny_img : @template.TemplateLimits = {
    ..@template.TemplateLimits::default(),
    maxDecodedImageBytes: 4,
  }
  let img_plan = session.compile_template(limits=tiny_img, bindings~)
  ignore(
    p33_expect_failure("maxDecodedImageBytes", "limit-exceeded", () => {
      ignore(
        img_plan.generate(
          { "customer": { "name": "Bob" }, "meta": { "approved": false } },
          images=Map([("logo", b"12345")]),
        ),
      )
    }),
  )

  let signed = PdfSession::open(
    p33_p34_form_pdf(signed=true),
    PdfBudget::default(),
  )
  defer signed.close()
  ignore(
    p33_expect_failure("signed template", "protected-content", () => {
      ignore(signed.compile_template())
    }),
  )

  let tiny_output : PdfBudget = { ..PdfBudget::default(), outputBytes: 32, }
  ignore(
    p33_expect_failure("maxOutputBytes", "limit-exceeded", () => {
      ignore(
        plan.generate(
          { "customer": { "name": "Bob" }, "meta": { "approved": false } },
          budget=tiny_output,
        ),
      )
    }),
  )
}

///|
test "P34.1 execute_batch commits atomically with single revision and undo/redo" {
  let original = p33_p34_form_pdf()
  let session = PdfSession::open(original, PdfBudget::default())
  defer session.close()
  let page1 = session.pages[0].id
  let page2 = session.pages[1].id
  let customer = p33_find_field(session, "customerName")
  let approved = p33_find_field(session, "approved")

  let isolated = session.clone_candidate()
  defer isolated.close()
  ignore(isolated.rotate_pages(0, [page2], 90))
  assert_eq(session.pages[1].rotate, 0)
  assert_eq(session.revision, 0)

  let commands : Array[Json] = [
    {
      "operation": "addPdfAnnotation",
      "page": page1,
      "x": 250,
      "y": 40,
      "text": "Batch Note",
    },
    {
      "operation": "setPdfFieldValue",
      "field": customer.id,
      "value": "First Name",
    },
    {
      "operation": "setPdfFieldValue",
      "field": customer.id,
      "value": "Final Name",
    },
    { "operation": "setPdfCheckbox", "field": approved.id, "checked": true },
    { "operation": "reorderPdfPages", "pages": [page2, page1] },
  ]
  let res = session.execute_batch(0, "fill-and-annotate", commands)
  assert_true(res.committed)
  assert_false(res.dryRun)
  assert_true(res.changed)
  assert_eq(res.revision, 1)
  assert_eq(res.appliedSteps, 5)
  assert_true(res.candidateBytes is None)
  assert_true(res.error is None)
  assert_eq(session.revision, 1)
  assert_eq(session.undo.length(), 1)
  assert_true(ToJson::to_json(res) is Object(_))
  assert_true(!Debug::to_repr(res).to_string().is_empty())

  assert_eq(p33_find_field(session, "customerName").value, Json("Final Name"))
  assert_eq(p33_find_field(session, "approved").value, Json(true))
  assert_eq(session.pages[0].id, page2)
  assert_eq(session.pages[1].id, page1)
  assert_eq(
    session.page_annotation_index(session.pages[1]).references.length(),
    4,
  )

  ignore(session.undo_edit(1, false))
  assert_eq(session.revision, 2)
  assert_eq(session.pages[0].id, page1)
  assert_eq(p33_find_field(session, "customerName").value, Json(""))
  assert_eq(p33_find_field(session, "approved").value, Json(false))
  assert_eq(
    session.page_annotation_index(session.pages[0]).references.length(),
    3,
  )

  ignore(session.undo_edit(2, true))
  assert_eq(session.revision, 3)
  assert_eq(session.pages[0].id, page2)
  assert_eq(p33_find_field(session, "customerName").value, Json("Final Name"))
  assert_eq(p33_find_field(session, "approved").value, Json(true))
  assert_eq(
    session.page_annotation_index(session.pages[1]).references.length(),
    4,
  )
}

///|
test "P34.1 execute_batch rolls back on error, rejects forbidden ops, handles no-op and dry_run" {
  let original = p33_p34_form_pdf()
  let session = PdfSession::open(original, PdfBudget::default())
  defer session.close()
  let page1 = session.pages[0].id
  let page2 = session.pages[1].id
  let doc_id = p33_find_field(session, "docId")
  let customer = p33_find_field(session, "customerName")

  let fail_ro = session.execute_batch(0, "ro-fail", [
    {
      "operation": "addPdfAnnotation",
      "page": page1,
      "x": 250,
      "y": 40,
      "text": "Should rollback",
    },
    { "operation": "setPdfFieldValue", "field": doc_id.id, "value": "TAMPER" },
  ])
  assert_false(fail_ro.committed)
  assert_false(fail_ro.changed)
  assert_eq(fail_ro.appliedSteps, 0)
  assert_eq(fail_ro.revision, 0)
  guard fail_ro.error is Some(err) else { fail("Expected step error") }
  assert_eq(err.stepIndex, 1)
  assert_eq(err.operation, "setPdfFieldValue")
  assert_eq(err.code, "protected-content")
  assert_eq(session.revision, 0)
  assert_eq(session.undo.length(), 0)
  assert_eq(session.save(0), original)

  let fail_page = session.execute_batch(0, "page-fail", [
    {
      "operation": "setPdfFieldValue",
      "field": customer.id,
      "value": "Rollback Me",
    },
    { "operation": "rotatePdfPages", "pages": ["999:0"], "degrees": 90 },
  ])
  assert_false(fail_page.committed)
  guard fail_page.error is Some(page_err) else { fail("Expected page error") }
  assert_eq(page_err.stepIndex, 1)
  assert_eq(page_err.code, "invalid-page")
  assert_eq(p33_find_field(session, "customerName").value, Json(""))
  assert_eq(session.save(0), original)

  for
    forbidden in [
      "executeBatchPdf", "savePdf", "exportPdfText", "exportPdfRedaction", "undoPdf",
      "redoPdf", "openPdf", "createPdf",
    ] {
    let denied = session.execute_batch(0, "forbidden", [
      { "operation": forbidden },
    ])
    assert_false(denied.committed)
    guard denied.error is Some(f_err) else {
      fail("Expected forbidden-operation error for \{forbidden}")
    }
    assert_eq(f_err.code, "forbidden-operation")
    assert_eq(f_err.operation, forbidden)
  }

  let noop = session.execute_batch(0, "noop", [
    { "operation": "rotatePdfPages", "pages": [page1, page2], "degrees": 0 },
    { "operation": "reorderPdfPages", "pages": [page1, page2] },
  ])
  assert_true(noop.committed)
  assert_false(noop.changed)
  assert_eq(noop.revision, 0)
  assert_eq(session.revision, 0)
  assert_eq(session.undo.length(), 0)

  let preview = session.execute_batch(
    0,
    "dry-run",
    [
      {
        "operation": "setPdfFieldValue",
        "field": customer.id,
        "value": "Preview Only",
      },
      { "operation": "rotatePdfPages", "pages": [page2], "degrees": 90 },
      { "operation": "deletePdfPages", "pages": [page2] },
    ],
    dry_run=true,
  )
  assert_false(preview.committed)
  assert_true(preview.dryRun)
  assert_true(preview.changed)
  assert_eq(preview.revision, 0)
  guard preview.candidateBytes is Some(cand_bytes) else {
    fail("Expected candidateBytes on dry_run")
  }
  let cand_reopen = PdfSession::open(cand_bytes, PdfBudget::default())
  defer cand_reopen.close()
  assert_eq(
    p33_find_field(cand_reopen, "customerName").value,
    Json("Preview Only"),
  )
  assert_eq(cand_reopen.pages.length(), 1)
  assert_eq(session.revision, 0)
  assert_eq(session.undo.length(), 0)
  assert_eq(session.pages.length(), 2)
  assert_eq(p33_find_field(session, "customerName").value, Json(""))
  assert_eq(session.pages[1].rotate, 0)
  assert_eq(session.save(0), original)
}

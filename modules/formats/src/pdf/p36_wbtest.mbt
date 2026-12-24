///|
test "p36 pdf outline, scope reading, and read-only audit" {
  let bytes = p33_p34_form_pdf()
  let session = PdfSession::open(bytes, PdfBudget::default())
  defer session.close()

  let outline = session.outline(0)
  guard outline is { "format": String("pdf"), "entries": Array(entries), .. } else {
    fail("bad pdf outline")
  }
  assert_eq(entries.length(), 2)

  // Missing page rejected strictly.
  let missing_page = try {
    ignore(session.read_scope(0, page=Some(99)))
    false
  } catch {
    @failure.Failure(code="not-found", ..) => true
    _ => false
  }
  assert_true(missing_page)

  // Audit is deterministic and never attaches suggestedBatch.
  let a1 = session.audit(0)
  let a2 = session.audit(0)
  assert_eq(a1.stringify(), a2.stringify())
  guard a1 is { "unit": String("pdf-pt"), "findings": Array(findings), .. } else {
    fail("bad pdf audit")
  }
  for f in findings {
    if f is Object(fm) {
      assert_true(fm.get("suggestedBatch") is None)
    }
  }
}

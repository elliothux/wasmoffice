///|
test "sdk docx session creates, edits, saves, reopens and rejects closed use" {
  let doc = @docx.DocxSession::create()
  defer doc.close()
  assert_eq(doc.revision(), 0)
  let next = doc.replace_range_at_start("Hello SDK")
  assert_true(next > 0)
  assert_true(doc.extract_text().contains("Hello SDK"))
  let saved = doc.save()
  let reopened = @docx.DocxSession::open(saved)
  defer reopened.close()
  assert_true(reopened.extract_text().contains("Hello SDK"))
  doc.close()
  let mut closed_rejected = false
  ignore(doc.query()) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "closed-session")
      closed_rejected = true
    }
  }
  assert_true(closed_rejected)
}

///|
test "sdk docx fill_template validates values even without matches and bounds entries" {
  let doc = @docx.DocxSession::create()
  defer doc.close()
  let mut bad_value = false
  ignore(doc.fill_template([("missing", "bad\u0000value")])) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      bad_value = true
    }
  }
  assert_true(bad_value)
  let many : Array[(String, String)] = []
  for i in 0..<=256 {
    many.push(("k\{i}", "v"))
  }
  let mut over_limit = false
  ignore(doc.fill_template(many)) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "limit-exceeded")
      over_limit = true
    }
  }
  assert_true(over_limit)
}

///|
test "sdk docx export_pdf rejects missing font without advancing revision" {
  let doc = @docx.DocxSession::create()
  defer doc.close()
  let rev_before = doc.revision()
  let mut missing_font = false
  ignore(doc.export_pdf()) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "missing-font")
      missing_font = true
    }
  }
  assert_true(missing_font)
  assert_eq(doc.revision(), rev_before)
}

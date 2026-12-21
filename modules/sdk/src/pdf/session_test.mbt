///|
test "sdk pdf session creates, rotates page, saves and reopens" {
  let pdf = @pdf.PdfSession::create()
  defer pdf.close()
  guard pdf.query() is { "pages": Array([{ "id": String(page), .. }, ..]), .. } else {
    fail("Expected initial page")
  }
  ignore(pdf.rotate_pages([page], 90))
  let saved = pdf.save()
  let reopened = @pdf.PdfSession::open(saved)
  defer reopened.close()
  guard reopened.query()
    is { "pages": Array([{ "rotate": Number(rot, ..), .. }, ..]), .. } else {
    fail("Expected reopened page")
  }
  assert_eq(rot.to_int(), 90)
}

///|
test "sdk pdf extract_text, search and rotate_page_refs validate inputs" {
  let pdf = @pdf.PdfSession::create()
  defer pdf.close()
  assert_eq(pdf.extract_text(), "")
  let mut empty_search = false
  ignore(pdf.search("")) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      empty_search = true
    }
  }
  assert_true(empty_search)
  let mut bad_deg = false
  ignore(pdf.rotate_page_refs([Json(0.0)], 45)) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      bad_deg = true
    }
  }
  assert_true(bad_deg)
  ignore(pdf.rotate_page_refs([Json(0.0)], -90))
  guard pdf.pages() is Array([{ "rotation": Number(rot, ..), .. }, ..]) else {
    fail("Expected rotated page info")
  }
  assert_eq(rot.to_int(), 270)
}

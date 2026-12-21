///|
test "sdk pptx session creates, adds slide, saves and reopens" {
  let deck = @pptx.PptxSession::create()
  defer deck.close()
  ignore(deck.add_slide())
  let saved = deck.save()
  let reopened = @pptx.PptxSession::open(saved)
  defer reopened.close()
  guard reopened.query() is { "slides": Array(slides), .. } else {
    fail("Expected slides array")
  }
  assert_eq(slides.length(), 2)
}

///|
test "sdk pptx replace_all_text rejects empty search and export_pdf emits PDF" {
  let deck = @pptx.PptxSession::create()
  defer deck.close()
  let mut rejected = false
  ignore(deck.replace_all_text("", "x")) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      rejected = true
    }
  }
  assert_true(rejected)
  let rev_before = deck.revision()
  let pdf = deck.export_pdf()
  assert_true(pdf.length() > 4)
  assert_eq(pdf[0], b'%')
  assert_eq(pdf[1], b'P')
  assert_eq(pdf[2], b'D')
  assert_eq(pdf[3], b'F')
  assert_eq(deck.revision(), rev_before)
}

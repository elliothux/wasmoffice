///|
test "PDF P18 predefined codespaces, CIDs and Unicode stay independent" {
  guard adobe_cmap("90ms-RKSJ-H") is Some(jis) else { fail("missing JIS CMap") }
  guard adobe_cmap("90ms-RKSJ-V") is Some(vertical) else {
    fail("missing vertical JIS CMap")
  }
  guard adobe_cmap("Adobe-Japan1-UCS2") is Some(japan) else {
    fail("missing CID Unicode")
  }
  assert_eq(jis.codes(b"\x41\x82\xa0"), [(0x41, 1), (0x82a0, 2)])
  assert_false(jis.vertical)
  assert_true(vertical.vertical)
  assert_eq(vertical.cid(0x82a0), jis.cid(0x82a0))
  assert_eq(jis.cid(0x82a0), Some(843))
  assert_eq(japan.text(843), Some("あ"))
  assert_true(vertical.cid(0x8169) != jis.cid(0x8169))
  guard adobe_cmap("UniGB-UTF8-H") is Some(gb) else {
    fail("missing Unicode GB CMap")
  }
  assert_eq(gb.codes(b"\xe4\xb8\xad"), [(0xe4b8ad, 3)])
  assert_eq(cmap_direct_unicode("UniGB-UTF8-H", 0xe4b8ad), Some("中"))
}

///|
test "PDF P18 golden text and recovery source bytes" {
  guard @env.get_env_var("WASMOFFICE_P18_GOLDEN") is Some(root) else { return }
  let supplied = @layout.TextProbe::new()
  defer supplied.close()
  for
    (file, text) in [
      ("pdfium/testing/resources/vertical_text.pdf", "Hello World!"),
      ("pdfjs/test/pdfs/vertical.pdf", "あいうえお日本語"),
      ("pdfjs/test/pdfs/cid_cff.pdf", "processor reference chart"),
    ] {
    let bytes = @fs.read_file_to_bytes(root + "/" + file)
    let session = PdfSession::open(bytes, PdfBudget::default())
    defer session.close()
    let query = @json.parse(session.query().stringify())
    guard query is Object(_) else { fail("Invalid document query") }
    let extracted = session.extract(0, session.pages[0].id, supplied, Map([]))
    let compact = extracted.text.replace_all(old="\n", new="")
    assert_true(compact.contains(text), msg=file + ": " + extracted.text)
    assert_eq(session.save(0), bytes)
  }
}

///|
test "PDF P18 tint conversion follows exponential functions" {
  let session = PdfSession::open(recovery_test_pdf(), PdfBudget::default())
  defer session.close()
  let exponential = @syntax.PdfDictionary([
    (pdf_name("FunctionType"), @syntax.PdfInteger(2)),
    (
      pdf_name("Domain"),
      @syntax.PdfArray([@syntax.PdfInteger(0), @syntax.PdfInteger(1)]),
    ),
    (pdf_name("N"), @syntax.PdfInteger(2)),
  ])
  let function = pdf_input_function(session.document, exponential, 1, 1)
  assert_eq(function.eval([0.5]), [0.25])
  let spot = TintColor(1, GrayColor, function)
  assert_eq(spot.color([0.5]), "404040")
}

///|
test "PDF P18 selected CFF2 coordinates change the independent horizontal extents" {
  guard @env.get_env_var("WASMOFFICE_P18_CFF2_FONT") is Some(path) else {
    return
  }
  let bytes = @fs.read_file_to_bytes(path)
  pdf_bound(PdfBudget::default(), () => {
    for (coords, left, right) in [([], 7, 619), ([1.0], -7, 698)] {
      guard @pdflite.SdkCff2Font::open(bytes, normalized=coords) is Some(font) else {
        fail("Expected an OpenType CFF2 font")
      }
      let mut minimum = 1.0
      let mut maximum = 0.0
      for segment in font.outline(1) {
        match segment {
          CffMove(x, _) | CffLine(x, _) => {
            minimum = minimum.min(x)
            maximum = maximum.max(x)
          }
          CffCubic(x1, _, x2, _, x3, _) => {
            minimum = minimum.min(x1).min(x2).min(x3)
            maximum = maximum.max(x1).max(x2).max(x3)
          }
          CffClose => ()
        }
      }
      assert_eq((minimum * 1000).round().to_int(), left)
      assert_eq((maximum * 1000).round().to_int(), right)
    }
  })
}

///|
test "PDF P18 recovers the original PDFium unterminated trailer without writing it" {
  guard @env.get_env_var("WASMOFFICE_P18_GOLDEN") is Some(root) else { return }
  let source = @fs.read_file_to_bytes(
    root + "/pdfium/testing/resources/trailer_unterminated.pdf",
  )
  let session = PdfSession::open(source, PdfBudget::default()) catch {
    @failure.Failure(code~, message~, ..) => fail(code + ": " + message)
  }
  defer session.close()
  assert_eq(session.pages.length(), 1)
  assert_eq(session.readOnlyReason, PdfRecoveredSourceReason)
  assert_eq(session.save(0), source)
}

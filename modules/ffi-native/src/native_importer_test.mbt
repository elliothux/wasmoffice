///|
fn make_zip(parts : Map[String, Bytes]) -> Bytes raise @failure.Failure {
  let pkg = @archive.Package::create(parts, @archive.Budget::default())
  defer pkg.close()
  pkg.save(Map([]))
}

///|
test "ffi-native Importer context routes all 5 importer families, preview slots, and lifecycle checks" {
  let imp = @ffi_native.native_new(@ffi_native.Importer)
  assert_eq(imp.format(), @ffi_native.Importer)

  // 1. ODF (ODT)
  let odt = make_zip(
    Map([
      ("mimetype", @utf8.encode("application/vnd.oasis.opendocument.text")),
      (
        "META-INF/manifest.xml",
        @utf8.encode(
          "<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\"><manifest:file-entry manifest:full-path=\"/\" manifest:media-type=\"application/vnd.oasis.opendocument.text\"/></manifest:manifest>",
        ),
      ),
      (
        "content.xml",
        @utf8.encode(
          "<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\"><office:body><office:text><text:p>Hello ODT</text:p></office:text></office:body></office:document-content>",
        ),
      ),
    ]),
  )
  let odt_val = parse_ok(
    imp.call("{\"operation\":\"importBytes\",\"bytes\":0}", attachments=[odt]),
  )
  guard odt_val is { "targetFormat": "docx", "previewOnly": false, .. } else {
    fail("Expected ODT -> docx envelope: " + odt_val.stringify())
  }
  guard imp.take_output(0) is Some(odt_docx) else {
    fail("Expected ODT output slot 0")
  }
  assert_eq(@probe.probe_bytes(odt_docx).format, @probe.Docx)
  assert_true(imp.take_output(0) is None)

  // 2. XML packages (HWPX)
  let hpf = "<opf:package xmlns:opf=\"http://www.idpf.org/2007/opf\"><opf:metadata><opf:title>HWPX Doc</opf:title></opf:metadata><opf:manifest><opf:item id=\"sec0\" href=\"section0.xml\" media-type=\"application/xml\"/></opf:manifest><opf:spine><opf:itemref idref=\"sec0\"/></opf:spine></opf:package>"
  let hwpx = make_zip(
    Map([
      ("mimetype", @utf8.encode("application/hwp+zip")),
      ("Contents/content.hpf", @utf8.encode(hpf)),
      (
        "Contents/section0.xml",
        @utf8.encode(
          "<hs:sec xmlns:hs=\"http://www.hancom.co.kr/hwpml/2011/section\" xmlns:hp=\"http://www.hancom.co.kr/hwpml/2011/paragraph\"><hp:p><hp:run><hp:t>Hello HWPX</hp:t></hp:run></hp:p></hs:sec>",
        ),
      ),
    ]),
  )
  let hwpx_val = parse_ok(
    imp.call(
      "{\"operation\":\"importBytes\",\"format\":\"hwpx\",\"bytes\":0}",
      attachments=[hwpx],
    ),
  )
  guard hwpx_val is { "targetFormat": "docx", .. } &&
    imp.take_output(0) is Some(hwpx_docx) else {
    fail("Expected HWPX -> docx output")
  }
  assert_eq(@probe.probe_bytes(hwpx_docx).format, @probe.Docx)

  // 3. Publication (EML)
  let eml = @utf8.encode(
    "From: a@example.com\r\nSubject: Hi\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nBody text",
  )
  let eml_val = parse_ok(
    imp.call("{\"operation\":\"importBytes\",\"format\":\"eml\",\"bytes\":0}", attachments=[
      eml,
    ]),
  )
  guard eml_val is { "targetFormat": "docx", .. } &&
    imp.take_output(0) is Some(eml_docx) else {
    fail("Expected EML -> docx output")
  }
  assert_eq(@probe.probe_bytes(eml_docx).format, @probe.Docx)

  // 4. Legacy (RTF) with auto-detection
  let rtf = @utf8.encode("{\\rtf1\\ansi Hello RTF}")
  let rtf_val = parse_ok(
    imp.call("{\"operation\":\"importBytes\",\"bytes\":0}", attachments=[rtf]),
  )
  guard rtf_val is { "targetFormat": "docx", .. } &&
    imp.take_output(0) is Some(rtf_docx) else {
    fail("Expected RTF -> docx output")
  }
  let opc = @opc.Package::open(rtf_docx, @archive.Budget::default())
  defer opc.close()
  assert_true(
    @utf8.decode(opc.read("word/document.xml")[:]).contains("Hello RTF"),
  )

  // 5. iWork (Pages preview-only)
  let pdf_bytes = b"%PDF-1.4\n1 0 obj << >> endobj\n%%EOF\n"
  let pages = make_zip(Map([("QuickLook/Preview.pdf", pdf_bytes)]))
  let iw_val = parse_ok(
    imp.call(
      "{\"operation\":\"importBytes\",\"format\":\"pages\",\"preferPreview\":true,\"bytes\":0}",
      attachments=[pages],
    ),
  )
  guard iw_val
    is {
      "targetFormat": "pdf",
      "previewOnly": true,
      "previewAvailable": true,
      ..
    } &&
    imp.take_output(0) is Some(out_pdf) else {
    fail("Expected iWork preview PDF output: " + iw_val.stringify())
  }
  assert_eq(out_pdf, pdf_bytes)
  assert_true(imp.take_output(1) is None)

  // add_font rejection & close lifecycle
  assert_eq(
    parse_err_code(imp.add_font(Bytes::make(8, b'\x00'), "f")),
    "invalid-operation",
  )
  imp.close()
  assert_true(imp.is_closed())
  assert_eq(
    parse_err_code(
      imp.call("{\"operation\":\"importBytes\",\"bytes\":0}", attachments=[rtf]),
    ),
    "closed-session",
  )
}

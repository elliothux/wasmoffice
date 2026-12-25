///|
fn odf_png() -> Bytes {
  b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x02\x00\x00\x00\x02\x08\x02\x00\x00\x00\x00\x00\x00\x00"
}

///|
fn make_zip(parts : Map[String, Bytes]) -> Bytes raise @failure.Failure {
  let pkg = @archive.Package::create(parts, @archive.Budget::default())
  defer pkg.close()
  pkg.save(Map([]))
}

///|
test "convert_openformula handles local refs, ranges, sheets, semicolons, and prefixes" {
  let (f1, w1) = convert_openformula("of:=SUM([.A1:.A3]; [Sheet2.B1])")
  assert_eq(f1, "SUM(A1:A3, Sheet2!B1)")
  assert_true(w1.is_empty())
  let (f2, _) = convert_openformula(
    "of:=[$'My Sheet'.$A$1:.B5]+[$Sheet1.C2:Sheet1.C4]",
  )
  assert_eq(f2, "'My Sheet'!$A$1:B5+Sheet1!C2:C4")
  let (f3, w3) = convert_openformula("of:=CONCATENATE(\"a;b\"; [.A1])")
  assert_eq(f3, "CONCATENATE(\"a;b\", A1)")
  assert_true(w3.is_empty())
  let (f4, w4) = convert_openformula("of:=['file:///tmp/x.ods'#Sheet1.A1]")
  assert_true(!w4.is_empty())
  let _ = f4
}

///|
test "import_odt and import_ott preserve headings, style inheritance, lists, tables, images, and template flag" {
  let manifest = "<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\"><manifest:file-entry manifest:full-path=\"/\" manifest:media-type=\"application/vnd.oasis.opendocument.text-template\"/><manifest:file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\"/></manifest:manifest>"
  let styles = "<office:document-styles xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:style=\"urn:oasis:names:tc:opendocument:xmlns:style:1.0\" xmlns:fo=\"urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0\"><office:styles><style:style style:name=\"BaseBold\"><style:text-properties fo:font-weight=\"bold\" fo:color=\"#112233\"/></style:style><style:style style:name=\"ChildItalic\" style:parent-style-name=\"BaseBold\"><style:text-properties fo:font-style=\"italic\"/></style:style></office:styles><office:automatic-styles><style:page-layout style:name=\"PL1\"/></office:automatic-styles></office:document-styles>"
  let content = "<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\" xmlns:draw=\"urn:oasis:names:tc:opendocument:xmlns:drawing:1.0\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" xmlns:svg=\"urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0\"><office:body><office:text><text:h text:outline-level=\"1\">ODT Title</text:h><text:p>Start <text:span text:style-name=\"ChildItalic\">Styled</text:span> End</text:p><text:list><text:list-item><text:p>Item 1</text:p></text:list-item></text:list><table:table><table:table-row><table:table-cell table:number-columns-spanned=\"2\"><text:p>Merged</text:p></table:table-cell></table:table-row></table:table><text:p><draw:frame svg:width=\"2cm\" svg:height=\"2cm\"><draw:image xlink:href=\"Pictures/pic.png\"/></draw:frame></text:p></office:text></office:body></office:document-content>"
  let ott = make_zip(
    Map([
      (
        "mimetype",
        @utf8.encode("application/vnd.oasis.opendocument.text-template"),
      ),
      ("META-INF/manifest.xml", @utf8.encode(manifest)),
      ("styles.xml", @utf8.encode(styles)),
      ("content.xml", @utf8.encode(content)),
      ("Pictures/pic.png", odf_png()),
    ]),
  )
  let res = import_odt(ott)
  assert_eq(res.target_format, "docx")
  assert_true(res.template)
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Docx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let xml_text = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(xml_text.contains("ODT Title"))
  assert_true(xml_text.contains("Styled"))
  assert_true(xml_text.contains("<w:b/>"))
  assert_true(xml_text.contains("<w:i/>"))
  assert_true(xml_text.contains("112233"))
  assert_true(xml_text.contains("<w:numPr>"))
  assert_true(xml_text.contains("<w:gridSpan w:val=\"2\"/>"))
  assert_true(xml_text.contains("r:embed=\"img1\""))
  assert_true(res.loss_report.iter().any(l => l.code == "degraded-page-style"))
}

///|
test "import_ods converts repeated cells, numeric formats, OpenFormula, and emits unverified-formula" {
  let content = "<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\"><office:body><office:spreadsheet><table:table table:name=\"Budget\"><table:table-row><table:table-cell office:value-type=\"float\" office:value=\"10\" table:number-columns-repeated=\"2\"><text:p>10.00</text:p></table:table-cell><table:table-cell office:value-type=\"float\" office:value=\"20\" table:formula=\"of:=SUM([.A1:.B1])\"><text:p>20.00</text:p></table:table-cell></table:table-row><table:table-row table:number-rows-repeated=\"5000\"><table:table-cell office:value-type=\"string\"><text:p>X</text:p></table:table-cell></table:table-row></table:table></office:spreadsheet></office:body></office:document-content>"
  let ods = make_zip(
    Map([
      (
        "mimetype",
        @utf8.encode("application/vnd.oasis.opendocument.spreadsheet"),
      ),
      ("content.xml", @utf8.encode(content)),
    ]),
  )
  let res = import_ods(ods)
  assert_eq(res.target_format, "xlsx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Xlsx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let sheet_xml = @utf8.decode(opc.read("xl/worksheets/sheet1.xml")[:])
  assert_true(sheet_xml.contains("<f>SUM(A1:B1)</f><v>20</v>"))
  assert_true(res.diagnostics.iter().any(d => d.code == "unverified-formula"))
  assert_true(res.loss_report.iter().any(l => l.code == "row-repeat-clamped"))
}

///|
test "import_odp and import_otp preserve slide order, shapes, tables, images, and notes" {
  let content = "<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:draw=\"urn:oasis:names:tc:opendocument:xmlns:drawing:1.0\" xmlns:presentation=\"urn:oasis:names:tc:opendocument:xmlns:presentation:1.0\" xmlns:svg=\"urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:xlink=\"http://www.w3.org/1999/xlink\"><office:body><office:presentation><draw:page draw:name=\"First\" draw:master-page-name=\"Default\"><draw:frame svg:x=\"1cm\" svg:y=\"1cm\" svg:width=\"10cm\" svg:height=\"3cm\"><draw:text-box><text:p>Slide One</text:p></draw:text-box></draw:frame><draw:frame svg:x=\"1cm\" svg:y=\"5cm\" svg:width=\"4cm\" svg:height=\"4cm\"><draw:image xlink:href=\"Pictures/p.png\"/></draw:frame><presentation:notes><draw:frame><draw:text-box><text:p>Presenter tip</text:p></draw:text-box></draw:frame></presentation:notes></draw:page><draw:page draw:name=\"Second\"><draw:rect svg:x=\"2cm\" svg:y=\"2cm\" svg:width=\"5cm\" svg:height=\"2cm\"><text:p>Box</text:p></draw:rect></draw:page></office:presentation></office:body></office:document-content>"
  let otp = make_zip(
    Map([
      (
        "mimetype",
        @utf8.encode("application/vnd.oasis.opendocument.presentation-template"),
      ),
      ("content.xml", @utf8.encode(content)),
      ("Pictures/p.png", odf_png()),
    ]),
  )
  let res = import_odp(otp)
  assert_eq(res.target_format, "pptx")
  assert_true(res.template)
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Pptx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let s1 = @utf8.decode(opc.read("ppt/slides/slide1.xml")[:])
  let s2 = @utf8.decode(opc.read("ppt/slides/slide2.xml")[:])
  let n1 = @utf8.decode(opc.read("ppt/notesSlides/notesSlide1.xml")[:])
  assert_true(s1.contains("Slide One"))
  assert_true(s1.contains("r:embed=\"img1\""))
  assert_true(s2.contains("Box"))
  assert_true(n1.contains("Presenter tip"))
}

///|
test "import_odt rejects encrypted containers and terminates on cyclic styles" {
  let enc_manifest = "<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\"><manifest:file-entry manifest:full-path=\"/\" manifest:media-type=\"application/vnd.oasis.opendocument.text\"/><manifest:file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\"><manifest:encryption-data/></manifest:file-entry></manifest:manifest>"
  let enc = make_zip(
    Map([
      ("mimetype", @utf8.encode("application/vnd.oasis.opendocument.text")),
      ("META-INF/manifest.xml", @utf8.encode(enc_manifest)),
      ("content.xml", @utf8.encode("<office:document-content/>")),
    ]),
  )
  let rejected = try {
    ignore(import_odt(enc))
    false
  } catch {
    @failure.Failure(code="encrypted-package", ..) => true
    _ => false
  }
  assert_true(rejected)

  let cyclic_styles = "<office:document-styles xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:style=\"urn:oasis:names:tc:opendocument:xmlns:style:1.0\" xmlns:fo=\"urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0\"><office:styles><style:style style:name=\"A\" style:parent-style-name=\"B\"><style:text-properties fo:font-weight=\"bold\"/></style:style><style:style style:name=\"B\" style:parent-style-name=\"A\"/></office:styles></office:document-styles>"
  let content = "<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\"><office:body><office:text><text:p text:style-name=\"A\">Hi</text:p></office:text></office:body></office:document-content>"
  let ok = make_zip(
    Map([
      ("mimetype", @utf8.encode("application/vnd.oasis.opendocument.text")),
      ("styles.xml", @utf8.encode(cyclic_styles)),
      ("content.xml", @utf8.encode(content)),
    ]),
  )
  let res = import_odt(ok)
  assert_eq(res.target_format, "docx")
}

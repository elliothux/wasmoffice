///|
fn tiny_png() -> Bytes {
  // Minimal valid 2x3 PNG header (IHDR width=2, height=3) for header-validation tests.
  b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x02\x00\x00\x00\x03\x08\x02\x00\x00\x00\x00\x00\x00\x00"
}

///|
test "DocxBuilder emits valid OPC DOCX with headings, runs, lists, table spans, and image" {
  let budget = ImportBudget::default()
  let doc = DocxBuilder::new()
  doc.set_title("Test Report")
  doc.add_heading(1, "Overview")
  doc.add_paragraph(
    [
      {
        text: "Bold",
        bold: true,
        italic: true,
        underline: true,
        strike: false,
        size_pt: Some(14.0),
        color: Some("112233"),
        font: Some("Arial"),
      },
    ],
    list_level=0,
    ordered=true,
  )
  doc.add_table([
    {
      cells: [
        {
          row_span: 2,
          col_span: 1,
          paragraphs: [[DocxRun::plain("A")]],
          fill: Some("EEEEEE"),
        },
        {
          row_span: 1,
          col_span: 2,
          paragraphs: [[DocxRun::plain("BC")]],
          fill: None,
        },
      ],
    },
    {
      cells: [
        {
          row_span: 1,
          col_span: 1,
          paragraphs: [[DocxRun::plain("D")]],
          fill: None,
        },
        {
          row_span: 1,
          col_span: 1,
          paragraphs: [[DocxRun::plain("E")]],
          fill: None,
        },
      ],
    },
  ])
  assert_true(doc.add_image(tiny_png(), budget, alt="logo"))
  let bytes = doc.build(budget)
  let probed = @probe.probe_bytes(bytes)
  assert_eq(probed.format, @probe.Docx)
  assert_eq(probed.status, @probe.Ok)
  let opc = @opc.Package::open(bytes, budget.to_archive_budget())
  defer opc.close()
  let xml_text = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(xml_text.contains("Heading1"))
  assert_true(xml_text.contains("<w:gridSpan w:val=\"2\"/>"))
  assert_true(xml_text.contains("<w:vMerge w:val=\"restart\"/>"))
  assert_true(xml_text.contains("<w:vMerge/>"))
  assert_true(xml_text.contains("r:embed=\"img1\""))
  assert_true(opc.read("word/numbering.xml").length() > 0)
  assert_eq(opc.read("word/media/image1.png"), tiny_png())
}

///|
test "XlsxBuilder emits valid OPC XLSX with types, formulas, cached values, formats, and merges" {
  let budget = ImportBudget::default()
  let wb = XlsxBuilder::new()
  let s1 = wb.add_sheet("Sales:Q1/2026")
  s1.set_cell(0, 0, Text("Item"), bold=true)
  s1.set_cell(0, 1, Number(42.5), num_fmt="#,##0.00")
  s1.set_cell(0, 2, Bool(true))
  s1.set_cell(0, 3, Error("#DIV/0!"))
  s1.set_cell(
    1,
    1,
    Formula(
      expr="SUM(B1:B1)",
      cached_num=Some(42.5),
      cached_str=None,
      cached_bool=None,
      cached_err=None,
    ),
  )
  s1.add_merge(2, 0, 2, 2)
  let bytes = wb.build(budget)
  let probed = @probe.probe_bytes(bytes)
  assert_eq(probed.format, @probe.Xlsx)
  assert_eq(probed.status, @probe.Ok)
  let opc = @opc.Package::open(bytes, budget.to_archive_budget())
  defer opc.close()
  let sheet_xml = @utf8.decode(opc.read("xl/worksheets/sheet1.xml")[:])
  assert_true(sheet_xml.contains("<f>SUM(B1:B1)</f><v>42.5</v>"))
  assert_true(sheet_xml.contains("mergeCell ref=\"A3:C3\""))
  let sst_xml = @utf8.decode(opc.read("xl/sharedStrings.xml")[:])
  assert_true(sst_xml.contains("Item"))
  let styles_xml = @utf8.decode(opc.read("xl/styles.xml")[:])
  assert_true(styles_xml.contains("formatCode=\"#,##0.00\""))
}

///|
test "PptxBuilder emits valid OPC PPTX with shapes, connectors, tables, images, notes, and theme" {
  let budget = ImportBudget::default()
  let pres = PptxBuilder::new()
  pres.set_theme_color("accent1", "#123456")
  let slide = pres.add_slide(name="Intro")
  slide.add_text_shape(
    100000L,
    100000L,
    2000000L,
    600000L,
    "Hello Slide",
    fill="FFFFFF",
  )
  slide.add_connector(0L, 0L, 914400L, 914400L, stroke="FF0000")
  slide.add_table(0L, 1000000L, 3000000L, 800000L, [["H1", "H2"], ["V1", "V2"]])
  assert_true(
    slide.add_image(tiny_png(), budget, 0L, 2000000L, 500000L, 500000L),
  )
  slide.set_notes("Speaker note")
  let bytes = pres.build(budget)
  let probed = @probe.probe_bytes(bytes)
  assert_eq(probed.format, @probe.Pptx)
  assert_eq(probed.status, @probe.Ok)
  let opc = @opc.Package::open(bytes, budget.to_archive_budget())
  defer opc.close()
  let s1 = @utf8.decode(opc.read("ppt/slides/slide1.xml")[:])
  assert_true(s1.contains("Hello Slide"))
  assert_true(s1.contains("p:cxnSp"))
  assert_true(s1.contains("a:tbl"))
  assert_true(s1.contains("r:embed=\"img1\""))
  let theme = @utf8.decode(opc.read("ppt/theme/theme1.xml")[:])
  assert_true(theme.contains("123456"))
  let notes = @utf8.decode(opc.read("ppt/notesSlides/notesSlide1.xml")[:])
  assert_true(notes.contains("Speaker note"))
}

///|
test "HTML sanitizer and MIME/charset decoders enforce zero-network safety" {
  let budget = ImportBudget::default()
  let collector = ImportCollector::new()
  let builder = DocxBuilder::new()
  let html = "<h1>Title</h1><script>alert(1)</script><p onclick=\"evil()\">Safe <a href=\"javascript:bad()\">link</a> <b>bold</b></p><img src=\"https://tracker.example/pixel.gif\"/><img src=\"data:text/html;base64,PHNjcmlwdD4=\"/>"
  append_sanitized_html(html, builder, budget, collector, "ch1.html", _ => None)
  let bytes = builder.build(budget)
  let opc = @opc.Package::open(bytes, budget.to_archive_budget())
  defer opc.close()
  let doc_xml = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(doc_xml.contains("Title"))
  assert_true(doc_xml.contains("Safe"))
  assert_true(doc_xml.contains("bold"))
  assert_true(!doc_xml.contains("alert(1)"))
  assert_true(!doc_xml.contains("evil()"))
  assert_true(!doc_xml.contains("javascript:"))
  assert_true(
    collector.loss_report.iter().any(l => l.code == "active-content-stripped"),
  )
  assert_true(
    collector.loss_report.iter().any(l => l.code == "remote-image-blocked"),
  )
  assert_true(
    collector.loss_report.iter().any(l => l.code == "unsafe-uri-stripped"),
  )

  // Charset & quoted-printable decoding
  let qp = decode_quoted_printable(b"Caf=C3=A9=\r\n!")
  let (utf8_text, fb1) = decode_charset(qp, "utf-8")
  assert_eq(utf8_text, "Café!")
  assert_true(!fb1)
  let (win_text, fb2) = decode_charset(b"\x80\x93\x96\x94", "windows-1252")
  assert_eq(win_text, "\u{20AC}\u{201C}\u{2013}\u{201D}")
  assert_true(!fb2)
  assert_eq(decode_mime_words("=?UTF-8?B?SGVsbG8=?="), "Hello")
  assert_eq(
    resolve_zip_path("OEBPS/text", "../images/a.png"),
    Some("OEBPS/images/a.png"),
  )
  assert_eq(
    resolve_zip_path("OEBPS/text", "../../rootfile.xml"),
    Some("rootfile.xml"),
  )
  assert_eq(resolve_zip_path("OEBPS/text", "../../../etc/passwd"), None)
  assert_eq(resolve_zip_path("", "https://example.com/x"), None)
  // Pixel budget overflow rejects image cleanly without panic.
  let tiny_budget = { ..ImportBudget::default(), max_pixels: 4L, }
  assert_true(validate_image(tiny_png(), tiny_budget, part="logo.png") is None)
}

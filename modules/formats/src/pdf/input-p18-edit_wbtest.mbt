///|
fn p18_control_pdf(font_bytes : Bytes, shared~ : Bool = false) -> Bytes raise {
  let document = @pdflite.pdf_document_empty()
  document.set_version(1, 7)
  document.set_root(1)
  document.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  let objects = [
    dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(1)),
      ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
    ]),
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 320, 160)),
      ("Resources", dict([("Font", dict([("F", @syntax.PdfIndirect(5))]))])),
      ("Contents", @syntax.PdfIndirect(4)),
    ]),
    stream(
      b"BT /F 12 Tf 1 0 0 1 20 120 Tm (The first original line) Tj 0 -16 Td (Second line of the text) Tj 0 -40 Td (Unchanged footer) Tj ET\n",
      [],
    ),
    dict([
      ("Type", tag("Font")),
      ("Subtype", tag("TrueType")),
      ("BaseFont", tag("Arimo")),
      ("Encoding", tag("WinAnsiEncoding")),
      ("FirstChar", @syntax.PdfInteger(32)),
      ("LastChar", @syntax.PdfInteger(126)),
      ("Widths", @syntax.PdfArray(Array::make(95, @syntax.PdfInteger(650)))),
      ("FontDescriptor", @syntax.PdfIndirect(6)),
    ]),
    dict([
      ("Type", tag("FontDescriptor")),
      ("FontName", tag("Arimo")),
      ("Flags", @syntax.PdfInteger(32)),
      ("FontBBox", pdf_rectangle(-100, -250, 1000, 950)),
      ("Ascent", @syntax.PdfInteger(800)),
      ("Descent", @syntax.PdfInteger(-200)),
      ("CapHeight", @syntax.PdfInteger(700)),
      ("ItalicAngle", @syntax.PdfInteger(0)),
      ("StemV", @syntax.PdfInteger(80)),
      ("FontFile2", @syntax.PdfIndirect(7)),
    ]),
    stream(font_bytes, [("Length1", @syntax.PdfInteger(font_bytes.length()))]),
  ]
  if shared {
    let source = objects[4 - 1]
    guard source is PdfStreamObject(content) else {
      abort("Expected source content stream")
    }
    let resources = dict([("Font", dict([("F", @syntax.PdfIndirect(5))]))])
    let forms = dict([("XObject", dict([("Shared", @syntax.PdfIndirect(8))]))])
    objects[2] = dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 660, 160)),
      ("Resources", forms),
      ("Contents", @syntax.PdfIndirect(4)),
    ])
    objects[3] = stream(b"q /Shared Do Q q 1 0 0 1 330 0 cm /Shared Do Q", [])
    objects.push(
      @syntax.pdf_stream(
        dict([
          ("Type", tag("XObject")),
          ("Subtype", tag("Form")),
          ("BBox", pdf_rectangle(0, 0, 320, 160)),
          ("Resources", resources),
          (
            "Length",
            @syntax.PdfInteger(stream_bytes(document, source).length()),
          ),
        ]),
        content.data,
      ),
    )
  }
  for index, object in objects {
    document.add_object_given_number(index + 1, object)
  }
  @pdflite.pdf_write_document(document)
}

///|
test "PDF P18 reflow isolates one of two calls to a shared source Form" {
  guard @env.get_env_var("WASMOFFICE_P18_TEST_FONT") is Some(path) else {
    return
  }
  let original = p18_control_pdf(@fs.read_file_to_bytes(path), shared=true)
  let source = PdfSession::open(original, PdfBudget::default())
  defer source.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let page = source.pages[0].id
  let objects = source.objects(0, page, probe, Map([])).objects
  assert_eq(objects.length(), 4)
  let before = objects[0]
  assert_eq(before.readOnlyReason, "")
  let spec : PdfTextSpec = {
    placement: before.placement,
    text: "Reflow into the original two lines",
    font: before.font,
    size: before.size,
    color: before.color,
    foreground: true,
    role: "text",
  }
  ignore(source.replace_source_text(0, page, before.id, spec, probe, Map([])))
  let saved = source.save(1)
  let reopened = PdfSession::open(saved, PdfBudget::default())
  defer reopened.close()
  let shown = reopened.extract(0, page, probe, Map([])).text
  assert_true(shown.contains("Reflow"))
  assert_true(shown.contains("The first original line"))
  assert_eq(shown.split("Unchanged footer").count(), 3)
  assert_eq(shown.split("Second line of the text").count(), 2)
  ignore(source.undo_edit(1, false))
  assert_eq(source.save(2), original)
  ignore(source.undo_edit(2, true))
  assert_eq(source.save(3), saved)
  if @env.get_env_var("WASMOFFICE_REFLOW_FORM_FIXTURE") is Some(path) {
    @fs.write_bytes_to_file(path, saved)
  }
}

///|
test "PDF P18 reflow preserves the original font, following text, and undo" {
  guard @env.get_env_var("WASMOFFICE_P18_TEST_FONT") is Some(path) else {
    return
  }
  let original = p18_control_pdf(@fs.read_file_to_bytes(path))
  let source = PdfSession::open(original, PdfBudget::default())
  defer source.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let page = source.pages[0].id
  let objects = source.objects(0, page, probe, Map([]))
  assert_eq(objects.objects.length(), 2)
  let selection = objects.objects[0]
  assert_eq(selection.readOnlyReason, "")
  let spec : PdfTextSpec = {
    placement: selection.placement,
    text: "Reflow into the original two lines",
    font: selection.font,
    size: selection.size,
    color: selection.color,
    foreground: true,
    role: "text",
  }
  for
    bad in [
      "Unsupported character: 中", "A text block that cannot possibly fit in the original two lines of this isolated text block.",
    ] {
    try
      source.replace_source_text(
        0,
        page,
        selection.id,
        { ..spec, text: bad, },
        probe,
        Map([]),
      )
    catch {
      @failure.Failure(code="invalid-text" | "text-overflow", ..) => ()
      error => raise error
    } noraise {
      _ => fail("Expected atomic rejection")
    }
    assert_eq(source.save(0), original)
  }
  ignore(
    source.replace_source_text(0, page, selection.id, spec, probe, Map([])),
  ) catch {
    @failure.Failure(code~, message~, ..) => fail("\{code}: \{message}")
  }
  let updated = source.save(1)
  let reopened = PdfSession::open(updated, PdfBudget::default())
  defer reopened.close()
  let shown = reopened.extract(0, page, probe, Map([])).text
  assert_true(shown.contains("Reflow"))
  assert_true(shown.contains("Unchanged footer"))
  assert_false(shown.contains("Second line"))
  ignore(source.undo_edit(1, false))
  assert_eq(source.save(2), original)
  ignore(source.undo_edit(2, true))
  assert_eq(source.save(3), updated)
  if @env.get_env_var("WASMOFFICE_REFLOW_FIXTURE") is Some(path) {
    @fs.write_bytes_to_file(path, updated)
  }
}

///|
test "PDF P18 FreeText and measurement store appearance, style, and distance" {
  let source = PdfSession::open(
    recovery_test_pdf(annotation="/Resources <<>>"),
    PdfBudget::default(),
  )
  defer source.close()
  let page = source.pages[0].id
  let placement : PdfPlacement = {
    x: 1,
    y: 1,
    width: 28,
    height: 28,
    rotation: 0,
  }
  let spec : PdfDrawingAnnotation = {
    kind: "FreeText",
    placement,
    color: "19374B",
    opacity: 1,
    border: 1,
    points: [],
    author: "",
    text: "Note",
    arrow: false,
  }
  ignore(
    source.add_drawing_annotation(0, page, spec, appearance={
      textSize: Some(8),
      fill: Some("FEF0C0"),
      startCap: None,
      endCap: None,
      measure: None,
    }),
  )
  let refs = source.page_annotation_index(source.pages[0]).references
  let text = resolve(source.document, refs[0])
  assert_true(raw(text, "DA") is PdfString(_))
  assert_true(get(source.document, text, "DR") is PdfDictionary(_))
  assert_true(widget_normal(source.document, text) is PdfStreamObject(_))
  ignore(
    source.add_drawing_annotation(
      1,
      page,
      { ..spec, kind: "Line", points: [5, 10, 25, 10], },
      appearance={
        textSize: None,
        fill: None,
        startCap: Some("ClosedArrow"),
        endCap: Some("OpenArrow"),
        measure: Some({ unit: "mm", unitsPerPoint: 0.5, }),
      },
    ),
  )
  let refs = source.page_annotation_index(source.pages[0]).references
  let measure = resolve(source.document, refs[1])
  assert_eq(line_caps(measure), ("ClosedArrow", "OpenArrow"))
  assert_eq(pdf_text_string(raw(measure, "Contents")), "10 mm")
  assert_true(widget_normal(source.document, measure) is PdfStreamObject(_))
  let saved = source.save(2)
  ignore(source.undo_edit(2, false))
  assert_eq(
    source.page_annotation_index(source.pages[0]).references.length(),
    1,
  )
  ignore(source.undo_edit(3, true))
  assert_eq(source.save(4), saved)
}

///|
test "PDF P18 upstream NeedAppearances saves a populated normal stream" {
  guard @env.get_env_var("WASMOFFICE_P18_GOLDEN") is Some(root) &&
    @env.get_env_var("WASMOFFICE_P18_TEST_FONT") is Some(font_path) else {
    return
  }
  let original = @fs.read_file_to_bytes(
    root + "/pdfjs/test/pdfs/annotation-tx.pdf",
  )
  let source = PdfSession::open(original, PdfBudget::default())
  defer source.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  ignore(probe.add_font(@fs.read_file_to_bytes(font_path), "test-arimo"))
  let profile = Map([("*", "test-arimo")])
  let field = source.fields()[0]
  assert_true(field.needAppearances)
  assert_eq(field.value, Json("tx annotation"))
  let widget = source.document.lookup_object_or_null(field.widgets[0].0)
  assert_true(widget_normal(source.document, widget) is PdfNull)
  let page = source.pages[0].id
  let display = source.build_display(
    page,
    probe,
    profile,
    @layout.Images::new(),
  )
  assert_true(display.displayComplete)
  display.probe.close()
  assert_eq(source.save(0), original)
  ignore(source.set_field(0, field.id, Json("new value"), probe, profile))
  let saved = source.save(1)
  let reopened = PdfSession::open(saved, PdfBudget::default())
  defer reopened.close()
  let field = reopened.fields()[0]
  assert_eq(field.value, Json("new value"))
  let widget = reopened.document.lookup_object_or_null(field.widgets[0].0)
  assert_true(widget_normal(reopened.document, widget) is PdfStreamObject(_))
}

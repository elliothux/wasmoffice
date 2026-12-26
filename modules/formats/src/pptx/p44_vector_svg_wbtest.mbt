///|
test "PPTX InsertSvgImage embeds fallback PNG, SVG media, svgBlip, and preserves svgBlip across opacity edits" {
  let budget = @archive.Budget::default()
  let session = Session::create(budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let pixels : Bytes = [20, 120, 220, 255, 20, 120, 220, 255]
  let png = @image.encode_png(2, 1, pixels)
  let svg : Bytes = b"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><circle cx=\"12\" cy=\"12\" r=\"10\" fill=\"#2563EB\"/></svg>"
  p19_test_edit(session, probe, InsertSvgImage(png, svg, 40, 40, 96, 96))
  let slide_part = session.selection.slide
  let object_id = session.selection.object
  p19_test_edit(session, probe, ImageOpacity(0.6))
  let saved = session.save(session.revision)
  let reopened = Session::open(saved, budget)
  defer reopened.close()
  let mut has_svg_media = false
  let mut has_png_media = false
  for _, name in reopened.opc.names {
    if name.has_prefix("ppt/media/") && name.has_suffix(".svg") {
      has_svg_media = true
    }
    if name.has_prefix("ppt/media/") && name.has_suffix(".png") {
      has_png_media = true
    }
  }
  assert_true(has_png_media)
  assert_true(has_svg_media)
  let slide_doc = reopened.opc.xml(slide_part)
  let slide_root : Ref = {
    tree: Tree::new(slide_part, slide_doc),
    node: slide_doc.nodes()[0],
  }
  let slide_xml = source_xml(slide_root)
  assert_true(slide_xml.contains("svgBlip"))
  assert_true(slide_xml.contains("alphaModFix"))
  let types_doc = reopened.opc.xml("[Content_Types].xml")
  let types_root : Ref = {
    tree: Tree::new("[Content_Types].xml", types_doc),
    node: types_doc.nodes()[0],
  }
  assert_true(source_xml(types_root).contains("image/svg+xml"))
  let rels_part = relationship_part(slide_part)
  let rels_doc = reopened.opc.xml(rels_part)
  let rels_root : Ref = {
    tree: Tree::new(rels_part, rels_doc),
    node: rels_doc.nodes()[0],
  }
  assert_true(source_xml(rels_root).contains(".svg"))
  let object = reopened.current().object(object_id)
  assert_eq(reopened.image_content(object.image.unwrap()), png)
  assert_true((object.opacity - 0.6).abs() < 0.01)
}

///|
test "PPTX InsertSvgImage rejects invalid SVG payload" {
  let budget = @archive.Budget::default()
  let session = Session::create(budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let pixels : Bytes = [20, 120, 220, 255, 20, 120, 220, 255]
  let png = @image.encode_png(2, 1, pixels)
  let code = try {
    ignore(
      session.edit_objects(
        session.revision,
        InsertSvgImage(png, b"not an svg", 20, 20, 60, 60),
        probe,
        Map([]),
      ),
    )
    ""
  } catch {
    @failure.Failure(code~, ..) => code
  }
  assert_eq(code, "invalid-operation")
}

///|
test "PPTX InsertCustomShape emits editable a:custGeom and round-trips cleanly" {
  let budget = @archive.Budget::default()
  let session = Session::create(budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let commands : Array[CustomPathCommand] = [
    MoveTo(0, 0),
    CubicTo(3000, 0, 7000, 10000, 10000, 5000),
    LineTo(10000, 10000),
    QuadTo(5000, 12000, 0, 10000),
    Close,
  ]
  p19_test_edit(
    session,
    probe,
    InsertCustomShape(40, 60, 180, 120, 10000, 12000, commands, ""),
  ) catch {
    @failure.Failure(code~, message~, ..) => fail("insert: \{code}: \{message}")
  }
  let slide_part = session.selection.slide
  let object_id = session.selection.object
  p19_test_edit(session, probe, Fill(Some("2563EB")))
  p19_test_edit(session, probe, Stroke(Some("1E40AF"), 2.0))
  let saved = session.save(session.revision)
  let reopened = Session::open(saved, budget) catch {
    @failure.Failure(code~, message~, ..) => fail("open: \{code}: \{message}")
  }
  defer reopened.close()
  let object = reopened.current().object(object_id)
  assert_true(object.custom is Some(_))
  let slide_doc = reopened.opc.xml(slide_part)
  let slide_root : Ref = {
    tree: Tree::new(slide_part, slide_doc),
    node: slide_doc.nodes()[0],
  }
  let slide_xml = source_xml(slide_root)
  assert_true(slide_xml.contains("<a:custGeom>"))
  assert_true(slide_xml.contains("<a:cubicBezTo>"))
  assert_true(slide_xml.contains("<a:quadBezTo>"))
  assert_true(slide_xml.contains("<a:lnTo>"))
  assert_true(slide_xml.contains("<a:close/>"))
}

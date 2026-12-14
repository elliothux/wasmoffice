///|
test "PPTX imported gradient without direction retains linear RGB, gamma and opacity" {
  let gradient =
    #|<a:gradFill><a:gsLst>
    #|<a:gs pos="0"><a:srgbClr val="804020"><a:gamma/><a:shade val="50000"/><a:invGamma/></a:srgbClr></a:gs>
    #|<a:gs pos="100000"><a:scrgbClr r="25000" g="50000" b="100000"><a:alpha val="50000"/></a:scrgbClr></a:gs>
    #|</a:gsLst></a:gradFill>
  let shape = p19_test_rect("2", 20, 30, 160, 100).replace(
    old="<a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill>",
    new=gradient,
  )
  let session = p19_test_slide(shape, @archive.Budget::default())
  defer session.close()
  let object = session.current().objects[0]
  assert_eq(object.diagnostic, "")
  guard object.gradient is Some(Linear(stops, 0.0, false)) else {
    fail("Expected a horizontal gradient")
  }
  assert_eq(stops.map(stop => stop.color), ["402010", "88bbff"])
  assert_eq(stops.map(stop => stop.opacity), [1.0, 0.5])
  assert_true(source_xml(object.source).contains(gradient))
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let print = session.print_layout(0, false, false, probe, Map([]))
  assert_true(
    print.pages[0].primitives.any(primitive => {
      primitive is GradientRectangle(_, actual) && actual == stops
    }),
  )
  let invalid = p19_test_slide(
    shape.replace(old="<a:gamma/>", new="<a:gamma val=\"1\"/>"),
    @archive.Budget::default(),
  )
  defer invalid.close()
  assert_eq(
    invalid.current().objects[0].diagnostic,
    "Unsupported gradient color transform",
  )
}

///|
test "PPTX imported gradient outline paints the lowest stop and retains native gradient markup" {
  let pen =
    #|<a:ln w="12700" cap="flat" cmpd="sng" algn="ctr"><a:gradFill><a:gsLst>
    #|<a:gs pos="90000"><a:srgbClr val="FF9900"/></a:gs>
    #|<a:gs pos="10000"><a:srgbClr val="153A67"/></a:gs>
    #|</a:gsLst><a:lin ang="5400000" scaled="1"/></a:gradFill></a:ln>
  let box = p19_test_rect("2", 20, 30, 160, 100).replace(
    old="<a:ln w=\"12700\"><a:solidFill><a:srgbClr val=\"000000\"/></a:solidFill></a:ln>",
    new=pen,
  )
  let session = p19_test_slide(box, @archive.Budget::default())
  defer session.close()
  let raw = session.save(0)
  let object = session.current().objects[0]
  assert_eq(object.stroke, "153a67")
  assert_eq(object.read_only, "Gradient outline uses the first stop color")
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let print = session.print_layout(0, false, false, probe, Map([]))
  assert_true(
    print.pages[0].primitives.any(p => p is Path(_, _, "153a67", 1.0, _)),
  )
  assert_eq(session.save(0), raw)
  let compound = p19_test_slide(
    box.replace(old="cmpd=\"sng\"", new="cmpd=\"dbl\""),
    @archive.Budget::default(),
  )
  defer compound.close()
  assert_eq(compound.current().objects[0].stroke, "")
  assert_eq(
    compound.current().objects[0].read_only,
    "Gradient outline is preserved without paint",
  )
}

///|
test "PPTX paints a bounded radial target as a read-only gradient" {
  let fill =
    #|<a:gradFill><a:gsLst>
    #|<a:gs pos="0"><a:srgbClr val="163457"/></a:gs>
    #|<a:gs pos="100000"><a:srgbClr val="6980AF"/></a:gs>
    #|</a:gsLst><a:path path="circle"><a:fillToRect l="20000" b="75000"/></a:path></a:gradFill>
  let markup = p19_test_rect("2", 20, 30, 160, 100).replace(
    old="<a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill>",
    new=fill,
  )
  let session = p19_test_slide(markup, @archive.Budget::default())
  defer session.close()
  let source = session.save(0)
  let object = session.current().objects[0]
  assert_true(object.approximate)
  assert_eq(
    object.diagnostic,
    "Path gradient uses centered circular interpolation",
  )
  assert_eq(
    object.read_only,
    "Path gradient uses centered circular interpolation",
  )
  assert_true(source_xml(object.source).contains(fill))
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let print = session.print_layout(0, false, false, probe, Map([]))
  assert_true(
    print.pages[0].primitives.any(primitive => {
      primitive is RadialGradientRectangle(_, stops) &&
      stops.map(stop => stop.color) == ["163457", "6980af"]
    }),
  )
  assert_eq(session.save(0), source)
}

///|
test "PPTX keeps a native connector pose when the target only approximates its shadow" {
  let part = "ppt/slides/slide1.xml"
  let target = p19_test_rect("2", 20, 30, 160, 100).replace(
    old="</p:spPr>",
    new="<a:effectLst><a:outerShdw sx=\"80000\" dist=\"12700\"><a:srgbClr val=\"000000\"/></a:outerShdw></a:effectLst></p:spPr>",
  )
  let start : ConnectorEnd = { x: 180, y: 80, target: part + "#2", site: 3, }
  let end : ConnectorEnd = { x: 250, y: 140, target: "", site: 0, }
  for
    (endpoint, reason) in [
      (start, ConnectorPaintTargetReason),
      ({ ..start, x: 190, }, "Unsupported shape connection site"),
      ({ ..start, site: 11, }, "Unsupported shape connection site"),
    ] {
    let link = connector_markup("3", "curved2", endpoint, end)
    let session = p19_test_slide(target + link, @archive.Budget::default())
    defer session.close()
    let slide = session.current()
    let object = slide.object(part + "#2")
    let connector = slide.object(part + "#3")
    assert_true(object.approximate)
    assert_eq(object.connection_site_count(), 0)
    assert_eq(connector.read_only, reason)
    assert_true(connector.connector_ends() == (endpoint, end))
    assert_eq(
      connector.diagnostic,
      if reason == ConnectorPaintTargetReason {
        ""
      } else {
        reason
      },
    )
  }
}

///|
test "PPTX prints an inert click sound without treating it as a PDF navigation link" {
  let shape = p19_test_rect("2", 20, 30, 160, 100).replace(
    old="name=\"rect 2\"/>",
    new="name=\"rect 2\"><a:hlinkClick xmlns:r=\"\{relationship_uri}\" r:id=\"\" action=\"ppaction://noaction\"><a:snd r:embed=\"rId3\" name=\"click.wav\"/></a:hlinkClick></p:cNvPr>",
  )
  let budget = @archive.Budget::default()
  let session = p19_test_slide(shape, budget)
  defer session.close()
  let source = session.save(0)
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let print = session.print_layout(0, false, false, probe, Map([]))
  assert_eq(print.pages.length(), 1)
  assert_eq(print.links.length(), 0)
  assert_eq(session.save(0), source)
  assert_eq(
    session.show_links(session.current(), session.relationships())[0].reason,
    "Extended hyperlink actions are protected",
  )
  let navigation = p19_test_slide(
    shape.replace(old="ppaction://noaction", new="ppaction://hlinksldjump"),
    budget,
  )
  defer navigation.close()
  try navigation.print_layout(0, false, false, probe, Map([])) catch {
    @failure.Failure(code="unsupported-pdf", message~, ..) =>
      assert_eq(message, "Extended hyperlink actions are protected")
    error => raise error
  } noraise {
    _ => fail("An extended hyperlink must remain protected")
  }
}

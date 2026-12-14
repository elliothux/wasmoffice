///|
fn p19_test_edit(
  session : Session,
  probe : @layout.TextProbe,
  edit : ObjectEdit,
) -> Unit raise @failure.Failure {
  ignore(session.edit_objects(session.revision, edit, probe, Map([])))
}

///|
fn p19_test_slide(markup : String, budget : @archive.Budget) -> Session raise {
  let blank = Session::create(budget)
  defer blank.close()
  let opc = @opc.Package::open(blank.save(0), budget)
  defer opc.close()
  let part = "ppt/slides/slide1.xml"
  let original = @utf8.decode(opc.read(part))
  let body = original.replace(old="</p:spTree>", new=markup + "</p:spTree>")
  Session::open(opc.save(Map([(part, @utf8.encode(body))])), budget)
}

///|
fn p19_test_rect(
  id : String,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> String raise @failure.Failure {
  object_markup(id, "rect", x, y, w, h, "").replace(
    old=object_text_markup(""),
    new="",
  )
}

///|
test "PPTX merge writes custom geometry and preserves native transaction history" {
  p19_test_merge() catch {
    @failure.Failure(code~, message~, ..) => fail("\{code}: \{message}")
    error => raise error
  }
}

///|
fn p19_test_merge() -> Unit raise {
  let budget = @archive.Budget::default()
  let session = p19_test_slide(
    p19_test_rect("2", 20, 30, 100, 70) + p19_test_rect("3", 70, 30, 100, 70),
    budget,
  )
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let slide = session.selection.slide
  let first = slide + "#2"
  let second = slide + "#3"
  let original = session.save(session.revision)
  ignore(
    session.select(
      session.revision,
      slide,
      first,
      "object",
      0,
      0,
      objects=Some([first, second]),
    ),
  )
  p19_test_edit(session, probe, MergeShapes(@layout.Union))
  let after = session.current()
  assert_eq(after.objects.length(), 1)
  let merged = after.object(first)
  assert_eq(merged.preset, "custom")
  assert_eq(merged.geometry.unwrap().width, 150)
  assert_true(object_hit(merged, 160, 65, 0))
  assert_false(object_hit(merged, 171, 65, 0))
  let saved = session.save(session.revision)
  let reopened = Session::open(saved, budget)
  defer reopened.close()
  assert_eq(reopened.current().object(first).preset, "custom")
  ignore(session.undo(session.revision))
  assert_eq(session.save(session.revision), original)
  ignore(session.undo(session.revision, redo=true))
  assert_eq(session.save(session.revision), saved)
}

///|
test "PPTX elbow and curved connectors reroute after an obstacle moves and reopen with native bends" {
  p19_test_connector() catch {
    @failure.Failure(code~, message~, ..) => fail("\{code}: \{message}")
    error => raise error
  }
}

///|
fn p19_test_connector() -> Unit raise {
  for kind in ["elbow", "curved"] {
    let budget = @archive.Budget::default()
    let session = p19_test_slide(p19_test_rect("2", 170, 300, 100, 80), budget)
    defer session.close()
    let probe = @layout.TextProbe::new()
    defer probe.close()
    let obstacle = session.selection.slide + "#2"
    let start : ConnectorEnd = { x: 30, y: 30, target: "", site: 0, }
    let end : ConnectorEnd = { x: 430, y: 250, target: "", site: 0, }
    p19_test_edit(session, probe, InsertConnector(kind, start, end))
    let connector = session.selection.object
    let slide = session.selection.slide
    let before = session.save(session.revision)
    let previous = session.current().object(connector).adjustments
    ignore(session.select(session.revision, slide, obstacle, "object", 0, 0))
    let gesture = session.begin_gesture(session.revision, "transform")
    ignore(session.transform(session.revision, gesture, 170, 100, 100, 80))
    ignore(session.finish(session.revision, gesture, probe, Map([])))
    let next = session.current().object(connector)
    let g = next.geometry.unwrap()
    assert_true(next.adjustments != previous)
    let box : @layout.Border = { x: 140, y: 70, width: 100, height: 80, }
    assert_true(connector_route_clear(next.connector_route_points(g), [box]))
    assert_true(next.connector_ends() == (start, end))
    let saved = session.save(session.revision)
    let reopened = Session::open(saved, budget)
    defer reopened.close()
    assert_eq(
      reopened.current().object(connector).adjustments,
      next.adjustments,
    )
    ignore(session.undo(session.revision))
    assert_eq(session.save(session.revision), before)
    ignore(session.undo(session.revision, redo=true))
    assert_eq(session.save(session.revision), saved)
  }
}

///|
test "PPTX preset picture crop and recoloring preserve the original image and alpha" {
  let budget = @archive.Budget::default()
  let session = Session::create(budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let pixels : Bytes = [255, 0, 0, 125, 255, 255, 255, 255]
  let png = @image.encode_png(2, 1, pixels)
  p19_test_edit(session, probe, InsertImage(png, 20, 20, 160, 80))
  let id = session.selection.object
  let before = session.save(session.revision)
  let original = session.current().object(id)
  p19_test_edit(session, probe, ImageCropShape("ellipse"))
  p19_test_edit(session, probe, ImageRecolor([Grayscale, Bilevel(50000)]))
  let picture = session.current().object(id)
  let key = picture.image.unwrap()
  assert_eq(picture.preset, "ellipse")
  assert_eq(raster_source_key(key), original.image.unwrap())
  assert_eq(picture.crop, original.crop)
  assert_eq(apply_raster_effects(key, pixels), [
    0, 0, 0, 125, 255, 255, 255, 255,
  ])
  let reopened = Session::open(session.save(session.revision), budget)
  defer reopened.close()
  assert_eq(reopened.current().object(id).image.unwrap(), key)
  assert_eq(reopened.current().object(id).preset, "ellipse")
  ignore(session.undo(session.revision))
  ignore(session.undo(session.revision))
  assert_eq(session.save(session.revision), before)
}

///|
test "PPTX managed preset handle commits into self-closing native preset markup" {
  let budget = @archive.Budget::default()
  let shape = p19_test_rect("2", 20, 30, 160, 100).replace(
    old="<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>",
    new="<a:prstGeom prst=\"wedgeEllipseCallout\"/>",
  )
  let session = p19_test_slide(shape, budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let slide = session.selection.slide
  let id = slide + "#2"
  let before = session.save(session.revision)
  ignore(session.select(session.revision, slide, id, "object", 0, 0))
  let initial = session.current().object(id).managed_adjustment_handles()[0]
  let gesture = session.begin_gesture(session.revision, "adjustment")
  ignore(
    session.drag(session.revision, gesture, 24, -18, 1, candidate_only=true),
  )
  ignore(session.finish(session.revision, gesture, probe, Map([])))
  let next = session.current().object(id).managed_adjustment_handles()[0]
  assert_true((next.x - initial.x - 24).abs() < 0.01)
  assert_true((next.y - initial.y + 18).abs() < 0.01)
  let saved = session.save(session.revision)
  let reopened = Session::open(saved, budget)
  defer reopened.close()
  let after = reopened.current().object(id).managed_adjustment_handles()[0]
  assert_eq((after.x, after.y), (next.x, next.y))
  ignore(session.undo(session.revision))
  assert_eq(session.save(session.revision), before)
}

///|
test "PPTX glow, inner shadow, soft edge, reflection, and 3D share print geometry" {
  let budget = @archive.Budget::default()
  let effects = "<a:effectLst><a:glow rad=\"50800\"><a:srgbClr val=\"FF0000\"/></a:glow><a:innerShdw blurRad=\"25400\" dist=\"25400\" dir=\"0\"><a:srgbClr val=\"000000\"/></a:innerShdw><a:reflection dist=\"12700\" sy=\"-100000\" stA=\"45000\" endA=\"0\"/><a:softEdge rad=\"25400\"/></a:effectLst>"
  let projection = "<a:scene3d><a:camera prst=\"isometricTopUp\"/><a:lightRig rig=\"threePt\" dir=\"t\"/></a:scene3d><a:sp3d extrusionH=\"50800\" contourW=\"12700\"><a:bevelT w=\"25400\" h=\"25400\"/></a:sp3d>"
  let shape = p19_test_rect("2", 20, 30, 160, 100).replace(
    old="<a:ln w=\"12700\"><a:solidFill><a:srgbClr val=\"000000\"/></a:solidFill></a:ln>",
    new=effects + projection,
  )
  let session = p19_test_slide(shape, budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let object = session.current().objects[0]
  assert_eq(object.diagnostic, "")
  let effects = object.effects.unwrap()
  assert_eq(effects.masks().length(), 3)
  assert_true(effects.masks().all(effect => effect.image is Some(_)))
  let projection = object.projection.unwrap()
  assert_true(projection.matrix(object.geometry.unwrap()).c.abs() > 0.1)
  let printed = session.print_layout(
    session.revision,
    true,
    false,
    probe,
    Map([]),
  )
  let primitives = printed.pages[0].primitives
  assert_eq(primitives.filter(item => item is @layout.Image(_, _)).length(), 3)
  assert_true(
    primitives.any(item => item is @layout.Transform(matrix) && matrix.d == -1),
  )
  assert_true(primitives.any(item => item is @layout.Path(_, _, _, 1.0, _)))
}

///|
test "PPTX explicit front camera and unfilled shape preserve the flat silhouette" {
  let shape = p19_test_rect("2", 20, 30, 160, 100)
    .replace(
      old="<a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill>",
      new="<a:noFill/>",
    )
    .replace(
      old="</p:spPr>",
      new="<a:effectLst><a:innerShdw blurRad=\"50800\"><a:srgbClr val=\"000000\"/></a:innerShdw></a:effectLst><a:scene3d><a:camera prst=\"isometricTopUp\"><a:rot lat=\"0\" lon=\"0\" rev=\"0\"/></a:camera><a:lightRig rig=\"threePt\" dir=\"t\"/></a:scene3d><a:sp3d contourW=\"12700\"/></p:spPr>",
    )
  let session = p19_test_slide(shape, @archive.Budget::default())
  defer session.close()
  let object = session.current().objects[0]
  assert_eq(object.diagnostic, "")
  assert_true(object.projection is None)
  assert_true(object.effects.unwrap().inner.unwrap().image is None)
}

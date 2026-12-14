///|
test "PPTX custom guides can reassign a value in source order" {
  let geometry =
    #|<a:custGeom><a:gdLst>
    #|<a:gd name="position" fmla="val 10"/>
    #|<a:gd name="original" fmla="val position"/>
    #|<a:gd name="position" fmla="+- position 10 0"/>
    #|</a:gdLst>
    #|<a:pathLst><a:path><a:moveTo><a:pt x="original" y="0"/></a:moveTo><a:lnTo><a:pt x="position" y="h"/></a:lnTo></a:path></a:pathLst></a:custGeom>
  let input = p19_test_rect("2", 20, 30, 160, 100).replace(
    old="<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>",
    new=geometry,
  )
  let session = p19_test_slide(input, @archive.Budget::default())
  defer session.close()
  let shape = session.current().object(session.selection.slide + "#2")
  let frame = shape.custom.unwrap().resolve(160, 100)
  guard frame.paths[0].segments is [Move(before, 0.0), Line(after, _)] else {
    fail("Expected the native two-point path")
  }
  assert_true((before - 10.0 * 36000 / 12700).abs() < 0.001)
  assert_true((after - 20.0 * 36000 / 12700).abs() < 0.001)
}

///|
test "PPTX custom polar handle rotates its guide and preserves a locked shape" {
  let geometry =
    #|<a:custGeom>
    #|<a:avLst><a:gd name="radius" fmla="val 10"/><a:gd name="angle" fmla="val 0"/></a:avLst>
    #|<a:gdLst><a:gd name="dx1" fmla="cos radius angle"/><a:gd name="dy1" fmla="sin radius angle"/><a:gd name="px1" fmla="+- hc dx1 0"/><a:gd name="py1" fmla="+- vc dy1 0"/></a:gdLst>
    #|<a:ahLst><a:ahPolar gdRefR="radius" minR="5" maxR="25" gdRefAng="angle" minAng="0" maxAng="21599999"><a:pos x="px1" y="py1"/></a:ahPolar></a:ahLst>
    #|<a:cxnLst><a:cxn ang="angle"><a:pos x="px1" y="py1"/></a:cxn></a:cxnLst>
    #|<a:rect l="l" t="t" r="r" b="b"/>
    #|<a:pathLst><a:path><a:moveTo><a:pt x="0" y="0"/></a:moveTo><a:lnTo><a:pt x="px1" y="py1"/></a:lnTo><a:lnTo><a:pt x="0" y="h"/></a:lnTo><a:close/></a:path></a:pathLst>
    #|</a:custGeom>
  let input = p19_test_rect("2", 20, 30, 160, 100).replace(
    old="<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>",
    new=geometry,
  )
  let locked = p19_test_rect("3", 240, 30, 160, 100)
    .replace(
      old="<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>",
      new=geometry,
    )
    .replace(
      old="<p:cNvSpPr txBox=\"0\"/>",
      new="<p:cNvSpPr txBox=\"0\"><a:spLocks noAdjustHandles=\"1\"/></p:cNvSpPr>",
    )
  let budget = @archive.Budget::default()
  let session = p19_test_slide(input + locked, budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let slide = session.selection.slide
  let id = slide + "#2"
  let before = session.save(session.revision)
  ignore(session.select(session.revision, slide, id, "object", 0, 0))
  let radius = 10.0 * 36000 / 12700
  let gesture = session.begin_gesture(session.revision, "adjustment")
  ignore(
    session.drag(
      session.revision,
      gesture,
      -radius,
      radius,
      1,
      candidate_only=true,
    ),
  )
  ignore(session.finish(session.revision, gesture, probe, Map([])))
  let object = session.current().object(id)
  let frame = object.custom.unwrap().resolve(160, 100)
  assert_eq(frame.adjustments["radius"], 10)
  assert_true((frame.adjustments["angle"] - 5400000).abs() < 20)
  let (x, y) = frame.sites[0]
  assert_true((x - 80).abs() < 0.001 && (y - 50 - radius).abs() < 0.001)
  assert_eq(frame.site_angles[0], frame.adjustments["angle"])
  let saved = session.save(session.revision)
  let reopened = Session::open(saved, budget)
  defer reopened.close()
  assert_eq(
    reopened.current().object(id).local_connection_sites(),
    object.local_connection_sites(),
  )
  ignore(session.select(session.revision, slide, slide + "#3", "object", 0, 0))
  try session.begin_gesture(session.revision, "adjustment") catch {
    @failure.Failure(code="protected-content", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Locked custom adjustment must be rejected")
  }
  assert_eq(session.save(session.revision), saved)
  ignore(session.undo(session.revision))
  assert_eq(session.save(session.revision), before)
}

///|
test "PPTX picture soft edges retain source opacity, crop, and effect history" {
  let budget = @archive.Budget::default()
  let session = Session::create(budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let pixels : Bytes = [20, 120, 220, 128, 20, 120, 220, 128]
  let png = @image.encode_png(2, 1, pixels)
  p19_test_edit(session, probe, InsertImage(png, 20, 20, 160, 80))
  let id = session.selection.object
  p19_test_edit(session, probe, ImageCropShape("ellipse"))
  let before = session.save(session.revision)
  let settings : GraphicEffectSettings = {
    radius: 8,
    color: "223344",
    opacity: 0.6,
    distance: 2,
    direction: 90,
  }
  for kind in ["glow", "innerShdw", "reflection", "softEdge"] {
    p19_test_edit(session, probe, GraphicEffect(kind, Some(settings)))
  }
  let saved = session.save(session.revision)
  let reopened = Session::open(saved, budget)
  defer reopened.close()
  let object = reopened.current().object(id)
  assert_eq(object.preset, "ellipse")
  assert_eq(reopened.image_content(object.image.unwrap()), png)
  let effects = object.effects.unwrap()
  assert_true(effects.reflection is Some(_))
  assert_true(effects.masks().all(effect => effect.image is Some(_)))
  let image = effects.soft.unwrap().image.unwrap()
  let raster = reopened.decode_image_for_export(image.key).unwrap()
  let { width, height, rgba, .. } = raster
  let center = (height / 2 * width + width / 2) * 4
  let (_, _, original_pixels) = @image.decode_plain_raster(png).unwrap()
  assert_true(rgba[center:center + 4] == original_pixels[0:4])
  let row_start = height / 2 * width
  assert_eq(rgba[row_start * 4 + 3], 0)
  let mut feathered = false
  for column in 0..<width {
    let alpha = rgba[(row_start + column) * 4 + 3]
    feathered = feathered || (alpha > 0 && alpha < 128)
  }
  assert_true(feathered)
  for _ in 0..<4 {
    ignore(session.undo(session.revision))
  }
  assert_eq(session.save(session.revision), before)
  for _ in 0..<4 {
    ignore(session.undo(session.revision, redo=true))
  }
  assert_eq(session.save(session.revision), saved)
}

///|
test "PPTX run appearance writes native gradient, image, outline and effects" {
  p19_run_appearance() catch {
    @failure.Failure(code~, message~, ..) => fail("\{code}: \{message}")
    error => raise error
  }
}

///|
fn p19_run_appearance() -> Unit raise {
  let budget = @archive.Budget::default()
  let shape = object_markup("2", "rect", 20, 30, 160, 100, "Paint")
  let session = p19_test_slide(shape, budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let pixels : Bytes = [20, 120, 220, 255]
  let png = @image.encode_png(1, 1, pixels)
  p19_test_edit(session, probe, InsertImage(png, 300, 20, 160, 80))
  let key = session.current().object(session.selection.object).image.unwrap()
  let slide = session.selection.slide
  let id = slide + "#2"
  let original = session.save(session.revision)
  ignore(session.select(session.revision, slide, id, "text", 0, 2))
  let stops : Array[@layout.GradientStop] = [
    { position: 0, color: "225588", opacity: 1, },
    { position: 1, color: "882244", opacity: 0.8, },
  ]
  p19_run_format(session, TextGradient(Linear(stops, 35, true)))
  let runs = session.current().object(id).paragraphs[0].runs
  assert_eq(runs.map(run => run.text), ["Pa", "int"])
  assert_true(
    runs[0].paint.bind(paint => paint.fill) is Some(Linear(_, 35.0, true)),
  )
  assert_true(runs[1].paint is None)
  ignore(session.select(session.revision, slide, id, "text", 2, 5))
  p19_run_format(session, TextPicture(key))
  p19_run_format(session, TextOutline(Some("aabbee"), 2, 0.5))
  assert_eq(session.current().object(id).text_selection_reason(), "")
  let settings : GraphicEffectSettings = {
    radius: 3,
    color: "344567",
    opacity: 0.6,
    distance: 2,
    direction: 90,
  }
  for kind in ["outerShdw", "glow", "reflection"] {
    p19_run_format(session, TextEffect(kind, Some(settings)))
  }
  let saved = session.save(session.revision)
  let reopened = Session::open(saved, budget)
  defer reopened.close()
  let runs = reopened.current().object(id).paragraphs[0].runs
  assert_eq(runs.map(run => run.text), ["Pa", "int"])
  let paint = runs[1].paint.unwrap()
  assert_true(
    paint.fill is Some(Picture(resource, _, _, None, _)) && resource == key,
  )
  assert_eq(paint.outline, Some(("aabbee", 2, 0.5)))
  let markup = source_xml(runs[1].source.unwrap())
  assert_true(markup.contains("<a:outerShdw") && markup.contains("344567"))
  assert_eq(paint.glow.unwrap().blur, 3)
  assert_eq(paint.reflection.unwrap().start, 0.6)
  for _ in 0..<6 {
    ignore(session.undo(session.revision))
  }
  assert_eq(session.save(session.revision), original)
  for _ in 0..<6 {
    ignore(session.undo(session.revision, redo=true))
  }
  assert_eq(session.save(session.revision), saved)
  ignore(session.select(session.revision, slide, id, "text", 2, 5))
  p19_run_format(session, TextOutline(None, 0, 0))
  let object = session.current().object(id)
  assert_eq(object.text_selection_reason(), "")
  assert_true(object.paragraphs[0].runs[1].paint.unwrap().outline is None)
}

///|
fn p19_run_format(
  session : Session,
  appearance : TextAppearance,
) -> Unit raise @failure.Failure {
  let page = session.current()
  let object = page.object(session.selection.object)
  let appearance = session.resolve_text_appearance(appearance)
  let changes = text_format_changes(
    object,
    session.selection,
    Some(TextFormat::new(appearance~)),
  )
  let (candidate, edit) = session.prepare(page, changes)
  session.commit(candidate, edit, session.selection)
}

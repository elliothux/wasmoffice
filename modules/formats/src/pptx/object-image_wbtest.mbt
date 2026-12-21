///|
test "PPTX replace_object_image restores selection on no-op and preserves before selection at history cap" {
  let budget = @archive.Budget::default()
  let session = Session::create(budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let pixels_a : Bytes = [20, 120, 220, 255, 20, 120, 220, 255]
  let pixels_b : Bytes = [220, 40, 20, 255, 220, 40, 20, 255]
  let png_a = @image.encode_png(2, 1, pixels_a)
  let png_b = @image.encode_png(2, 1, pixels_b)
  p19_test_edit(session, probe, InsertImage(png_a, 20, 20, 120, 60))
  let slide = session.selection.slide
  let image_id = session.selection.object
  p19_test_edit(session, probe, InsertImage(png_a, 160, 20, 120, 60))
  let other_id = session.selection.object
  let previous = session.selection
  let rev_before_noop = session.revision
  ignore(session.replace_object_image(session.revision, slide, image_id, png_a))
  assert_eq(session.revision, rev_before_noop)
  assert_eq(session.selection.object, other_id)
  while session.history.length() < HistoryEntryLimit {
    ignore(
      session.edit_slides(
        session.revision,
        session.selection.slide,
        AddSlide,
        probe~,
        profile=Map([]),
      ),
    )
  }
  assert_eq(session.history.length(), HistoryEntryLimit)
  let prev_at_cap = session.selection
  let rev_at_cap = session.revision
  ignore(session.replace_object_image(session.revision, slide, image_id, png_b))
  assert_true(session.revision > rev_at_cap)
  assert_eq(session.history.length(), HistoryEntryLimit)
  let last = session.history[session.history.length() - 1]
  assert_eq(last.before.slide, prev_at_cap.slide)
  assert_eq(last.before.object, prev_at_cap.object)
  assert_eq(previous.object, other_id)
}

///|
test "PPTX image_span reports unsupported-package for modified in-memory images" {
  let budget = @archive.Budget::default()
  let session = Session::create(budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let pixels_a : Bytes = [20, 120, 220, 255, 20, 120, 220, 255]
  let pixels_b : Bytes = [220, 40, 20, 255, 220, 40, 20, 255]
  let png_a = @image.encode_png(2, 1, pixels_a)
  let png_b = @image.encode_png(2, 1, pixels_b)
  p19_test_edit(session, probe, InsertImage(png_a, 20, 20, 120, 60))
  let slide = session.selection.slide
  let image_id = session.selection.object
  let before_keys = session.image_keys(false, false)
  ignore(session.replace_object_image(session.revision, slide, image_id, png_b))
  let after_keys = session.image_keys(false, false)
  let new_key = after_keys.iter().find_first(k => !before_keys.contains(k))
  guard new_key is Some(key) else { fail("Expected replaced image key") }
  let code = try {
    ignore(session.image_span(key))
    ""
  } catch {
    @failure.Failure(code~, ..) => code
  }
  assert_eq(code, "unsupported-package")
}
